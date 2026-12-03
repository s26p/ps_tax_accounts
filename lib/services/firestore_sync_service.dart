import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';

enum SyncState {
  idle,
  syncing,
  success,
  error,
}

class FirestoreSyncService {
  FirestoreSyncService._internal();
  static final FirestoreSyncService instance = FirestoreSyncService._internal();

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final DatabaseHelper _database = DatabaseHelper.instance;

  final ValueNotifier<SyncState> stateNotifier =
      ValueNotifier<SyncState>(SyncState.idle);
  final ValueNotifier<DateTime?> lastSyncTimeNotifier =
      ValueNotifier<DateTime?>(null);
  final ValueNotifier<int> syncEventNotifier = ValueNotifier<int>(0);
  final ValueNotifier<String?> lastErrorNotifier = ValueNotifier<String?>(null);
  final ValueNotifier<Map<String, int>> lastCloudCountsNotifier =
      ValueNotifier<Map<String, int>>({
    'customers': 0,
    'invoices': 0,
    'payments': 0,
  });
  final ValueNotifier<Map<String, String>> lastPullErrorsNotifier =
      ValueNotifier<Map<String, String>>({});

  StreamSubscription? _customerSubscription;
  StreamSubscription? _invoiceSubscription;
  StreamSubscription? _paymentSubscription;

  bool _isSyncing = false;
  bool _isInitialized = false;

  bool get isInitialized => _isInitialized;

  /// Starts real-time cloud sync listeners and executes initial pull & push.
  Future<void> initialize() async {
    if (_isInitialized) {
      unawaited(syncAll());
      return;
    }
    _isInitialized = true;

    try {
      // Setup real-time listeners for live multi-user syncing
      _setupRealtimeListeners();

      // Perform initial push & pull in background
      unawaited(syncAll());
    } catch (e) {
      debugPrint('FirestoreSyncService initialize error: $e');
    }
  }

  void cancelListeners() {
    _customerSubscription?.cancel();
    _invoiceSubscription?.cancel();
    _paymentSubscription?.cancel();
    _isInitialized = false;
  }

  void _setupRealtimeListeners() {
    _customerSubscription?.cancel();
    _invoiceSubscription?.cancel();
    _paymentSubscription?.cancel();

    // Listen to customers collection
    _customerSubscription = _firestore
        .collection('pstc_customers')
        .snapshots()
        .listen((snapshot) async {
      for (final change in snapshot.docChanges) {
        try {
          if (change.type == DocumentChangeType.added ||
              change.type == DocumentChangeType.modified) {
            final data = change.doc.data();
            if (data != null) {
              final map = Map<String, dynamic>.from(data);
              map['sync_id'] = change.doc.id;
              await _database.applyRemoteCustomer(map);
            }
          } else if (change.type == DocumentChangeType.removed) {
            await _database.applyRemoteCustomer({
              'sync_id': change.doc.id,
              'deleted_at': DateTime.now().toIso8601String(),
            });
          }
        } catch (err) {
          debugPrint('Customer change apply error (${change.doc.id}): $err');
        }
      }
      syncEventNotifier.value++;
    }, onError: (error) {
      debugPrint('Customers realtime sync listener error: $error');
    });

    // Listen to invoices collection
    _invoiceSubscription = _firestore
        .collection('pstc_invoices')
        .snapshots()
        .listen((snapshot) async {
      for (final change in snapshot.docChanges) {
        try {
          if (change.type == DocumentChangeType.added ||
              change.type == DocumentChangeType.modified) {
            final data = change.doc.data();
            if (data != null) {
              final map = Map<String, dynamic>.from(data);
              map['sync_id'] = change.doc.id;
              await _database.applyRemoteInvoice(map);
            }
          } else if (change.type == DocumentChangeType.removed) {
            await _database.applyRemoteInvoice({
              'sync_id': change.doc.id,
              'deleted_at': DateTime.now().toIso8601String(),
            });
          }
        } catch (err) {
          debugPrint('Invoice change apply error (${change.doc.id}): $err');
        }
      }
      syncEventNotifier.value++;
    }, onError: (error) {
      debugPrint('Invoices realtime sync listener error: $error');
    });

    // Listen to payments collection
    _paymentSubscription = _firestore
        .collection('pstc_payments')
        .snapshots()
        .listen((snapshot) async {
      for (final change in snapshot.docChanges) {
        try {
          if (change.type == DocumentChangeType.added ||
              change.type == DocumentChangeType.modified) {
            final data = change.doc.data();
            if (data != null) {
              final map = Map<String, dynamic>.from(data);
              map['sync_id'] = change.doc.id;
              await _database.applyRemotePayment(map);
            }
          } else if (change.type == DocumentChangeType.removed) {
            await _database.applyRemotePayment({
              'sync_id': change.doc.id,
              'deleted_at': DateTime.now().toIso8601String(),
            });
          }
        } catch (err) {
          debugPrint('Payment change apply error (${change.doc.id}): $err');
        }
      }
      syncEventNotifier.value++;
    }, onError: (error) {
      debugPrint('Payments realtime sync listener error: $error');
    });
  }

  /// Fire-and-forget background sync. Call after creating/editing records.
  void triggerBackgroundSync() {
    unawaited(syncPendingQueue());
  }

  /// Force-resets sync state if stuck or interrupted
  void resetSyncState() {
    _isSyncing = false;
    stateNotifier.value = SyncState.idle;
    lastErrorNotifier.value = null;
  }

  /// Complete 2-way sync: push pending local changes, then pull remote changes.
  Future<void> syncAll({Duration overallTimeout = const Duration(seconds: 45)}) async {
    if (_isSyncing) return;
    _isSyncing = true;
    stateNotifier.value = SyncState.syncing;
    lastErrorNotifier.value = null;

    try {
      await _runSyncCycle().timeout(overallTimeout);
      stateNotifier.value = SyncState.success;
      lastSyncTimeNotifier.value = DateTime.now();
      syncEventNotifier.value++;
    } catch (e) {
      debugPrint('SyncAll finished with notice or timeout: $e');
      lastErrorNotifier.value = e.toString();
      stateNotifier.value = SyncState.error;
    } finally {
      _isSyncing = false;
      if (stateNotifier.value == SyncState.syncing) {
        stateNotifier.value = SyncState.idle;
      }
    }
  }

  Future<void> _runSyncCycle() async {
    await _database.queueAllLocalRecordsForSync();
    for (int round = 0; round < 10; round++) {
      final remaining = await _database.getPendingSyncQueue(limit: 1);
      if (remaining.isEmpty) break;
      final pushed = await syncPendingQueue();
      if (pushed == 0) break;
    }
    await pullFromCloud();
  }

  /// Push all local pending changes from sync_queue to Firestore.
  Future<int> syncPendingQueue({
    int batchLimit = 300,
    Duration itemTimeout = const Duration(seconds: 5),
  }) async {
    final queue = await _database.getPendingSyncQueue(limit: batchLimit);
    if (queue.isEmpty) return 0;

    final user = _auth.currentUser;
    final updatedBy = user?.email ?? user?.phoneNumber ?? user?.uid ?? 'unknown_user';
    int syncedCount = 0;

    for (final queueItem in queue) {
      final queueId = (queueItem['id'] as num).toInt();
      final entityType = queueItem['entity_type']?.toString() ?? '';
      final operation = queueItem['operation']?.toString() ?? '';
      final syncId = queueItem['sync_id']?.toString() ?? '';
      final localId = (queueItem['local_id'] as num).toInt();
      final recordVersion = (queueItem['record_version'] as num).toInt();

      // Invoice items are already embedded into invoices payload; acknowledge and proceed
      if (entityType == 'invoice_items') {
        await _database.acknowledgeSyncQueueItem(
          queueId: queueId,
          entityType: entityType,
          localId: localId,
          syncId: syncId,
          recordVersion: recordVersion,
          cloudId: 1,
        );
        continue;
      }

      try {
        final payload = await _database.buildSyncQueuePayload(queueItem);
        if (payload == null && operation != 'delete') {
          // Record was deleted locally before sync
          await _database.acknowledgeSyncQueueItem(
            queueId: queueId,
            entityType: entityType,
            localId: localId,
            syncId: syncId,
            recordVersion: recordVersion,
            cloudId: 1,
          );
          continue;
        }

        final collectionName = _getCollectionName(entityType);
        final docRef = _firestore.collection(collectionName).doc(syncId);

        if (operation == 'delete') {
          await docRef.set({
            'sync_id': syncId,
            'deleted_at': DateTime.now().toIso8601String(),
            'updated_by': updatedBy,
            'version': recordVersion,
          }, SetOptions(merge: true)).timeout(itemTimeout);
        } else {
          final data = Map<String, dynamic>.from(payload?['data'] as Map? ?? {});
          data['sync_id'] = syncId;
          data['version'] = recordVersion;
          data['updated_by'] = updatedBy;
          data['updated_at'] = DateTime.now().toIso8601String();
          data['deleted_at'] = null;

          await docRef.set(data, SetOptions(merge: true)).timeout(itemTimeout);
        }

        await _database.acknowledgeSyncQueueItem(
          queueId: queueId,
          entityType: entityType,
          localId: localId,
          syncId: syncId,
          recordVersion: recordVersion,
          cloudId: 1,
        );
        syncedCount++;
      } catch (err) {
        debugPrint('Error syncing queue item $queueId ($entityType $syncId): $err');
        await _database.recordSyncFailure(
          queueId: queueId,
          message: err.toString(),
        );
      }
    }

    return syncedCount;
  }

  Future<QuerySnapshot<Map<String, dynamic>>> _fetchCollectionPreferServer(
    String collection,
    Duration timeout,
  ) async {
    try {
      return await _firestore
          .collection(collection)
          .get(const GetOptions(source: Source.server))
          .timeout(timeout);
    } catch (serverErr) {
      debugPrint('Server fetch notice for $collection ($serverErr); trying cache...');
      return await _firestore
          .collection(collection)
          .get(const GetOptions(source: Source.serverAndCache))
          .timeout(timeout);
    }
  }

  /// Pull all documents from Firestore collections into local SQLite with safe per-collection timeouts.
  Future<void> pullFromCloud({Duration timeout = const Duration(seconds: 20)}) async {
    final pullErrors = <String, String>{};
    final cloudCounts = <String, int>{
      'customers': 0,
      'invoices': 0,
      'payments': 0,
    };

    // 1. Pull Customers
    try {
      final custSnapshot =
          await _fetchCollectionPreferServer('pstc_customers', timeout);
      cloudCounts['customers'] = custSnapshot.docs.length;
      for (final doc in custSnapshot.docs) {
        try {
          final data = Map<String, dynamic>.from(doc.data());
          data['sync_id'] = doc.id;
          await _database.applyRemoteCustomer(data);
        } catch (docErr) {
          debugPrint('Pull customer doc error (${doc.id}): $docErr');
        }
      }
    } catch (e) {
      debugPrint('Pull customers notice/timeout: $e');
      pullErrors['customers'] = e.toString();
    }

    // 2. Pull Invoices
    try {
      final invSnapshot =
          await _fetchCollectionPreferServer('pstc_invoices', timeout);
      cloudCounts['invoices'] = invSnapshot.docs.length;
      for (final doc in invSnapshot.docs) {
        try {
          final data = Map<String, dynamic>.from(doc.data());
          data['sync_id'] = doc.id;
          await _database.applyRemoteInvoice(data);
        } catch (docErr) {
          debugPrint('Pull invoice doc error (${doc.id}): $docErr');
        }
      }
    } catch (e) {
      debugPrint('Pull invoices notice/timeout: $e');
      pullErrors['invoices'] = e.toString();
    }

    // 3. Pull Payments
    try {
      final paySnapshot =
          await _fetchCollectionPreferServer('pstc_payments', timeout);
      cloudCounts['payments'] = paySnapshot.docs.length;
      for (final doc in paySnapshot.docs) {
        try {
          final data = Map<String, dynamic>.from(doc.data());
          data['sync_id'] = doc.id;
          await _database.applyRemotePayment(data);
        } catch (docErr) {
          debugPrint('Pull payment doc error (${doc.id}): $docErr');
        }
      }
    } catch (e) {
      debugPrint('Pull payments notice/timeout: $e');
      pullErrors['payments'] = e.toString();
    }

    lastCloudCountsNotifier.value = cloudCounts;
    lastPullErrorsNotifier.value = pullErrors;
    if (pullErrors.isNotEmpty) {
      throw StateError(
        'Cloud sync incomplete (${pullErrors.keys.join(', ')}): ${pullErrors.values.first}',
      );
    }

    // 4. Pull Company Profile & Bank Details
    try {
      final doc = await _firestore
          .collection('pstc_company_profile')
          .doc('bank_details')
          .get(const GetOptions(source: Source.serverAndCache))
          .timeout(timeout);
      if (doc.exists && doc.data() != null) {
        final data = doc.data()!;
        final prefs = await SharedPreferences.getInstance();
        if (data['bank_name'] != null) {
          await prefs.setString('bank_name', data['bank_name'].toString());
        }
        if (data['bank_account_holder'] != null) {
          await prefs.setString('bank_account_holder', data['bank_account_holder'].toString());
        }
        if (data['bank_account_number'] != null) {
          final acc = data['bank_account_number'].toString();
          await prefs.setString('bank_account_number', acc);
          await prefs.setString('account_number', acc);
        }
        if (data['bank_ifsc'] != null) {
          final ifsc = data['bank_ifsc'].toString();
          await prefs.setString('bank_ifsc', ifsc);
          await prefs.setString('ifsc_code', ifsc);
        }
        if (data['bank_branch'] != null) {
          final branch = data['bank_branch'].toString();
          await prefs.setString('bank_branch', branch);
          await prefs.setString('branch', branch);
        }
        if (data['bank_upi'] != null) {
          final upi = data['bank_upi'].toString();
          await prefs.setString('bank_upi', upi);
          await prefs.setString('upi_id', upi);
        }
      }
    } catch (e) {
      debugPrint('Pull company bank profile notice/timeout: $e');
    }

    try {
      final profileDoc = await _firestore
          .collection('pstc_company_profile')
          .doc('business_profile')
          .get(const GetOptions(source: Source.serverAndCache))
          .timeout(timeout);
      if (profileDoc.exists && profileDoc.data() != null) {
        final data = profileDoc.data()!;
        final prefs = await SharedPreferences.getInstance();
        for (final key in const [
          'business_name',
          'owner_name',
          'business_mobile',
          'business_whatsapp',
          'business_email',
          'business_address',
          'business_gstin',
          'business_pan',
          'invoice_prefix',
        ]) {
          if (data[key] != null) {
            await prefs.setString(key, data[key].toString());
          }
        }
        if (data['business_mobile'] != null) {
          await prefs.setString(
            'business_phone',
            data['business_mobile'].toString(),
          );
        }
      }
    } catch (e) {
      debugPrint('Pull business profile notice/timeout: $e');
    }
  }

  String _getCollectionName(String entityType) {
    switch (entityType) {
      case 'customers':
        return 'pstc_customers';
      case 'invoices':
      case 'invoice_items':
        return 'pstc_invoices';
      case 'payments':
        return 'pstc_payments';
      default:
        return 'pstc_$entityType';
    }
  }

  void dispose() {
    _customerSubscription?.cancel();
    _invoiceSubscription?.cancel();
    _paymentSubscription?.cancel();
  }
}

