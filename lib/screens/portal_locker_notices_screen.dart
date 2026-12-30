import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:url_launcher/url_launcher.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';

class PortalLockerNoticesScreen extends StatefulWidget {
  final int initialTab;
  final int? initialCustomerId;
  final String? initialCustomerName;

  const PortalLockerNoticesScreen({
    super.key,
    this.initialTab = 0,
    this.initialCustomerId,
    this.initialCustomerName,
  });

  @override
  State<PortalLockerNoticesScreen> createState() =>
      _PortalLockerNoticesScreenState();
}

class _PortalLockerNoticesScreenState extends State<PortalLockerNoticesScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  final TextEditingController _searchCtrl = TextEditingController();
  String _noticeStatusFilter = 'ALL';
  final Set<int> _revealedIds = <int>{};

  List<Map<String, dynamic>> _credentials = [];
  List<Map<String, dynamic>> _notices = [];
  List<Map<String, dynamic>> _customers = [];

  static const _portalDefaults = <String, String>{
    'INCOME_TAX': 'https://www.incometax.gov.in/iec/foportal/',
    'GST': 'https://services.gst.gov.in/services/login',
    'TRACES': 'https://www.tdscpc.gov.in/app/login.xhtml',
    'MCA': 'https://www.mca.gov.in/',
    'EPFO': 'https://unifiedportal-emp.epfindia.gov.in/epfo/',
    'DSC_PIN': '',
    'OTHER': '',
  };

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1),
    );
    _loadData();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted) _loadData();
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    _tabController.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final db = DatabaseHelper.instance;
      final res = await Future.wait([
        db.getClientCredentials(customerId: widget.initialCustomerId),
        db.getTaxNotices(
          customerId: widget.initialCustomerId,
          statusFilter: _noticeStatusFilter,
        ),
        db.getCustomers(),
      ]);
      if (!mounted) return;
      setState(() {
        _credentials = res[0];
        _notices = res[1];
        _customers = res[2];
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<bool> _verifyBeforeSecretAccess() async {
    try {
      final auth = LocalAuthentication();
      final supported = await auth.isDeviceSupported();
      final canBiometric = await auth.canCheckBiometrics;
      if (supported || canBiometric) {
        final ok = await AppLockGate.runWithoutLock(
          () => auth.authenticate(
            localizedReason: 'Verify identity to view or copy client portal password',
          ),
        );
        return ok;
      }
    } catch (_) {}

    if (!mounted) return false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reveal Portal Password?'),
        content: const Text(
          'Confirm to temporarily reveal or copy this client portal credential.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reveal'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _toggleReveal(int id) async {
    if (_revealedIds.contains(id)) {
      setState(() => _revealedIds.remove(id));
      return;
    }
    final ok = await _verifyBeforeSecretAccess();
    if (ok && mounted) {
      setState(() => _revealedIds.add(id));
    }
  }

  Future<void> _copyPassword(Map<String, dynamic> cred) async {
    final ok = await _verifyBeforeSecretAccess();
    if (!ok || !mounted) return;
    final secret = DatabaseHelper.revealSecret(
      (cred['password_secret'] ?? '').toString(),
    );
    await Clipboard.setData(ClipboardData(text: secret));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Portal password copied to clipboard.'),
        backgroundColor: AppColors.emerald,
      ),
    );
  }

  Future<void> _openCredentialDialog([Map<String, dynamic>? existing]) async {
    if (_customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add a client first.')),
      );
      return;
    }
    int custId = (existing?['customer_id'] as num?)?.toInt() ??
        widget.initialCustomerId ??
        (_customers.first['id'] as num).toInt();
    String portal = (existing?['portal_name'] ?? 'INCOME_TAX').toString();
    final idCtrl = TextEditingController(
      text: (existing?['login_id'] ?? '').toString(),
    );
    final passCtrl = TextEditingController(
      text: existing != null
          ? DatabaseHelper.revealSecret(
              (existing['password_secret'] ?? '').toString(),
            )
          : '',
    );
    final urlCtrl = TextEditingController(
      text: (existing?['portal_url']?.toString().trim().isNotEmpty == true)
          ? existing!['portal_url'].toString()
          : (_portalDefaults[portal] ?? ''),
    );
    final hintCtrl = TextEditingController(
      text: (existing?['recovery_hint'] ?? '').toString(),
    );
    final notesCtrl = TextEditingController(
      text: (existing?['notes'] ?? '').toString(),
    );

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(
              existing == null ? 'Save Portal Credential' : 'Edit Credential',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: _customers.any((c) => c['id'] == custId)
                        ? custId
                        : null,
                    decoration: const InputDecoration(labelText: 'Client *'),
                    items: _customers.map((c) {
                      final cid = (c['id'] as num).toInt();
                      final label = (c['business_name']?.toString().trim().isNotEmpty == true
                              ? c['business_name']
                              : c['name'])
                          .toString();
                      return DropdownMenuItem(
                        value: cid,
                        child: Text(label, overflow: TextOverflow.ellipsis),
                      );
                    }).toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => custId = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _portalDefaults.containsKey(portal)
                        ? portal
                        : 'OTHER',
                    decoration: const InputDecoration(labelText: 'Govt Portal'),
                    items: _portalDefaults.keys
                        .map((k) => DropdownMenuItem(value: k, child: Text(k)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        setDlg(() {
                          portal = v;
                          urlCtrl.text = _portalDefaults[v] ?? '';
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: idCtrl,
                    decoration: const InputDecoration(
                      labelText: 'User ID / PAN / GSTIN / Token *',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: passCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Password / DSC PIN *',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: urlCtrl,
                    decoration: const InputDecoration(labelText: 'Portal URL'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: hintCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Security Hint / Recovery Mobile',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(labelText: 'Notes'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () {
                  if (idCtrl.text.trim().isEmpty || passCtrl.text.trim().isEmpty) {
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save Securely'),
              ),
            ],
          ),
        ),
      );

      if (ok == true) {
        await DatabaseHelper.instance.saveClientCredential({
          if (existing?['id'] != null) 'id': existing!['id'],
          'customer_id': custId,
          'portal_name': portal,
          'login_id': idCtrl.text.trim(),
          'password_secret': passCtrl.text.trim(),
          'portal_url': urlCtrl.text.trim(),
          'recovery_hint': hintCtrl.text.trim(),
          'notes': notesCtrl.text.trim(),
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        idCtrl.dispose();
        passCtrl.dispose();
        urlCtrl.dispose();
        hintCtrl.dispose();
        notesCtrl.dispose();
      });
    }
  }

  Future<void> _openNoticeDialog([Map<String, dynamic>? existing]) async {
    if (_customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add a client first.')),
      );
      return;
    }
    int custId = (existing?['customer_id'] as num?)?.toInt() ??
        widget.initialCustomerId ??
        (_customers.first['id'] as num).toInt();
    String authority =
        (existing?['authority'] ?? 'INCOME_TAX').toString().toUpperCase();
    if (!const {'INCOME_TAX', 'GST', 'TDS', 'ROC'}.contains(authority)) {
      authority = 'INCOME_TAX';
    }
    String status =
        (existing?['status'] ?? 'RECEIVED').toString().toUpperCase();
    if (!const {'RECEIVED', 'DRAFTING', 'REPLIED', 'CLOSED'}
        .contains(status)) {
      status = 'RECEIVED';
    }
    final secCtrl = TextEditingController(
      text: (existing?['section_code'] ?? '').toString(),
    );
    final dinCtrl = TextEditingController(
      text: (existing?['din_number'] ?? '').toString(),
    );
    final demandCtrl = TextEditingController(
      text: existing != null
          ? ((existing['demand_amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(0)
          : '0',
    );
    final noticeDateCtrl = TextEditingController(
      text: (existing?['notice_date']?.toString().trim().isNotEmpty == true)
          ? existing!['notice_date'].toString()
          : DateTime.now().toIso8601String().split('T').first,
    );
    final dueDateCtrl = TextEditingController(
      text: (existing?['due_date']?.toString().trim().isNotEmpty == true)
          ? existing!['due_date'].toString()
          : DateTime.now().add(const Duration(days: 15)).toIso8601String().split('T').first,
    );
    final notesCtrl = TextEditingController(
      text: (existing?['notes'] ?? '').toString(),
    );

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(
              existing == null ? 'Log Tax Notice / Scrutiny' : 'Update Notice',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: _customers.any((c) => c['id'] == custId)
                        ? custId
                        : null,
                    decoration: const InputDecoration(labelText: 'Client *'),
                    items: _customers.map((c) {
                      final cid = (c['id'] as num).toInt();
                      final label = (c['business_name']?.toString().trim().isNotEmpty == true
                              ? c['business_name']
                              : c['name'])
                          .toString();
                      return DropdownMenuItem(
                        value: cid,
                        child: Text(label, overflow: TextOverflow.ellipsis),
                      );
                    }).toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => custId = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: authority,
                          decoration: const InputDecoration(labelText: 'Authority'),
                          items: const ['INCOME_TAX', 'GST', 'TDS', 'ROC']
                              .map((a) => DropdownMenuItem(value: a, child: Text(a)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setDlg(() => authority = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: status,
                          decoration: const InputDecoration(labelText: 'Status'),
                          items: const ['RECEIVED', 'DRAFTING', 'REPLIED', 'CLOSED']
                              .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setDlg(() => status = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: secCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Notice Section / Type *',
                      hintText: 'e.g. u/s 143(1) / ASMT-10 / DRC-01',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: dinCtrl,
                          decoration: const InputDecoration(labelText: 'DIN / Ref No.'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: demandCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Demand (₹)'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: noticeDateCtrl,
                          decoration: const InputDecoration(labelText: 'Notice Date'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: dueDateCtrl,
                          decoration: const InputDecoration(labelText: 'Reply Due Date'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Action / Remarks'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () {
                  if (secCtrl.text.trim().isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save Notice'),
              ),
            ],
          ),
        ),
      );
      if (ok == true) {
        await DatabaseHelper.instance.saveTaxNotice({
          if (existing?['id'] != null) 'id': existing!['id'],
          'customer_id': custId,
          'authority': authority,
          'section_code': secCtrl.text.trim(),
          'din_number': dinCtrl.text.trim(),
          'notice_date': noticeDateCtrl.text.trim(),
          'due_date': dueDateCtrl.text.trim(),
          'demand_amount': double.tryParse(demandCtrl.text.trim()) ?? 0.0,
          'status': status,
          'notes': notesCtrl.text.trim(),
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        secCtrl.dispose();
        dinCtrl.dispose();
        demandCtrl.dispose();
        noticeDateCtrl.dispose();
        dueDateCtrl.dispose();
        notesCtrl.dispose();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Text(
          widget.initialCustomerName != null
              ? '${widget.initialCustomerName} • Portals & Notices'
              : AppStrings.t('Portal Locker & Tax Notices', 'போர்ட்டல் & நோட்டீஸ்'),
        ),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: Colors.white,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          tabs: [
            Tab(text: 'Portal Passwords (${_credentials.length})'),
            Tab(text: 'IT / GST Notices (${_notices.length})'),
          ],
        ),
      ),
      floatingActionButton: AnimatedBuilder(
        animation: _tabController,
        builder: (_, _) => FloatingActionButton.extended(
          backgroundColor:
              isDark ? AppColors.sapphireBright : AppColors.obsidian,
          foregroundColor: Colors.white,
          onPressed: () => _tabController.index == 0
              ? _openCredentialDialog()
              : _openNoticeDialog(),
          icon: const Icon(Icons.add_rounded),
          label: Text(
            _tabController.index == 0 ? 'Add Portal Login' : 'Log Tax Notice',
          ),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildCredentialsTab(),
                _buildNoticesTab(),
              ],
            ),
    );
  }

  Widget _buildCredentialsTab() {
    final q = _searchCtrl.text.trim().toLowerCase();
    final visible = q.isEmpty
        ? _credentials
        : _credentials.where((c) {
            return (c['customer_name'] ?? '').toString().toLowerCase().contains(q) ||
                (c['portal_name'] ?? '').toString().toLowerCase().contains(q) ||
                (c['login_id'] ?? '').toString().toLowerCase().contains(q);
          }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: TextField(
            controller: _searchCtrl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Search client, portal or login ID...',
              prefixIcon: Icon(Icons.search_rounded),
            ),
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: Text(
                    'No portal logins stored yet. Save Income Tax, GST, TRACES or DSC PIN securely.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withValues(alpha: 0.68),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 90),
                  itemCount: visible.length,
                  itemBuilder: (_, i) {
                    final cred = visible[i];
                    final id = (cred['id'] as num).toInt();
                    final revealed = _revealedIds.contains(id);
                    final plainPass = DatabaseHelper.revealSecret(
                      (cred['password_secret'] ?? '').toString(),
                    );
                    final url = (cred['portal_url'] ?? '').toString().trim();

                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    '${cred['customer_name'] ?? 'Client'} • ${cred['portal_name']}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                                if (url.isNotEmpty)
                                  IconButton(
                                    tooltip: 'Open Portal Website',
                                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                                    onPressed: () async {
                                      final normalized = url.contains('://')
                                          ? url
                                          : 'https://$url';
                                      final u = Uri.tryParse(normalized);
                                      if (u == null) return;
                                      try {
                                        final ok =
                                            await AppLockGate.runWithoutLock(
                                          () => launchUrl(
                                            u,
                                            mode:
                                                LaunchMode.externalApplication,
                                          ),
                                        );
                                        if (!ok && mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                'Could not open $normalized',
                                              ),
                                            ),
                                          );
                                        }
                                      } catch (e) {
                                        if (!mounted) return;
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              'Failed to open link: $e',
                                            ),
                                          ),
                                        );
                                      }
                                    },
                                  ),
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                  onPressed: () => _openCredentialDialog(cred),
                                ),
                              ],
                            ),
                            Text(
                              'Login ID: ${cred['login_id']}',
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Secret: ${revealed ? plainPass : '••••••••••••'}',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurface
                                    .withValues(alpha: 0.68),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              children: [
                                ActionChip(
                                  label: const Text('Copy ID', style: TextStyle(fontSize: 11)),
                                  onPressed: () {
                                    Clipboard.setData(
                                      ClipboardData(text: (cred['login_id'] ?? '').toString()),
                                    );
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Login ID copied')),
                                    );
                                  },
                                ),
                                ActionChip(
                                  label: Text(
                                    revealed ? 'Hide' : 'Reveal',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  onPressed: () => _toggleReveal(id),
                                ),
                                ActionChip(
                                  backgroundColor:
                                      (Theme.of(context).brightness ==
                                                  Brightness.dark
                                              ? AppColors.sapphireBright
                                              : AppColors.sapphire)
                                          .withValues(alpha: 0.14),
                                  label: Text(
                                    'Copy Password',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Theme.of(context).brightness ==
                                              Brightness.dark
                                          ? AppColors.sapphireBright
                                          : AppColors.sapphire,
                                    ),
                                  ),
                                  onPressed: () => _copyPassword(cred),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildNoticesTab() {
    const stages = ['RECEIVED', 'DRAFTING', 'REPLIED', 'CLOSED'];
    final today = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: ['ALL', ...stages].map((st) {
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(st),
                  selected: _noticeStatusFilter == st,
                  onSelected: (_) {
                    _noticeStatusFilter = st;
                    _loadData();
                  },
                ),
              );
            }).toList(),
          ),
        ),
        Expanded(
          child: _notices.isEmpty
              ? Center(
                  child: Text(
                    'No Income Tax or GST scrutiny notices logged.',
                    style: TextStyle(
                      color: Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withValues(alpha: 0.68),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 90),
                  itemCount: _notices.length,
                  itemBuilder: (_, i) {
                    final n = _notices[i];
                    final status = (n['status'] ?? 'RECEIVED').toString().toUpperCase();
                    final demand = (n['demand_amount'] as num?)?.toDouble() ?? 0.0;
                    final dueDt = FinancialYear.parseDate(n['due_date']);
                    final daysLeft = dueDt != null
                        ? DateTime(dueDt.year, dueDt.month, dueDt.day)
                            .difference(today)
                            .inDays
                        : 999;
                    final urgent = status != 'CLOSED' && status != 'REPLIED' && daysLeft <= 7;
                    final nextStage = stages[(stages.indexOf(status) + 1) % stages.length];

                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        onTap: () => _openNoticeDialog(n),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${n['customer_name']} • ${n['authority']} ${n['section_code']}',
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                              ),
                            ),
                            if (urgent)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AppColors.crimsonSoft,
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  daysLeft < 0 ? 'OVERDUE' : 'DUE ${daysLeft}D',
                                  style: const TextStyle(
                                    color: AppColors.crimson,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        subtitle: Text(
                          'Due: ${n['due_date']}'
                          '${(n['din_number'] ?? '').toString().isNotEmpty ? ' • DIN: ${n['din_number']}' : ''}'
                          '${demand > 0 ? ' • Demand ₹${demand.toStringAsFixed(0)}' : ''}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        trailing: ActionChip(
                          label: Text(status, style: const TextStyle(fontSize: 10.5)),
                          onPressed: () async {
                            final id = (n['id'] as num?)?.toInt();
                            if (id == null) return;
                            await DatabaseHelper.instance.saveTaxNotice({
                              'id': id,
                              'status': nextStage,
                            });
                            FirestoreSyncService.instance.triggerBackgroundSync();
                            _loadData();
                          },
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
