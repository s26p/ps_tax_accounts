import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../utils/app_strings.dart';
import 'firestore_rest_client.dart';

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
    'client_documents': 0,
    'cheque_pdc_entries': 0,
    'advance_tax_challans': 0,
    'staff_tasks': 0,
    'client_credentials': 0,
    'tax_notices': 0,
    'purchase_bills': 0,
    'fixed_assets': 0,
    'time_logs': 0,
    'tds_returns': 0,
    'audit_checklists': 0,
    'contra_transfers': 0,
    'service_jobs': 0,
    'client_enquiries': 0,
    'client_licenses': 0,
    'govt_fee_entries': 0,
    'physical_documents': 0,
    'staff_payroll': 0,
    'whatsapp_templates': 0,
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
  StreamSubscription? _firmSubscription;
  StreamSubscription? _customerSubscription;
  StreamSubscription? _invoiceSubscription;
  StreamSubscription? _paymentSubscription;
  StreamSubscription? _expenseSubscription;
  StreamSubscription? _catalogSubscription;
  StreamSubscription? _complianceSubscription;
  StreamSubscription? _retainerSubscription;
  StreamSubscription? _clientDocSubscription;
  StreamSubscription? _chequeSubscription;
  StreamSubscription? _advanceTaxSubscription;
  StreamSubscription? _staffTaskSubscription;
  StreamSubscription? _credentialSubscription;
  StreamSubscription? _taxNoticeSubscription;
  StreamSubscription? _purchaseBillSubscription;
  StreamSubscription? _fixedAssetSubscription;
  StreamSubscription? _timeLogSubscription;
  StreamSubscription? _tdsReturnSubscription;
  StreamSubscription? _auditChecklistSubscription;
  StreamSubscription? _contraTransferSubscription;
  StreamSubscription? _serviceJobSubscription;
  StreamSubscription? _enquirySubscription;
  StreamSubscription? _licenseSubscription;
  StreamSubscription? _govtFeeSubscription;
  StreamSubscription? _physicalDocSubscription;
  StreamSubscription? _staffPayrollSubscription;
  StreamSubscription? _whatsappTemplateSubscription;
  StreamSubscription? _companyProfileSubscription;

  bool _isSyncing = false;
  bool _isInitialized = false;
  String? _initializedUid;
  int _syncEpoch = 0;
  int _cancelEpoch = 0;
  Object? _activeSyncToken;
  Future<int>? _inFlightQueueSync;
  int _lastBatchFailureCount = 0;
  String? _lastBatchFailureError;
  bool _preferRestTransport = false;
  FirestoreRestClient? _cachedRestClient;
  String? _cachedRestProjectId;

  FirestoreRestClient _getRestClient() {
    final options = _firestore.app.options;
    final projectId = options.projectId.isNotEmpty
        ? options.projectId
        : 'ps-tax-consultancy-210bf';
    if (_cachedRestClient != null && _cachedRestProjectId == projectId) {
      return _cachedRestClient!;
    }
    _cachedRestClient?.close();
    _cachedRestProjectId = projectId;
    _cachedRestClient = FirestoreRestClient(
      projectId: projectId,
      apiKey: options.apiKey,
      tokenProvider: ({bool forceRefresh = false}) async {
        final user = _auth.currentUser;
        if (user == null) return null;
        return await user.getIdToken(forceRefresh);
      },
    );
    return _cachedRestClient!;
  }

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
    _activeSyncToken = null;
    _isSyncing = false;
    _firmSubscription?.cancel();
    _customerSubscription?.cancel();
    _invoiceSubscription?.cancel();
    _paymentSubscription?.cancel();
    _expenseSubscription?.cancel();
    _catalogSubscription?.cancel();
    _complianceSubscription?.cancel();
    _retainerSubscription?.cancel();
    _clientDocSubscription?.cancel();
    _chequeSubscription?.cancel();
    _advanceTaxSubscription?.cancel();
    _staffTaskSubscription?.cancel();
    _credentialSubscription?.cancel();
    _taxNoticeSubscription?.cancel();
    _purchaseBillSubscription?.cancel();
    _fixedAssetSubscription?.cancel();
    _timeLogSubscription?.cancel();
    _tdsReturnSubscription?.cancel();
    _auditChecklistSubscription?.cancel();
    _contraTransferSubscription?.cancel();
    _serviceJobSubscription?.cancel();
    _enquirySubscription?.cancel();
    _licenseSubscription?.cancel();
    _govtFeeSubscription?.cancel();
    _physicalDocSubscription?.cancel();
    _staffPayrollSubscription?.cancel();
    _whatsappTemplateSubscription?.cancel();
    _companyProfileSubscription?.cancel();
    _firmSubscription = null;
    _customerSubscription = null;
    _invoiceSubscription = null;
    _paymentSubscription = null;
    _expenseSubscription = null;
    _catalogSubscription = null;
    _complianceSubscription = null;
    _retainerSubscription = null;
    _clientDocSubscription = null;
    _chequeSubscription = null;
    _advanceTaxSubscription = null;
    _staffTaskSubscription = null;
    _credentialSubscription = null;
    _taxNoticeSubscription = null;
    _purchaseBillSubscription = null;
    _fixedAssetSubscription = null;
    _timeLogSubscription = null;
    _tdsReturnSubscription = null;
    _auditChecklistSubscription = null;
    _contraTransferSubscription = null;
    _serviceJobSubscription = null;
    _enquirySubscription = null;
    _licenseSubscription = null;
    _govtFeeSubscription = null;
    _physicalDocSubscription = null;
    _staffPayrollSubscription = null;
    _whatsappTemplateSubscription = null;
    _companyProfileSubscription = null;
    _isInitialized = false;
    _initializedUid = null;
    _preferRestTransport = false;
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
    _firmSubscription?.cancel();
    _customerSubscription?.cancel();
    _invoiceSubscription?.cancel();
    _paymentSubscription?.cancel();
    _expenseSubscription?.cancel();
    _catalogSubscription?.cancel();
    _complianceSubscription?.cancel();
    _retainerSubscription?.cancel();
    _clientDocSubscription?.cancel();
    _chequeSubscription?.cancel();
    _advanceTaxSubscription?.cancel();
    _staffTaskSubscription?.cancel();
    _credentialSubscription?.cancel();
    _taxNoticeSubscription?.cancel();
    _purchaseBillSubscription?.cancel();
    _fixedAssetSubscription?.cancel();
    _timeLogSubscription?.cancel();
    _tdsReturnSubscription?.cancel();
    _auditChecklistSubscription?.cancel();
    _contraTransferSubscription?.cancel();
    _serviceJobSubscription?.cancel();
    _enquirySubscription?.cancel();
    _licenseSubscription?.cancel();
    _govtFeeSubscription?.cancel();
    _physicalDocSubscription?.cancel();
    _staffPayrollSubscription?.cancel();
    _whatsappTemplateSubscription?.cancel();
    _companyProfileSubscription?.cancel();

    _firmSubscription = _listenCollection(
      'pstc_firm_profiles',
      _database.applyRemoteFirmProfile,
      'Firm profile',
    );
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
    _clientDocSubscription = _listenCollection(
      'pstc_client_documents',
      _database.applyRemoteClientDocument,
      'Client document',
    );
    _chequeSubscription = _listenCollection(
      'pstc_cheques',
      _database.applyRemoteChequePdc,
      'Cheque / PDC',
    );
    _advanceTaxSubscription = _listenCollection(
      'pstc_advance_tax',
      _database.applyRemoteAdvanceTaxChallan,
      'Advance tax',
    );
    _staffTaskSubscription = _listenCollection(
      'pstc_staff_tasks',
      _database.applyRemoteStaffTask,
      'Staff task',
    );
    _credentialSubscription = _listenCollection(
      'pstc_client_credentials',
      _database.applyRemoteClientCredential,
      'Client credential',
    );
    _taxNoticeSubscription = _listenCollection(
      'pstc_tax_notices',
      _database.applyRemoteTaxNotice,
      'Tax notice',
    );
    _purchaseBillSubscription = _listenCollection(
      'pstc_purchase_bills',
      _database.applyRemotePurchaseBill,
      'Purchase bill',
    );
    _fixedAssetSubscription = _listenCollection(
      'pstc_fixed_assets',
      _database.applyRemoteFixedAsset,
      'Fixed asset',
    );
    _timeLogSubscription = _listenCollection(
      'pstc_time_logs',
      _database.applyRemoteTimeLog,
      'Time log',
    );
    _tdsReturnSubscription = _listenCollection(
      'pstc_tds_returns',
      _database.applyRemoteTdsReturn,
      'TDS return',
    );
    _auditChecklistSubscription = _listenCollection(
      'pstc_audit_checklists',
      _database.applyRemoteAuditChecklist,
      'Audit checklist',
    );
    _contraTransferSubscription = _listenCollection(
      'pstc_contra_transfers',
      _database.applyRemoteContraTransfer,
      'Contra transfer',
    );
    _serviceJobSubscription = _listenCollection(
      'pstc_service_jobs',
      _database.applyRemoteServiceJob,
      'Service job',
    );
    _enquirySubscription = _listenCollection(
      'pstc_client_enquiries',
      _database.applyRemoteClientEnquiry,
      'Client enquiry',
    );
    _licenseSubscription = _listenCollection(
      'pstc_client_licenses',
      _database.applyRemoteClientLicense,
      'Client license',
    );
    _govtFeeSubscription = _listenCollection(
      'pstc_govt_fee_entries',
      _database.applyRemoteGovtFeeEntry,
      'Govt fee',
    );
    _physicalDocSubscription = _listenCollection(
      'pstc_physical_documents',
      _database.applyRemotePhysicalDocument,
      'Physical doc',
    );
    _staffPayrollSubscription = _listenCollection(
      'pstc_staff_payroll',
      _database.applyRemoteStaffPayroll,
      'Staff payroll',
    );
    _whatsappTemplateSubscription = _listenCollection(
      'pstc_whatsapp_templates',
      _database.applyRemoteWhatsappTemplate,
      'WhatsApp template',
    );
    _companyProfileSubscription = _firestore
        .collection('pstc_company_profile')
        .snapshots()
        .listen((snapshot) async {
      if (snapshot.docChanges.isEmpty) return;
      bool updated = false;
      for (final change in snapshot.docChanges) {
        if (change.type == DocumentChangeType.removed) continue;
        final data = change.doc.data();
        if (data == null) continue;
        try {
          if (change.doc.id == 'business_profile') {
            await _applyRemoteBusinessProfileDoc(data);
            updated = true;
          } else if (change.doc.id == 'bank_details') {
            await _applyRemoteBankDetailsDoc(data);
            updated = true;
          } else if (change.doc.id == 'app_settings') {
            await _applyRemoteAppSettingsDoc(data);
            updated = true;
          } else if (change.doc.id == 'branding_assets') {
            await _applyRemoteBrandingAssetsDoc(data);
            updated = true;
          }
        } catch (err) {
          debugPrint('Company profile realtime apply error (${change.doc.id}): $err');
        }
      }
      if (updated) {
        syncEventNotifier.value++;
      }
    }, onError: (error) {
      debugPrint('Company profile realtime listener error: $error');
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

  static void markAppSettingsDirtyAndSync() {
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('app_settings_dirty', true);
        if (instance.isFirebaseReady &&
            instance._auth.currentUser != null &&
            !instance._isSyncing) {
          await instance._pushDirtyAppSettings(const Duration(seconds: 10));
        }
      } catch (e) {
        debugPrint('App settings background sync notice: $e');
      }
    }());
  }

  static void markBrandingAssetsDirtyAndSync() {
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('branding_assets_dirty', true);
        if (instance.isFirebaseReady &&
            instance._auth.currentUser != null &&
            !instance._isSyncing) {
          await instance._pushDirtyBrandingAssets(const Duration(seconds: 12));
        }
      } catch (e) {
        debugPrint('Branding assets background sync notice: $e');
      }
    }());
  }

  /// Force-resets sync state if stuck or interrupted
  void resetSyncState() {
    _syncEpoch++;
    _activeSyncToken = null;
    _isSyncing = false;
    _preferRestTransport = false;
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
    final myToken = Object();
    _activeSyncToken = myToken;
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
      if (!identical(_activeSyncToken, myToken) || myEpoch != _syncEpoch) return;
      final currentUser = _auth.currentUser;
      if (currentUser != null) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('last_synced_uid', currentUser.uid);
          if ((currentUser.email ?? '').isNotEmpty) {
            await prefs.setString('last_synced_email', currentUser.email!);
          }
        } catch (_) {}
      }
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
      if (!identical(_activeSyncToken, myToken)) return;
      _syncEpoch++; // Cancel any leftover background steps cleanly after timeout.
      final formattedErr = e is StateError ? e.message : formatSyncError(e);
      debugPrint('SyncAll finished with notice or timeout: $formattedErr');
      lastErrorNotifier.value = formattedErr;
      stateNotifier.value = SyncState.error;
      progressNotifier.value = progressNotifier.value.copyWith(
        phase: 'Sync Interrupted',
        isActive: false,
      );
      _appendActivityLog('Sync issue: $formattedErr');
      syncEventNotifier.value++;
    } finally {
      if (identical(_activeSyncToken, myToken)) {
        _activeSyncToken = null;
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

  static String formatSyncError(Object err) {
    if (err is FirebaseException) {
      final msg = (err.message ?? '').trim();
      return msg.isNotEmpty ? '[${err.code}] $msg' : '[${err.code}]';
    }
    if (err is TimeoutException) {
      return 'Connection timed out';
    }
    return err.toString();
  }

  /// Marks all local records pending and triggers a full Cloud upload + pull.
  Future<int> forceFullUploadAndSync() async {
    final queued = await _database.forceQueueAllLocalRecordsForSync();
    _appendActivityLog('Queued $queued local record(s) for full Cloud re-upload');
    await syncAll(overallTimeout: const Duration(seconds: 180));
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
    try {
      await _firestore.enableNetwork().timeout(const Duration(seconds: 5));
    } catch (_) {}
    if (epoch != _syncEpoch) return;
    await _database.queueAllLocalRecordsForSync();
    if (epoch != _syncEpoch) return;
    int totalCompleted = 0;
    int custUp = 0;
    int invUp = 0;
    int payUp = 0;

    final initialBreakdown = await _database.getPendingBreakdownByEntity();
    final initialTotal = (initialBreakdown['firm_profiles'] ?? 0) +
        (initialBreakdown['customers'] ?? 0) +
        (initialBreakdown['invoices'] ?? 0) +
        (initialBreakdown['payments'] ?? 0) +
        (initialBreakdown['expenses'] ?? 0) +
        (initialBreakdown['catalog_items'] ?? 0) +
        (initialBreakdown['compliance_filings'] ?? 0) +
        (initialBreakdown['recurring_retainers'] ?? 0);

    int uploadFailures = 0;
    String? uploadFailureMsg;
    Object? uploadFailureRaw;

    for (int round = 0; round < 20; round++) {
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
        uploadFailureRaw ??= _lastBatchFailureRawError;
        break;
      }
      if (pushed == 0) break;
    }

    if (epoch != _syncEpoch) return;

    // Never let pullFromCloud overwrite a real network or permission upload failure.
    if (uploadFailures > 0 &&
        uploadFailureRaw != null &&
        (_isTransientNetworkError(uploadFailureRaw) ||
            _isFatalPermissionOrConfigError(uploadFailureRaw))) {
      throw StateError(
        'Upload failed ($uploadFailures item(s) pending): ${uploadFailureMsg ?? 'Check Cloud permissions and network'}',
      );
    }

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

  Object? _lastBatchFailureRawError;

  bool _isTransientNetworkError(Object err) {
    if (err is TimeoutException) return true;
    if (err is FirebaseException) {
      final code = err.code.toLowerCase();
      if (code == 'unavailable' || code == 'deadline-exceeded') return true;
    }
    final msg = err.toString().toLowerCase();
    return msg.contains('unavailable') ||
        msg.contains('network') ||
        msg.contains('deadline-exceeded') ||
        msg.contains('timed out') ||
        msg.contains('offline') ||
        msg.contains('failed to connect') ||
        msg.contains('unable to resolve') ||
        msg.contains('socketexception') ||
        msg.contains('clientexception') ||
        msg.contains('failed host lookup') ||
        msg.contains('connection reset') ||
        msg.contains('connection closed') ||
        msg.contains('handshakeexception');
  }

  bool _isFatalPermissionOrConfigError(Object err) {
    if (err is FirebaseException) {
      const fatalCodes = <String>{
        'permission-denied',
        'unauthenticated',
        'failed-precondition',
        'invalid-argument',
        'not-found',
      };
      if (fatalCodes.contains(err.code.toLowerCase())) {
        return true;
      }
    }
    final msg = err.toString().toLowerCase();
    return msg.contains('permission-denied') ||
        msg.contains('permission_denied') ||
        msg.contains('missing or insufficient permissions') ||
        msg.contains('unauthenticated') ||
        msg.contains('failed-precondition');
  }

  static const int _uploadBatchSize = 25;

  Future<({
    Map<String, dynamic> queueItem,
    String entityType,
    int localId,
    String syncId,
    int recordVersion,
    DocumentReference<Map<String, dynamic>> docRef,
    Map<String, dynamic> writeData,
    String label,
  })?> _prepareQueueDocWrite(
    Map<String, dynamic> queueItem,
    String updatedBy,
  ) async {
    final entityType = queueItem['entity_type']?.toString() ?? '';
    final operation = queueItem['operation']?.toString() ?? '';
    final syncId = queueItem['sync_id']?.toString() ?? '';
    final localId = (queueItem['local_id'] as num).toInt();
    final recordVersion = (queueItem['record_version'] as num).toInt();
    final queueId = (queueItem['id'] as num).toInt();

    if (entityType == 'invoice_items') {
      await _database.acknowledgeSyncQueueItem(
        queueId: queueId,
        entityType: entityType,
        localId: localId,
        syncId: syncId,
        recordVersion: recordVersion,
        cloudId: 1,
      );
      return null;
    }

    final payload = await _database.buildSyncQueuePayload(queueItem);
    if (payload == null && operation != 'delete') {
      await _database.acknowledgeSyncQueueItem(
        queueId: queueId,
        entityType: entityType,
        localId: localId,
        syncId: syncId,
        recordVersion: recordVersion,
        cloudId: 1,
      );
      return null;
    }

    final collectionName = _getCollectionName(entityType);
    final docRef = _firestore.collection(collectionName).doc(syncId);
    String label = '$entityType #$localId';
    final Map<String, dynamic> writeData;

    if (operation == 'delete') {
      writeData = <String, dynamic>{
        'sync_id': syncId,
        'deleted_at': DateTime.now().toUtc().toIso8601String(),
        'updated_by': updatedBy,
        'version': recordVersion,
      };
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

      if (entityType == 'firm_profiles') {
        label = data['firm_name']?.toString() ?? label;
      } else if (entityType == 'customers') {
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
      } else if (entityType == 'client_documents') {
        label = data['title']?.toString() ?? label;
      } else if (entityType == 'cheque_pdc_entries') {
        label = 'Cheque #${data['cheque_number'] ?? localId}';
      } else if (entityType == 'advance_tax_challans') {
        label = '${data['quarter'] ?? 'Advance Tax'} (${data['fy_label'] ?? ''})';
      } else if (entityType == 'staff_tasks') {
        label = data['title']?.toString() ?? label;
      } else if (entityType == 'client_credentials') {
        label = '${data['portal_name'] ?? 'Portal'} (${data['login_id'] ?? ''})';
      } else if (entityType == 'tax_notices') {
        label = '${data['authority'] ?? 'Tax'} ${data['section_code'] ?? 'Notice'}';
      } else if (entityType == 'purchase_bills') {
        label = data['bill_number']?.toString() ?? label;
      } else if (entityType == 'fixed_assets') {
        label = data['asset_name']?.toString() ?? label;
      } else if (entityType == 'time_logs') {
        label = data['task_title']?.toString() ?? label;
      } else if (entityType == 'tds_returns') {
        label = '${data['form_type'] ?? '26Q'} ${data['quarter'] ?? 'Q1'}';
      } else if (entityType == 'audit_checklists') {
        label = data['item_title']?.toString() ?? label;
      } else if (entityType == 'contra_transfers') {
        label = '${data['from_account'] ?? 'Cash'} -> ${data['to_account'] ?? 'Bank'}';
      } else if (entityType == 'service_jobs') {
        label = data['job_title']?.toString() ?? label;
      } else if (entityType == 'client_enquiries') {
        label = data['prospect_name']?.toString() ?? label;
      } else if (entityType == 'client_licenses') {
        label = '${data['license_type'] ?? 'License'} (${data['expiry_date'] ?? ''})';
      } else if (entityType == 'govt_fee_entries') {
        label = data['description']?.toString() ?? label;
      } else if (entityType == 'physical_documents') {
        label = data['doc_item']?.toString() ?? label;
      } else if (entityType == 'staff_payroll') {
        label = '${data['staff_name'] ?? 'Staff'} (${data['salary_month'] ?? ''})';
      } else if (entityType == 'whatsapp_templates') {
        label = data['title']?.toString() ?? label;
      }
      writeData = data;
    }

    return (
      queueItem: queueItem,
      entityType: entityType,
      localId: localId,
      syncId: syncId,
      recordVersion: recordVersion,
      docRef: docRef,
      writeData: writeData,
      label: label,
    );
  }

  Future<void> _setDocMergeWithFallback(
    String collection,
    String docId,
    Map<String, dynamic> data,
    Duration timeout,
  ) async {
    if (_preferRestTransport) {
      await _getRestClient().setDocumentMerge(
        collection,
        docId,
        data,
        timeout: timeout,
      );
      return;
    }
    try {
      await _firestore
          .collection(collection)
          .doc(docId)
          .set(data, SetOptions(merge: true))
          .timeout(const Duration(seconds: 10));
    } catch (grpcErr) {
      if (!_isTransientNetworkError(grpcErr)) rethrow;
      await _getRestClient().setDocumentMerge(
        collection,
        docId,
        data,
        timeout: timeout,
      );
      if (!_preferRestTransport) {
        _preferRestTransport = true;
        _appendActivityLog('Switched Cloud sync to HTTPS fallback');
      }
    }
  }

  Future<Map<String, dynamic>?> _getDocWithFallback(
    String collection,
    String docId,
    Duration timeout,
  ) async {
    if (_preferRestTransport) {
      return await _getRestClient().getDocument(
        collection,
        docId,
        timeout: timeout,
      );
    }
    try {
      final doc = await _firestore
          .collection(collection)
          .doc(docId)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 10));
      return doc.exists ? doc.data() : null;
    } catch (grpcErr) {
      if (_isFatalPermissionOrConfigError(grpcErr)) rethrow;
      if (_isTransientNetworkError(grpcErr)) {
        try {
          final restDoc = await _getRestClient().getDocument(
            collection,
            docId,
            timeout: timeout,
          );
          if (!_preferRestTransport) {
            _preferRestTransport = true;
            _appendActivityLog('Switched Cloud sync to HTTPS fallback');
          }
          return restDoc;
        } catch (restErr) {
          if (_isFatalPermissionOrConfigError(restErr)) rethrow;
        }
      }
      final cached = await _firestore
          .collection(collection)
          .doc(docId)
          .get(const GetOptions(source: Source.cache))
          .timeout(const Duration(seconds: 5));
      return cached.exists ? cached.data() : null;
    }
  }

  Future<int> _executeSyncPendingQueue({
    int batchLimit = 300,
    Duration itemTimeout = const Duration(seconds: 20),
    void Function(String entityType, String label)? onProgress,
    int? expectedEpoch,
  }) async {
    _lastBatchFailureCount = 0;
    _lastBatchFailureError = null;
    _lastBatchFailureRawError = null;
    final user = _auth.currentUser;
    if (user == null) return 0;
    if (expectedEpoch != null && expectedEpoch != _syncEpoch) return 0;

    final queue = await _database.getPendingSyncQueue(limit: batchLimit);
    if (queue.isEmpty) return 0;

    final updatedBy = user.email ?? user.phoneNumber ?? user.uid;
    int syncedCount = 0;
    bool stopOnNetworkOrFatal = false;

    for (int offset = 0;
        offset < queue.length && !stopOnNetworkOrFatal;
        offset += _uploadBatchSize) {
      if (expectedEpoch != null && expectedEpoch != _syncEpoch) break;
      final end = (offset + _uploadBatchSize) < queue.length
          ? (offset + _uploadBatchSize)
          : queue.length;
      final slice = queue.sublist(offset, end);

      final prepared = <({
        Map<String, dynamic> queueItem,
        String entityType,
        int localId,
        String syncId,
        int recordVersion,
        DocumentReference<Map<String, dynamic>> docRef,
        Map<String, dynamic> writeData,
        String label,
      })>[];

      for (final queueItem in slice) {
        if (expectedEpoch != null && expectedEpoch != _syncEpoch) break;
        final queueId = (queueItem['id'] as num).toInt();
        final entityType = queueItem['entity_type']?.toString() ?? '';
        final syncId = queueItem['sync_id']?.toString() ?? '';
        try {
          final entry = await _prepareQueueDocWrite(queueItem, updatedBy);
          if (entry != null) prepared.add(entry);
        } catch (err) {
          _lastBatchFailureCount++;
          final formatted = formatSyncError(err);
          _lastBatchFailureError ??= formatted;
          _lastBatchFailureRawError ??= err;
          debugPrint('Error preparing queue item $queueId ($entityType $syncId): $formatted');
          await _database.recordSyncFailure(queueId: queueId, message: formatted);
        }
      }

      if (prepared.isEmpty ||
          (expectedEpoch != null && expectedEpoch != _syncEpoch)) {
        continue;
      }

      final restWrites = prepared
          .map(
            (e) => FirestoreRestWrite(
              collection: _getCollectionName(e.entityType),
              docId: e.syncId,
              data: e.writeData,
            ),
          )
          .toList();

      try {
        if (_preferRestTransport) {
          await _getRestClient().commitSetMergeBatch(
            restWrites,
            timeout: const Duration(seconds: 25),
          );
        } else {
          try {
            final batch = _firestore.batch();
            for (final entry in prepared) {
              batch.set(entry.docRef, entry.writeData, SetOptions(merge: true));
            }
            await batch.commit().timeout(const Duration(seconds: 10));
          } catch (grpcErr) {
            if (!_isTransientNetworkError(grpcErr)) rethrow;
            await _getRestClient().commitSetMergeBatch(
              restWrites,
              timeout: const Duration(seconds: 25),
            );
            _preferRestTransport = true;
            _appendActivityLog('Switched Cloud upload to HTTPS fallback');
          }
        }

        await _database.acknowledgeSyncQueueBatch(
          prepared.map((e) => e.queueItem).toList(),
          cloudId: 1,
        );
        syncedCount += prepared.length;
        for (final entry in prepared) {
          onProgress?.call(entry.entityType, entry.label);
        }
        if (prepared.length == 1) {
          _appendActivityLog(
            'Uploaded ${prepared.first.entityType}: ${prepared.first.label}',
          );
        } else {
          _appendActivityLog(
            'Uploaded ${prepared.length} records (last: ${prepared.last.label})',
          );
        }
      } catch (batchErr) {
        final batchFormatted = formatSyncError(batchErr);
        debugPrint('Batch upload notice (${prepared.length} item(s)): $batchFormatted');
        if (_isTransientNetworkError(batchErr) ||
            _isFatalPermissionOrConfigError(batchErr)) {
          _lastBatchFailureCount += prepared.length;
          _lastBatchFailureError ??= batchFormatted;
          _lastBatchFailureRawError ??= batchErr;
          _appendActivityLog('Upload paused: $batchFormatted');
          stopOnNetworkOrFatal = true;
          break;
        }

        // Fall back to single-document writes only for non-network/data errors
        for (final entry in prepared) {
          if (expectedEpoch != null && expectedEpoch != _syncEpoch) break;
          final queueId = (entry.queueItem['id'] as num).toInt();
          try {
            await _setDocMergeWithFallback(
              _getCollectionName(entry.entityType),
              entry.syncId,
              entry.writeData,
              itemTimeout,
            );
            await _database.acknowledgeSyncQueueItem(
              queueId: queueId,
              entityType: entry.entityType,
              localId: entry.localId,
              syncId: entry.syncId,
              recordVersion: entry.recordVersion,
              cloudId: 1,
            );
            syncedCount++;
            onProgress?.call(entry.entityType, entry.label);
            _appendActivityLog('Uploaded ${entry.entityType}: ${entry.label}');
          } catch (err) {
            _lastBatchFailureCount++;
            final formatted = formatSyncError(err);
            _lastBatchFailureError ??= formatted;
            _lastBatchFailureRawError ??= err;
            debugPrint(
              'Error syncing queue item $queueId (${entry.entityType} ${entry.syncId}): $formatted',
            );
            final stopNow = _isTransientNetworkError(err) ||
                _isFatalPermissionOrConfigError(err);
            if (!stopNow) {
              await _database.recordSyncFailure(
                queueId: queueId,
                message: formatted,
              );
            }
            _appendActivityLog(
              'Upload paused (${entry.entityType} #${entry.localId}): $formatted',
            );
            if (stopNow) {
              stopOnNetworkOrFatal = true;
              break;
            }
          }
        }
      }
    }

    return syncedCount;
  }

  List<Map<String, dynamic>> _snapshotToDocList(
    QuerySnapshot<Map<String, dynamic>> snap,
  ) {
    return snap.docs.map((doc) {
      final data = Map<String, dynamic>.from(doc.data());
      data['sync_id'] = doc.id;
      return data;
    }).toList();
  }

  Future<({
    List<Map<String, dynamic>> docs,
    bool fromCache,
    String? serverError,
  })> _fetchCollectionPreferServer(
    String collection,
    Duration timeout, {
    bool serverAlreadyUnreachable = false,
  }) async {
    if (_preferRestTransport) {
      try {
        final docs = await _getRestClient().listCollection(
          collection,
          timeout: timeout,
        );
        return (docs: docs, fromCache: false, serverError: null);
      } catch (restErr) {
        if (_isFatalPermissionOrConfigError(restErr)) rethrow;
        final detail = formatSyncError(restErr);
        _appendActivityLog('Cloud pull fallback ($collection): $detail');
        final cached = await _firestore
            .collection(collection)
            .get(const GetOptions(source: Source.cache))
            .timeout(const Duration(seconds: 5));
        return (
          docs: _snapshotToDocList(cached),
          fromCache: true,
          serverError: detail,
        );
      }
    }

    if (serverAlreadyUnreachable) {
      final cached = await _firestore
          .collection(collection)
          .get(const GetOptions(source: Source.cache))
          .timeout(const Duration(seconds: 5));
      return (docs: _snapshotToDocList(cached), fromCache: true, serverError: null);
    }

    try {
      final snap = await _firestore
          .collection(collection)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 10));
      return (docs: _snapshotToDocList(snap), fromCache: false, serverError: null);
    } catch (serverErr) {
      if (_isFatalPermissionOrConfigError(serverErr)) rethrow;
      if (_isTransientNetworkError(serverErr)) {
        try {
          final docs = await _getRestClient().listCollection(
            collection,
            timeout: timeout,
          );
          _preferRestTransport = true;
          _appendActivityLog('Switched Cloud pull to HTTPS fallback');
          return (docs: docs, fromCache: false, serverError: null);
        } catch (restErr) {
          if (_isFatalPermissionOrConfigError(restErr)) rethrow;
          final restDetail = formatSyncError(restErr);
          debugPrint('REST fallback notice for $collection ($restDetail); trying cache...');
          _appendActivityLog('Cloud pull fallback ($collection): $restDetail');
          final cached = await _firestore
              .collection(collection)
              .get(const GetOptions(source: Source.cache))
              .timeout(const Duration(seconds: 5));
          return (
            docs: _snapshotToDocList(cached),
            fromCache: true,
            serverError: restDetail,
          );
        }
      }

      final detail = formatSyncError(serverErr);
      debugPrint('Server fetch notice for $collection ($detail); trying cache...');
      _appendActivityLog('Cloud pull fallback ($collection): $detail');
      final cached = await _firestore
          .collection(collection)
          .get(const GetOptions(source: Source.cache))
          .timeout(const Duration(seconds: 5));
      return (docs: _snapshotToDocList(cached), fromCache: true, serverError: detail);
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
    bool serverUnreachable = false;
    String? firstServerError;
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
        final res = await _fetchCollectionPreferServer(
          collection,
          timeout,
          serverAlreadyUnreachable: serverUnreachable,
        );
        if (!res.fromCache) {
          serverReachableCount++;
        } else {
          serverUnreachable = true;
          firstServerError ??= res.serverError;
        }
        int activeCount = 0;
        for (final docData in res.docs) {
          if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
          try {
            final data = Map<String, dynamic>.from(docData);
            if (data['deleted_at'] == null ||
                data['deleted_at'].toString().isEmpty) {
              activeCount++;
            }
            await applyFn(data);
          } catch (docErr) {
            debugPrint('Pull $errLabel doc error (${docData['sync_id']}): $docErr');
          }
        }
        cloudCounts[key] = activeCount;
      } catch (e) {
        final detail = formatSyncError(e);
        debugPrint('Pull $key notice/timeout: $detail');
        pullErrors[key] = detail;
      }
    }

    await _pushDirtyCompanyProfileAndSettings(timeout, expectedEpoch: expectedEpoch);
    await _pullCompanyProfileAndSettings(timeout, expectedEpoch: expectedEpoch);

    // Pull Firm Profiles first so invoice firm_id links resolve cleanly
    if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
    try {
      final res = await _fetchCollectionPreferServer(
        'pstc_firm_profiles',
        timeout,
        serverAlreadyUnreachable: serverUnreachable,
      );
      if (!res.fromCache) {
        serverReachableCount++;
      } else {
        serverUnreachable = true;
        firstServerError ??= res.serverError;
      }
      for (final docData in res.docs) {
        if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
        try {
          await _database.applyRemoteFirmProfile(Map<String, dynamic>.from(docData));
        } catch (docErr) {
          debugPrint('Pull firm profile doc error (${docData['sync_id']}): $docErr');
        }
      }
    } catch (e) {
      final detail = formatSyncError(e);
      debugPrint('Pull firm_profiles notice: $detail');
      if (_isFatalPermissionOrConfigError(e)) {
        pullErrors['firm_profiles'] = detail;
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
    await _database.reconcileRemoteInvoiceLinksAndSequences();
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
    await pullEntityCollection(
      'client_documents',
      'pstc_client_documents',
      _database.applyRemoteClientDocument,
      'client document',
    );
    await pullEntityCollection(
      'cheque_pdc_entries',
      'pstc_cheques',
      _database.applyRemoteChequePdc,
      'cheque',
    );
    await pullEntityCollection(
      'advance_tax_challans',
      'pstc_advance_tax',
      _database.applyRemoteAdvanceTaxChallan,
      'advance tax',
    );
    await pullEntityCollection(
      'staff_tasks',
      'pstc_staff_tasks',
      _database.applyRemoteStaffTask,
      'staff task',
    );
    await pullEntityCollection(
      'client_credentials',
      'pstc_client_credentials',
      _database.applyRemoteClientCredential,
      'client credential',
    );
    await pullEntityCollection(
      'tax_notices',
      'pstc_tax_notices',
      _database.applyRemoteTaxNotice,
      'tax notice',
    );
    await pullEntityCollection(
      'purchase_bills',
      'pstc_purchase_bills',
      _database.applyRemotePurchaseBill,
      'purchase bill',
    );
    await pullEntityCollection(
      'fixed_assets',
      'pstc_fixed_assets',
      _database.applyRemoteFixedAsset,
      'fixed asset',
    );
    await pullEntityCollection(
      'time_logs',
      'pstc_time_logs',
      _database.applyRemoteTimeLog,
      'time log',
    );
    await pullEntityCollection(
      'tds_returns',
      'pstc_tds_returns',
      _database.applyRemoteTdsReturn,
      'TDS return',
    );
    await pullEntityCollection(
      'audit_checklists',
      'pstc_audit_checklists',
      _database.applyRemoteAuditChecklist,
      'audit checklist',
    );
    await pullEntityCollection(
      'contra_transfers',
      'pstc_contra_transfers',
      _database.applyRemoteContraTransfer,
      'contra transfer',
    );
    await pullEntityCollection(
      'service_jobs',
      'pstc_service_jobs',
      _database.applyRemoteServiceJob,
      'service job',
    );
    await pullEntityCollection(
      'client_enquiries',
      'pstc_client_enquiries',
      _database.applyRemoteClientEnquiry,
      'client enquiry',
    );
    await pullEntityCollection(
      'client_licenses',
      'pstc_client_licenses',
      _database.applyRemoteClientLicense,
      'client license',
    );
    await pullEntityCollection(
      'govt_fee_entries',
      'pstc_govt_fee_entries',
      _database.applyRemoteGovtFeeEntry,
      'govt fee',
    );
    await pullEntityCollection(
      'physical_documents',
      'pstc_physical_documents',
      _database.applyRemotePhysicalDocument,
      'physical document',
    );
    await pullEntityCollection(
      'staff_payroll',
      'pstc_staff_payroll',
      _database.applyRemoteStaffPayroll,
      'staff payroll',
    );
    await pullEntityCollection(
      'whatsapp_templates',
      'pstc_whatsapp_templates',
      _database.applyRemoteWhatsappTemplate,
      'WhatsApp template',
    );

    if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;

    lastCloudCountsNotifier.value = cloudCounts;
    lastPullErrorsNotifier.value = pullErrors;
    _appendActivityLog(
      'Pulled from Cloud — C:${cloudCounts['customers']} I:${cloudCounts['invoices']} P:${cloudCounts['payments']} E:${cloudCounts['expenses'] ?? 0} Cat:${cloudCounts['catalog_items'] ?? 0}',
    );

    if (serverReachableCount == 0 && pullErrors.isEmpty) {
      final reason = (firstServerError != null && firstServerError!.isNotEmpty)
          ? firstServerError!
          : 'Offline / server unreachable';
      pullErrors['network'] =
          '$reason (loaded local Firestore cache only)';
      lastPullErrorsNotifier.value = pullErrors;
    }

    if (pullErrors.isNotEmpty) {
      throw StateError(
        'Cloud sync incomplete (${pullErrors.keys.join(', ')}): ${pullErrors.values.first}',
      );
    }
  }

  Future<void> _pushDirtyCompanyProfileAndSettings(
    Duration timeout, {
    int? expectedEpoch,
  }) async {
    if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final isProfileDirty = prefs.getBool('business_profile_dirty') ?? false;
      final isBankDirty = prefs.getBool('bank_details_dirty') ?? false;
      final isSettingsDirty = prefs.getBool('app_settings_dirty') ?? false;
      final isBrandingDirty = prefs.getBool('branding_assets_dirty') ?? false;
      final currentUser = _auth.currentUser;
      if (currentUser == null) return;

      final updatedBy =
          currentUser.email ?? currentUser.phoneNumber ?? currentUser.uid;
      final nowIso = DateTime.now().toUtc().toIso8601String();
      if (isProfileDirty) {
        try {
          await _setDocMergeWithFallback(
            'pstc_company_profile',
            'business_profile',
            {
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
            },
            timeout,
          );
          await prefs.setBool('business_profile_dirty', false);
        } catch (e) {
          final detail = formatSyncError(e);
          debugPrint('Push dirty business profile notice: $detail');
          _appendActivityLog('Profile upload notice: $detail');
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
          await _setDocMergeWithFallback(
            'pstc_company_profile',
            'bank_details',
            bankPayload,
            timeout,
          );
          await prefs.setBool('bank_details_dirty', false);
        } catch (e) {
          final detail = formatSyncError(e);
          debugPrint('Push dirty bank details notice: $detail');
          _appendActivityLog('Bank details upload notice: $detail');
        }
      }

      if (isSettingsDirty) {
        await _pushDirtyAppSettings(timeout);
      }
      if (isBrandingDirty) {
        await _pushDirtyBrandingAssets(timeout);
      }
    } catch (e) {
      debugPrint('Push dirty profile prefs notice: $e');
    }
  }

  Future<void> _pushDirtyAppSettings(Duration timeout) async {
    final currentUser = _auth.currentUser;
    if (currentUser == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final updatedBy =
          currentUser.email ?? currentUser.phoneNumber ?? currentUser.uid;
      final payload = <String, dynamic>{
        'invoice_default_gst': prefs.getDouble('invoice_default_gst'),
        'invoice_default_gst_type': prefs.getString('invoice_default_gst_type'),
        'invoice_date_format': prefs.getString('invoice_date_format'),
        'invoice_fy_series_enabled':
            prefs.getBool('invoice_fy_series_enabled'),
        'invoice_terms_conditions':
            prefs.getStringList('invoice_terms_conditions'),
        'invoice_include_terms_conditions':
            prefs.getBool('invoice_include_terms_conditions'),
        'invoice_pdf_theme': prefs.getString('invoice_pdf_theme'),
        'invoice_pdf_accent_color': prefs.getInt('invoice_pdf_accent_color'),
        'invoice_pdf_thermal_58mm': prefs.getBool('invoice_pdf_thermal_58mm'),
        'invoice_pdf_show_logo': prefs.getBool('invoice_pdf_show_logo'),
        'invoice_pdf_show_business_details':
            prefs.getBool('invoice_pdf_show_business_details'),
        'invoice_pdf_show_gst_details':
            prefs.getBool('invoice_pdf_show_gst_details'),
        'invoice_pdf_show_bank_details':
            prefs.getBool('invoice_pdf_show_bank_details'),
        'invoice_pdf_show_signature':
            prefs.getBool('invoice_pdf_show_signature'),
        'invoice_pdf_show_seal': prefs.getBool('invoice_pdf_show_seal'),
        'invoice_pdf_show_footer': prefs.getBool('invoice_pdf_show_footer'),
        'invoice_pdf_footer_text': prefs.getString('invoice_pdf_footer_text'),
        'default_payment_method': prefs.getString('default_payment_method'),
        'payment_cash_enabled': prefs.getBool('payment_cash_enabled'),
        'payment_upi_enabled': prefs.getBool('payment_upi_enabled'),
        'payment_bank_enabled': prefs.getBool('payment_bank_enabled'),
        'payment_card_enabled': prefs.getBool('payment_card_enabled'),
        'consultancy_services': prefs.getStringList('consultancy_services'),
        'app_locale': prefs.getString('app_locale'),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'updated_by': updatedBy,
      };
      payload.removeWhere((_, v) => v == null);
      await _setDocMergeWithFallback(
        'pstc_company_profile',
        'app_settings',
        payload,
        timeout,
      );
      await prefs.setBool('app_settings_dirty', false);
    } catch (e) {
      final detail = formatSyncError(e);
      debugPrint('Push dirty app_settings notice: $detail');
      _appendActivityLog('App settings upload notice: $detail');
    }
  }

  Future<void> _pushDirtyBrandingAssets(Duration timeout) async {
    final currentUser = _auth.currentUser;
    if (currentUser == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final updatedBy =
          currentUser.email ?? currentUser.phoneNumber ?? currentUser.uid;
      final logo = prefs.getString('pdf_custom_logo_b64') ?? '';
      final sig = prefs.getString('pdf_custom_signature_b64') ?? '';
      final seal = prefs.getString('pdf_custom_seal_b64') ?? '';
      // Keep below Firestore 1 MiB document size limit safely.
      final payload = <String, dynamic>{
        'pdf_custom_logo_b64': logo.length <= 300000 ? logo : '',
        'pdf_custom_signature_b64': sig.length <= 300000 ? sig : '',
        'pdf_custom_seal_b64': seal.length <= 250000 ? seal : '',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'updated_by': updatedBy,
      };
      await _setDocMergeWithFallback(
        'pstc_company_profile',
        'branding_assets',
        payload,
        timeout,
      );
      await prefs.setBool('branding_assets_dirty', false);
    } catch (e) {
      final detail = formatSyncError(e);
      debugPrint('Push dirty branding_assets notice: $detail');
      _appendActivityLog('Branding upload notice: $detail');
    }
  }

  Future<void> _pullCompanyProfileAndSettings(
    Duration timeout, {
    int? expectedEpoch,
  }) async {
    if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool('bank_details_dirty') ?? false)) {
        final data = await _getDocWithFallback(
          'pstc_company_profile',
          'bank_details',
          timeout,
        );
        if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
        if (data != null && !(prefs.getBool('bank_details_dirty') ?? false)) {
          await _applyRemoteBankDetailsDoc(data);
        }
      }
    } catch (e) {
      debugPrint('Pull company bank profile notice/timeout: $e');
    }

    if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool('business_profile_dirty') ?? false)) {
        final data = await _getDocWithFallback(
          'pstc_company_profile',
          'business_profile',
          timeout,
        );
        if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
        if (data != null && !(prefs.getBool('business_profile_dirty') ?? false)) {
          await _applyRemoteBusinessProfileDoc(data);
        }
      }
    } catch (e) {
      debugPrint('Pull business profile notice/timeout: $e');
    }

    await _database.syncDefaultPlaceholderFirmFromPrefs();

    if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool('app_settings_dirty') ?? false)) {
        final data = await _getDocWithFallback(
          'pstc_company_profile',
          'app_settings',
          timeout,
        );
        if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
        if (data != null && !(prefs.getBool('app_settings_dirty') ?? false)) {
          await _applyRemoteAppSettingsDoc(data);
        }
      }
    } catch (e) {
      debugPrint('Pull app_settings notice: $e');
    }

    if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool('branding_assets_dirty') ?? false)) {
        final data = await _getDocWithFallback(
          'pstc_company_profile',
          'branding_assets',
          timeout,
        );
        if (expectedEpoch != null && expectedEpoch != _syncEpoch) return;
        if (data != null && !(prefs.getBool('branding_assets_dirty') ?? false)) {
          await _applyRemoteBrandingAssetsDoc(data);
        }
      }
    } catch (e) {
      debugPrint('Pull branding_assets notice: $e');
    }
  }

  Future<void> _applyRemoteBankDetailsDoc(Map<String, dynamic> data) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('bank_details_dirty') ?? false) return;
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

  Future<void> _applyRemoteBusinessProfileDoc(Map<String, dynamic> data) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('business_profile_dirty') ?? false) return;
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

  Future<void> _applyRemoteAppSettingsDoc(Map<String, dynamic> data) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('app_settings_dirty') ?? false) return;

    if (data['invoice_default_gst'] is num) {
      await prefs.setDouble(
        'invoice_default_gst',
        (data['invoice_default_gst'] as num).toDouble(),
      );
    }
    for (final key in const [
      'invoice_default_gst_type',
      'invoice_date_format',
      'invoice_pdf_theme',
      'invoice_pdf_footer_text',
      'default_payment_method',
      'app_locale',
    ]) {
      if (data[key] != null) {
        await prefs.setString(key, data[key].toString());
      }
    }
    if (data['invoice_pdf_accent_color'] is num) {
      await prefs.setInt(
        'invoice_pdf_accent_color',
        (data['invoice_pdf_accent_color'] as num).toInt(),
      );
    }
    for (final key in const [
      'invoice_fy_series_enabled',
      'invoice_include_terms_conditions',
      'invoice_pdf_thermal_58mm',
      'invoice_pdf_show_logo',
      'invoice_pdf_show_business_details',
      'invoice_pdf_show_gst_details',
      'invoice_pdf_show_bank_details',
      'invoice_pdf_show_signature',
      'invoice_pdf_show_seal',
      'invoice_pdf_show_footer',
      'payment_cash_enabled',
      'payment_upi_enabled',
      'payment_bank_enabled',
      'payment_card_enabled',
    ]) {
      if (data[key] is bool) {
        await prefs.setBool(key, data[key] as bool);
      }
    }
    for (final key in const [
      'invoice_terms_conditions',
      'consultancy_services',
    ]) {
      final raw = data[key];
      if (raw is List) {
        await prefs.setStringList(
          key,
          raw.map((e) => e.toString()).toList(),
        );
      }
    }
    await AppStrings.loadSavedLocale();
  }

  Future<void> _applyRemoteBrandingAssetsDoc(Map<String, dynamic> data) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('branding_assets_dirty') ?? false) return;
    for (final key in const [
      'pdf_custom_logo_b64',
      'pdf_custom_signature_b64',
      'pdf_custom_seal_b64',
    ]) {
      final val = data[key];
      if (val is String) {
        if (val.isEmpty) {
          await prefs.remove(key);
        } else {
          await prefs.setString(key, val);
        }
      }
    }
  }

  String _getCollectionName(String entityType) {
    switch (entityType) {
      case 'firm_profiles':
        return 'pstc_firm_profiles';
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
      case 'client_documents':
        return 'pstc_client_documents';
      case 'cheque_pdc_entries':
        return 'pstc_cheques';
      case 'advance_tax_challans':
        return 'pstc_advance_tax';
      case 'staff_tasks':
        return 'pstc_staff_tasks';
      case 'client_credentials':
        return 'pstc_client_credentials';
      case 'tax_notices':
        return 'pstc_tax_notices';
      case 'purchase_bills':
        return 'pstc_purchase_bills';
      case 'fixed_assets':
        return 'pstc_fixed_assets';
      case 'time_logs':
        return 'pstc_time_logs';
      case 'tds_returns':
        return 'pstc_tds_returns';
      case 'audit_checklists':
        return 'pstc_audit_checklists';
      case 'contra_transfers':
        return 'pstc_contra_transfers';
      case 'service_jobs':
        return 'pstc_service_jobs';
      case 'client_enquiries':
        return 'pstc_client_enquiries';
      case 'client_licenses':
        return 'pstc_client_licenses';
      case 'govt_fee_entries':
        return 'pstc_govt_fee_entries';
      case 'physical_documents':
        return 'pstc_physical_documents';
      case 'staff_payroll':
        return 'pstc_staff_payroll';
      case 'whatsapp_templates':
        return 'pstc_whatsapp_templates';
      default:
        return 'pstc_$entityType';
    }
  }

  void dispose() {
    _authSubscription?.cancel();
    _authSubscription = null;
    cancelListeners();
    _cachedRestClient?.close();
    _cachedRestClient = null;
  }
}

