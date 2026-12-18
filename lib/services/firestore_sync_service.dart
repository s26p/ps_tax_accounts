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

  StreamSubscription<User?>? _authSubscription;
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
  int _syncEpoch = 0;
  int _cancelEpoch = 0;
  Future<int>? _inFlightQueueSync;
  int _lastBatchFailureCount = 0;
  String? _lastBatchFailureError;

  bool get isInitialized => _isInitialized;
  bool get isSyncing => _isSyncing;

  void _ensureAuthListener() {
    if (!isFirebaseReady || _authSubscription != null) return;
    _authSubscription = _auth.authStateChanges().listen((user) {
      if (user == null && _isInitialized) {
        cancelListeners();
      }
    });
  }

  /// Starts real-time cloud sync listeners after initial ordered pull & push.
  Future<void> initialize() async {
    if (!isFirebaseReady) return;
    _ensureAuthListener();
    final currentUid = _auth.currentUser?.uid;
    if (currentUid == null) {
      return;
    }
    if (_isInitialized && _initializedUid == currentUid) {
      return;
    }
    if (_isInitialized && _initializedUid != currentUid) {
      cancelListeners();
    }
    _isInitialized = true;
    _initializedUid = currentUid;
    final myCancelEpoch = _cancelEpoch;

    try {
      // Finish initial ordered push & pull before attaching live listeners
      // so child collections never arrive before parent customers/invoices.
      await syncAll();
      if (_cancelEpoch == myCancelEpoch && stateNotifier.value == SyncState.error) {
        _isInitialized = false;
      }
    } catch (e) {
      debugPrint('FirestoreSyncService initialize error: $e');
      if (_cancelEpoch == myCancelEpoch && stateNotifier.value == SyncState.error) {
        _isInitialized = false;
      }
    } finally {
      if (_cancelEpoch == myCancelEpoch &&
          _initializedUid == currentUid &&
          isFirebaseReady &&
          _auth.currentUser?.uid == currentUid) {
        _setupRealtimeListeners();
      }
    }
  }

  void cancelListeners() {
    _cancelEpoch++;
    _syncEpoch++;
    _isSyncing = false;
    _customerSubscription?.cancel();
    _invoiceSubscription?.cancel();
    _paymentSubscription?.cancel();
    _expenseSubscription?.cancel();
    _catalogSubscription?.cancel();
    _complianceSubscription?.cancel();
    _retainerSubscription?.cancel();
    _customerSubscription = null;
    _invoiceSubscription = null;
    _paymentSubscription = null;
    _expenseSubscription = null;
    _catalogSubscription = null;
    _complianceSubscription = null;
    _retainerSubscription = null;
    _isInitialized = false;
    _initializedUid = null;
    if (stateNotifier.value == SyncState.syncing) {
      stateNotifier.value = SyncState.idle;
    }
    if (progressNotifier.value.isActive) {
      progressNotifier.value = const SyncProgress.idle();
    }
  }

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>> _listenCollection(
    String collection,
    Future<void> Function(Map<String, dynamic>) applyFn,
    String label,
  ) {
    return _firestore.collection(collection).snapshots().listen((snapshot) async {
      if (snapshot.docChanges.isEmpty) return;
      bool hadApplied = false;
      for (final change in snapshot.docChanges) {
        try {
          if (change.type == DocumentChangeType.added ||
              change.type == DocumentChangeType.modified) {
            final data = change.doc.data();
            if (data != null) {
              final map = Map<String, dynamic>.from(data);
              map['sync_id'] = change.doc.id;
              await applyFn(map);
              hadApplied = true;
            }
          } else if (change.type == DocumentChangeType.removed) {
            await applyFn({
              'sync_id': change.doc.id,
              'deleted_at': DateTime.now().toUtc().toIso8601String(),
            });
            hadApplied = true;
          }
        } catch (err) {
          debugPrint('$label change apply error (${change.doc.id}): $err');
        }
      }
      if (hadApplied) {
        syncEventNotifier.value++;
      }
    }, onError: (error) {
      debugPrint('$label realtime sync listener error: $error');
    });
  }

  void _setupRealtimeListeners() {
    _customerSubscription?.cancel();
    _invoiceSubscription?.cancel();
    _paymentSubscription?.cancel();
    _expenseSubscription?.cancel();
    _catalogSubscription?.cancel();
    _complianceSubscription?.cancel();
    _retainerSubscription?.cancel();

    _customerSubscription = _listenCollection(
      'pstc_customers',
      _database.applyRemoteCustomer,
      'Customer',
    );
    _invoiceSubscription = _listenCollection(
      'pstc_invoices',
      _database.applyRemoteInvoice,
      'Invoice',
    );
    _paymentSubscription = _listenCollection(
      'pstc_payments',
      _database.applyRemotePayment,
      'Payment',
    );
    _expenseSubscription = _listenCollection(
      'pstc_expenses',
      _database.applyRemoteExpense,
      'Expense',
    );
    _catalogSubscription = _listenCollection(
      'pstc_catalog_items',
      _database.applyRemoteCatalogItem,
      'Catalog item',
    );
    _complianceSubscription = _listenCollection(
      'pstc_compliance_filings',
      _database.applyRemoteComplianceFiling,
      'Compliance filing',
    );
    _retainerSubscription = _listenCollection(
      'pstc_recurring_retainers',
      _database.applyRemoteRecurringRetainer,
      'Recurring retainer',
    );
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
    _syncEpoch++;
    _isSyncing = false;
    stateNotifier.value = SyncState.idle;
    lastErrorNotifier.value = null;
    progressNotifier.value = const SyncProgress.idle();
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
    final myEpoch = ++_syncEpoch;
    _isSyncing = true;
    stateNotifier.value = SyncState.syncing;
    lastErrorNotifier.value = null;
    progressNotifier.value = const SyncProgress(
      phase: 'Preparing Upload Queue',
      isActive: true,
    );
    _appendActivityLog('Started two-way Cloud Sync');

    try {
      await _runSyncCycle(myEpoch).timeout(overallTimeout);
      if (myEpoch != _syncEpoch) return;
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
      if (myEpoch != _syncEpoch) return;
      _syncEpoch++; // Cancel any leftover background steps cleanly after timeout.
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
      if (myEpoch == _syncEpoch) {
        _isSyncing = false;
        if (stateNotifier.value == SyncState.syncing) {
          stateNotifier.value = SyncState.idle;
        }
        if (progressNotifier.value.isActive) {
          progressNotifier.value =
              progressNotifier.value.copyWith(isActive: false);
        }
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

  Future<void> _runSyncCycle(int epoch) async {
    if (epoch != _syncEpoch) return;
    await _database.queueAllLocalRecordsForSync();
    if (epoch != _syncEpoch) return;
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
      if (epoch != _syncEpoch) return;
      final remaining = await _database.getPendingSyncQueue(limit: 1);
      if (remaining.isEmpty) break;
      final pushed = await syncPendingQueue(
        expectedEpoch: epoch,
        onProgress: (entityType, label) {
          if (epoch != _syncEpoch) return;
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

    if (epoch != _syncEpoch) return;
    progressNotifier.value = progressNotifier.value.copyWith(
      phase: 'Pulling Cloud Updates',
      currentEntity: 'Firestore collections',
      isActive: true,
    );
    await pullFromCloud(expectedEpoch: epoch);

    if (epoch == _syncEpoch && uploadFailures > 0) {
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
    int? expectedEpoch,
  }) async {
    if (!isFirebaseReady || _auth.currentUser == null) return 0;
    if (expectedEpoch != null && expectedEpoch != _syncEpoch) return 0;
    if (_inFlightQueueSync != null) {
      return await _inFlightQueueSync!;
    }
    final startedStandalone = expectedEpoch == null && !_isSyncing;
    final epochAtStart = expectedEpoch ?? _syncEpoch;
    final future = _executeSyncPendingQueue(
      batchLimit: batchLimit,
      itemTimeout: itemTimeout,
      onProgress: onProgress,
      expectedEpoch: expectedEpoch,
    );
    _inFlightQueueSync = future;
    try {
      final count = await future;
      if (startedStandalone &&
          !_isSyncing &&
          epochAtStart == _syncEpoch &&
          stateNotifier.value != SyncState.error &&
          _lastBatchFailureCount == 0 &&
          count > 0) {
        lastErrorNotifier.value = null;
        lastSyncTimeNotifier.value = DateTime.now();
        stateNotifier.value = SyncState.success;
        syncEventNotifier.value++;
      }
      return count;
    } finally {
      if (identical(_inFlightQueueSync, future)) {
        _inFlightQueueSync = null;
      }
    }
  }

  bool _isTransientNetworkError(Object err) {
    if (err is TimeoutException) return true;
    final msg = err.toString().toLowerCase();
    return msg.contains('unavailable') ||
        msg.contains('network') ||
        msg.contains('deadline-exceeded') ||
        msg.contains('timed out');
  }

  Future<int> _executeSyncPendingQueue({
    int batchLimit = 300,
    Duration itemTimeout = const Duration(seconds: 15),
    void Function(String entityType, String label)? onProgress,
    int? expectedEpoch,
  }) async {
    _lastBatchFailureCount = 0;
    _lastBatchFailureError = null;
    final user = _auth.currentUser;
    if (user == null) return 0;
    if (expectedEpoch != null && expectedEpoch != _syncEpoch) return 0;

    final queue = await _database.getPendingSyncQueue(limit: batchLimit);
    if (queue.isEmpty) return 0;

    final updatedBy = user.email ?? user.phoneNumber ?? user.uid;
    int syncedCount = 0;

    for (final queueItem in queue) {
      if (expectedEpoch != null && expectedEpoch != _syncEpoch) break;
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
            'deleted_at': DateTime.now().toUtc().toIso8601String(),
            'updated_by': updatedBy,
            'version': recordVersion,
          }, SetOptions(merge: true)).timeout(itemTimeout);
          label = 'Deleted $entityType #$localId';
        } else {
          final data = Map<String, dynamic>.from(payload?['data'] as Map? ?? {});
          final existingUpdated = data['updated_at']?.toString().trim() ?? '';
          final parsedExisting = DateTime.tryParse(existingUpdated)?.toUtc();
          final uploadUpdatedAt = parsedExisting?.toIso8601String() ??
              DateTime.now().toUtc().toIso8601String();
          data['sync_id'] = syncId;
          data['version'] = recordVersion;
          data['updated_by'] = updatedBy;
          data['updated_at'] = uploadUpdatedAt;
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
        final isNetwork = _isTransientNetworkError(err);
        if (!isNetwork) {
          await _database.recordSyncFailure(
            queueId: queueId,
            message: err.toString(),
          );
        }
        _appendActivityLog('Upload paused ($entityType #$localId): $err');
        if (isNetwork) {
          // Stop batch early when offline instead of poisoning remaining queue items.
          break;
        }
      }
    }

    return syncedCount;
  }

  Future<({QuerySnapshot<Map<String, dynamic>> snapshot, bool fromCache})>
      _fetchCollectionPreferServer(
    String collection,
    Duration timeout,
  ) async {
    try {
      final snap = await _firestore
          .collection(collection)
          .get(const GetOptions(source: Source.server))
          .timeout(timeout);
      return (snapshot: snap, fromCache: false);
    } catch (serverErr) {
      debugPrint('Server fetch notice for $collection ($serverErr); trying cache...');
      final cached = await _firestore
          .collection(collection)
          .get(const GetOptions(source: Source.serverAndCache))
          .timeout(timeout);
      return (snapshot: cached, fromCache: true);
    }
  }

  /// Pull all documents from Firestore collections into local SQLite with safe per-collection timeouts.
  Future<void> pullFromCloud({
    Duration timeout = const Duration(seconds: 20),
    int? expectedEpoch,
  }) async {
    if (!isFirebaseReady) return;
    final pullErrors = <String, String>{};
    int serverReachableCount = 0;
    final cloudCounts = <String, int>{
      'customers': 0,
      'invoices': 0,
      'payments': 0,
      'expenses': 0,
      'catalog_items': 0,
      'compliance_filings': 0,
      'recurring_retainers': 0,
    };

    Future<void> pullEntityCollection(
      String key,
      String collection,
      Future<void> Function(Map<String, dynamic>) applyFn,
      String errLabel,
    ) async {
      if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
      try {
        final res = await _fetchCollectionPreferServer(collection, timeout);
        if (!res.fromCache) serverReachableCount++;
        final snap = res.snapshot;
        int activeCount = 0;
        for (final doc in snap.docs) {
          if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
          try {
            final data = Map<String, dynamic>.from(doc.data());
            data['sync_id'] = doc.id;
            if (data['deleted_at'] == null ||
                data['deleted_at'].toString().isEmpty) {
              activeCount++;
            }
            await applyFn(data);
          } catch (docErr) {
            debugPrint('Pull $errLabel doc error (${doc.id}): $docErr');
          }
        }
        cloudCounts[key] = activeCount;
      } catch (e) {
        debugPrint('Pull $key notice/timeout: $e');
        pullErrors[key] = e.toString();
      }
    }

    await pullEntityCollection(
      'customers',
      'pstc_customers',
      _database.applyRemoteCustomer,
      'customer',
    );
    await pullEntityCollection(
      'invoices',
      'pstc_invoices',
      _database.applyRemoteInvoice,
      'invoice',
    );
    await pullEntityCollection(
      'payments',
      'pstc_payments',
      _database.applyRemotePayment,
      'payment',
    );
    await pullEntityCollection(
      'expenses',
      'pstc_expenses',
      _database.applyRemoteExpense,
      'expense',
    );
    await pullEntityCollection(
      'catalog_items',
      'pstc_catalog_items',
      _database.applyRemoteCatalogItem,
      'catalog',
    );
    await pullEntityCollection(
      'compliance_filings',
      'pstc_compliance_filings',
      _database.applyRemoteComplianceFiling,
      'compliance',
    );
    await pullEntityCollection(
      'recurring_retainers',
      'pstc_recurring_retainers',
      _database.applyRemoteRecurringRetainer,
      'retainer',
    );

    if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;

    lastCloudCountsNotifier.value = cloudCounts;
    lastPullErrorsNotifier.value = pullErrors;
    _appendActivityLog(
      'Pulled from Cloud — C:${cloudCounts['customers']} I:${cloudCounts['invoices']} P:${cloudCounts['payments']} E:${cloudCounts['expenses'] ?? 0} Cat:${cloudCounts['catalog_items'] ?? 0}',
    );

    if (serverReachableCount == 0 && pullErrors.isEmpty) {
      pullErrors['network'] =
          'Offline / server unreachable (loaded local Firestore cache only)';
      lastPullErrorsNotifier.value = pullErrors;
    }

    // 4. Push local unsynced business profile / bank details if dirty, then pull Company Profile & Bank Details
    if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final isProfileDirty = prefs.getBool('business_profile_dirty') ?? false;
      final isBankDirty = prefs.getBool('bank_details_dirty') ?? false;
      final currentUser = _auth.currentUser;
      if ((isProfileDirty || isBankDirty) && currentUser != null) {
        final updatedBy =
            currentUser.email ?? currentUser.phoneNumber ?? currentUser.uid;
        final nowIso = DateTime.now().toUtc().toIso8601String();
        if (isProfileDirty) {
          try {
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
              'business_website': prefs.getString('business_website') ?? '',
              'invoice_prefix': prefs.getString('invoice_prefix') ?? 'PSTC-INV',
              'updated_at': nowIso,
              'updated_by': updatedBy,
            }, SetOptions(merge: true)).timeout(timeout);
            await prefs.setBool('business_profile_dirty', false);
          } catch (e) {
            debugPrint('Push dirty business profile notice: $e');
          }
        }

        if (isBankDirty) {
          try {
            final bankPayload = <String, dynamic>{
              'bank_name': prefs.getString('bank_name') ?? '',
              'bank_account_holder':
                  prefs.getString('bank_account_holder') ?? '',
              'bank_account_number':
                  prefs.getString('bank_account_number') ?? '',
              'bank_ifsc': prefs.getString('bank_ifsc') ?? '',
              'bank_branch': prefs.getString('bank_branch') ?? '',
              'bank_upi': prefs.getString('bank_upi') ?? '',
              'updated_at': nowIso,
              'updated_by': updatedBy,
            };
            await _firestore
                .collection('pstc_company_profile')
                .doc('bank_details')
                .set(bankPayload, SetOptions(merge: true))
                .timeout(timeout);
            await prefs.setBool('bank_details_dirty', false);
          } catch (e) {
            debugPrint('Push dirty bank details notice: $e');
          }
        }
      }
    } catch (e) {
      debugPrint('Push dirty profile prefs notice: $e');
    }

    if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final stillBankDirty = prefs.getBool('bank_details_dirty') ?? false;
      if (!stillBankDirty) {
        final doc = await _firestore
            .collection('pstc_company_profile')
            .doc('bank_details')
            .get(const GetOptions(source: Source.serverAndCache))
            .timeout(timeout);
        if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
        if (doc.exists && doc.data() != null &&
            !(prefs.getBool('bank_details_dirty') ?? false)) {
          final data = doc.data()!;
          if (data['bank_name'] != null) {
            await prefs.setString('bank_name', data['bank_name'].toString());
          }
          if (data['bank_account_holder'] != null) {
            await prefs.setString(
                'bank_account_holder', data['bank_account_holder'].toString());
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
      }
    } catch (e) {
      debugPrint('Pull company bank profile notice/timeout: $e');
    }

    if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final stillProfileDirty = prefs.getBool('business_profile_dirty') ?? false;
      if (!stillProfileDirty) {
        final profileDoc = await _firestore
            .collection('pstc_company_profile')
            .doc('business_profile')
            .get(const GetOptions(source: Source.serverAndCache))
            .timeout(timeout);
        if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
        if (profileDoc.exists && profileDoc.data() != null &&
            !(prefs.getBool('business_profile_dirty') ?? false)) {
          final data = profileDoc.data()!;
          for (final key in const [
            'business_name',
            'owner_name',
            'business_mobile',
            'business_whatsapp',
            'business_email',
            'business_address',
            'business_gstin',
            'business_pan',
            'business_website',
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
    _authSubscription?.cancel();
    _authSubscription = null;
    cancelListeners();
  }
}

