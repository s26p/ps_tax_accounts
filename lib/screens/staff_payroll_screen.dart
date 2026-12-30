import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../database/database_helper.dart';
import '../services/csv_export_service.dart';
import '../services/dossier_and_payslip_pdf_service.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../widgets/app_lock_gate.dart';

class StaffPayrollScreen extends StatefulWidget {
  const StaffPayrollScreen({super.key});

  @override
  State<StaffPayrollScreen> createState() => _StaffPayrollScreenState();
}

class _StaffPayrollScreenState extends State<StaffPayrollScreen> {
  bool _isLoading = true;
  late String _selectedMonth;
  List<Map<String, dynamic>> _entries = [];
  List<Map<String, dynamic>> _staffMembers = [];
  List<Map<String, dynamic>> _scorecard = [];

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedMonth = '${now.year}-${now.month.toString().padLeft(2, '0')}';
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
    super.dispose();
  }

  Future<void> _loadData() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final rows = await DatabaseHelper.instance.getStaffPayrollEntries(
        salaryMonth: _selectedMonth,
      );
      final staff = await DatabaseHelper.instance.getStaffMembers();
      final scores =
          await DatabaseHelper.instance.getStaffPerformanceScorecard(
        monthLabel: _selectedMonth == 'ALL' ? null : _selectedMonth,
      );
      if (!mounted) return;
      setState(() {
        _entries = rows;
        _staffMembers = staff;
        _scorecard = scores;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error loading payroll: $e')),
      );
    }
  }

  Future<void> _openPayrollDialog([Map<String, dynamic>? existing]) async {
    final names = _staffMembers
        .map((s) => (s['name'] ?? '').toString().trim())
        .where((n) => n.isNotEmpty)
        .toList();
    String staffName = (existing?['staff_name'] ??
            (names.isNotEmpty ? names.first : 'Admin / Proprietor'))
        .toString();
    if (!names.contains(staffName)) names.insert(0, staffName);
    String role = (existing?['role'] ?? 'STAFF').toString();

    final monthCtrl = TextEditingController(
      text: (existing?['salary_month'] ??
              (_selectedMonth == 'ALL'
                  ? '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}'
                  : _selectedMonth))
          .toString(),
    );
    final workCtrl = TextEditingController(
      text: ((existing?['working_days'] as num?)?.toDouble() ?? 26.0)
          .toStringAsFixed(0),
    );
    final presCtrl = TextEditingController(
      text: ((existing?['present_days'] as num?)?.toDouble() ?? 26.0)
          .toStringAsFixed(0),
    );
    final leaveCtrl = TextEditingController(
      text: ((existing?['leave_days'] as num?)?.toDouble() ?? 0.0)
          .toStringAsFixed(0),
    );
    final basicCtrl = TextEditingController(
      text: ((existing?['basic_salary'] as num?)?.toDouble() ?? 15000.0)
          .toStringAsFixed(0),
    );
    final commCtrl = TextEditingController(
      text: ((existing?['filing_commission'] as num?)?.toDouble() ?? 0.0)
          .toStringAsFixed(0),
    );
    final bonusCtrl = TextEditingController(
      text: ((existing?['bonus'] as num?)?.toDouble() ?? 0.0)
          .toStringAsFixed(0),
    );
    final dedCtrl = TextEditingController(
      text: ((existing?['deductions'] as num?)?.toDouble() ?? 0.0)
          .toStringAsFixed(0),
    );
    final notesCtrl = TextEditingController(
      text: (existing?['notes'] ?? '').toString(),
    );

    void autoSuggestCommission(String sName) {
      if (existing != null) return;
      final sc = _scorecard.where(
        (e) => (e['staffName'] ?? '').toString().toLowerCase() == sName.toLowerCase(),
      );
      if (sc.isNotEmpty) {
        final tasksFiled = (sc.first['tasksFiled'] as num?)?.toInt() ?? 0;
        final jobsDone = (sc.first['jobsCompleted'] as num?)?.toInt() ?? 0;
        commCtrl.text = ((tasksFiled + jobsDone) * 150).toString();
      }
    }

    autoSuggestCommission(staffName);

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) {
            final net = DatabaseHelper.computePayrollNetPayable({
              'working_days': double.tryParse(workCtrl.text.trim()) ?? 26.0,
              'present_days': double.tryParse(presCtrl.text.trim()) ?? 26.0,
              'basic_salary': double.tryParse(basicCtrl.text.trim()) ?? 0.0,
              'filing_commission': double.tryParse(commCtrl.text.trim()) ?? 0.0,
              'bonus': double.tryParse(bonusCtrl.text.trim()) ?? 0.0,
              'deductions': double.tryParse(dedCtrl.text.trim()) ?? 0.0,
            });
            return AlertDialog(
              title: Text(existing == null ? 'New Staff Payroll' : 'Edit Payroll'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: staffName,
                      decoration: const InputDecoration(labelText: 'Staff Name'),
                      items: names
                          .map((n) => DropdownMenuItem(value: n, child: Text(n)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setDlg(() {
                            staffName = v;
                            autoSuggestCommission(v);
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: monthCtrl,
                            decoration: const InputDecoration(
                                labelText: 'Month (YYYY-MM)'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: basicCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setDlg(() {}),
                            decoration: const InputDecoration(
                                labelText: 'Basic Salary (₹)'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: workCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) {
                              final w = double.tryParse(workCtrl.text) ?? 26.0;
                              final p = double.tryParse(presCtrl.text) ?? w;
                              leaveCtrl.text =
                                  (w - p).clamp(0.0, w).toStringAsFixed(0);
                              setDlg(() {});
                            },
                            decoration: const InputDecoration(labelText: 'Work Days'),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TextField(
                            controller: presCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) {
                              final w = double.tryParse(workCtrl.text) ?? 26.0;
                              final p = double.tryParse(presCtrl.text) ?? w;
                              leaveCtrl.text =
                                  (w - p).clamp(0.0, w).toStringAsFixed(0);
                              setDlg(() {});
                            },
                            decoration: const InputDecoration(labelText: 'Present'),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TextField(
                            controller: leaveCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'Leave'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: commCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setDlg(() {}),
                            decoration:
                                const InputDecoration(labelText: 'Filing Comm.'),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TextField(
                            controller: bonusCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setDlg(() {}),
                            decoration: const InputDecoration(labelText: 'Bonus'),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TextField(
                            controller: dedCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setDlg(() {}),
                            decoration:
                                const InputDecoration(labelText: 'Deduction'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.emerald.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        'Net Salary Payable: ₹${net.toStringAsFixed(2)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          color: AppColors.emerald,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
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
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Save Payroll'),
                ),
              ],
            );
          },
        ),
      );
      if (ok == true) {
        final matchStaff =
            _staffMembers.where((s) => s['name'] == staffName);
        if (matchStaff.isNotEmpty) {
          role = (matchStaff.first['role'] ?? 'STAFF').toString();
        }
        await DatabaseHelper.instance.saveStaffPayrollEntry({
          if (existing?['id'] != null) 'id': existing!['id'],
          'staff_name': staffName,
          'role': role,
          'salary_month': monthCtrl.text.trim(),
          'working_days': double.tryParse(workCtrl.text.trim()) ?? 26.0,
          'present_days': double.tryParse(presCtrl.text.trim()) ?? 26.0,
          'leave_days': double.tryParse(leaveCtrl.text.trim()) ?? 0.0,
          'basic_salary': double.tryParse(basicCtrl.text.trim()) ?? 0.0,
          'filing_commission': double.tryParse(commCtrl.text.trim()) ?? 0.0,
          'bonus': double.tryParse(bonusCtrl.text.trim()) ?? 0.0,
          'deductions': double.tryParse(dedCtrl.text.trim()) ?? 0.0,
          'notes': notesCtrl.text.trim(),
          'payment_status': existing?['payment_status'] ?? 'UNPAID',
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        monthCtrl.dispose();
        workCtrl.dispose();
        presCtrl.dispose();
        leaveCtrl.dispose();
        basicCtrl.dispose();
        commCtrl.dispose();
        bonusCtrl.dispose();
        dedCtrl.dispose();
        notesCtrl.dispose();
      });
    }
  }

  String _rs(num? v) => '₹${(v ?? 0).toDouble().toStringAsFixed(0)}';

  String _shiftMonth(String ym, int delta) {
    final parts = ym.split('-');
    final now = DateTime.now();
    final y = parts.length == 2 ? (int.tryParse(parts[0]) ?? now.year) : now.year;
    final m = parts.length == 2 ? (int.tryParse(parts[1]) ?? now.month) : now.month;
    final dt = DateTime(y, m + delta, 1);
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final totalNet = _entries.fold<double>(
        0.0, (s, e) => s + ((e['net_payable'] as num?)?.toDouble() ?? 0.0));
    final paidNet = _entries
        .where((e) => e['payment_status'] == 'PAID')
        .fold<double>(
            0.0, (s, e) => s + ((e['net_payable'] as num?)?.toDouble() ?? 0.0));

    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t(
                'Staff Attendance & Payroll',
                'பணியாளர் வருகை & சம்பளப் பதிவேடு',
              ),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const Text(
              'Attendance, Commission, Payslip PDF & Salary Expense',
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Export Payroll CSV',
            icon: const Icon(Icons.download_rounded),
            onPressed: _entries.isEmpty
                ? null
                : () {
                    final csv = CsvExportService.buildStaffPayrollCsv(_entries);
                    CsvExportService.saveOrShareCsv(
                      context: context,
                      fileName: 'Staff_Payroll_$_selectedMonth.csv',
                      csvContent: csv,
                      share: false,
                    );
                  },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: Theme.of(context).brightness == Brightness.dark
            ? AppColors.sapphireBright
            : AppColors.obsidian,
        foregroundColor: Colors.white,
        onPressed: () => _openPayrollDialog(),
        icon: const Icon(Icons.add_rounded),
        label: Text(AppStrings.t('Add Salary Slip', 'சம்பளப் பதிவு')),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('All Months'),
                        selected: _selectedMonth == 'ALL',
                        onSelected: (_) {
                          _selectedMonth = 'ALL';
                          _loadData();
                        },
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.chevron_left_rounded),
                            tooltip: 'Previous Month',
                            onPressed: () {
                              final base = _selectedMonth == 'ALL'
                                  ? '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}'
                                  : _selectedMonth;
                              _selectedMonth = _shiftMonth(base, -1);
                              _loadData();
                            },
                          ),
                          ChoiceChip(
                            label: Text(
                              _selectedMonth == 'ALL'
                                  ? '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}'
                                  : _selectedMonth,
                            ),
                            selected: _selectedMonth != 'ALL',
                            onSelected: (_) {
                              if (_selectedMonth == 'ALL') {
                                final now = DateTime.now();
                                _selectedMonth =
                                    '${now.year}-${now.month.toString().padLeft(2, '0')}';
                                _loadData();
                              }
                            },
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.chevron_right_rounded),
                            tooltip: 'Next Month',
                            onPressed: () {
                              final base = _selectedMonth == 'ALL'
                                  ? '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}'
                                  : _selectedMonth;
                              _selectedMonth = _shiftMonth(base, 1);
                              _loadData();
                            },
                          ),
                        ],
                      ),
                      Text(
                        'Paid: ${_rs(paidNet)} / ${_rs(totalNet)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _entries.isEmpty
                      ? Center(
                          child: Text(
                            AppStrings.t(
                              'No payroll slips yet. Tap + Add Salary Slip.',
                              'சம்பளப் பதிவுகள் இல்லை.',
                            ),
                            style: TextStyle(color: Theme.of(context).hintColor),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 90),
                          itemCount: _entries.length,
                          itemBuilder: (_, idx) {
                            final p = _entries[idx];
                            final id = (p['id'] as num).toInt();
                            final isPaid = p['payment_status'] == 'PAID';
                            return Card(
                              margin: const EdgeInsets.only(bottom: 10),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '${p['staff_name']} • ${p['salary_month']}',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 14.5,
                                            ),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: (isPaid
                                                    ? AppColors.emerald
                                                    : AppColors.amber)
                                                .withValues(alpha: 0.14),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            isPaid ? 'PAID' : 'UNPAID',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                              color: isPaid
                                                  ? AppColors.emerald
                                                  : AppColors.amber,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Present: ${p['present_days']}/${p['working_days']}d | Basic: ${_rs(p['basic_salary'] as num?)} | Comm: ${_rs(p['filing_commission'] as num?)} | Net: ${_rs(p['net_payable'] as num?)}',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      children: [
                                        OutlinedButton.icon(
                                          onPressed: () =>
                                              _openPayrollDialog(p),
                                          icon: const Icon(Icons.edit_outlined,
                                              size: 16),
                                          label: const Text('Edit'),
                                        ),
                                        OutlinedButton.icon(
                                          onPressed: () async {
                                            try {
                                              final bytes =
                                                  await DossierAndPayslipPdfService
                                                      .generateSalarySlipPdf(
                                                payroll: p,
                                              );
                                              if (!mounted) return;
                                              await AppLockGate.runWithoutLock(
                                                () => Printing.layoutPdf(
                                                  onLayout: (_) async => bytes,
                                                ),
                                              );
                                            } catch (e) {
                                              if (!context.mounted) return;
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                SnackBar(
                                                  content: Text(
                                                    'Unable to generate payslip PDF: $e',
                                                  ),
                                                ),
                                              );
                                            }
                                          },
                                          icon: const Icon(
                                              Icons.picture_as_pdf_outlined,
                                              size: 16),
                                          label: const Text('Payslip PDF'),
                                        ),
                                        if (!isPaid)
                                          ElevatedButton.icon(
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: AppColors.emerald,
                                              foregroundColor: Colors.white,
                                            ),
                                            onPressed: () async {
                                              try {
                                                await DatabaseHelper.instance
                                                    .markStaffPayrollPaidAsExpense(
                                                  payrollId: id,
                                                );
                                                FirestoreSyncService.instance
                                                    .triggerBackgroundSync();
                                                await _loadData();
                                                if (!context.mounted) return;
                                                ScaffoldMessenger.of(context)
                                                    .showSnackBar(
                                                  const SnackBar(
                                                    content: Text(
                                                      'Marked PAID & recorded in Office Salary Expenses!',
                                                    ),
                                                  ),
                                                );
                                              } catch (e) {
                                                if (!context.mounted) return;
                                                ScaffoldMessenger.of(context)
                                                    .showSnackBar(
                                                  SnackBar(
                                                    content: Text(
                                                      'Failed to post salary expense: $e',
                                                    ),
                                                    backgroundColor:
                                                        AppColors.crimson,
                                                  ),
                                                );
                                              }
                                            },
                                            icon: const Icon(
                                                Icons.check_circle_outline,
                                                size: 16),
                                            label:
                                                const Text('Pay & Expense'),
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
            ),
    );
  }
}
