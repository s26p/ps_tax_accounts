import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:http/http.dart' as http;

/// Single document merge-write descriptor for [FirestoreRestClient].
class FirestoreRestWrite {
  const FirestoreRestWrite({
    required this.collection,
    required this.docId,
    required this.data,
  });

  final String collection;
  final String docId;
  final Map<String, dynamic> data;
}

/// Lightweight Firestore REST API v1 client used as an automatic HTTPS fallback
/// when native gRPC (`cloud_firestore`) channels stall or time out on desktop
/// or restricted networks.
class FirestoreRestClient {
  FirestoreRestClient({
    required this.projectId,
    required this.tokenProvider,
    this.apiKey,
    http.Client? httpClient,
  })  : _httpClient = httpClient ?? http.Client(),
        _ownsClient = httpClient == null;

  final String projectId;
  final String? apiKey;
  final Future<String?> Function({bool forceRefresh}) tokenProvider;
  final http.Client _httpClient;
  final bool _ownsClient;

  String get _documentBasePath =>
      'projects/$projectId/databases/(default)/documents';

  Uri _collectionUri(String collection, {int? pageSize, String? pageToken}) {
    final params = <String, String>{};
    if (pageSize != null) params['pageSize'] = pageSize.toString();
    if (pageToken != null && pageToken.isNotEmpty) {
      params['pageToken'] = pageToken;
    }
    return Uri(
      scheme: 'https',
      host: 'firestore.googleapis.com',
      path: '/v1/$_documentBasePath/${Uri.encodeComponent(collection)}',
      queryParameters: params.isEmpty ? null : params,
    );
  }

  Uri _documentUri(String collection, String docId) {
    return Uri(
      scheme: 'https',
      host: 'firestore.googleapis.com',
      path:
          '/v1/$_documentBasePath/${Uri.encodeComponent(collection)}/${Uri.encodeComponent(docId)}',
    );
  }

  Uri _commitUri() {
    return Uri(
      scheme: 'https',
      host: 'firestore.googleapis.com',
      path: '/v1/$_documentBasePath:commit',
    );
  }

  /// Releases the underlying [http.Client] if owned by this instance.
  void close() {
    if (_ownsClient) {
      _httpClient.close();
    }
  }

  Future<Map<String, String>> _buildHeaders({
    bool forceRefresh = false,
    bool includeApiKey = true,
  }) async {
    final token = (await tokenProvider(forceRefresh: forceRefresh))?.trim();
    if (token == null || token.isEmpty) {
      throw FirebaseException(
        plugin: 'cloud_firestore_rest',
        code: 'unauthenticated',
        message: 'Cloud sign-in session is missing. Please sign in again.',
      );
    }
    final key = (apiKey ?? '').trim();
    return <String, String>{
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
      'x-goog-request-params': 'project_id=$projectId&database_id=(default)',
      if (includeApiKey && key.isNotEmpty) 'x-goog-api-key': key,
    };
  }

  Future<http.Response> _sendWithAuthRetry(
    Future<http.Response> Function(Map<String, String> headers) requestFn,
  ) async {
    var headers = await _buildHeaders();
    var response = await requestFn(headers);
    if (response.statusCode == 401) {
      headers = await _buildHeaders(forceRefresh: true);
      response = await requestFn(headers);
    }
    if (response.statusCode == 403 &&
        headers.containsKey('x-goog-api-key') &&
        response.body.contains('API_KEY_SERVICE_BLOCKED')) {
      headers = await _buildHeaders(includeApiKey: false);
      response = await requestFn(headers);
    }
    return response;
  }

  Never _throwHttpError(http.Response response) {
    String message = 'HTTP ${response.statusCode}';
    String status = '';
    String reason = '';
    String service = '';
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map && decoded['error'] is Map) {
        final err = decoded['error'] as Map;
        if (err['message'] != null) {
          message = err['message'].toString();
        }
        if (err['status'] != null) {
          status = err['status'].toString().toUpperCase();
        }
        final details = err['details'];
        if (details is List) {
          for (final d in details) {
            if (d is Map && d['reason'] != null) {
              reason = d['reason'].toString();
              final meta = d['metadata'];
              if (meta is Map && meta['service'] != null) {
                service = meta['service'].toString();
              }
              break;
            }
          }
        }
      }
    } catch (_) {
      if (response.body.trim().isNotEmpty) {
        message = response.body.trim();
      }
    }

    if (reason.isNotEmpty) {
      final svc = service.isNotEmpty ? ': $service' : '';
      message = '$message ($reason$svc)';
    }

    final code = _mapHttpCodeToFirestoreCode(response.statusCode, status);
    throw FirebaseException(
      plugin: 'cloud_firestore_rest',
      code: code,
      message: message,
    );
  }

  static String _mapHttpCodeToFirestoreCode(int httpCode, String rpcStatus) {
    switch (rpcStatus) {
      case 'UNAUTHENTICATED':
        return 'unauthenticated';
      case 'PERMISSION_DENIED':
        return 'permission-denied';
      case 'NOT_FOUND':
        return 'not-found';
      case 'INVALID_ARGUMENT':
        return 'invalid-argument';
      case 'FAILED_PRECONDITION':
        return 'failed-precondition';
      case 'RESOURCE_EXHAUSTED':
        return 'resource-exhausted';
      case 'DEADLINE_EXCEEDED':
        return 'deadline-exceeded';
      case 'UNAVAILABLE':
        return 'unavailable';
    }
    if (httpCode == 401) return 'unauthenticated';
    if (httpCode == 403) return 'permission-denied';
    if (httpCode == 404) return 'not-found';
    if (httpCode == 400) return 'invalid-argument';
    if (httpCode == 429) return 'resource-exhausted';
    if (httpCode == 408 || httpCode == 504) return 'deadline-exceeded';
    if (httpCode >= 500) return 'unavailable';
    return 'unknown';
  }

  /// Writes one or more documents using Firestore REST `commit` with
  /// `SetOptions(merge: true)` semantics.
  Future<void> commitSetMergeBatch(
    List<FirestoreRestWrite> writes, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    if (writes.isEmpty) return;

    final encodedWrites = writes.map((w) {
      final docPath =
          '$_documentBasePath/${Uri.encodeComponent(w.collection)}/${Uri.encodeComponent(w.docId)}';
      final writeObj = <String, dynamic>{
        'update': <String, dynamic>{
          'name': docPath,
          'fields': encodeFields(w.data),
        },
      };
      if (w.data.isNotEmpty) {
        writeObj['updateMask'] = <String, dynamic>{
          'fieldPaths': w.data.keys.map(_escapeFieldPath).toList(),
        };
      }
      return writeObj;
    }).toList();

    final body = jsonEncode(<String, dynamic>{'writes': encodedWrites});
    final uri = _commitUri();
    final response = await _sendWithAuthRetry(
      (headers) => _httpClient.post(uri, headers: headers, body: body).timeout(timeout),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      _throwHttpError(response);
    }
  }

  /// Writes a single document using merge semantics.
  Future<void> setDocumentMerge(
    String collection,
    String docId,
    Map<String, dynamic> data, {
    Duration timeout = const Duration(seconds: 20),
  }) {
    return commitSetMergeBatch(
      [FirestoreRestWrite(collection: collection, docId: docId, data: data)],
      timeout: timeout,
    );
  }

  /// Fetches a single Firestore document by [collection] and [docId], returning
  /// `null` if the document does not exist.
  Future<Map<String, dynamic>?> getDocument(
    String collection,
    String docId, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final uri = _documentUri(collection, docId);
    final response = await _sendWithAuthRetry(
      (headers) => _httpClient.get(uri, headers: headers).timeout(timeout),
    );
    if (response.statusCode == 404) {
      return null;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      _throwHttpError(response);
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) return null;
    final fields = decoded['fields'];
    final map = decodeFields(fields is Map ? fields : const {});
    map['sync_id'] ??= extractDocIdFromName(decoded['name']?.toString() ?? docId);
    return map;
  }

  /// Lists all documents in [collection] across paginated REST responses.
  Future<List<Map<String, dynamic>>> listCollection(
    String collection, {
    int pageSize = 300,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final results = <Map<String, dynamic>>[];
    String? pageToken;
    int pageGuard = 0;

    while (pageGuard++ < 100) {
      final uri = _collectionUri(
        collection,
        pageSize: pageSize,
        pageToken: pageToken,
      );
      final response = await _sendWithAuthRetry(
        (headers) => _httpClient.get(uri, headers: headers).timeout(timeout),
      );
      if (response.statusCode == 404) {
        return results;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        _throwHttpError(response);
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map) break;
      final docs = decoded['documents'];
      if (docs is List) {
        for (final doc in docs) {
          if (doc is! Map) continue;
          final fields = doc['fields'];
          final map = decodeFields(fields is Map ? fields : const {});
          final docName = doc['name']?.toString() ?? '';
          if (docName.isNotEmpty) {
            map['sync_id'] = extractDocIdFromName(docName);
          }
          results.add(map);
        }
      }

      final next = decoded['nextPageToken']?.toString() ?? '';
      if (next.isEmpty) break;
      pageToken = next;
    }

    return results;
  }

  static String extractDocIdFromName(String name) {
    final idx = name.lastIndexOf('/');
    return idx >= 0 ? name.substring(idx + 1) : name;
  }

  static String _escapeFieldPath(String key) {
    if (RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(key)) {
      return key;
    }
    final escaped = key.replaceAll('`', '\\`');
    return '`$escaped`';
  }

  /// Encodes a flat/nested Dart map into Firestore REST `fields` JSON.
  static Map<String, dynamic> encodeFields(Map<String, dynamic> data) {
    final fields = <String, dynamic>{};
    for (final entry in data.entries) {
      fields[entry.key] = encodeValue(entry.value);
    }
    return fields;
  }

  /// Encodes a single Dart value into a Firestore REST `Value` map.
  static Map<String, dynamic> encodeValue(dynamic value) {
    if (value == null) {
      return const <String, dynamic>{'nullValue': null};
    }
    if (value is bool) {
      return <String, dynamic>{'booleanValue': value};
    }
    if (value is int) {
      return <String, dynamic>{'integerValue': value.toString()};
    }
    if (value is double) {
      return <String, dynamic>{
        'doubleValue': value.isFinite ? value : 0.0,
      };
    }
    if (value is num) {
      final asDouble = value.toDouble();
      return <String, dynamic>{
        'doubleValue': asDouble.isFinite ? asDouble : 0.0,
      };
    }
    if (value is DateTime) {
      return <String, dynamic>{
        'timestampValue': value.toUtc().toIso8601String(),
      };
    }
    if (value is String) {
      return <String, dynamic>{'stringValue': value};
    }
    if (value is List) {
      return <String, dynamic>{
        'arrayValue': <String, dynamic>{
          'values': value.map(encodeValue).toList(),
        },
      };
    }
    if (value is Map) {
      final nested = <String, dynamic>{};
      value.forEach((k, v) {
        nested[k.toString()] = encodeValue(v);
      });
      return <String, dynamic>{
        'mapValue': <String, dynamic>{'fields': nested},
      };
    }
    return <String, dynamic>{'stringValue': value.toString()};
  }

  /// Decodes Firestore REST `fields` JSON back into standard Dart values.
  static Map<String, dynamic> decodeFields(Map<dynamic, dynamic> fields) {
    final result = <String, dynamic>{};
    fields.forEach((key, val) {
      result[key.toString()] = decodeValue(val);
    });
    return result;
  }

  /// Decodes a single Firestore REST `Value` object into a Dart value.
  static dynamic decodeValue(dynamic raw) {
    if (raw is! Map) return null;
    if (raw.containsKey('nullValue')) return null;
    if (raw.containsKey('booleanValue')) return raw['booleanValue'] == true;
    if (raw.containsKey('integerValue')) {
      final v = raw['integerValue'];
      if (v is int) return v;
      return int.tryParse(v.toString()) ?? num.tryParse(v.toString()) ?? 0;
    }
    if (raw.containsKey('doubleValue')) {
      final v = raw['doubleValue'];
      if (v is num) return v.toDouble();
      return double.tryParse(v.toString()) ?? 0.0;
    }
    if (raw.containsKey('timestampValue')) {
      return raw['timestampValue']?.toString();
    }
    if (raw.containsKey('stringValue')) {
      return raw['stringValue']?.toString() ?? '';
    }
    if (raw.containsKey('arrayValue')) {
      final arr = raw['arrayValue'];
      if (arr is Map && arr['values'] is List) {
        return (arr['values'] as List).map(decodeValue).toList();
      }
      return <dynamic>[];
    }
    if (raw.containsKey('mapValue')) {
      final mp = raw['mapValue'];
      if (mp is Map && mp['fields'] is Map) {
        return decodeFields(mp['fields'] as Map);
      }
      return <String, dynamic>{};
    }
    if (raw.containsKey('referenceValue')) {
      return raw['referenceValue']?.toString();
    }
    return null;
  }
}
