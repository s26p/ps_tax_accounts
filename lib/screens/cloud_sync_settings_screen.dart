import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';

class CloudSyncSettingsScreen extends StatefulWidget {
  const CloudSyncSettingsScreen({super.key});

  @override
  State<CloudSyncSettingsScreen> createState() =>
      _CloudSyncSettingsScreenState();
}

class _CloudSyncSettingsScreenState extends State<CloudSyncSettingsScreen> {
  static const Color primaryRed = Color(0xFF0F172A);
  static const Color darkBlack = Color(0xFF0F172A);
  static const Color background = Color(0xFFF8FAFC);

  bool _checking = false;
  bool _syncing = false;
  bool _connected = false;
  bool _queueLoaded = false;

  int _pendingCount = 0;
  bool _pendingMayExceedLimit = false;
  Map<String, int> _localCounts = const {'customers': 0, 'invoices': 0, 'payments': 0};
  Map<String, int> _cloudCounts = const {'customers': 0, 'invoices': 0, 'payments': 0};
  String? _lastSyncError;

  String _statusTitle = 'Checking...';
  String _statusMessage = 'Connecting to Cloud Firestore...';
  String? _userAccount;

  @override
  void initState() {
    super.initState();
    _refreshStatus();
  }

  Future<void> _loadPendingQueue() async {
    try {
      final queue =
          await DatabaseHelper.instance.getPendingSyncQueue(limit: 500);
      final localCounts =
          await DatabaseHelper.instance.getSyncDiagnosticsCounts();

      if (!mounted) return;

      setState(() {
        _queueLoaded = true;
        _pendingCount = queue.length;
        _pendingMayExceedLimit = queue.length == 500;
        _localCounts = localCounts;
        _cloudCounts = Map<String, int>.from(
          FirestoreSyncService.instance.lastCloudCountsNotifier.value,
        );
        _lastSyncError = FirestoreSyncService.instance.lastErrorNotifier.value;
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

    await _loadPendingQueue();

    final user = FirebaseAuth.instance.currentUser;
    final isAuth = user != null;

    if (!mounted) return;

    setState(() {
      _connected = isAuth;
      _userAccount = user?.email ?? user?.phoneNumber ?? user?.uid;
      _statusTitle = isAuth ? 'Connected (Online)' : 'Not Signed In';
      _statusMessage = isAuth
          ? 'Real-time multi-device cloud synchronization is active.'
          : 'Please sign in to enable real-time cloud synchronization.';
      _checking = false;
    });
  }

  Future<void> _syncNow() async {
    if (_checking || _syncing) return;

    setState(() {
      _syncing = true;
    });

    try {
      await FirestoreSyncService.instance.syncAll();
      await _loadPendingQueue();

      if (!mounted) return;

      final syncErr = FirestoreSyncService.instance.lastErrorNotifier.value;
      if (syncErr != null && syncErr.isNotEmpty) {
        setState(() {
          _connected = FirebaseAuth.instance.currentUser != null;
          _statusTitle = 'Sync Incomplete';
          _statusMessage = syncErr;
        });

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Sync notice: $syncErr'),
            backgroundColor: const Color(0xFF334155),
            duration: const Duration(seconds: 4),
          ),
        );
        return;
      }

      setState(() {
        _connected = true;
        _statusTitle = 'Connected (Online)';
        _statusMessage = 'All records successfully synchronized with the cloud.';
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Online Cloud Sync Complete! All data is updated across devices.',
          ),
          backgroundColor: Color(0xFF0F172A),
          duration: Duration(seconds: 4),
        ),
      );
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _statusTitle = 'Sync Failed';
        _statusMessage = error.toString();
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Sync failed: $error'),
          backgroundColor: const Color(0xFF334155),
        ),
      );

      await _loadPendingQueue();
    } finally {
      if (mounted) {
        setState(() {
          _syncing = false;
        });
      }
    }
  }

  Widget _informationCard({
    required IconData icon,
    required String title,
    required String value,
    required String subtitle,
    Color? iconColor,
  }) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: (iconColor ?? primaryRed).withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              icon,
              color: iconColor ?? primaryRed,
              size: 24,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.black54,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  value,
                  style: const TextStyle(
                    color: darkBlack,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Colors.black54,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = _checking || _syncing;

    final statusColor = _connected
        ? const Color(0xFF0F172A)
        : const Color(0xFF475569);

    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        title: const Text(
          'Online Cloud Sync',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: Colors.white,
        foregroundColor: darkBlack,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Refresh status',
            onPressed: busy ? null : _refreshStatus,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              margin: const EdgeInsets.only(bottom: 18),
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
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: const Color(0xFF334155)),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.cloud_sync_rounded,
                    color: Colors.white,
                    size: 32,
                  ),
                  SizedBox(height: 12),
                  Text(
                    'PS Tax Consultancy',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  SizedBox(height: 5),
                  Text(
                    'Live Multi-Device Cloud Synchronization',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),

            _informationCard(
              icon: Icons.cloud_done_outlined,
              title: 'Live Cloud Status',
              value: _checking ? 'Checking...' : _statusTitle,
              subtitle: _statusMessage,
              iconColor: statusColor,
            ),

            if (_userAccount != null)
              _informationCard(
                icon: Icons.account_circle_outlined,
                title: 'Signed-in Account',
                value: _userAccount!,
                subtitle: 'Data is synchronized securely under your organization.',
                iconColor: const Color(0xFF0F172A),
              ),

            _informationCard(
              icon: Icons.pending_actions_rounded,
              title: 'Pending Upload Queue',
              value: !_queueLoaded
                  ? 'Loading...'
                  : (_pendingMayExceedLimit
                      ? '500+'
                      : '$_pendingCount'),
              subtitle: _queueLoaded
                  ? (_pendingCount == 0
                      ? 'All local records are synchronized with cloud.'
                      : '$_pendingCount record(s) pending cloud upload.')
                  : 'Reading local sync queue...',
              iconColor: const Color(0xFF0F172A),
            ),

            _informationCard(
              icon: Icons.dataset_outlined,
              title: 'Local vs Cloud Records',
              value:
                  'C: ${_localCounts['customers'] ?? 0}  •  I: ${_localCounts['invoices'] ?? 0}  •  P: ${_localCounts['payments'] ?? 0}',
              subtitle: _lastSyncError != null && _lastSyncError!.isNotEmpty
                  ? 'Last sync error: $_lastSyncError'
                  : 'Last cloud pull — Customers: ${_cloudCounts['customers'] ?? 0}, Invoices: ${_cloudCounts['invoices'] ?? 0}, Payments: ${_cloudCounts['payments'] ?? 0}',
              iconColor: const Color(0xFF1E293B),
            ),

            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: const Color(0xFFE2E8F0),
                ),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline_rounded,
                        color: Color(0xFF0F172A),
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Multi-User Sync Active',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Whenever someone updates customer, invoice, or payment information on one device, all other connected devices update automatically in real-time. Offline changes are automatically synced when internet reconnects.',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: Color(0xFF334155),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 20),

            SizedBox(
              height: 52,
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
                  _syncing ? 'Synchronizing...' : 'Sync Now (Push & Pull)',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: primaryRed,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: Colors.grey,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),

            const SizedBox(height: 12),

            SizedBox(
              height: 48,
              child: OutlinedButton.icon(
                onPressed: busy ? null : _refreshStatus,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Refresh Status'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: darkBlack,
                  side: const BorderSide(color: darkBlack),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),

            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}
