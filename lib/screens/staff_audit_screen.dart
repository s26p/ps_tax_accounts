import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../services/csv_export_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';

class StaffAuditScreen extends StatefulWidget {
  final int initialTab;

  const StaffAuditScreen({super.key, this.initialTab = 0});

  @override
  State<StaffAuditScreen> createState() => _StaffAuditScreenState();
}

class _StaffAuditScreenState extends State<StaffAuditScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  String _activeStaff = 'Admin / Proprietor';
  List<Map<String, dynamic>> _staff = [];
  List<Map<String, dynamic>> _logs = [];
  String _entityFilter = 'all';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1),
    );
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final active = await DatabaseHelper.instance.getActiveStaffName();
      final staff = await DatabaseHelper.instance.getStaffMembers();
      final logs = await DatabaseHelper.instance.getAuditLogs(
        entityType: _entityFilter,
        limit: 300,
      );
      if (!mounted) return;
      setState(() {
        _activeStaff = active;
        _staff = staff;
        _logs = logs;
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _switchOperator(Map<String, dynamic> member) async {
    final name = (member['name'] ?? 'Staff').toString();
    final role = (member['role'] ?? 'STAFF').toString();
    final pin = (member['pin_code'] ?? '').toString().trim();

    if (pin.isNotEmpty) {
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(AppStrings.t('Verify Operator PIN', 'பணியாளர் PIN சரிபார்ப்பு')),
          content: TextField(
            controller: ctrl,
            obscureText: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            decoration: InputDecoration(
              labelText: AppStrings.t('Enter PIN for $name', '$name க்கான PIN உள்ளிடவும்'),
              border: const OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(AppStrings.t('Cancel', 'ரத்து')),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim() == pin),
              child: Text(AppStrings.t('Switch', 'மாற்று')),
            ),
          ],
        ),
      );
      if (ok != true) {
        if (mounted && ok == false) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(AppStrings.t('Incorrect operator PIN', 'தவறான பணியாளர் PIN')),
              backgroundColor: AppColors.crimson,
            ),
          );
        }
        return;
      }
    }

    await DatabaseHelper.instance.setActiveStaffName(name, role: role);
    await _loadData();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppStrings.t(
          'Active operator switched to $name ($role)',
          'செயல் பணியாளர் $name ($role) ஆக மாற்றப்பட்டார்',
        )),
        backgroundColor: AppColors.obsidian,
      ),
    );
  }

  Future<void> _openStaffDialog([Map<String, dynamic>? existing]) async {
    final nameCtrl =
        TextEditingController(text: existing?['name']?.toString() ?? '');
    final pinCtrl =
        TextEditingController(text: existing?['pin_code']?.toString() ?? '');
    String role = (existing?['role'] ?? 'STAFF').toString().toUpperCase();
    if (!['OWNER', 'ACCOUNTANT', 'STAFF'].contains(role)) {
      role = 'STAFF';
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(existing == null
              ? AppStrings.t('Add Staff Operator', 'புதிய பணியாளர் சேர்க்க')
              : AppStrings.t('Edit Staff Operator', 'பணியாளர் விவரம் திருத்த')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: AppStrings.t('Operator Name *', 'பணியாளர் பெயர் *'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: role,
                  decoration: InputDecoration(
                    labelText: AppStrings.t('Role', 'பதவி / பொறுப்பு'),
                    border: const OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'OWNER', child: Text('OWNER (Full Access)')),
                    DropdownMenuItem(
                        value: 'ACCOUNTANT', child: Text('ACCOUNTANT (Billing & Tax)')),
                    DropdownMenuItem(value: 'STAFF', child: Text('STAFF (Data Entry)')),
                  ],
                  onChanged: (v) {
                    if (v != null) setDlg(() => role = v);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pinCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: AppStrings.t(
                      'Optional Switch PIN (4-6 digits)',
                      'விருப்ப PIN (4-6 இலக்கம்)',
                    ),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(AppStrings.t('Cancel', 'ரத்து')),
            ),
            ElevatedButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: Text(AppStrings.t('Save', 'சேமி')),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      await DatabaseHelper.instance.saveStaffMember({
        if (existing?['id'] != null) 'id': existing!['id'],
        'name': nameCtrl.text.trim(),
        'role': role,
        'pin_code': pinCtrl.text.trim(),
        'is_active': 1,
      });
      await DatabaseHelper.instance.logAuditAction(
        action: existing == null ? 'CREATE' : 'UPDATE',
        entityType: 'staff',
        summary: '${existing == null ? 'Added' : 'Updated'} staff operator ${nameCtrl.text.trim()} ($role)',
      );
      await _loadData();
    }
  }

  String _stampNow() {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${n.year}${two(n.month)}${two(n.day)}_${two(n.hour)}${two(n.minute)}';
  }

  String _formatDateTime(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final h12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    final min = dt.minute.toString().padLeft(2, '0');
    return '${dt.day.toString().padLeft(2, '0')} ${months[dt.month - 1]} ${dt.year % 100}, $h12:$min $ampm';
  }

  Future<void> _exportLogs({required bool share}) async {
    if (_logs.isEmpty) return;
    final csv = CsvExportService.buildAuditLogsCsv(_logs);
    final stamp = _stampNow();
    await CsvExportService.saveOrShareCsv(
      context: context,
      fileName: 'PSTC_Audit_Log_$stamp.csv',
      csvContent: csv,
      share: share,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: AppColors.obsidian,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t('Staff Roles & Audit Log', 'பணியாளர்கள் & செயல் பதிவேடு'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            Text(
              AppStrings.t(
                'Active Operator: $_activeStaff',
                'தற்போதைய பணியாளர்: $_activeStaff',
              ),
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: AppStrings.t('Export Audit CSV', 'CSV ஏற்றுமதி'),
            icon: const Icon(Icons.download_rounded),
            onPressed: _logs.isEmpty ? null : () => _exportLogs(share: false),
          ),
          IconButton(
            tooltip: AppStrings.t('Share Audit CSV', 'CSV பகிர்'),
            icon: const Icon(Icons.share_rounded),
            onPressed: _logs.isEmpty ? null : () => _exportLogs(share: true),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppColors.obsidian,
          unselectedLabelColor: AppColors.textMuted,
          indicatorColor: AppColors.obsidian,
          tabs: [
            Tab(text: AppStrings.t('Operators & Switcher', 'பணியாளர்கள்')),
            Tab(text: AppStrings.t('Audit Activity (${_logs.length})', 'செயல் பதிவு (${_logs.length})')),
          ],
        ),
      ),
      floatingActionButton: AnimatedBuilder(
        animation: _tabController,
        builder: (_, _) => _tabController.index == 0
            ? FloatingActionButton.extended(
                backgroundColor: AppColors.obsidian,
                foregroundColor: Colors.white,
                onPressed: () => _openStaffDialog(),
                icon: const Icon(Icons.person_add_alt_1_rounded),
                label: Text(AppStrings.t('Add Staff', 'பணியாளர் சேர்')),
              )
            : const SizedBox.shrink(),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildStaffTab(),
                _buildLogsTab(),
              ],
            ),
    );
  }

  Widget _buildStaffTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.obsidian,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              const Icon(Icons.badge_rounded, color: AppColors.champagneGold, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppStrings.t('Current Active Operator', 'தற்போதைய செயல் பணியாளர்'),
                      style: const TextStyle(color: Colors.white70, fontSize: 11),
                    ),
                    Text(
                      _activeStaff,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        ..._staff.map((m) {
          final id = (m['id'] as num?)?.toInt() ?? 0;
          final name = (m['name'] ?? '').toString();
          final role = (m['role'] ?? 'STAFF').toString();
          final hasPin = (m['pin_code'] ?? '').toString().trim().isNotEmpty;
          final isCurrent = name.toLowerCase() == _activeStaff.toLowerCase();

          return Card(
            elevation: 0,
            margin: const EdgeInsets.only(bottom: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: isCurrent ? AppColors.emerald : AppColors.border,
                width: isCurrent ? 1.5 : 1,
              ),
            ),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              leading: CircleAvatar(
                backgroundColor:
                    isCurrent ? AppColors.emeraldSoft : const Color(0xFFF1F5F9),
                child: Icon(
                  role == 'OWNER' ? Icons.verified_user_rounded : Icons.person_rounded,
                  color: isCurrent ? AppColors.emerald : AppColors.obsidian,
                ),
              ),
              title: Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (isCurrent)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.emeraldSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        AppStrings.t('ACTIVE', 'செயலில்'),
                        style: const TextStyle(
                          color: AppColors.emerald,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                ],
              ),
              subtitle: Text(
                '$role${hasPin ? ' • PIN Protected' : ''}',
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!isCurrent)
                    TextButton(
                      onPressed: () => _switchOperator(m),
                      child: Text(AppStrings.t('Switch', 'மாற்று')),
                    ),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 20),
                    onPressed: () => _openStaffDialog(m),
                  ),
                  if (_staff.length > 1)
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded,
                          size: 20, color: AppColors.crimson),
                      onPressed: () async {
                        await DatabaseHelper.instance.deleteStaffMember(id);
                        await _loadData();
                      },
                    ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildLogsTab() {
    const filters = [
      ('all', 'All'),
      ('invoice', 'Invoices'),
      ('payment', 'Payments'),
      ('expense', 'Expenses'),
      ('firm', 'Firms'),
      ('staff', 'Staff'),
      ('backup', 'Backups'),
    ];
    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: filters.map((f) {
              final selected = _entityFilter == f.$1;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(f.$2),
                  selected: selected,
                  onSelected: (_) {
                    _entityFilter = f.$1;
                    _loadData();
                  },
                ),
              );
            }).toList(),
          ),
        ),
        Expanded(
          child: _logs.isEmpty
              ? Center(
                  child: Text(
                    AppStrings.t('No audit logs recorded yet.', 'செயல் பதிவுகள் இல்லை.'),
                    style: const TextStyle(color: AppColors.textMuted),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
                  itemCount: _logs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (_, idx) {
                    final log = _logs[idx];
                    final action = (log['action'] ?? '').toString();
                    final summary = (log['summary'] ?? '').toString();
                    final staff = (log['staff_name'] ?? 'System').toString();
                    final dt = DateTime.tryParse(log['created_at']?.toString() ?? '')
                        ?.toLocal();
                    final dtLabel = dt != null ? _formatDateTime(dt) : '';
                    final isDelete = action == 'DELETE';
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: isDelete
                                  ? const Color(0xFFFEE2E2)
                                  : const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              action,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: isDelete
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
                                  summary,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '$staff • $dtLabel',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppColors.textMuted,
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
        ),
      ],
    );
  }
}
