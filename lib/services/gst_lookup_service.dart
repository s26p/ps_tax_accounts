import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Representation of GSTIN lookup details.
class GstDetails {
  final String gstin;
  final String legalName;
  final String tradeName;
  final String pan;
  final String state;
  final String stateCode;
  final String address;
  final String status;
  final String taxpayerType;
  final String constitution;
  final bool isOnlineVerified;
  final String? message;

  const GstDetails({
    required this.gstin,
    this.legalName = '',
    this.tradeName = '',
    required this.pan,
    required this.state,
    required this.stateCode,
    this.address = '',
    this.status = '',
    this.taxpayerType = '',
    this.constitution = '',
    this.isOnlineVerified = false,
    this.message,
  });

  String get displayName {
    if (tradeName.isNotEmpty && legalName.isNotEmpty) {
      return '$tradeName ($legalName)';
    }
    return tradeName.isNotEmpty ? tradeName : legalName;
  }
}

class GstLookupService {
  static const String prefApiKey = 'gst_lookup_api_key';
  static const String prefApiProvider = 'gst_lookup_api_provider';
  static const String prefClientId = 'gst_lookup_client_id';

  /// Default pre-configured API Key (gstinapi.in)
  static const String defaultApiKey = 'gak_3c97b6e6a011465d823493517413d55b';

  static const String providerGstinApi = 'gstinapi';
  static const String providerGstinCheck = 'gstincheck';
  static const String providerMastersIndia = 'mastersindia';

  // Indian State & UT GST Code Map
  static const Map<String, String> stateMap = {
    '01': 'Jammu & Kashmir',
    '02': 'Himachal Pradesh',
    '03': 'Punjab',
    '04': 'Chandigarh',
    '05': 'Uttarakhand',
    '06': 'Haryana',
    '07': 'Delhi',
    '08': 'Rajasthan',
    '09': 'Uttar Pradesh',
    '10': 'Bihar',
    '11': 'Sikkim',
    '12': 'Arunachal Pradesh',
    '13': 'Nagaland',
    '14': 'Manipur',
    '15': 'Mizoram',
    '16': 'Tripura',
    '17': 'Meghalaya',
    '18': 'Assam',
    '19': 'West Bengal',
    '20': 'Jharkhand',
    '21': 'Odisha',
    '22': 'Chhattisgarh',
    '23': 'Madhya Pradesh',
    '24': 'Gujarat',
    '26': 'Dadra & Nagar Haveli and Daman & Diu',
    '27': 'Maharashtra',
    '28': 'Andhra Pradesh (Old)',
    '29': 'Karnataka',
    '30': 'Goa',
    '31': 'Lakshadweep',
    '32': 'Kerala',
    '33': 'Tamil Nadu',
    '34': 'Puducherry',
    '35': 'Andaman & Nicobar Islands',
    '36': 'Telangana',
    '37': 'Andhra Pradesh',
    '38': 'Ladakh',
    '97': 'Other Territory',
    '99': 'Centre Jurisdiction',
  };

  /// Normalizes GSTIN string (trimmed, uppercase, stripping spaces/hyphens only).
  static String cleanGstin(String input) {
    return input.trim().toUpperCase().replaceAll(RegExp(r'[\s\-]'), '');
  }

  /// Validates standard 15-character GSTIN format:
  /// 2 digits (valid Indian GST state code) + 10 chars (PAN) + 1 char (entity) + 'Z' + 1 checksum
  static bool isValidGstinFormat(String input) {
    final clean = cleanGstin(input);
    if (clean.length != 15) return false;
    final regex = RegExp(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z]{1}[1-9A-Z]{1}Z[0-9A-Z]{1}$');
    if (!regex.hasMatch(clean)) return false;
    return stateMap.containsKey(clean.substring(0, 2));
  }

  /// Extracts constitution / entity type from the 4th character of PAN.
  static String getConstitutionFromPan(String pan) {
    if (pan.length < 4) return '';
    final code = pan[3].toUpperCase();
    switch (code) {
      case 'P':
        return 'Individual / Proprietorship';
      case 'C':
        return 'Company (Private / Public)';
      case 'F':
        return 'Partnership Firm / LLP';
      case 'H':
        return 'Hindu Undivided Family (HUF)';
      case 'A':
        return 'Association of Persons (AOP)';
      case 'T':
        return 'Trust';
      case 'B':
        return 'Body of Individuals (BOI)';
      case 'L':
        return 'Local Authority';
      case 'J':
        return 'Artificial Juridical Person';
      case 'G':
        return 'Government Agency';
      default:
        return 'Business Entity';
    }
  }

  /// Parses GSTIN offline without network.
  /// Instantly retrieves State Code, State Name, PAN, and Entity Type.
  static GstDetails parseOffline(String input) {
    final clean = cleanGstin(input);
    final stateCode = clean.length >= 2 ? clean.substring(0, 2) : '';
    final state = stateMap[stateCode] ?? (stateCode.isNotEmpty ? 'State ($stateCode)' : '');
    final pan = clean.length >= 12 ? clean.substring(2, 12) : '';
    final constitution = getConstitutionFromPan(pan);

    return GstDetails(
      gstin: clean,
      pan: pan,
      state: state,
      stateCode: stateCode,
      constitution: constitution,
      isOnlineVerified: false,
    );
  }

  /// Gets saved API key from SharedPreferences (falling back to default key
  /// only for the default gstinapi.in provider).
  static Future<String?> getSavedApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getString(prefApiKey);
    if (key != null && key.trim().isNotEmpty) {
      return key.trim();
    }
    final provider = (prefs.getString(prefApiProvider) ?? '').trim();
    if (provider.isEmpty || provider == providerGstinApi) {
      return defaultApiKey;
    }
    return null;
  }

  static String? _extractApiMessage(dynamic payload) {
    if (payload is! Map) return null;
    for (final key in const ['message', 'error', 'msg', 'statusDesc']) {
      final raw = payload[key];
      if (raw is String && raw.trim().isNotEmpty) {
        return raw.trim();
      }
    }
    return null;
  }

  /// Saves API key in SharedPreferences.
  static Future<void> saveApiKey(String apiKey) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefApiKey, apiKey.trim());
  }

  /// Gets saved provider name.
  static Future<String> getSavedProvider() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(prefApiProvider) ?? providerGstinApi;
  }

  /// Saves selected provider name.
  static Future<void> saveProvider(String provider) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefApiProvider, provider);
  }

  /// Gets saved Client ID (for Masters India).
  static Future<String?> getSavedClientId() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(prefClientId);
    return (id != null && id.trim().isNotEmpty) ? id.trim() : null;
  }

  /// Saves Client ID (for Masters India). Clears if empty.
  static Future<void> saveClientId(String clientId) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = clientId.trim();
    if (trimmed.isEmpty) {
      await prefs.remove(prefClientId);
    } else {
      await prefs.setString(prefClientId, trimmed);
    }
  }

  /// Formats nested address structure into a readable multi-line address string.
  static String formatAddress(dynamic addrObj) {
    if (addrObj == null) return '';
    if (addrObj is String) return addrObj.trim();

    if (addrObj is Map) {
      final Map map = addrObj.containsKey('addr') && addrObj['addr'] is Map
          ? addrObj['addr'] as Map
          : addrObj;

      final parts = <String>[];
      void add(dynamic val) {
        if (val != null) {
          final s = val.toString().trim();
          if (s.isNotEmpty && !parts.contains(s)) {
            parts.add(s);
          }
        }
      }

      add(map['building_number'] ?? map['bno']);
      add(map['building_name'] ?? map['bnm']);
      add(map['floor_number'] ?? map['flno']);
      add(map['street'] ?? map['st']);
      add(map['locality'] ?? map['loc']);
      add(map['city'] ?? map['dst'] ?? map['district']);
      add(map['state'] ?? map['stcd']);

      final pncd = (map['pincode'] ?? map['pncd'])?.toString().trim();
      if (pncd != null && pncd.isNotEmpty) {
        parts.add('PIN: $pncd');
      }

      if (parts.isNotEmpty) {
        return parts.join(', ');
      }
    }

    return '';
  }

  /// Fetches GST details online using configured API key and selected provider.
  /// Falls back to offline parsed PAN & State if API key is not configured or error.
  static Future<GstDetails> fetchGstDetails(
    String input, {
    String? overrideApiKey,
    String? overrideProvider,
    String? overrideClientId,
  }) async {
    final offline = parseOffline(input);
    final clean = offline.gstin;

    if (!isValidGstinFormat(clean)) {
      return GstDetails(
        gstin: clean,
        pan: offline.pan,
        state: offline.state,
        stateCode: offline.stateCode,
        constitution: offline.constitution,
        isOnlineVerified: false,
        message: clean.length != 15
            ? 'GSTIN must be 15 characters long.'
            : 'Invalid GSTIN format or state code.',
      );
    }

    final apiKey = (overrideApiKey ?? await getSavedApiKey())?.trim();

    if (apiKey == null || apiKey.isEmpty) {
      return GstDetails(
        gstin: clean,
        pan: offline.pan,
        state: offline.state,
        stateCode: offline.stateCode,
        constitution: offline.constitution,
        isOnlineVerified: false,
        message: 'Offline details ready (PAN & State). Enter an API Key to fetch full address.',
      );
    }

    final prefs = await SharedPreferences.getInstance();
    final savedProvider = prefs.getString(prefApiProvider)?.trim();
    final hasExplicitOverride =
        overrideProvider != null && overrideProvider.trim().isNotEmpty;
    final hasSavedProvider = savedProvider != null && savedProvider.isNotEmpty;

    String provider = hasExplicitOverride
        ? overrideProvider.trim()
        : (hasSavedProvider ? savedProvider : providerGstinApi);
    final clientId = (overrideClientId ?? await getSavedClientId())?.trim() ?? '';

    // Smart auto-detection only when neither an explicit override nor a saved provider is set
    if (!hasExplicitOverride && !hasSavedProvider) {
      if (apiKey.startsWith('gak_')) {
        provider = providerGstinApi;
      } else if (apiKey.startsWith('eyJ') || clientId.isNotEmpty) {
        provider = providerMastersIndia;
      }
    }

    try {
      Uri url;
      Map<String, String> headers;
      final encodedClean = Uri.encodeComponent(clean);

      switch (provider) {
        case providerMastersIndia:
          url = Uri.parse('https://commonapi.mastersindia.co/commonapis/searchgstin?gstin=$encodedClean');
          headers = {
            'Authorization': apiKey.startsWith('Bearer ') ? apiKey : 'Bearer $apiKey',
            if (clientId.isNotEmpty) 'client_id': clientId,
            'Accept': 'application/json',
          };
          break;

        case providerGstinCheck:
          url = Uri.parse(
            'https://sheet.gstincheck.co.in/check/${Uri.encodeComponent(apiKey)}/$encodedClean',
          );
          headers = {'Accept': 'application/json'};
          break;

        case providerGstinApi:
        default:
          url = Uri.parse('https://www.gstinapi.in/v1/gstin/$encodedClean');
          headers = {
            'x-api-key': apiKey,
            'Accept': 'application/json',
          };
          break;
      }

      http.Response response = await http.get(url, headers: headers).timeout(
        const Duration(seconds: 12),
      );

      // If www subdomain returned non-200, try direct api subdomain as fallback
      if (response.statusCode != 200 && provider == providerGstinApi) {
        try {
          final altUrl = Uri.parse('https://api.gstinapi.in/v1/gstin/$encodedClean');
          final altResp = await http.get(altUrl, headers: headers).timeout(
            const Duration(seconds: 8),
          );
          if (altResp.statusCode == 200) {
            response = altResp;
          }
        } catch (_) {}
      }

      if (response.statusCode == 200) {
        final dynamic body;
        try {
          body = jsonDecode(response.body);
        } on FormatException {
          return GstDetails(
            gstin: clean,
            pan: offline.pan,
            state: offline.state,
            stateCode: offline.stateCode,
            constitution: offline.constitution,
            isOnlineVerified: false,
            message: '[$provider] Unexpected response format.',
          );
        }

        if (body is Map<String, dynamic>) {
          final flag = body['flag'] == true ||
              body['status'] == true ||
              body['status'] == 200 ||
              body['statusCode'] == 200 ||
              body['error'] == false;

          final dynamic data = body['data'] ?? body;

          if (flag && data is Map) {
            final rawTrade = (data['trade_name'] ??
                    data['tradeNam'] ??
                    data['tradeName'] ??
                    '')
                .toString()
                .trim();
            final rawLegal = (data['legal_name'] ??
                    data['lgnm'] ??
                    data['legalName'] ??
                    '')
                .toString()
                .trim();

            final tradeName = rawTrade.isNotEmpty ? rawTrade : rawLegal;
            final legalName = rawLegal.isNotEmpty ? rawLegal : rawTrade;
            final status = (data['status'] ?? data['sts'] ?? 'ACTIVE')
                .toString()
                .trim();
            final taxpayerType = (data['taxpayer_type'] ??
                    data['dty'] ??
                    data['taxpayerType'] ??
                    '')
                .toString()
                .trim();
            final constitution = (data['constitution_of_business'] ??
                    data['ctb'] ??
                    data['constitution'] ??
                    offline.constitution)
                .toString()
                .trim();

            String address = '';
            if (data['principal_address'] != null) {
              address = formatAddress(data['principal_address']);
            } else if (data['pradr'] != null) {
              address = formatAddress(data['pradr']);
            } else if (data['address'] != null) {
              address = formatAddress(data['address']);
            }

            if (address.isEmpty && offline.state.isNotEmpty) {
              address = '${offline.state}, India';
            }

            if (tradeName.isNotEmpty || legalName.isNotEmpty) {
              return GstDetails(
                gstin: clean,
                legalName: legalName,
                tradeName: tradeName,
                pan: offline.pan,
                state: offline.state,
                stateCode: offline.stateCode,
                address: address,
                status: status.isNotEmpty ? status : 'ACTIVE',
                taxpayerType: taxpayerType,
                constitution: constitution,
                isOnlineVerified: true,
                message: 'Verified successfully from GST portal',
              );
            }
            return GstDetails(
              gstin: clean,
              pan: offline.pan,
              state: offline.state,
              stateCode: offline.stateCode,
              constitution: offline.constitution,
              isOnlineVerified: false,
              message: _extractApiMessage(body) ?? '[$provider] GSTIN record not found',
            );
          } else {
            final errMsg = _extractApiMessage(body) ??
                'GSTIN not found or Invalid API key';
            return GstDetails(
              gstin: clean,
              pan: offline.pan,
              state: offline.state,
              stateCode: offline.stateCode,
              constitution: offline.constitution,
              isOnlineVerified: false,
              message: '[$provider] $errMsg',
            );
          }
        }
      }

      String errorMsg = 'HTTP ${response.statusCode} Error';
      try {
        final errJson = jsonDecode(response.body);
        final serverMsg = _extractApiMessage(errJson);
        if (serverMsg != null) errorMsg = serverMsg;
      } catch (_) {}

      if (response.statusCode == 402) {
        errorMsg =
            'API Credits exhausted (HTTP 402: Payment Required / Insufficient credits in $provider). Please check credits in your $provider account or tap "Use Offline PAN" below.';
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        errorMsg =
            'Invalid API Key for $provider. Please enter a valid API key.';
      } else if (response.statusCode == 404) {
        errorMsg = 'GSTIN record not found';
      }

      return GstDetails(
        gstin: clean,
        pan: offline.pan,
        state: offline.state,
        stateCode: offline.stateCode,
        constitution: offline.constitution,
        isOnlineVerified: false,
        message: errorMsg,
      );
    } catch (e) {
      if (kDebugMode) {
        print('Error fetching GST details: $e');
      }
      return GstDetails(
        gstin: clean,
        pan: offline.pan,
        state: offline.state,
        stateCode: offline.stateCode,
        constitution: offline.constitution,
        isOnlineVerified: false,
        message: 'Connection error. Offline PAN & State applied.',
      );
    }
  }
}
