import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';

class PurchaseBillsScreen extends StatefulWidget {
  const PurchaseBillsScreen({super.key});

  @override
  State<PurchaseBillsScreen> createState() => _PurchaseBillsScreenState();
}

class _PurchaseBillsScreenState extends State<PurchaseBillsScreen> {
  bool _isLoading = true;
  String _selectedFy = FinancialYear.allTime;
  String _statusFilter = 'ALL';
  List<Map<String, dynamic>> _bills = [];

  @override
  void initState() {
    super.initState();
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
      final rows = await DatabaseHelper.instance.getPurchaseBills(
        fyLabel: _selectedFy,
        statusFilter: _statusFilter,
      );
      if (!mounted) return;
      setState(() {
        _bills = rows;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to load purchase bills: $e'),
          backgroundColor: AppColors.crimson,
        ),
      );
    }
  }

  Future<void> _openBillDialog([Map<String, dynamic>? existing]) async {
    final vendorCtrl = TextEditingController(
      text: (existing?['vendor_name'] ?? '').toString(),
    );
    final gstinCtrl = TextEditingController(
      text: (existing?['vendor_gstin'] ?? '').toString(),
    );
    final billNoCtrl = TextEditingController(
      text: (existing?['bill_number'] ?? '').toString(),
    );
    final dateCtrl = TextEditingController(
      text: (existing?['bill_date']?.toString().trim().isNotEmpty == true)
          ? existing!['bill_date'].toString()
          : DateTime.now().toIso8601String().split('T').first,
    );
    final taxableCtrl = TextEditingController(
      text: existing != null
          ? ((existing['taxable_amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)
          : '',
    );
    final gstCtrl = TextEditingController(
      text: existing != null
          ? ((existing['gst_amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)
          : '0',
    );
    final paidCtrl = TextEditingController(
      text: existing != null
          ? ((existing['paid_amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)
          : '0',
    );
    final notesCtrl = TextEditingController(
      text: (existing?['notes'] ?? '').toString(),
    );
    String docType = (existing?['doc_type'] ?? 'PURCHASE').toString();
    String gstType = (existing?['gst_type'] ?? 'LOCAL').toString();
    bool isRcm = ((existing?['is_rcm'] as num?)?.toInt() ?? 0) == 1;
    bool itcEligible = ((existing?['itc_eligible'] as num?)?.toInt() ?? 1) == 1;
    bool isMsme = ((existing?['is_msme'] as num?)?.toInt() ?? 0) == 1;
    final msmeUdyamCtrl = TextEditingController(
      text: (existing?['msme_udyam_no'] ?? '').toString(),
    );

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(
              existing == null ? 'Add Purchase Bill / Debit Note' : 'Edit Purchase Bill',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: docType,
                          decoration: const InputDecoration(labelText: 'Doc Type'),
                          items: const [
                            DropdownMenuItem(value: 'PURCHASE', child: Text('Purchase Bill')),
                            DropdownMenuItem(value: 'DEBIT_NOTE', child: Text('Debit Note')),
                          ],
                          onChanged: (v) {
                            if (v != null) setDlg(() => docType = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: gstType,
                          decoration: const InputDecoration(labelText: 'GST Type'),
                          items: const [
                            DropdownMenuItem(value: 'LOCAL', child: Text('CGST + SGST')),
                            DropdownMenuItem(value: 'INTERSTATE', child: Text('IGST')),
                          ],
                          onChanged: (v) {
                            if (v != null) setDlg(() => gstType = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: vendorCtrl,
                    decoration: const InputDecoration(labelText: 'Supplier / Vendor Name *'),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: gstinCtrl,
                          textCapitalization: TextCapitalization.characters,
                          decoration: const InputDecoration(labelText: 'Vendor GSTIN'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: billNoCtrl,
                          decoration: const InputDecoration(labelText: 'Bill / Inv No *'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: dateCtrl,
                    decoration: const InputDecoration(labelText: 'Bill Date (YYYY-MM-DD)'),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: taxableCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Taxable Base (₹) *'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: gstCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'GST Amt (₹)'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    children: [0, 5, 12, 18, 28].map((pct) {
                      return ActionChip(
                        label: Text('$pct% GST', style: const TextStyle(fontSize: 11)),
                        onPressed: () {
                          final base = double.tryParse(taxableCtrl.text.trim()) ?? 0.0;
                          setDlg(() {
                            gstCtrl.text = (base * pct / 100.0).toStringAsFixed(2);
                          });
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: paidCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Paid Amount (₹)'),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Reverse Charge (RCM)', style: TextStyle(fontSize: 13)),
                    value: isRcm,
                    onChanged: (v) => setDlg(() => isRcm = v),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Eligible for Input ITC (GSTR-3B)', style: TextStyle(fontSize: 13)),
                    value: itcEligible,
                    onChanged: (v) => setDlg(() => itcEligible = v),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'MSME Registered Vendor (Sec 43B(h))',
                      style: TextStyle(fontSize: 13),
                    ),
                    value: isMsme,
                    onChanged: (v) => setDlg(() => isMsme = v),
                  ),
                  if (isMsme)
                    TextField(
                      controller: msmeUdyamCtrl,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        labelText: 'Udyam Reg. No. (Optional)',
                        hintText: 'e.g. UDYAM-TN-02-0012345',
                      ),
                    ),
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
                  final taxBase = double.tryParse(taxableCtrl.text.trim()) ?? -1;
                  final gstVal = double.tryParse(gstCtrl.text.trim()) ?? 0.0;
                  final parsedDate = FinancialYear.parseDate(dateCtrl.text.trim());
                  if (vendorCtrl.text.trim().isEmpty ||
                      billNoCtrl.text.trim().isEmpty ||
                      parsedDate == null ||
                      taxBase <= 0 ||
                      gstVal < 0) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Enter valid Vendor, Bill No, YYYY-MM-DD Date, positive Taxable Base & non-negative GST.',
                        ),
                        backgroundColor: AppColors.crimson,
                      ),
                    );
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save Bill'),
              ),
            ],
          ),
        ),
      );
      if (ok == true) {
        final taxable = double.tryParse(taxableCtrl.text.trim()) ?? 0.0;
        final gstAmt = double.tryParse(gstCtrl.text.trim()) ?? 0.0;
        final cgst = gstType == 'INTERSTATE' ? 0.0 : double.parse((gstAmt / 2).toStringAsFixed(2));
        final sgst = gstType == 'INTERSTATE' ? 0.0 : double.parse((gstAmt - cgst).toStringAsFixed(2));
        final igst = gstType == 'INTERSTATE' ? gstAmt : 0.0;
        final total = double.parse((taxable + gstAmt).toStringAsFixed(2));
        final paid = (double.tryParse(paidCtrl.text.trim()) ?? 0.0).clamp(0.0, total);
        final status = paid >= total - 0.01
            ? 'PAID'
            : (paid > 0.01 ? 'PARTIAL' : 'PENDING');

        await DatabaseHelper.instance.savePurchaseBill({
          if (existing?['id'] != null) 'id': existing!['id'],
          'vendor_name': vendorCtrl.text.trim(),
          'vendor_gstin': gstinCtrl.text.trim().toUpperCase(),
          'bill_number': billNoCtrl.text.trim(),
          'bill_date': dateCtrl.text.trim(),
          'doc_type': docType,
          'gst_type': gstType,
          'taxable_amount': taxable,
          'cgst': cgst,
          'sgst': sgst,
          'igst': igst,
          'gst_amount': gstAmt,
          'total': total,
          'paid_amount': paid,
          'is_rcm': isRcm ? 1 : 0,
          'itc_eligible': itcEligible ? 1 : 0,
          'is_msme': isMsme ? 1 : 0,
          'msme_udyam_no': isMsme ? msmeUdyamCtrl.text.trim() : '',
          'payment_status': status,
          'notes': notesCtrl.text.trim(),
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      vendorCtrl.dispose();
      gstinCtrl.dispose();
      billNoCtrl.dispose();
      dateCtrl.dispose();
      taxableCtrl.dispose();
      gstCtrl.dispose();
      paidCtrl.dispose();
      msmeUdyamCtrl.dispose();
      notesCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final totalPurchase = _bills.fold<double>(
      0.0,
      (s, b) =>
          s +
          ((b['doc_type'] == 'DEBIT_NOTE' ? -1 : 1) *
              ((b['total'] as num?)?.toDouble() ?? 0.0)),
    );
    final totalPayable = _bills.fold<double>(0.0, (s, b) {
      if (b['doc_type'] == 'DEBIT_NOTE') return s;
      final tot = (b['total'] as num?)?.toDouble() ?? 0.0;
      final paid = (b['paid_amount'] as num?)?.toDouble() ?? 0.0;
      return s + (tot - paid).clamp(0.0, double.infinity);
    });
    final totalRcm = _bills.fold<double>(0.0, (s, b) {
      if (((b['is_rcm'] as num?)?.toInt() ?? 0) != 1) return s;
      final sign = b['doc_type'] == 'DEBIT_NOTE' ? -1.0 : 1.0;
      return s + sign * ((b['gst_amount'] as num?)?.toDouble() ?? 0.0);
    }).clamp(0.0, double.infinity);

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Text(
          AppStrings.t('Purchase Bills & RCM', 'கொள்முதல் பில்கள் & RCM'),
        ),
        actions: [
          DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              dropdownColor: AppColors.obsidian,
              value: _selectedFy,
              style: const TextStyle(color: Colors.white, fontSize: 12),
              items: FinancialYear.options
                  .map((f) => DropdownMenuItem(value: f, child: Text(f)))
                  .toList(),
              onChanged: (v) {
                if (v != null) {
                  _selectedFy = v;
                  _loadData();
                }
              },
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        onPressed: () => _openBillDialog(),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Purchase / DN'),
      ),
      body: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _statBox('Net Purchases', '₹${totalPurchase.toStringAsFixed(0)}', AppColors.obsidian),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _statBox('Vendor Due', '₹${totalPayable.toStringAsFixed(0)}', AppColors.crimson),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _statBox('RCM GST', '₹${totalRcm.toStringAsFixed(0)}', AppColors.amber),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: ['ALL', 'PENDING', 'PARTIAL', 'PAID'].map((st) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(st),
                          selected: _statusFilter == st,
                          onSelected: (_) {
                            _statusFilter = st;
                            _loadData();
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _bills.isEmpty
                    ? const Center(
                        child: Text(
                          'No purchase bills or debit notes recorded yet.',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 90),
                        itemCount: _bills.length,
                        itemBuilder: (_, i) {
                          final b = _bills[i];
                          final id = (b['id'] as num).toInt();
                          final tot = (b['total'] as num?)?.toDouble() ?? 0.0;
                          final gst = (b['gst_amount'] as num?)?.toDouble() ?? 0.0;
                          final isRcm = ((b['is_rcm'] as num?)?.toInt() ?? 0) == 1;
                          final itcOk = ((b['itc_eligible'] as num?)?.toInt() ?? 1) == 1;
                          final isMsme = ((b['is_msme'] as num?)?.toInt() ?? 0) == 1;
                          final udyamNo = (b['msme_udyam_no'] ?? '').toString().trim();
                          final status = (b['payment_status'] ?? 'PENDING').toString();
                          final rawBillDate = (b['bill_date'] ?? '').toString().trim();
                          DateTime? parsedBillDate = DateTime.tryParse(rawBillDate);
                          if (parsedBillDate == null) {
                            final parts = rawBillDate.split(RegExp(r'[-/]'));
                            if (parts.length == 3) {
                              final p0 = int.tryParse(parts[0]);
                              final p1 = int.tryParse(parts[1]);
                              final p2 = int.tryParse(parts[2]);
                              if (p0 != null && p1 != null && p2 != null) {
                                if (p0 > 1900) {
                                  parsedBillDate = DateTime(p0, p1, p2);
                                } else if (p2 > 1900) {
                                  parsedBillDate = DateTime(p2, p1, p0);
                                }
                              }
                            }
                          }
                          final ageDays = parsedBillDate == null
                              ? 0
                              : DateTime.now().difference(parsedBillDate).inDays;
                          final isPendingBill = status != 'PAID';
                          final is43bOverdue = isMsme && isPendingBill && ageDays > 45;
                          final is43bWarning =
                              isMsme && isPendingBill && ageDays >= 35 && ageDays <= 45;

                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: ListTile(
                              onTap: () => _openBillDialog(b),
                              title: Text(
                                '${b['vendor_name']} • ${b['bill_number']} (${b['doc_type'] == 'DEBIT_NOTE' ? 'DN' : 'BILL'})',
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${b['bill_date']} • GST: ₹${gst.toStringAsFixed(0)}'
                                    '${isRcm ? ' • RCM' : ''}'
                                    '${itcOk ? ' • ITC' : ''}'
                                    '${isMsme ? ' • MSME' : ''}',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                  if (udyamNo.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        'Udyam: $udyamNo',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey.shade600,
                                        ),
                                      ),
                                    ),
                                  if (isMsme && isPendingBill)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: is43bOverdue
                                              ? Colors.red.withValues(alpha: 0.12)
                                              : is43bWarning
                                                  ? Colors.orange.withValues(alpha: 0.14)
                                                  : Colors.teal.withValues(alpha: 0.10),
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                            color: is43bOverdue
                                                ? Colors.red.shade300
                                                : is43bWarning
                                                    ? Colors.orange.shade400
                                                    : Colors.teal.shade300,
                                          ),
                                        ),
                                        child: Text(
                                          is43bOverdue
                                              ? 'Sec 43B(h) Overdue: $ageDays days (>45d)'
                                              : is43bWarning
                                                  ? 'Sec 43B(h) Due Soon: $ageDays/45 days'
                                                  : 'MSME Sec 43B(h): $ageDays/45 days',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: is43bOverdue
                                                ? (isDark
                                                    ? AppColors.crimsonBright
                                                    : Colors.red.shade800)
                                                : is43bWarning
                                                    ? (isDark
                                                        ? AppColors.champagneGold
                                                        : Colors.orange.shade900)
                                                    : (isDark
                                                        ? AppColors.emeraldBright
                                                        : Colors.teal.shade800),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              trailing: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '₹${tot.toStringAsFixed(0)}',
                                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
                                  ),
                                  Text(
                                    status,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: status == 'PAID'
                                          ? AppColors.emerald
                                          : AppColors.crimson,
                                    ),
                                  ),
                                ],
                              ),
                              onLongPress: () async {
                                final canDel = await DatabaseHelper.instance
                                    .canActiveStaffDelete();
                                if (!context.mounted) return;
                                if (!canDel) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                          'Delete permission is restricted for this Staff role.'),
                                      backgroundColor: AppColors.crimson,
                                    ),
                                  );
                                  return;
                                }
                                final confirm = await showDialog<bool>(
                                  context: context,
                                  builder: (dCtx) => AlertDialog(
                                    title: const Text('Delete Purchase Bill?'),
                                    content: Text(
                                        'Permanently delete ${b['vendor_name']} (${b['bill_number']})?'),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.pop(dCtx, false),
                                        child: const Text('Cancel'),
                                      ),
                                      ElevatedButton(
                                        style: ElevatedButton.styleFrom(
                                            backgroundColor: AppColors.crimson),
                                        onPressed: () =>
                                            Navigator.pop(dCtx, true),
                                        child: const Text('Delete',
                                            style:
                                                TextStyle(color: Colors.white)),
                                      ),
                                    ],
                                  ),
                                );
                                if (confirm != true || !mounted) return;
                                await DatabaseHelper.instance
                                    .deletePurchaseBill(id);
                                FirestoreSyncService.instance
                                    .triggerBackgroundSync();
                                _loadData();
                              },
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _statBox(String label, String val, Color c) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          Text(
            val,
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: c),
          ),
          Text(
            label,
            style: const TextStyle(fontSize: 10.5, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}
