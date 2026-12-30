import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';

class CloudSyncSettingsScreen extends StatefulWidget {
  const CloudSyncSettingsScreen({super.key});

  @override
  State<CloudSyncSettingsScreen> createState() =>
      _CloudSyncSettingsScreenState();
}

class _CloudSyncSettingsScreenState extends State<CloudSyncSettingsScreen> {
  static const Color primaryObsidian = Color(0xFF0F172A);
  static const Color slateText = Color(0xFF475569);

  bool _checking = false;
  bool _syncing = false;
  bool _connected = false;
  bool _queueLoaded = false;

  int _pendingCount = 0;
  bool _pendingMayExceedLimit = false;

  Map<String, int> _localCounts = const {
    'customers': 0,
    'invoices': 0,
    'payments': 0,
  };
  Map<String, int> _cloudCounts = const {
    'customers': 0,
    'invoices': 0,
    'payments': 0,
  };
  Map<String, int> _pendingBreakdown = const {
    'customers': 0,
    'invoices': 0,
    'payments': 0,
    'failed': 0,
  };
  List<Map<String, dynamic>> _queuePreview = const [];
  String? _lastSyncError;

  String _statusTitle = 'Checking...';
  String? _userAccount;

  @override
  void initState() {
    super.initState();
    FirestoreSyncService.instance.syncEventNotifier
        .addListener(_onSyncEventUpdate);
    _refreshStatus();
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onSyncEventUpdate);
    super.dispose();
  }

  int _queueLoadSeq = 0;

  void _onSyncEventUpdate() {
    if (mounted) {
      _loadPendingQueue();
    }
  }

  Future<void> _loadPendingQueue() async {
    final reqSeq = ++_queueLoadSeq;
    try {
      final results = await Future.wait([
        DatabaseHelper.instance.getPendingSyncQueue(limit: 500),
        DatabaseHelper.instance.getSyncDiagnosticsCounts(),
        DatabaseHelper.instance.getPendingBreakdownByEntity(),
        DatabaseHelper.instance.getSyncQueuePreview(limit: 30),
      ]);

      final queue = results[0] as List<Map<String, dynamic>>;
      final localCounts = results[1] as Map<String, int>;
      final breakdown = results[2] as Map<String, int>;
      final preview = results[3] as List<Map<String, dynamic>>;
      final user =
          Firebase.apps.isNotEmpty ? FirebaseAuth.instance.currentUser : null;
      final isAuth = user != null;

      if (!mounted || reqSeq != _queueLoadSeq) return;

      setState(() {
        _queueLoaded = true;
        _pendingCount = queue.length;
        _pendingMayExceedLimit = queue.length == 500;
        _localCounts = localCounts;
        _pendingBreakdown = breakdown;
        _queuePreview = preview;
        _cloudCounts = Map<String, int>.from(
          FirestoreSyncService.instance.lastCloudCountsNotifier.value,
        );
        _lastSyncError = FirestoreSyncService.instance.lastErrorNotifier.value;
        _connected = isAuth;
        _userAccount = user?.email ?? user?.phoneNumber ?? user?.uid;
        if (!_syncing) {
          _statusTitle = Firebase.apps.isEmpty
              ? 'Offline / Firebase Unavailable'
              : (isAuth ? 'Connected (Online)' : 'Not Signed In');
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _queueLoaded = false;
      });
    }
  }

  Future<void> _refreshStatus() async {
    if (_checking || _syncing) return;

    setState(() {
      _checking = true;
    });

    try {
      await _loadPendingQueue();

      final user =
          Firebase.apps.isNotEmpty ? FirebaseAuth.instance.currentUser : null;
      final isAuth = user != null;

      if (!mounted) return;

      setState(() {
        _connected = isAuth;
        _userAccount = user?.email ?? user?.phoneNumber ?? user?.uid;
        _statusTitle = Firebase.apps.isEmpty
            ? 'Offline / Firebase Unavailable'
            : (isAuth ? 'Connected (Online)' : 'Not Signed In');
        _checking = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _connected = false;
        _statusTitle = 'Status Unavailable';
        _checking = false;
      });
    }
  }

  Future<void> _syncNow() async {
    if (_checking || _syncing) return;
    if (FirestoreSyncService.instance.isSyncing) {
      _showSnack('Cloud sync is already running in the background.', isNeutral: true);
      return;
    }

    setState(() {
      _syncing = true;
    });

    try {
      await FirestoreSyncService.instance.syncAll();
      await _loadPendingQueue();
      if (!mounted) return;

      _handleSyncOutcome('Online Cloud Sync Complete! All records updated.');
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _statusTitle = 'Sync Failed';
      });
      _showSnack('Sync failed: $error', isNeutral: false);
      await _loadPendingQueue();
    } finally {
      if (mounted) {
        setState(() {
          _syncing = false;
        });
      }
    }
  }

  Future<void> _forceReuploadAll() async {
    if (_checking || _syncing) return;
    if (FirestoreSyncService.instance.isSyncing) {
      _showSnack('A sync cycle is already in progress. Please wait.', isNeutral: true);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Row(
          children: [
            Icon(Icons.cloud_upload_rounded, color: primaryObsidian),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Re-Upload All Local Data?',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
              ),
            ),
          ],
        ),
        content: Text(
          'This will queue all ${_localCounts['customers'] ?? 0} clients, '
          '${_localCounts['invoices'] ?? 0} invoices, '
          '${_localCounts['payments'] ?? 0} payments, '
          '${_localCounts['expenses'] ?? 0} expenses, '
          '${_localCounts['catalog_items'] ?? 0} catalog items, '
          '${_localCounts['compliance_filings'] ?? 0} filings, and '
          '${_localCounts['recurring_retainers'] ?? 0} retainers on this device for '
          'immediate Cloud upload.',
          style: const TextStyle(fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: slateText)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: primaryObsidian,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Upload All'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _syncing = true;
    });

    try {
      final queued = await FirestoreSyncService.instance.forceFullUploadAndSync();
      await _loadPendingQueue();
      if (!mounted) return;
      _handleSyncOutcome(
        'Full Cloud Upload finished ($queued record(s) queued).',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusTitle = 'Force Upload Error';
      });
      _showSnack('Force upload error: $e', isNeutral: false);
    } finally {
      if (mounted) {
        setState(() {
          _syncing = false;
        });
      }
    }
  }

  Future<void> _retryFailed() async {
    if (_checking || _syncing) return;
    if (FirestoreSyncService.instance.isSyncing) {
      _showSnack('A sync cycle is already in progress. Please wait.', isNeutral: true);
      return;
    }
    setState(() => _syncing = true);
    try {
      final count = await FirestoreSyncService.instance.retryFailedUploads();
      await _loadPendingQueue();
      if (!mounted) return;
      _handleSyncOutcome('Retried $count failed upload item(s).');
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusTitle = 'Retry Error';
        });
        _showSnack('Retry failed: $e', isNeutral: false);
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _handleSyncOutcome(String successText) {
    final hasUser =
        Firebase.apps.isNotEmpty && FirebaseAuth.instance.currentUser != null;
    final syncErr = FirestoreSyncService.instance.lastErrorNotifier.value;
    if (syncErr != null && syncErr.isNotEmpty) {
      setState(() {
        _connected = hasUser;
        _statusTitle = 'Sync Incomplete';
      });
      _showSnack('Sync notice: $syncErr', isNeutral: false);
    } else {
      setState(() {
        _connected = hasUser;
        _statusTitle = _connected ? 'Connected (Online)' : 'Not Signed In';
      });
      _showSnack(successText, isNeutral: true);
    }
  }

  void _showSnack(String message, {required bool isNeutral}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: isNeutral ? primaryObsidian : const Color(0xFF334155),
          duration: const Duration(seconds: 4),
        ),
      );
  }

  String _formatLastSync(DateTime? dt) {
    if (dt == null) return 'Not synced in this session';
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return 'Last synced at $h:$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final accent = isDark ? AppColors.sapphireBright : primaryObsidian;
    final busy = _checking || _syncing;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Cloud Upload & Sync Monitor',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
            ),
            Text(
              'Live upload progress, queue & Firestore diagnostics',
              style: TextStyle(fontSize: 10.5, color: muted),
            ),
          ],
        ),
        backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
        foregroundColor: isDark ? Colors.white : primaryObsidian,
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: theme.dividerColor),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh Monitor',
            onPressed: busy ? null : _refreshStatus,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: RefreshIndicator(
              color: accent,
              onRefresh: _refreshStatus,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _buildLiveProgressHero(),
                  const SizedBox(height: 16),
                  _buildSyncMatrixCard(),
                  const SizedBox(height: 16),
                  _buildActionBar(busy),
                  const SizedBox(height: 16),
                  _buildQueueInspectorCard(busy),
                  const SizedBox(height: 16),
                  _buildActivityFeedCard(),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLiveProgressHero() {
    return ValueListenableBuilder<SyncState>(
      valueListenable: FirestoreSyncService.instance.stateNotifier,
      builder: (context, syncState, _) {
        return ValueListenableBuilder<SyncProgress>(
          valueListenable: FirestoreSyncService.instance.progressNotifier,
          builder: (context, progress, _) {
            return ValueListenableBuilder<DateTime?>(
              valueListenable:
                  FirestoreSyncService.instance.lastSyncTimeNotifier,
              builder: (context, lastSync, _) {
                final isActive =
                    progress.isActive || syncState == SyncState.syncing;
                final failedCount = _pendingBreakdown['failed'] ?? 0;
                final badgeText = isActive
                    ? 'UPLOADING'
                    : failedCount > 0 || syncState == SyncState.error
                        ? 'ATTENTION'
                        : (_connected ? 'ONLINE' : 'OFFLINE');

                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [
                        Color(0xFF090D16),
                        Color(0xFF0F172A),
                        Color(0xFF1E293B),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFF334155)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.16),
                              ),
                            ),
                            child: Icon(
                              isActive
                                  ? Icons.cloud_upload_rounded
                                  : (_connected
                                      ? Icons.cloud_done_rounded
                                      : Icons.cloud_off_rounded),
                              color: isActive
                                  ? AppColors.sapphireBright
                                  : (_connected
                                      ? AppColors.emeraldBright
                                      : AppColors.champagneGold),
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isActive ? progress.phase : _statusTitle,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _userAccount ?? _formatLastSync(lastSync),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.2),
                              ),
                            ),
                            child: Text(
                              badgeText,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          minHeight: 7,
                          value: isActive
                              ? progress.fraction
                              : (_pendingCount == 0 &&
                                      failedCount == 0 &&
                                      _queueLoaded
                                  ? 1.0
                                  : 0.0),
                          backgroundColor: Colors.white.withValues(alpha: 0.14),
                          valueColor: AlwaysStoppedAnimation<Color>(
                            isActive
                                ? AppColors.sapphireBright
                                : (failedCount > 0
                                    ? AppColors.amber
                                    : AppColors.emeraldBright),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              isActive
                                  ? (progress.currentEntity.isNotEmpty
                                      ? 'Processing: ${progress.currentEntity}'
                                      : 'Synchronizing records...')
                                  : (failedCount > 0
                                      ? '$_pendingCount pending • $failedCount failed item(s) need retry'
                                      : (_pendingCount > 0
                                          ? '$_pendingCount record(s) queued for Cloud upload'
                                          : _formatLastSync(lastSync))),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11.5,
                              ),
                            ),
                          ),
                          if (progress.total > 0)
                            Text(
                              '${progress.completed} / ${progress.total}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          _heroStatPill(
                            'Clients ↑',
                            '${progress.uploadedCustomers}',
                          ),
                          const SizedBox(width: 8),
                          _heroStatPill(
                            'Invoices ↑',
                            '${progress.uploadedInvoices}',
                          ),
                          const SizedBox(width: 8),
                          _heroStatPill(
                            'Payments ↑',
                            '${progress.uploadedPayments}',
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _heroStatPill(String label, String value) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 11),
              ),
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSyncMatrixCard() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final accent = isDark ? AppColors.sapphireBright : primaryObsidian;
    final rowDivider = Divider(height: 1, color: theme.dividerColor.withValues(alpha: 0.5));

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.table_chart_outlined,
                color: accent,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Local vs Cloud Sync Matrix',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: onSurface,
                  ),
                ),
              ),
              Text(
                _pendingMayExceedLimit ? '500+ queued' : '$_pendingCount queued',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Text(
                    'MODULE',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: muted,
                    ),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    'LOCAL',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: muted,
                    ),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    'CLOUD',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: muted,
                    ),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    'PENDING',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: theme.dividerColor),
          _matrixRow(
            icon: Icons.people_outline_rounded,
            label: 'Clients',
            localCount: _localCounts['customers'] ?? 0,
            cloudCount: _cloudCounts['customers'] ?? 0,
            pendingCount: _pendingBreakdown['customers'] ?? 0,
          ),
          rowDivider,
          _matrixRow(
            icon: Icons.receipt_long_outlined,
            label: 'Invoices',
            localCount: _localCounts['invoices'] ?? 0,
            cloudCount: _cloudCounts['invoices'] ?? 0,
            pendingCount: _pendingBreakdown['invoices'] ?? 0,
          ),
          rowDivider,
          _matrixRow(
            icon: Icons.payments_outlined,
            label: 'Payments',
            localCount: _localCounts['payments'] ?? 0,
            cloudCount: _cloudCounts['payments'] ?? 0,
            pendingCount: _pendingBreakdown['payments'] ?? 0,
          ),
          rowDivider,
          _matrixRow(
            icon: Icons.account_balance_wallet_outlined,
            label: 'Expenses',
            localCount: _localCounts['expenses'] ?? 0,
            cloudCount: _cloudCounts['expenses'] ?? 0,
            pendingCount: _pendingBreakdown['expenses'] ?? 0,
          ),
          rowDivider,
          _matrixRow(
            icon: Icons.inventory_2_outlined,
            label: 'Catalog Items',
            localCount: _localCounts['catalog_items'] ?? 0,
            cloudCount: _cloudCounts['catalog_items'] ?? 0,
            pendingCount: _pendingBreakdown['catalog_items'] ?? 0,
          ),
          rowDivider,
          _matrixRow(
            icon: Icons.event_note_outlined,
            label: 'Compliance Filings',
            localCount: _localCounts['compliance_filings'] ?? 0,
            cloudCount: _cloudCounts['compliance_filings'] ?? 0,
            pendingCount: _pendingBreakdown['compliance_filings'] ?? 0,
          ),
          rowDivider,
          _matrixRow(
            icon: Icons.autorenew_rounded,
            label: 'Retainers',
            localCount: _localCounts['recurring_retainers'] ?? 0,
            cloudCount: _cloudCounts['recurring_retainers'] ?? 0,
            pendingCount: _pendingBreakdown['recurring_retainers'] ?? 0,
          ),
          if (_lastSyncError != null && _lastSyncError!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.crimsonSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.crimsonBorder),
              ),
              child: SelectableText(
                'Last sync error: $_lastSyncError',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.crimson,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _matrixRow({
    required IconData icon,
    required String label,
    required int localCount,
    required int cloudCount,
    required int pendingCount,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final accent = isDark ? AppColors.sapphireBright : primaryObsidian;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Row(
              children: [
                Icon(icon, size: 17, color: accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              '$localCount',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: onSurface,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              '$cloudCount',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: onSurface.withValues(alpha: 0.78),
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Align(
              alignment: Alignment.centerRight,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: pendingCount > 0
                      ? AppColors.amberSoft
                      : AppColors.emeraldSoft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: pendingCount > 0
                        ? AppColors.amberBorder
                        : AppColors.emeraldBorder,
                  ),
                ),
                child: Text(
                  pendingCount > 0 ? '$pendingCount ↑' : 'Synced',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: pendingCount > 0
                        ? AppColors.amber
                        : AppColors.emerald,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionBar(bool busy) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final btnBg = isDark ? AppColors.sapphire : primaryObsidian;
    final accent = isDark ? AppColors.sapphireBright : primaryObsidian;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 50,
          child: ElevatedButton.icon(
            onPressed: busy ? null : _syncNow,
            icon: _syncing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.sync_rounded),
            label: Text(
              _syncing ? 'Synchronizing with Cloud...' : 'Sync Now (Push & Pull)',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: btnBg,
              foregroundColor: Colors.white,
              disabledBackgroundColor: const Color(0xFF94A3B8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 46,
          child: OutlinedButton.icon(
            onPressed: busy ? null : _forceReuploadAll,
            icon: const Icon(Icons.cloud_upload_outlined, size: 19),
            label: const Text(
              'Force Re-Upload All Local Data',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: accent,
              side: BorderSide(color: accent),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildQueueInspectorCard(bool busy) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final accent = isDark ? AppColors.sapphireBright : primaryObsidian;
    final failedCount = _pendingBreakdown['failed'] ?? 0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.upload_file_rounded,
                color: accent,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Upload Queue Inspector',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: onSurface,
                  ),
                ),
              ),
              if (failedCount > 0)
                TextButton.icon(
                  onPressed: busy ? null : _retryFailed,
                  icon: const Icon(Icons.replay_rounded, size: 16),
                  label: Text('Retry Failed ($failedCount)'),
                  style: TextButton.styleFrom(
                    foregroundColor: accent,
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (_queuePreview.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.scaffoldBackgroundColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: theme.dividerColor),
              ),
              child: Row(
                children: [
                  Icon(Icons.check_circle_outline_rounded,
                      size: 18, color: accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Upload queue is empty. All local records are synchronized with Cloud.',
                      style: TextStyle(fontSize: 12.5, color: muted),
                    ),
                  ),
                ],
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _queuePreview.length,
              separatorBuilder: (context, index) =>
                  Divider(height: 1, color: theme.dividerColor.withValues(alpha: 0.5)),
              itemBuilder: (context, index) {
                final item = _queuePreview[index];
                final label = item['display_label']?.toString() ?? 'Record';
                final sub = item['secondary_label']?.toString() ?? '';
                final op = (item['operation']?.toString() ?? 'upsert').toUpperCase();
                final attempts = (item['attempts'] as num?)?.toInt() ?? 0;
                final err = item['last_error']?.toString() ?? '';

                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: op == 'DELETE'
                              ? AppColors.crimsonSoft
                              : AppColors.sapphireSoft,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          op == 'DELETE' ? 'DEL' : 'UP',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: op == 'DELETE'
                                ? AppColors.crimson
                                : AppColors.sapphire,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: onSurface,
                              ),
                            ),
                            if (sub.isNotEmpty)
                              Text(
                                sub,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: muted,
                                ),
                              ),
                            if (err.isNotEmpty)
                              Text(
                                'Retry $attempts: $err',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  color: AppColors.crimson,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildActivityFeedCard() {
    return ValueListenableBuilder<List<String>>(
      valueListenable: FirestoreSyncService.instance.activityLogNotifier,
      builder: (context, logs, _) {
        final theme = Theme.of(context);
        final isDark = theme.brightness == Brightness.dark;
        final onSurface = theme.colorScheme.onSurface;
        final muted = onSurface.withValues(alpha: 0.65);
        final accent = isDark ? AppColors.sapphireBright : primaryObsidian;
        return Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: theme.dividerColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.history_rounded, color: accent, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    'Live Upload & Sync Log',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: onSurface,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (logs.isEmpty)
                Text(
                  'Tap "Sync Now" to view real-time Cloud upload & download activity.',
                  style: TextStyle(fontSize: 12, color: muted),
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: logs
                      .take(25)
                      .map(
                        (entry) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            entry,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: onSurface.withValues(alpha: 0.85),
                              height: 1.35,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
            ],
          ),
        );
      },
    );
  }
}
