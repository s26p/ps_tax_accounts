import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../services/csv_export_service.dart';
import '../services/firestore_sync_service.dart';
import '../services/payment_reminder_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import 'create_invoice_screen.dart';

class ComplianceRetainerScreen extends StatefulWidget {
  final int initialTab;

  const ComplianceRetainerScreen({
    super.key,
    this.initialTab = 0,
  });

  @override
  State<ComplianceRetainerScreen> createState() =>
      _ComplianceRetainerScreenState();
}

class _ComplianceRetainerScreenState extends State<ComplianceRetainerScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  bool _isBulkGenerating = false;
  String _statusFilter = 'ALL';
  final String _typeFilter = 'ALL';
  final Set<int> _generatingRetainerIds = {};

  List<Map<String, dynamic>> _filings = [];
  List<Map<String, dynamic>> _retainers = [];
  List<Map<String, dynamic>> _customers = [];

  static const _filingTypes = [
    'GSTR-1',
    'GSTR-3B',
    'ITR',
    'TDS',
    'TAX_AUDIT',
    'ROC',
    'DSC',
  ];

  static const _frequencies = ['MONTHLY', 'QUARTERLY', 'YEARLY'];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1),
    );
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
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
    super.dispose();
  }

  Future<void> _loadData() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final db = DatabaseHelper.instance;
      final results = await Future.wait([
        db.getComplianceFilings(
          statusFilter: 'ALL',
          typeFilter: _typeFilter,
        ),
        db.getRecurringRetainers(),
        db.getCustomers(),
      ]);
      if (!mounted) return;
      setState(() {
        _filings = results[0];
        _retainers = results[1];
        _customers = results[2];
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to load compliance data: $e')),
      );
    }
  }

  String _formatDate(dynamic raw) {
    final dt = FinancialYear.parseDate(raw);
    if (dt == null) return (raw ?? '-').toString();
    return '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year}';
  }

  bool _isOverdue(Map<String, dynamic> row) {
    final st = (row['status'] ?? 'PENDING').toString().toUpperCase();
    if (st == 'FILED') return false;
    final dt = FinancialYear.parseDate(row['due_date']);
    if (dt == null) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return DateTime(dt.year, dt.month, dt.day).isBefore(today);
  }

  Future<void> _seedMonthlyGstChecklists() async {
    final now = DateTime.now();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final prevMonth = DateTime(now.year, now.month - 1, 1);
    final defaultPeriod = '${months[prevMonth.month - 1]} ${prevMonth.year}';
    final periodCtrl = TextEditingController(text: defaultPeriod);
    final gstr1Due =
        DateTime(now.year, now.month, 11).toIso8601String().split('T').first;
    final gstr3bDue =
        DateTime(now.year, now.month, 20).toIso8601String().split('T').first;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Auto-Create Monthly GST Checklists'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Creates GSTR-1 (11th) & GSTR-3B (20th) tracking rows for every client with a GSTIN.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: periodCtrl,
              decoration: const InputDecoration(
                labelText: 'Return Period Label',
                hintText: 'e.g. Nov 2026',
                border: OutlineInputBorder(),
              ),
            ),
          ],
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
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Generate'),
          ),
        ],
      ),
    );
    final period = periodCtrl.text.trim();
    Future.delayed(const Duration(milliseconds: 350), periodCtrl.dispose);
    if (confirmed != true || !mounted) return;
    if (period.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a return period label.')),
      );
      return;
    }

    try {
      final count = await DatabaseHelper.instance.seedMonthlyGstFilingsForPeriod(
        periodLabel: period,
        gstr1DueDate: gstr1Due,
        gstr3bDueDate: gstr3bDue,
      );
      FirestoreSyncService.instance.triggerBackgroundSync();
      await _loadData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(count > 0
              ? 'Created $count GST compliance tasks for $period!'
              : 'All GSTIN clients already have $period checklists.'),
          backgroundColor: AppColors.obsidian,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to generate checklists: $e')),
      );
    }
  }

  Future<void> _updateFilingStatus(
    Map<String, dynamic> filing,
    String newStatus,
  ) async {
    final id = (filing['id'] as num?)?.toInt() ?? 0;
    if (id <= 0) return;

    String? arn = filing['arn_ack_no']?.toString();
    String? filedDate = filing['filed_date']?.toString();

    if (newStatus == 'FILED') {
      final arnCtrl = TextEditingController(text: arn ?? '');
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Mark ${filing['filing_type']} as Filed'),
          content: TextField(
            controller: arnCtrl,
            decoration: const InputDecoration(
              labelText: 'ARN / Acknowledgement No. (Optional)',
              hintText: 'e.g. AA331226001234X',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.emerald,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirm Filed'),
            ),
          ],
        ),
      );
      arn = arnCtrl.text.trim();
      Future.delayed(const Duration(milliseconds: 350), arnCtrl.dispose);
      if (ok != true || !mounted) return;
      filedDate = DateTime.now().toIso8601String().split('T').first;
    }

    try {
      await DatabaseHelper.instance.updateComplianceFiling(id, {
        'status': newStatus,
        'arn_ack_no': arn,
        'filed_date': filedDate,
      });
      FirestoreSyncService.instance.triggerBackgroundSync();
      await _loadData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to update filing status: $e')),
      );
    }
  }

  int _resolveValidCustomerId(int? candidate) {
    final ids = _customers
        .map((c) => (c['id'] as num?)?.toInt())
        .whereType<int>()
        .toList();
    if (candidate != null && ids.contains(candidate)) {
      return candidate;
    }
    return ids.isNotEmpty ? ids.first : 0;
  }

  Future<bool> _confirmDeleteDialog(String title, String body) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.crimson,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _sendComplianceWhatsApp(Map<String, dynamic> filing) async {
    final clientName = (filing['client_name'] ?? 'Client').toString();
    final fType = (filing['filing_type'] ?? 'GST').toString();
    final period = (filing['period_label'] ?? '').toString();
    final due = _formatDate(filing['due_date']);
    final mobile = (filing['client_mobile'] ?? '').toString();

    final msg = PaymentReminderService.buildComplianceDocsRequestMessage(
      clientName: clientName,
      filingType: fType,
      periodLabel: period,
      dueDate: due,
      useTamil: AppStrings.isTamil,
    );

    final launched = await PaymentReminderService.sendWhatsApp(
      rawPhone: mobile,
      message: msg,
    );
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open WhatsApp on this device.')),
      );
    }
  }

  Future<void> _openBulkComplianceReminderSheet() async {
    final pendingList = _filings
        .where((f) =>
            (f['status'] ?? 'PENDING').toString().toUpperCase() == 'PENDING' &&
            (f['client_mobile'] ?? '').toString().trim().isNotEmpty)
        .toList();
    if (pendingList.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No pending filings with client mobile numbers found.'),
        ),
      );
      return;
    }

    final selectedIds = pendingList
        .map((f) => (f['id'] as num?)?.toInt())
        .whereType<int>()
        .toSet();
    final sentIds = <int>{};

    final sTheme = Theme.of(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: sTheme.cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final remainingQueue = pendingList.where((f) {
            final id = (f['id'] as num?)?.toInt() ?? 0;
            return selectedIds.contains(id) && !sentIds.contains(id);
          }).toList();

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Bulk Compliance Docs Reminder (${sentIds.length}/${selectedIds.length} sent)',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: sTheme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 300),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: pendingList.length,
                      itemBuilder: (_, idx) {
                        final f = pendingList[idx];
                        final id = (f['id'] as num?)?.toInt() ?? 0;
                        final isSent = sentIds.contains(id);
                        return CheckboxListTile(
                          dense: true,
                          value: selectedIds.contains(id),
                          onChanged: isSent
                              ? null
                              : (v) => setModal(() {
                                    if (v == true) {
                                      selectedIds.add(id);
                                    } else {
                                      selectedIds.remove(id);
                                    }
                                  }),
                          title: Text(
                            '${f['client_name']} • ${f['filing_type']}',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                              decoration: isSent
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                          subtitle: Text(
                            '${f['period_label']} • Due: ${_formatDate(f['due_date'])} • ${f['client_mobile']}',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF16A34A),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: remainingQueue.isEmpty
                          ? null
                          : () async {
                              final nextFiling = remainingQueue.first;
                              final nid =
                                  (nextFiling['id'] as num?)?.toInt() ?? 0;
                              await _sendComplianceWhatsApp(nextFiling);
                              if (ctx.mounted) {
                                setModal(() => sentIds.add(nid));
                              }
                            },
                      icon: const Icon(Icons.chat_rounded, size: 18),
                      label: Text(
                        remainingQueue.isEmpty
                            ? 'All Selected Reminders Sent!'
                            : 'Send Next WhatsApp (${remainingQueue.first['client_name']})',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openAddOrEditFiling({Map<String, dynamic>? existing}) async {
    if (_customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add a client first.')),
      );
      return;
    }
    int selectedCid =
        _resolveValidCustomerId((existing?['customer_id'] as num?)?.toInt());
    if (selectedCid <= 0) return;
    String fType = (existing?['filing_type'] ?? _filingTypes.first).toString();
    if (!_filingTypes.contains(fType)) fType = _filingTypes.first;
    final periodCtrl = TextEditingController(
      text: (existing?['period_label'] ?? '').toString(),
    );
    final feeCtrl = TextEditingController(
      text: ((existing?['fee_amount'] as num?)?.toDouble() ?? 1000.0)
          .toStringAsFixed(0),
    );
    final notesCtrl = TextEditingController(
      text: (existing?['notes'] ?? '').toString(),
    );
    DateTime dueDate = FinancialYear.parseDate(existing?['due_date']) ??
        DateTime.now().add(const Duration(days: 7));
    String? errorMsg;
    bool saving = false;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.only(
            left: 18,
            right: 18,
            top: 18,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  existing == null
                      ? 'Add Compliance Task'
                      : 'Edit Compliance Task',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Theme.of(ctx).colorScheme.onSurface,
                  ),
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    errorMsg!,
                    style: const TextStyle(
                      color: AppColors.crimson,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: selectedCid,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Client',
                    border: OutlineInputBorder(),
                  ),
                  items: _customers.map((c) {
                    final cid = (c['id'] as num).toInt();
                    final label = (c['business_name']?.toString().isNotEmpty == true)
                        ? '${c['business_name']} (${c['name']})'
                        : (c['name'] ?? 'Client').toString();
                    return DropdownMenuItem(value: cid, child: Text(label));
                  }).toList(),
                  onChanged: (v) {
                    if (v != null) setModal(() => selectedCid = v);
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: fType,
                        decoration: const InputDecoration(
                          labelText: 'Filing Type',
                          border: OutlineInputBorder(),
                        ),
                        items: _filingTypes
                            .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setModal(() => fType = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: periodCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Period *',
                          hintText: 'Dec 2026 / FY 25-26',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.event_rounded, size: 17),
                        label: Text(
                            'Due: ${_formatDate(dueDate.toIso8601String())}'),
                        onPressed: () async {
                          final minD = DateTime(2020);
                          final maxD = DateTime(2040);
                          final clamped = dueDate.isBefore(minD)
                              ? minD
                              : (dueDate.isAfter(maxD) ? maxD : dueDate);
                          final picked = await showDatePicker(
                            context: ctx,
                            initialDate: clamped,
                            firstDate: minD,
                            lastDate: maxD,
                          );
                          if (picked != null && ctx.mounted) {
                            setModal(() => dueDate = picked);
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: feeCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Fee (₹)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: notesCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Notes',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.obsidian,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: saving
                      ? null
                      : () async {
                          final period = periodCtrl.text.trim();
                          final fee = double.tryParse(feeCtrl.text.trim()) ?? 0.0;
                          if (period.isEmpty) {
                            setModal(() => errorMsg = 'Enter period label.');
                            return;
                          }
                          setModal(() {
                            saving = true;
                            errorMsg = null;
                          });
                          final payload = {
                            'customer_id': selectedCid,
                            'filing_type': fType,
                            'period_label': period,
                            'due_date': dueDate.toIso8601String().split('T').first,
                            'fee_amount': fee < 0 ? 0.0 : fee,
                            'notes': notesCtrl.text.trim(),
                            if (existing == null) 'status': 'PENDING',
                          };
                          try {
                            if (existing == null) {
                              await DatabaseHelper.instance
                                  .insertComplianceFiling(payload);
                            } else {
                              final existingId = (existing['id'] as num?)?.toInt() ?? 0;
                              if (existingId <= 0) {
                                throw StateError('Invalid compliance filing ID.');
                              }
                              await DatabaseHelper.instance.updateComplianceFiling(
                                existingId,
                                payload,
                              );
                            }
                            FirestoreSyncService.instance.triggerBackgroundSync();
                            if (ctx.mounted) Navigator.pop(ctx, true);
                          } catch (e) {
                            if (ctx.mounted) {
                              setModal(() {
                                saving = false;
                                errorMsg = 'Unable to save task: $e';
                              });
                            }
                          }
                        },
                  child: Text(existing == null ? 'Save Task' : 'Update Task'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    Future.delayed(const Duration(milliseconds: 350), () {
      periodCtrl.dispose();
      feeCtrl.dispose();
      notesCtrl.dispose();
    });
    if (saved == true) _loadData();
  }

  Future<void> _openAddOrEditRetainer({Map<String, dynamic>? existing}) async {
    if (_customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add a client first.')),
      );
      return;
    }
    int selectedCid =
        _resolveValidCustomerId((existing?['customer_id'] as num?)?.toInt());
    if (selectedCid <= 0) return;
    final serviceCtrl = TextEditingController(
      text: (existing?['service_name'] ?? 'GST Monthly Return & Advisory')
          .toString(),
    );
    final hsnCtrl = TextEditingController(
      text: (existing?['hsn_sac'] ?? '998233').toString(),
    );
    final rateCtrl = TextEditingController(
      text: ((existing?['rate'] as num?)?.toDouble() ?? 2000.0)
          .toStringAsFixed(0),
    );
    String frequency =
        (existing?['frequency'] ?? 'MONTHLY').toString().toUpperCase();
    if (!_frequencies.contains(frequency)) frequency = 'MONTHLY';
    const gstOptions = <double>[0.0, 5.0, 12.0, 18.0, 28.0];
    double gstPct = (existing?['gst_percent'] as num?)?.toDouble() ?? 18.0;
    if (!gstOptions.contains(gstPct)) {
      gstPct = gstPct <= 0 ? 0.0 : 18.0;
    }
    String gstType =
        (existing?['gst_type'] ?? 'LOCAL').toString().toUpperCase();
    if (!['LOCAL', 'INTERSTATE', 'WITHOUT_GST'].contains(gstType)) {
      gstType = 'LOCAL';
    }
    DateTime nextDue = FinancialYear.parseDate(existing?['next_due_date']) ??
        DateTime(DateTime.now().year, DateTime.now().month + 1, 1);
    String? errorMsg;
    bool saving = false;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.only(
            left: 18,
            right: 18,
            top: 18,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  existing == null
                      ? 'Add Recurring Retainer'
                      : 'Edit Recurring Retainer',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Theme.of(ctx).colorScheme.onSurface,
                  ),
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    errorMsg!,
                    style: const TextStyle(
                      color: AppColors.crimson,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: selectedCid,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Client',
                    border: OutlineInputBorder(),
                  ),
                  items: _customers.map((c) {
                    final cid = (c['id'] as num).toInt();
                    final label = (c['business_name']?.toString().isNotEmpty == true)
                        ? '${c['business_name']} (${c['name']})'
                        : (c['name'] ?? 'Client').toString();
                    return DropdownMenuItem(value: cid, child: Text(label));
                  }).toList(),
                  onChanged: (v) {
                    if (v != null) setModal(() => selectedCid = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: serviceCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Retainer Service *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: hsnCtrl,
                  decoration: const InputDecoration(
                    labelText: 'HSN / SAC Code',
                    hintText: '998233',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: rateCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Fee Rate (₹) *',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<double>(
                        initialValue: gstPct,
                        decoration: const InputDecoration(
                          labelText: 'GST %',
                          border: OutlineInputBorder(),
                        ),
                        items: gstOptions
                            .map((g) => DropdownMenuItem(
                                value: g, child: Text('${g.toStringAsFixed(0)}%')))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) {
                            setModal(() {
                              gstPct = v;
                              if (v == 0) {
                                gstType = 'WITHOUT_GST';
                              } else if (gstType == 'WITHOUT_GST') {
                                gstType = 'LOCAL';
                              }
                            });
                          }
                        },
                      ),
                    ),
                  ],
                ),
                if (gstPct > 0) ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: gstType == 'WITHOUT_GST' ? 'LOCAL' : gstType,
                    decoration: const InputDecoration(
                      labelText: 'GST Supply Type',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'LOCAL',
                        child: Text('LOCAL (CGST + SGST)'),
                      ),
                      DropdownMenuItem(
                        value: 'INTERSTATE',
                        child: Text('INTERSTATE (IGST)'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setModal(() => gstType = v);
                    },
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: frequency,
                        decoration: const InputDecoration(
                          labelText: 'Billing Cycle',
                          border: OutlineInputBorder(),
                        ),
                        items: _frequencies
                            .map((f) => DropdownMenuItem(value: f, child: Text(f)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setModal(() => frequency = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.event_repeat_rounded, size: 17),
                        label: Text(
                            'Next: ${_formatDate(nextDue.toIso8601String())}'),
                        onPressed: () async {
                          final minD = DateTime(2020);
                          final maxD = DateTime(2040);
                          final clamped = nextDue.isBefore(minD)
                              ? minD
                              : (nextDue.isAfter(maxD) ? maxD : nextDue);
                          final picked = await showDatePicker(
                            context: ctx,
                            initialDate: clamped,
                            firstDate: minD,
                            lastDate: maxD,
                          );
                          if (picked != null && ctx.mounted) {
                            setModal(() => nextDue = picked);
                          }
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.obsidian,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: saving
                      ? null
                      : () async {
                          final svc = serviceCtrl.text.trim();
                          final rate = double.tryParse(rateCtrl.text.trim());
                          if (svc.isEmpty || rate == null || rate <= 0) {
                            setModal(() => errorMsg =
                                'Enter service name and valid fee > 0.');
                            return;
                          }
                          setModal(() {
                            saving = true;
                            errorMsg = null;
                          });
                          final payload = {
                            'customer_id': selectedCid,
                            'service_name': svc,
                            'hsn_sac': hsnCtrl.text.trim().isEmpty
                                ? '998233'
                                : hsnCtrl.text.trim(),
                            'rate': rate,
                            'gst_percent': gstPct,
                            'gst_type': gstPct == 0 ? 'WITHOUT_GST' : gstType,
                            'frequency': frequency,
                            'next_due_date':
                                nextDue.toIso8601String().split('T').first,
                            'is_active': 1,
                          };
                          try {
                            if (existing == null) {
                              await DatabaseHelper.instance
                                  .insertRecurringRetainer(payload);
                            } else {
                              final existingId = (existing['id'] as num?)?.toInt() ?? 0;
                              if (existingId <= 0) {
                                throw StateError('Invalid retainer ID.');
                              }
                              await DatabaseHelper.instance.updateRecurringRetainer(
                                existingId,
                                payload,
                              );
                            }
                            FirestoreSyncService.instance.triggerBackgroundSync();
                            if (ctx.mounted) Navigator.pop(ctx, true);
                          } catch (e) {
                            if (ctx.mounted) {
                              setModal(() {
                                saving = false;
                                errorMsg = 'Unable to save retainer: $e';
                              });
                            }
                          }
                        },
                  child: Text(existing == null ? 'Save Retainer' : 'Update'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    Future.delayed(const Duration(milliseconds: 350), () {
      serviceCtrl.dispose();
      hsnCtrl.dispose();
      rateCtrl.dispose();
    });
    if (saved == true) _loadData();
  }

  Future<void> _generateAllDueRetainers() async {
    if (_isBulkGenerating) return;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todayIso = today.toIso8601String().split('T').first;
    final dueList = _retainers.where((r) {
      final isActive = (r['is_active'] as num?)?.toInt() != 0;
      final nextDt = FinancialYear.parseDate(r['next_due_date']);
      final lastBilled = (r['last_billed_date'] ?? '').toString().trim();
      final isDue = nextDt != null &&
          !DateTime(nextDt.year, nextDt.month, nextDt.day).isAfter(today);
      return isActive && isDue && lastBilled != todayIso;
    }).toList();

    if (dueList.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppStrings.t(
            'No due retainers waiting to be billed right now.',
            'தற்போது பில் செய்ய நிலுவையில் உள்ள Retainer-கள் இல்லை.',
          )),
        ),
      );
      return;
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(AppStrings.t(
          'Bulk Generate Retainer Invoices?',
          'அனைத்து Retainer பில்களையும் உருவாக்கவா?',
        )),
        content: Text(AppStrings.t(
          'Generate ${dueList.length} tax invoices for all due retainers and automatically advance their next billing cycle?',
          'நிலுவையில் உள்ள ${dueList.length} Retainer கிளையன்ட்களுக்கு ஒரே கிளிக்கில் பில்கள் உருவாக்கி அடுத்த தேதிக்கு மாற்றவா?',
        )),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(AppStrings.t('Cancel', 'ரத்து')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.obsidian,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(AppStrings.t('Generate All (${dueList.length})', 'உருவாக்கு (${dueList.length})')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _isBulkGenerating = true);
    int created = 0;
    try {
      for (final r in dueList) {
        final id = (r['id'] as num?)?.toInt() ?? 0;
        if (id <= 0) continue;
        await DatabaseHelper.instance.generateInvoiceFromRetainer(id);
        created++;
      }
      await DatabaseHelper.instance.logAuditAction(
        action: 'BULK_RETAINER',
        entityType: 'invoice',
        summary: 'Bulk generated $created recurring retainer invoices',
      );
      FirestoreSyncService.instance.triggerBackgroundSync();
      await _loadData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppStrings.t(
            'Generated $created retainer invoices successfully!',
            '$created Retainer பில்கள் வெற்றிகரமாக உருவாக்கப்பட்டன!',
          )),
          backgroundColor: AppColors.emerald,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Bulk generation stopped after $created bills: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isBulkGenerating = false);
    }
  }

  Future<void> _generateBillFromRetainer(Map<String, dynamic> retainer) async {
    final id = (retainer['id'] as num?)?.toInt() ?? 0;
    if (id <= 0 || _generatingRetainerIds.contains(id)) return;
    setState(() => _generatingRetainerIds.add(id));
    try {
      await DatabaseHelper.instance.generateInvoiceFromRetainer(id);
      FirestoreSyncService.instance.triggerBackgroundSync();
      await _loadData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Generated Tax Invoice for ${retainer['client_name']} and scheduled next cycle!'),
          backgroundColor: AppColors.emerald,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to generate retainer bill: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _generatingRetainerIds.remove(id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final overdueCount = _filings.where(_isOverdue).length;
    final pendingCount = _filings
        .where((f) => (f['status'] ?? 'PENDING').toString().toUpperCase() != 'FILED')
        .length;
    final filedCount = _filings
        .where((f) => (f['status'] ?? '').toString().toUpperCase() == 'FILED')
        .length;

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t(
                'Tax Compliance & Retainers',
                'வரி கண்காணிப்பு & மாதாந்திர பில்கள்',
              ),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const Text(
              'GSTR-1, GSTR-3B, ITR, TDS, Audit & Auto Retainer Billing',
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          if (_tabController.index == 0) ...[
            IconButton(
              tooltip: 'Export Compliance CSV',
              icon: const Icon(Icons.download_rounded),
              onPressed: _filings.isEmpty
                  ? null
                  : () async {
                      final messenger = ScaffoldMessenger.of(context);
                      try {
                        await CsvExportService.saveOrShareCsv(
                          context: context,
                          fileName:
                              'PSTC_Compliance_${DateTime.now().toIso8601String().split('T').first}.csv',
                          csvContent:
                              CsvExportService.buildComplianceCsv(_filings),
                        );
                      } catch (e) {
                        if (!mounted) return;
                        messenger.showSnackBar(
                          SnackBar(content: Text('Export failed: $e')),
                        );
                      }
                    },
            ),
            IconButton(
              tooltip: 'Auto-Create Monthly GST Checklists',
              icon: const Icon(Icons.playlist_add_check_rounded),
              onPressed: _seedMonthlyGstChecklists,
            ),
          ],
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadData,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: AppColors.champagneGold,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white60,
          tabs: [
            Tab(text: AppStrings.t('Compliance Tracker', 'தாக்கல் பட்டியல்')),
            Tab(text: AppStrings.t('Recurring Retainers', 'மாதாந்திர Retainers')),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: isDark ? AppColors.sapphireBright : AppColors.obsidian,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: Text(
          _tabController.index == 0 ? 'Add Filing Task' : 'Add Retainer',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        onPressed: _tabController.index == 0
            ? () => _openAddOrEditFiling()
            : () => _openAddOrEditRetainer(),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildComplianceTab(pendingCount, filedCount, overdueCount),
                _buildRetainersTab(),
              ],
            ),
    );
  }

  Widget _buildComplianceTab(int pending, int filed, int overdue) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 90),
      children: [
        Row(
          children: [
            _kpiTile('Pending', '$pending', AppColors.amber),
            const SizedBox(width: 8),
            _kpiTile('Overdue', '$overdue', AppColors.crimson),
            const SizedBox(width: 8),
            _kpiTile('Filed', '$filed', AppColors.emerald),
          ],
        ),
        const SizedBox(height: 12),
        if (pending > 0) ...[
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF16A34A),
                foregroundColor: Colors.white,
              ),
              onPressed: _openBulkComplianceReminderSheet,
              icon: const Icon(Icons.campaign_rounded, size: 18),
              label: Text('Bulk Docs Reminder ($pending Pending)'),
            ),
          ),
          const SizedBox(height: 8),
        ],
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: ['ALL', 'PENDING', 'DOCS_RECEIVED', 'FILED'].map((st) {
              final sel = _statusFilter == st;
              final theme = Theme.of(context);
              final isDark = theme.brightness == Brightness.dark;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(st == 'ALL'
                      ? 'All Status'
                      : AppStrings.complianceStatusLabel(st)),
                  selected: sel,
                  selectedColor:
                      isDark ? AppColors.sapphireBright : AppColors.obsidian,
                  backgroundColor: theme.cardColor,
                  labelStyle: TextStyle(
                    color: sel ? Colors.white : theme.colorScheme.onSurface,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  onSelected: (_) {
                    setState(() => _statusFilter = st);
                  },
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 8),
        Builder(
          builder: (_) {
            final visibleFilings = _statusFilter == 'ALL'
                ? _filings
                : _filings
                    .where((f) =>
                        (f['status'] ?? 'PENDING').toString().toUpperCase() ==
                        _statusFilter)
                    .toList();
            if (visibleFilings.isEmpty) {
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      const Icon(Icons.fact_check_outlined,
                          size: 42, color: AppColors.textMuted),
                      const SizedBox(height: 8),
                      const Text(
                        'No compliance tasks found',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      ElevatedButton.icon(
                        onPressed: _seedMonthlyGstChecklists,
                        icon: const Icon(Icons.playlist_add_check_rounded),
                        label: const Text('Auto-Create Monthly GST Tasks'),
                      ),
                    ],
                  ),
                ),
              );
            }
            return Column(
              children: visibleFilings.map((f) {
            final theme = Theme.of(context);
            final st = (f['status'] ?? 'PENDING').toString().toUpperCase();
            final overdueFlag = _isOverdue(f);
            final statusColor = st == 'FILED'
                ? AppColors.emerald
                : (overdueFlag ? AppColors.crimson : AppColors.amber);
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: overdueFlag
                      ? AppColors.crimsonBorder
                      : theme.dividerColor,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: theme.scaffoldBackgroundColor,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: theme.dividerColor),
                          ),
                          child: Text(
                            '${f['filing_type']} • ${f['period_label']}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            overdueFlag
                                ? 'OVERDUE'
                                : AppStrings.complianceStatusLabel(st),
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: statusColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      (f['client_name'] ?? 'Client').toString(),
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Due: ${_formatDate(f['due_date'])}'
                      '${(f['arn_ack_no']?.toString().isNotEmpty == true) ? ' • ARN: ${f['arn_ack_no']}' : ''}',
                      style: TextStyle(
                        fontSize: 12,
                        color: overdueFlag
                            ? AppColors.crimson
                            : theme.colorScheme.onSurface
                                .withValues(alpha: 0.68),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (st == 'PENDING')
                          OutlinedButton(
                            onPressed: () =>
                                _updateFilingStatus(f, 'DOCS_RECEIVED'),
                            child: const Text('Docs Received'),
                          ),
                        if (st != 'FILED')
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.emerald,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () => _updateFilingStatus(f, 'FILED'),
                            child: const Text('Mark Filed'),
                          ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.chat_rounded, size: 15),
                          label: const Text('Request Docs'),
                          onPressed: () => _sendComplianceWhatsApp(f),
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.receipt_long_rounded, size: 15),
                          label: const Text('Bill Now'),
                          onPressed: () async {
                            final cid = (f['customer_id'] as num?)?.toInt();
                            if (cid == null) return;
                            try {
                              final cust = await DatabaseHelper.instance
                                  .getCustomerById(cid);
                              if (!mounted) return;
                              if (cust == null) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text('Linked client record not found.')),
                                );
                                return;
                              }
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      CreateInvoiceScreen(customer: cust),
                                ),
                              );
                              if (mounted) _loadData();
                            } catch (e) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Unable to open billing: $e')),
                              );
                            }
                          },
                        ),
                        IconButton(
                          tooltip: 'Edit Task',
                          icon: const Icon(Icons.edit_outlined, size: 19),
                          onPressed: () => _openAddOrEditFiling(existing: f),
                        ),
                        IconButton(
                          tooltip: 'Delete Task',
                          icon: const Icon(Icons.delete_outline,
                              color: AppColors.crimson, size: 19),
                          onPressed: () async {
                            final canDel = await DatabaseHelper.instance
                                .canActiveStaffDelete();
                            if (!canDel) {
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Delete permission is restricted for this Staff role.'),
                                    backgroundColor: Colors.red,
                                  ),
                                );
                              }
                              return;
                            }
                            final id = (f['id'] as num?)?.toInt() ?? 0;
                            if (id <= 0) return;
                            final ok = await _confirmDeleteDialog(
                              'Delete Compliance Task?',
                              'Remove ${f['filing_type']} (${f['period_label']})?',
                            );
                            if (!ok || !mounted) return;
                            try {
                              await DatabaseHelper.instance
                                  .deleteComplianceFiling(id);
                              FirestoreSyncService.instance
                                  .triggerBackgroundSync();
                              _loadData();
                            } catch (e) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Delete failed: $e')),
                              );
                            }
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
            );
          },
        ),
      ],
    );
  }

  Widget _buildRetainersTab() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todayIso = today.toIso8601String().split('T').first;
    final dueCount = _retainers.where((r) {
      final isActive = (r['is_active'] as num?)?.toInt() != 0;
      final nextDt = FinancialYear.parseDate(r['next_due_date']);
      final lastBilled = (r['last_billed_date'] ?? '').toString().trim();
      final isDue = nextDt != null &&
          !DateTime(nextDt.year, nextDt.month, nextDt.day).isAfter(today);
      return isActive && isDue && lastBilled != todayIso;
    }).length;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 90),
      children: [
        if (_retainers.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                const Icon(Icons.auto_awesome_rounded,
                    color: AppColors.champagneGold, size: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        dueCount > 0
                            ? '$dueCount Due Retainers Ready'
                            : 'All Retainers Up to Date',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                      const Text(
                        '1-Tap batch invoice generation for monthly/quarterly cycles',
                        style: TextStyle(color: Colors.white70, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.emerald,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: (_isBulkGenerating || dueCount == 0)
                      ? null
                      : _generateAllDueRetainers,
                  child: Text(_isBulkGenerating
                      ? 'Working...'
                      : 'Bill All ($dueCount)'),
                ),
              ],
            ),
          ),
        if (_retainers.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  const Icon(Icons.autorenew_rounded,
                      size: 42, color: AppColors.textMuted),
                  const SizedBox(height: 8),
                  const Text(
                    'No recurring retainers configured',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Set up monthly/quarterly GST or Accounting retainers to generate bills in 1 tap.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.68),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          ..._retainers.map((r) {
            final nextDt = FinancialYear.parseDate(r['next_due_date']);
            final isDue = nextDt != null &&
                !DateTime(nextDt.year, nextDt.month, nextDt.day).isAfter(today) &&
                (r['last_billed_date'] ?? '').toString().trim() != todayIso;
            final rate = (r['rate'] as num?)?.toDouble() ?? 0.0;
            final gstPct = (r['gst_percent'] as num?)?.toDouble() ?? 0.0;

            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: isDue ? AppColors.amberBorder : theme.dividerColor,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: (isDark
                                    ? AppColors.sapphireBright
                                    : AppColors.sapphire)
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            (r['frequency'] ?? 'MONTHLY').toString(),
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: isDark
                                  ? AppColors.sapphireBright
                                  : AppColors.sapphire,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (isDue)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppColors.amberSoft,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'DUE FOR BILLING',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: AppColors.amber,
                              ),
                            ),
                          ),
                        const Spacer(),
                        Text(
                          '₹${rate.toStringAsFixed(0)} + ${gstPct.toStringAsFixed(0)}% GST',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      (r['client_name'] ?? 'Client').toString(),
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      (r['service_name'] ?? '').toString(),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: theme.colorScheme.onSurface
                            .withValues(alpha: 0.68),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Next Bill Date: ${_formatDate(r['next_due_date'])}'
                      '${(r['last_billed_date']?.toString().isNotEmpty == true) ? ' • Last: ${_formatDate(r['last_billed_date'])}' : ''}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: theme.colorScheme.onSurface
                            .withValues(alpha: 0.60),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: isDark
                                ? AppColors.sapphireBright
                                : AppColors.obsidian,
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.bolt_rounded, size: 16),
                          label: Text(
                            _generatingRetainerIds
                                    .contains((r['id'] as num?)?.toInt() ?? 0)
                                ? 'Generating...'
                                : 'Generate Invoice',
                          ),
                          onPressed: _generatingRetainerIds
                                  .contains((r['id'] as num?)?.toInt() ?? 0)
                              ? null
                              : () => _generateBillFromRetainer(r),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          tooltip: 'Edit Retainer',
                          icon: const Icon(Icons.edit_outlined, size: 19),
                          onPressed: () => _openAddOrEditRetainer(existing: r),
                        ),
                        IconButton(
                          tooltip: 'Delete Retainer',
                          icon: const Icon(Icons.delete_outline,
                              color: AppColors.crimson, size: 19),
                          onPressed: () async {
                            final canDel = await DatabaseHelper.instance
                                .canActiveStaffDelete();
                            if (!canDel) {
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Delete permission is restricted for this Staff role.'),
                                    backgroundColor: Colors.red,
                                  ),
                                );
                              }
                              return;
                            }
                            final id = (r['id'] as num?)?.toInt() ?? 0;
                            if (id <= 0) return;
                            final ok = await _confirmDeleteDialog(
                              'Delete Recurring Retainer?',
                              'Remove "${r['service_name']}" for ${r['client_name']}?',
                            );
                            if (!ok || !mounted) return;
                            try {
                              await DatabaseHelper.instance
                                  .deleteRecurringRetainer(id);
                              FirestoreSyncService.instance
                                  .triggerBackgroundSync();
                              _loadData();
                            } catch (e) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Delete failed: $e')),
                              );
                            }
                          },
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

  Widget _kpiTile(String label, String val, Color color) {
    final theme = Theme.of(context);
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: theme.dividerColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.68),
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              val,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w900,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
