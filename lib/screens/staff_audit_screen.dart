import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../services/csv_export_service.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import 'staff_payroll_screen.dart';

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
  List<Map<String, dynamic>> _tasks = [];
  List<Map<String, dynamic>> _customers = [];
  List<Map<String, dynamic>> _scorecard = [];
  String _entityFilter = 'all';
  String _taskStatusFilter = 'ALL';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 3),
    );
    _loadData();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted) {
      _loadData();
    }
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final db = DatabaseHelper.instance;
      final results = await Future.wait([
        db.getActiveStaffName(),
        db.getStaffMembers(),
        db.getAuditLogs(
          entityType: _entityFilter,
          limit: 300,
        ),
        db.getStaffTasks(statusFilter: _taskStatusFilter),
        db.getCustomers(),
        db.getStaffPerformanceScorecard(fyLabel: FinancialYear.current),
      ]);
      if (!mounted) return;
      setState(() {
        _activeStaff = results[0] as String;
        _staff = results[1] as List<Map<String, dynamic>>;
        _logs = results[2] as List<Map<String, dynamic>>;
        _tasks = results[3] as List<Map<String, dynamic>>;
        _customers = results[4] as List<Map<String, dynamic>>;
        _scorecard = results[5] as List<Map<String, dynamic>>;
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
      final bool? ok;
      try {
        ok = await showDialog<bool>(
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
      } finally {
        ctrl.dispose();
      }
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
    final canEdit = await DatabaseHelper.instance.canActiveStaffEditSettings();
    if (!canEdit) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Only Administrator / Partner can modify staff operators or PINs.'),
            backgroundColor: AppColors.crimson,
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    final nameCtrl =
        TextEditingController(text: existing?['name']?.toString() ?? '');
    final pinCtrl =
        TextEditingController(text: existing?['pin_code']?.toString() ?? '');
    String role = (existing?['role'] ?? 'STAFF').toString().toUpperCase();
    if (!['OWNER', 'ACCOUNTANT', 'STAFF'].contains(role)) {
      role = 'STAFF';
    }
    bool canDelete = existing != null
        ? ((existing['can_delete'] as num?)?.toInt() ?? 1) == 1
        : role != 'STAFF';
    bool canViewProfit = existing != null
        ? ((existing['can_view_profit'] as num?)?.toInt() ?? 1) == 1
        : role != 'STAFF';
    bool canEditSettings = existing != null
        ? ((existing['can_edit_settings'] as num?)?.toInt() ?? 1) == 1
        : role == 'OWNER';

    try {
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
                      if (v != null) {
                        setDlg(() {
                          role = v;
                          if (role == 'OWNER') {
                            canDelete = true;
                            canViewProfit = true;
                            canEditSettings = true;
                          }
                        });
                      }
                    },
                  ),
                  if (role != 'OWNER') ...[
                    const SizedBox(height: 8),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Allow Delete Records', style: TextStyle(fontSize: 13)),
                      value: canDelete,
                      onChanged: (v) => setDlg(() => canDelete = v),
                    ),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Allow View Profit & Loss', style: TextStyle(fontSize: 13)),
                      value: canViewProfit,
                      onChanged: (v) => setDlg(() => canViewProfit = v),
                    ),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Allow Edit Settings', style: TextStyle(fontSize: 13)),
                      value: canEditSettings,
                      onChanged: (v) => setDlg(() => canEditSettings = v),
                    ),
                  ],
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
          'can_delete': role == 'OWNER' || canDelete ? 1 : 0,
          'can_view_profit': role == 'OWNER' || canViewProfit ? 1 : 0,
          'can_edit_settings': role == 'OWNER' || canEditSettings ? 1 : 0,
        });
        await DatabaseHelper.instance.logAuditAction(
          action: existing == null ? 'CREATE' : 'UPDATE',
          entityType: 'staff',
          summary: '${existing == null ? 'Added' : 'Updated'} staff operator ${nameCtrl.text.trim()} ($role)',
        );
        await _loadData();
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        nameCtrl.dispose();
        pinCtrl.dispose();
      });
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
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: theme.cardColor,
        foregroundColor: onSurface,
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
              style: TextStyle(
                fontSize: 11,
                color: onSurface.withValues(alpha: 0.65),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: AppStrings.t(
              'Attendance, Commission & Payslips',
              'வருகை, கமிஷன் & சம்பள ரசீது',
            ),
            icon: const Icon(Icons.payments_outlined),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const StaffPayrollScreen()),
              ).then((_) {
                if (mounted) _loadData();
              });
            },
          ),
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
          labelColor: onSurface,
          unselectedLabelColor: onSurface.withValues(alpha: 0.55),
          indicatorColor: AppColors.sapphire,
          isScrollable: true,
          tabs: [
            Tab(text: AppStrings.t('Operators (${_staff.length})', 'பணியாளர்கள் (${_staff.length})')),
            Tab(text: AppStrings.t('Task Board (${_tasks.length})', 'பணிப் பலகை (${_tasks.length})')),
            Tab(text: AppStrings.t('Scorecard', 'பணி அறிக்கை')),
            Tab(text: AppStrings.t('Audit Log (${_logs.length})', 'செயல் பதிவு (${_logs.length})')),
          ],
        ),
      ),
      floatingActionButton: AnimatedBuilder(
        animation: _tabController,
        builder: (_, _) {
          if (_tabController.index == 0) {
            return FloatingActionButton.extended(
              backgroundColor: theme.brightness == Brightness.dark
                  ? AppColors.sapphireBright
                  : AppColors.obsidian,
              foregroundColor: Colors.white,
              onPressed: () => _openStaffDialog(),
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: Text(AppStrings.t('Add Staff', 'பணியாளர் சேர்')),
            );
          }
          if (_tabController.index == 1) {
            return FloatingActionButton.extended(
              backgroundColor: theme.brightness == Brightness.dark
                  ? AppColors.sapphireBright
                  : AppColors.obsidian,
              foregroundColor: Colors.white,
              onPressed: () => _openTaskDialog(),
              icon: const Icon(Icons.add_task_rounded),
              label: Text(AppStrings.t('Assign Task', 'பணி ஒதுக்கு')),
            );
          }
          return const SizedBox.shrink();
        },
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildStaffTab(),
                _buildTasksTab(),
                _buildScorecardTab(),
                _buildLogsTab(),
              ],
            ),
    );
  }

  Future<void> _openTaskDialog([Map<String, dynamic>? existing]) async {
    final titleCtrl =
        TextEditingController(text: existing?['title']?.toString() ?? '');
    final notesCtrl =
        TextEditingController(text: existing?['notes']?.toString() ?? '');
    final dueCtrl = TextEditingController(
      text: (existing?['due_date']?.toString().trim().isNotEmpty == true)
          ? existing!['due_date'].toString()
          : DateTime.now().add(const Duration(days: 3)).toIso8601String().split('T').first,
    );
    int? customerId = (existing?['customer_id'] as num?)?.toInt();
    String taskType = (existing?['task_type'] ?? 'GST').toString();
    if (!const {'GST', 'ITR', 'TDS', 'AUDIT', 'ROC', 'OTHER'}
        .contains(taskType)) {
      taskType = 'OTHER';
    }
    String status = (existing?['status'] ?? 'PENDING').toString().toUpperCase();
    if (!const {'PENDING', 'WORKING', 'REVIEW', 'FILED'}.contains(status)) {
      status = 'PENDING';
    }
    String priority = (existing?['priority'] ?? 'NORMAL').toString().toUpperCase();
    if (!const {'HIGH', 'NORMAL', 'LOW'}.contains(priority)) {
      priority = 'NORMAL';
    }
    final staffNames = _staff
        .map((s) => (s['name'] ?? '').toString().trim())
        .where((n) => n.isNotEmpty)
        .toList();
    String assignedTo = (existing?['assigned_to'] ?? _activeStaff).toString();
    if (staffNames.isNotEmpty && !staffNames.contains(assignedTo)) {
      staffNames.insert(0, assignedTo);
    }

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(existing == null ? 'Assign Staff Task' : 'Update Task'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Task Title *',
                      hintText: 'e.g. File GSTR-3B for Dec 2026',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<int?>(
                    initialValue: _customers.any((c) => c['id'] == customerId)
                        ? customerId
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Client (Optional)',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('Office / General Task'),
                      ),
                      ..._customers.map((c) {
                        final cid = (c['id'] as num).toInt();
                        final label = (c['business_name']?.toString().trim().isNotEmpty == true
                                ? c['business_name']
                                : c['name'])
                            .toString();
                        return DropdownMenuItem<int?>(
                          value: cid,
                          child: Text(label, overflow: TextOverflow.ellipsis),
                        );
                      }),
                    ],
                    onChanged: (v) => setDlg(() => customerId = v),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: taskType,
                          decoration: const InputDecoration(
                            labelText: 'Category',
                            border: OutlineInputBorder(),
                          ),
                          items: const ['GST', 'ITR', 'TDS', 'AUDIT', 'ROC', 'OTHER']
                              .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setDlg(() => taskType = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: priority,
                          decoration: const InputDecoration(
                            labelText: 'Priority',
                            border: OutlineInputBorder(),
                          ),
                          items: const ['HIGH', 'NORMAL', 'LOW']
                              .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setDlg(() => priority = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: staffNames.contains(assignedTo) ? assignedTo : null,
                    decoration: const InputDecoration(
                      labelText: 'Assign To',
                      border: OutlineInputBorder(),
                    ),
                    items: staffNames
                        .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => assignedTo = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: status,
                          decoration: const InputDecoration(
                            labelText: 'Workflow Stage',
                            border: OutlineInputBorder(),
                          ),
                          items: const ['PENDING', 'WORKING', 'REVIEW', 'FILED']
                              .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setDlg(() => status = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: dueCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Due (YYYY-MM-DD)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Remarks',
                      border: OutlineInputBorder(),
                    ),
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
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.obsidian,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  if (titleCtrl.text.trim().isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save Task'),
              ),
            ],
          ),
        ),
      );
      if (ok == true) {
        await DatabaseHelper.instance.saveStaffTask({
          if (existing?['id'] != null) 'id': existing!['id'],
          'customer_id': customerId,
          'title': titleCtrl.text.trim(),
          'task_type': taskType,
          'assigned_to': assignedTo,
          'priority': priority,
          'due_date': dueCtrl.text.trim(),
          'status': status,
          'notes': notesCtrl.text.trim(),
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        titleCtrl.dispose();
        notesCtrl.dispose();
        dueCtrl.dispose();
      });
    }
  }

  Widget _buildTasksTab() {
    const stages = ['PENDING', 'WORKING', 'REVIEW', 'FILED'];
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
                  selected: _taskStatusFilter == st,
                  onSelected: (_) {
                    _taskStatusFilter = st;
                    _loadData();
                  },
                ),
              );
            }).toList(),
          ),
        ),
        Expanded(
          child: _tasks.isEmpty
              ? Center(
                  child: Text(
                    AppStrings.t(
                      'No tasks yet. Tap + Assign Task to allocate work.',
                      'இன்னும் பணிகள் இல்லை. + பணி ஒதுக்கு அழுத்தவும்.',
                    ),
                    style: const TextStyle(color: AppColors.textMuted),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 90),
                  itemCount: _tasks.length,
                  itemBuilder: (_, idx) {
                    final task = _tasks[idx];
                    final id = (task['id'] as num).toInt();
                    final status = (task['status'] ?? 'PENDING').toString().toUpperCase();
                    final priority = (task['priority'] ?? 'NORMAL').toString().toUpperCase();
                    final Color stColor = switch (status) {
                      'FILED' => AppColors.emerald,
                      'REVIEW' => AppColors.sapphire,
                      'WORKING' => AppColors.amber,
                      _ => AppColors.crimson,
                    };
                    final nextIdx = (stages.indexOf(status) + 1) % stages.length;
                    final nextStage = stages[nextIdx];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: ListTile(
                        onTap: () => _openTaskDialog(task),
                        title: Row(
                          children: [
                            if (priority == 'HIGH')
                              Container(
                                margin: const EdgeInsets.only(right: 6),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.crimsonSoft,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text(
                                  'HIGH',
                                  style: TextStyle(
                                    color: AppColors.crimson,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            Expanded(
                              child: Text(
                                (task['title'] ?? 'Task').toString(),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                        subtitle: Text(
                          '${task['customer_name'] ?? 'Office'} • ${task['task_type'] ?? 'GST'} • ${task['assigned_to'] ?? ''}\nDue: ${task['due_date'] ?? '-'}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        isThreeLine: true,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ActionChip(
                              backgroundColor: stColor.withValues(alpha: 0.12),
                              label: Text(
                                status,
                                style: TextStyle(
                                  color: stColor,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              onPressed: () async {
                                await DatabaseHelper.instance.saveStaffTask({
                                  'id': id,
                                  'status': nextStage,
                                });
                                FirestoreSyncService.instance.triggerBackgroundSync();
                                _loadData();
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline_rounded,
                                  size: 18, color: AppColors.textMuted),
                              onPressed: () async {
                                final canDel = await DatabaseHelper.instance
                                    .canActiveStaffDelete();
                                if (!canDel) {
                                  if (!mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Delete permission disabled for Staff role.'),
                                      backgroundColor: AppColors.crimson,
                                    ),
                                  );
                                  return;
                                }
                                await DatabaseHelper.instance.deleteStaffTask(id);
                                _loadData();
                              },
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
        const SizedBox(height: 10),
        Card(
          elevation: 0,
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: AppColors.emerald.withValues(alpha: 0.14),
              child: const Icon(
                Icons.payments_rounded,
                color: AppColors.emerald,
              ),
            ),
            title: Text(
              AppStrings.t(
                'Staff Payroll, Commission & Salary Slip PDF',
                'பணியாளர் சம்பளம், கமிஷன் & Payslip PDF',
              ),
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
            ),
            subtitle: Text(
              AppStrings.t(
                'Track monthly attendance, filing bonus & post to Expenses Cashbook in 1 tap',
                'மாதாந்திர வருகை, போனஸ் & செலவுப் பதிவில் ஒரு தட்டலில் இணைக்க',
              ),
              style: const TextStyle(fontSize: 11.5),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const StaffPayrollScreen()),
              ).then((_) {
                if (mounted) _loadData();
              });
            },
          ),
        ),
        const SizedBox(height: 12),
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
                '$role${hasPin ? ' • PIN Protected' : ''}'
                '${role != 'OWNER' && ((m['can_delete'] as num?)?.toInt() ?? 1) == 0 ? ' • No Delete' : ''}'
                '${role != 'OWNER' && ((m['can_view_profit'] as num?)?.toInt() ?? 1) == 0 ? ' • Profit Hidden' : ''}',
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
                        final canEdit = await DatabaseHelper.instance
                            .canActiveStaffEditSettings();
                        final canDel = await DatabaseHelper.instance
                            .canActiveStaffDelete();
                        if (!canEdit || !canDel) {
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Only Administrator / Partner can remove operators.'),
                                backgroundColor: AppColors.crimson,
                              ),
                            );
                          }
                          return;
                        }
                        if (!mounted) return;
                        final confirm = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: Text(AppStrings.t('Remove Operator?', 'பணியாளரை நீக்கவா?')),
                            content: Text(AppStrings.t(
                              'Remove "$name" from staff operators?',
                              '"$name" பணியாளர் பட்டியலிலிருந்து நீக்கவா?',
                            )),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: Text(AppStrings.t('Cancel', 'ரத்து')),
                              ),
                              ElevatedButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.crimson,
                                  foregroundColor: Colors.white,
                                ),
                                child: Text(AppStrings.t('Remove', 'நீக்கு')),
                              ),
                            ],
                          ),
                        );
                        if (confirm != true) return;
                        await DatabaseHelper.instance.deleteStaffMember(id);
                        if (isCurrent) {
                          final remaining =
                              await DatabaseHelper.instance.getStaffMembers();
                          if (remaining.isNotEmpty) {
                            await DatabaseHelper.instance.setActiveStaffName(
                              remaining.first['name']?.toString() ??
                                  'Admin / Proprietor',
                              role: remaining.first['role']?.toString(),
                            );
                          }
                        }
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
                    final theme = Theme.of(context);
                    final isDark = theme.brightness == Brightness.dark;
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: theme.cardColor,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: theme.dividerColor),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: isDelete
                                  ? AppColors.crimson.withValues(alpha: isDark ? 0.22 : 0.12)
                                  : (isDark ? AppColors.sapphireBright : AppColors.sapphire)
                                      .withValues(alpha: isDark ? 0.20 : 0.10),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              action,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: isDelete
                                    ? AppColors.crimson
                                    : (isDark
                                        ? AppColors.sapphireBright
                                        : AppColors.sapphire),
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
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: theme.colorScheme.onSurface
                                        .withValues(alpha: 0.62),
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

  Widget _buildScorecardTab() {
    if (_scorecard.isEmpty) {
      return const Center(
        child: Text('No staff billing, tasks or time logs recorded yet.'),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 40),
      children: [
        Card(
          color: AppColors.obsidian,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              'STAFF FILING & BILLING SCORECARD (${FinancialYear.current})',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 12.5,
                letterSpacing: 0.6,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        ..._scorecard.map((s) {
          final name = (s['staffName'] ?? 'Staff').toString();
          final role = (s['role'] ?? 'STAFF').toString();
          final invCount = (s['invoicesCount'] as num?)?.toInt() ?? 0;
          final billed = (s['billedAmount'] as num?)?.toDouble() ?? 0.0;
          final tFiled = (s['tasksFiled'] as num?)?.toInt() ?? 0;
          final tOpen = (s['tasksOpen'] as num?)?.toInt() ?? 0;
          final jDone = (s['jobsCompleted'] as num?)?.toInt() ?? 0;
          final jAct = (s['jobsActive'] as num?)?.toInt() ?? 0;
          final mins = (s['loggedMinutes'] as num?)?.toInt() ?? 0;
          final hrsStr = '${(mins / 60.0).toStringAsFixed(1)} hrs';

          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          '$name ($role)',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      Text(
                        '₹${billed.toStringAsFixed(0)} ($invCount bills)',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 13.5,
                          color: AppColors.emerald,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Chip(
                        label: Text('Tasks Filed: $tFiled / Open: $tOpen',
                            style: const TextStyle(fontSize: 11.5)),
                      ),
                      Chip(
                        label: Text('Reg Jobs Done: $jDone / Active: $jAct',
                            style: const TextStyle(fontSize: 11.5)),
                      ),
                      Chip(
                        label: Text('Time Logged: $hrsStr',
                            style: const TextStyle(fontSize: 11.5)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }
}
