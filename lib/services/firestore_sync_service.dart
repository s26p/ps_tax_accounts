import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';

enum SyncState {
  idle,
  syncing,
  success,
  error,
}

/// Live progress snapshot for Cloud Upload & Sync visibility.
class SyncProgress {
  const SyncProgress({
    this.phase = 'Idle',
    this.completed = 0,
    this.total = 0,
    this.currentEntity = '',
    this.uploadedCustomers = 0,
    this.uploadedInvoices = 0,
    this.uploadedPayments = 0,
    this.isActive = false,
  });

  const SyncProgress.idle() : this();

  final String phase;
  final int completed;
  final int total;
  final String currentEntity;
  final int uploadedCustomers;
  final int uploadedInvoices;
  final int uploadedPayments;
  final bool isActive;

  double? get fraction =>
      total > 0 ? (completed / total).clamp(0.0, 1.0) : null;

  SyncProgress copyWith({
    String? phase,
    int? completed,
    int? total,
    String? currentEntity,
    int? uploadedCustomers,
    int? uploadedInvoices,
    int? uploadedPayments,
    bool? isActive,
  }) {
    return SyncProgress(
      phase: phase ?? this.phase,
      completed: completed ?? this.completed,
      total: total ?? this.total,
      currentEntity: currentEntity ?? this.currentEntity,
      uploadedCustomers: uploadedCustomers ?? this.uploadedCustomers,
      uploadedInvoices: uploadedInvoices ?? this.uploadedInvoices,
      uploadedPayments: uploadedPayments ?? this.uploadedPayments,
      isActive: isActive ?? this.isActive,
    );
  }
}

class FirestoreSyncService {
  FirestoreSyncService._internal();
  static final FirestoreSyncService instance = FirestoreSyncService._internal();

  bool get isFirebaseReady => Firebase.apps.isNotEmpty;
  FirebaseFirestore get _firestore => FirebaseFirestore.instance;
  FirebaseAuth get _auth => FirebaseAuth.instance;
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
    'expenses': 0,
    'catalog_items': 0,
    'compliance_filings': 0,
    'recurring_retainers': 0,
  });
  final ValueNotifier<Map<String, String>> lastPullErrorsNotifier =
      ValueNotifier<Map<String, String>>({});
  final ValueNotifier<SyncProgress> progressNotifier =
      ValueNotifier<SyncProgress>(const SyncProgress.idle());
  final ValueNotifier<List<String>> activityLogNotifier =
      ValueNotifier<List<String>>(<String>[]);

  void _appendActivityLog(String message) {
    final now = DateTime.now();
    final timeStr =
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    final updated = <String>['$timeStr • $message', ...activityLogNotifier.value];
    if (updated.length > 25) {
      updated.removeRange(25, updated.length);
    }
    activityLogNotifier.value = updated;
  }

  StreamSubscription? _customerSubscription;
  StreamSubscription? _invoiceSubscription;
  StreamSubscription? _paymentSubscription;
  StreamSubscription? _expenseSubscription;
  StreamSubscription? _catalogSubscription;
  StreamSubscription? _complianceSubscription;
  StreamSubscription? _retainerSubscription;

  bool _isSyncing = false;
  bool _isInitialized = false;
  String? _initializedUid;
  Future<int>? _inFlightQueueSync;
  int _lastBatchFailureCount = 0;
  String? _lastBatchFailureError;

  bool get isInitialized => _isInitialized;

  /// Starts real-time cloud sync listeners after initial ordered pull & push.
  Future<void> initialize() async {
    if (!isFirebaseReady) return;
    final currentUid = _auth.currentUser?.uid;
    if (currentUid == null) {
      return;
    }
    if (_isInitialized && _initializedUid == currentUid) {
      return;
    }
    _isInitialized = true;
    _initializedUid = currentUid;

    try {
      // Finish initial ordered push & pull before attaching live listeners
      // so child collections never arrive before parent customers/invoices.
      await syncAll();
      if (_initializedUid == currentUid &&
          isFirebaseReady &&
          _auth.currentUser != null) {
        _setupRealtimeListeners();
      }
    } catch (e) {
      debugPrint('FirestoreSyncService initialize error: $e');
    }
  }

  void cancelListeners() {
    _customerSubscription?.cancel();
    _invoiceSubscription?.cancel();
    _paymentSubscription?.cancel();
    _expenseSubscription?.cancel();
    _catalogSubscription?.cancel();
    _complianceSubscription?.cancel();
    _retainerSubscription?.cancel();
    _isInitialized = false;
    _initializedUid = null;
  }

  void _setupRealtimeListeners() {
    _customerSubscription?.cancel();
    _invoiceSubscription?.cancel();
    _paymentSubscription?.cancel();
    _expenseSubscription?.cancel();
    _catalogSubscription?.cancel();
    _complianceSubscription?.cancel();
    _retainerSubscription?.cancel();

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

    // Listen to expenses collection
    _expenseSubscription = _firestore
        .collection('pstc_expenses')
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
              await _database.applyRemoteExpense(map);
            }
          } else if (change.type == DocumentChangeType.removed) {
            await _database.applyRemoteExpense({
              'sync_id': change.doc.id,
              'deleted_at': DateTime.now().toIso8601String(),
            });
          }
        } catch (err) {
          debugPrint('Expense change apply error (${change.doc.id}): $err');
        }
      }
      syncEventNotifier.value++;
    }, onError: (error) {
      debugPrint('Expenses realtime sync listener error: $error');
    });

    // Listen to catalog_items collection
    _catalogSubscription = _firestore
        .collection('pstc_catalog_items')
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
              await _database.applyRemoteCatalogItem(map);
            }
          } else if (change.type == DocumentChangeType.removed) {
            await _database.applyRemoteCatalogItem({
              'sync_id': change.doc.id,
              'deleted_at': DateTime.now().toIso8601String(),
            });
          }
        } catch (err) {
          debugPrint('Catalog item change apply error (${change.doc.id}): $err');
        }
      }
      syncEventNotifier.value++;
    }, onError: (error) {
      debugPrint('Catalog items realtime sync listener error: $error');
    });

    // Listen to compliance_filings collection
    _complianceSubscription = _firestore
        .collection('pstc_compliance_filings')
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
              await _database.applyRemoteComplianceFiling(map);
            }
          } else if (change.type == DocumentChangeType.removed) {
            await _database.applyRemoteComplianceFiling({
              'sync_id': change.doc.id,
              'deleted_at': DateTime.now().toIso8601String(),
            });
          }
        } catch (err) {
          debugPrint('Compliance filing apply error (${change.doc.id}): $err');
        }
      }
      syncEventNotifier.value++;
    }, onError: (error) {
      debugPrint('Compliance filings realtime sync listener error: $error');
    });

    // Listen to recurring_retainers collection
    _retainerSubscription = _firestore
        .collection('pstc_recurring_retainers')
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
              await _database.applyRemoteRecurringRetainer(map);
            }
          } else if (change.type == DocumentChangeType.removed) {
            await _database.applyRemoteRecurringRetainer({
              'sync_id': change.doc.id,
              'deleted_at': DateTime.now().toIso8601String(),
            });
          }
        } catch (err) {
          debugPrint('Retainer apply error (${change.doc.id}): $err');
        }
      }
      syncEventNotifier.value++;
    }, onError: (error) {
      debugPrint('Recurring retainers realtime sync listener error: $error');
    });
  }

  /// Fire-and-forget background sync. Call after creating/editing records.
  void triggerBackgroundSync() {
    if (!isFirebaseReady ||
        _isSyncing ||
        _inFlightQueueSync != null ||
        _auth.currentUser == null) {
      return;
    }
    unawaited(syncPendingQueue());
  }

  /// Force-resets sync state if stuck or interrupted
  void resetSyncState() {
    _isSyncing = false;
    stateNotifier.value = SyncState.idle;
    lastErrorNotifier.value = null;
  }

  /// Complete 2-way sync: push pending local changes, then pull remote changes.
  Future<void> syncAll({Duration overallTimeout = const Duration(seconds: 90)}) async {
    if (_isSyncing) return;
    if (!isFirebaseReady || _auth.currentUser == null) {
      const msg = 'Please sign in with your Cloud account before syncing.';
      lastErrorNotifier.value = msg;
      stateNotifier.value = SyncState.error;
      progressNotifier.value = const SyncProgress(
        phase: 'Sign-in Required',
        isActive: false,
      );
      _appendActivityLog('Sync skipped: not signed in to Cloud');
      syncEventNotifier.value++;
      return;
    }
    _isSyncing = true;
    stateNotifier.value = SyncState.syncing;
    lastErrorNotifier.value = null;
    progressNotifier.value = const SyncProgress(
      phase: 'Preparing Upload Queue',
      isActive: true,
    );
    _appendActivityLog('Started two-way Cloud Sync');

    try {
      await _runSyncCycle().timeout(overallTimeout);
      stateNotifier.value = SyncState.success;
      lastSyncTimeNotifier.value = DateTime.now();
      final current = progressNotifier.value;
      progressNotifier.value = current.copyWith(
        phase: 'Cloud Sync Complete',
        isActive: false,
      );
      _appendActivityLog(
        'Sync completed (Uploaded C:${current.uploadedCustomers} I:${current.uploadedInvoices} P:${current.uploadedPayments}, Total:${current.completed})',
      );
      syncEventNotifier.value++;
    } catch (e) {
      debugPrint('SyncAll finished with notice or timeout: $e');
      lastErrorNotifier.value = e.toString();
      stateNotifier.value = SyncState.error;
      progressNotifier.value = progressNotifier.value.copyWith(
        phase: 'Sync Interrupted',
        isActive: false,
      );
      _appendActivityLog('Sync issue: $e');
      syncEventNotifier.value++;
    } finally {
      _isSyncing = false;
      if (stateNotifier.value == SyncState.syncing) {
        stateNotifier.value = SyncState.idle;
      }
      if (progressNotifier.value.isActive) {
        progressNotifier.value = progressNotifier.value.copyWith(isActive: false);
      }
    }
  }

  /// Marks all local records pending and triggers a full Cloud upload + pull.
  Future<int> forceFullUploadAndSync() async {
    final queued = await _database.forceQueueAllLocalRecordsForSync();
    _appendActivityLog('Queued $queued local record(s) for full Cloud re-upload');
    await syncAll(overallTimeout: const Duration(seconds: 120));
    return queued;
  }

  /// Resets failed upload items and runs sync immediately.
  Future<int> retryFailedUploads() async {
    final resetCount = await _database.resetFailedSyncQueueItems();
    if (resetCount > 0) {
      _appendActivityLog('Retrying $resetCount failed upload(s)');
    }
    await syncAll();
    return resetCount;
  }

  Future<void> _runSyncCycle() async {
    await _database.queueAllLocalRecordsForSync();
    int totalCompleted = 0;
    int custUp = 0;
    int invUp = 0;
    int payUp = 0;

    final initialBreakdown = await _database.getPendingBreakdownByEntity();
    final initialTotal = (initialBreakdown['customers'] ?? 0) +
        (initialBreakdown['invoices'] ?? 0) +
        (initialBreakdown['payments'] ?? 0) +
        (initialBreakdown['expenses'] ?? 0) +
        (initialBreakdown['catalog_items'] ?? 0) +
        (initialBreakdown['compliance_filings'] ?? 0) +
        (initialBreakdown['recurring_retainers'] ?? 0);

    int uploadFailures = 0;
    String? uploadFailureMsg;

    for (int round = 0; round < 10; round++) {
      final remaining = await _database.getPendingSyncQueue(limit: 1);
      if (remaining.isEmpty) break;
      final pushed = await syncPendingQueue(
        onProgress: (entityType, label) {
          totalCompleted++;
          if (entityType == 'customers') custUp++;
          if (entityType == 'invoices') invUp++;
          if (entityType == 'payments') payUp++;
          progressNotifier.value = SyncProgress(
            phase: 'Uploading to Cloud',
            completed: totalCompleted,
            total: initialTotal > totalCompleted ? initialTotal : totalCompleted,
            currentEntity: label,
            uploadedCustomers: custUp,
            uploadedInvoices: invUp,
            uploadedPayments: payUp,
            isActive: true,
          );
        },
      );
      if (_lastBatchFailureCount > 0) {
        uploadFailures += _lastBatchFailureCount;
        uploadFailureMsg ??= _lastBatchFailureError;
        break;
      }
      if (pushed == 0) break;
    }

    progressNotifier.value = progressNotifier.value.copyWith(
      phase: 'Pulling Cloud Updates',
      currentEntity: 'Firestore collections',
      isActive: true,
    );
    await pullFromCloud();

    if (uploadFailures > 0) {
      throw StateError(
        'Upload incomplete ($uploadFailures item(s) failed): ${uploadFailureMsg ?? 'Check Cloud permissions and network'}',
      );
    }
  }

  /// Push all local pending changes from sync_queue to Firestore (serialized).
  Future<int> syncPendingQueue({
    int batchLimit = 300,
    Duration itemTimeout = const Duration(seconds: 15),
    void Function(String entityType, String label)? onProgress,
  }) async {
    if (!isFirebaseReady || _auth.currentUser == null) return 0;
    if (_inFlightQueueSync != null) {
      return await _inFlightQueueSync!;
    }
    final future = _executeSyncPendingQueue(
      batchLimit: batchLimit,
      itemTimeout: itemTimeout,
      onProgress: onProgress,
    );
    _inFlightQueueSync = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightQueueSync, future)) {
        _inFlightQueueSync = null;
      }
    }
  }

  Future<int> _executeSyncPendingQueue({
    int batchLimit = 300,
    Duration itemTimeout = const Duration(seconds: 15),
    void Function(String entityType, String label)? onProgress,
  }) async {
    _lastBatchFailureCount = 0;
    _lastBatchFailureError = null;
    final user = _auth.currentUser;
    if (user == null) return 0;

    final queue = await _database.getPendingSyncQueue(limit: batchLimit);
    if (queue.isEmpty) return 0;

    final updatedBy = user.email ?? user.phoneNumber ?? user.uid;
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
        String label = '$entityType #$localId';

        if (operation == 'delete') {
          await docRef.set({
            'sync_id': syncId,
            'deleted_at': DateTime.now().toIso8601String(),
            'updated_by': updatedBy,
            'version': recordVersion,
          }, SetOptions(merge: true)).timeout(itemTimeout);
          label = 'Deleted $entityType #$localId';
        } else {
          final data = Map<String, dynamic>.from(payload?['data'] as Map? ?? {});
          data['sync_id'] = syncId;
          data['version'] = recordVersion;
          data['updated_by'] = updatedBy;
          data['updated_at'] = DateTime.now().toIso8601String();
          data['deleted_at'] = null;

          if (entityType == 'customers') {
            label = (data['business_name']?.toString().isNotEmpty == true
                    ? data['business_name']
                    : data['name'])
                ?.toString() ??
                label;
          } else if (entityType == 'invoices') {
            label = data['invoice_number']?.toString() ?? label;
          } else if (entityType == 'payments') {
            label = 'Payment ₹${data['amount'] ?? 0}';
          } else if (entityType == 'expenses') {
            label = data['title']?.toString() ?? label;
          } else if (entityType == 'catalog_items') {
            label = data['name']?.toString() ?? label;
          } else if (entityType == 'compliance_filings') {
            label = '${data['filing_type'] ?? 'Filing'} (${data['period_label'] ?? ''})';
          } else if (entityType == 'recurring_retainers') {
            label = data['service_name']?.toString() ?? label;
          }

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
        onProgress?.call(entityType, label);
        _appendActivityLog('Uploaded $entityType: $label');
      } catch (err) {
        _lastBatchFailureCount++;
        _lastBatchFailureError ??= err.toString();
        debugPrint('Error syncing queue item $queueId ($entityType $syncId): $err');
        await _database.recordSyncFailure(
          queueId: queueId,
          message: err.toString(),
        );
        _appendActivityLog('Upload failed ($entityType #$localId): $err');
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
    if (!isFirebaseReady) return;
    final pullErrors = <String, String>{};
    final cloudCounts = <String, int>{
      'customers': 0,
      'invoices': 0,
      'payments': 0,
      'expenses': 0,
      'catalog_items': 0,
      'compliance_filings': 0,
      'recurring_retainers': 0,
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

    // 3.5 Pull Expenses & Catalog Items
    try {
      final expSnapshot =
          await _fetchCollectionPreferServer('pstc_expenses', timeout);
      cloudCounts['expenses'] = expSnapshot.docs.length;
      for (final doc in expSnapshot.docs) {
        try {
          final data = Map<String, dynamic>.from(doc.data());
          data['sync_id'] = doc.id;
          await _database.applyRemoteExpense(data);
        } catch (docErr) {
          debugPrint('Pull expense doc error (${doc.id}): $docErr');
        }
      }
    } catch (e) {
      debugPrint('Pull expenses notice/timeout: $e');
      pullErrors['expenses'] = e.toString();
    }

    try {
      final catSnapshot =
          await _fetchCollectionPreferServer('pstc_catalog_items', timeout);
      cloudCounts['catalog_items'] = catSnapshot.docs.length;
      for (final doc in catSnapshot.docs) {
        try {
          final data = Map<String, dynamic>.from(doc.data());
          data['sync_id'] = doc.id;
          await _database.applyRemoteCatalogItem(data);
        } catch (docErr) {
          debugPrint('Pull catalog doc error (${doc.id}): $docErr');
        }
      }
    } catch (e) {
      debugPrint('Pull catalog notice/timeout: $e');
      pullErrors['catalog_items'] = e.toString();
    }

    try {
      final compSnapshot =
          await _fetchCollectionPreferServer('pstc_compliance_filings', timeout);
      cloudCounts['compliance_filings'] = compSnapshot.docs.length;
      for (final doc in compSnapshot.docs) {
        try {
          final data = Map<String, dynamic>.from(doc.data());
          data['sync_id'] = doc.id;
          await _database.applyRemoteComplianceFiling(data);
        } catch (docErr) {
          debugPrint('Pull compliance doc error (${doc.id}): $docErr');
        }
      }
    } catch (e) {
      debugPrint('Pull compliance notice/timeout: $e');
      pullErrors['compliance_filings'] = e.toString();
    }

    try {
      final retSnapshot =
          await _fetchCollectionPreferServer('pstc_recurring_retainers', timeout);
      cloudCounts['recurring_retainers'] = retSnapshot.docs.length;
      for (final doc in retSnapshot.docs) {
        try {
          final data = Map<String, dynamic>.from(doc.data());
          data['sync_id'] = doc.id;
          await _database.applyRemoteRecurringRetainer(data);
        } catch (docErr) {
          debugPrint('Pull retainer doc error (${doc.id}): $docErr');
        }
      }
    } catch (e) {
      debugPrint('Pull retainers notice/timeout: $e');
      pullErrors['recurring_retainers'] = e.toString();
    }

    lastCloudCountsNotifier.value = cloudCounts;
    lastPullErrorsNotifier.value = pullErrors;
    _appendActivityLog(
      'Pulled from Cloud — C:${cloudCounts['customers']} I:${cloudCounts['invoices']} P:${cloudCounts['payments']} E:${cloudCounts['expenses'] ?? 0} Cat:${cloudCounts['catalog_items'] ?? 0}',
    );

    // 4. Push local unsynced business profile / bank details if dirty, then pull Company Profile & Bank Details
    try {
      final prefs = await SharedPreferences.getInstance();
      final isProfileDirty = prefs.getBool('business_profile_dirty') ?? false;
      final isBankDirty = prefs.getBool('bank_details_dirty') ?? false;
      final currentUser = _auth.currentUser;
      if ((isProfileDirty || isBankDirty) && currentUser != null) {
        final updatedBy =
            currentUser.email ?? currentUser.phoneNumber ?? currentUser.uid;
        final nowIso = DateTime.now().toIso8601String();
        if (isProfileDirty) {
          await _firestore
              .collection('pstc_company_profile')
              .doc('business_profile')
              .set({
            'business_name': prefs.getString('business_name') ?? '',
            'owner_name': prefs.getString('owner_name') ?? '',
            'business_mobile': prefs.getString('business_mobile') ?? '',
            'business_whatsapp': prefs.getString('business_whatsapp') ?? '',
            'business_email': prefs.getString('business_email') ?? '',
            'business_address': prefs.getString('business_address') ?? '',
            'business_gstin': prefs.getString('business_gstin') ?? '',
            'business_pan': prefs.getString('business_pan') ?? '',
            'invoice_prefix': prefs.getString('invoice_prefix') ?? 'PSTC-INV',
            'updated_at': nowIso,
            'updated_by': updatedBy,
          }, SetOptions(merge: true)).timeout(timeout);
          await prefs.setBool('business_profile_dirty', false);
        }

        if (isBankDirty) {
          final bankPayload = <String, dynamic>{
            'bank_name': prefs.getString('bank_name') ?? '',
            'bank_account_number': prefs.getString('bank_account_number') ?? '',
            'bank_ifsc': prefs.getString('bank_ifsc') ?? '',
            'bank_branch': prefs.getString('bank_branch') ?? '',
            'updated_at': nowIso,
            'updated_by': updatedBy,
          };
          if (prefs.containsKey('bank_account_holder')) {
            bankPayload['bank_account_holder'] =
                prefs.getString('bank_account_holder') ?? '';
          }
          if (prefs.containsKey('bank_upi')) {
            bankPayload['bank_upi'] = prefs.getString('bank_upi') ?? '';
          }
          await _firestore
              .collection('pstc_company_profile')
              .doc('bank_details')
              .set(bankPayload, SetOptions(merge: true))
              .timeout(timeout);
          await prefs.setBool('bank_details_dirty', false);
        }
      }
    } catch (e) {
      debugPrint('Push dirty business profile notice: $e');
    }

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

    if (pullErrors.isNotEmpty) {
      throw StateError(
        'Cloud sync incomplete (${pullErrors.keys.join(', ')}): ${pullErrors.values.first}',
      );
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
      case 'expenses':
        return 'pstc_expenses';
      case 'catalog_items':
        return 'pstc_catalog_items';
      case 'compliance_filings':
        return 'pstc_compliance_filings';
      case 'recurring_retainers':
        return 'pstc_recurring_retainers';
      default:
        return 'pstc_$entityType';
    }
  }

  void dispose() {
    _customerSubscription?.cancel();
    _invoiceSubscription?.cancel();
    _paymentSubscription?.cancel();
    _expenseSubscription?.cancel();
    _catalogSubscription?.cancel();
    _complianceSubscription?.cancel();
    _retainerSubscription?.cancel();
  }
}

