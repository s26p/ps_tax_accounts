import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';

class BankStatementReconciler {
  static List<String> _splitCsvLine(String line) {
    final out = <String>[];
    final buf = StringBuffer();
    bool inQuotes = false;
    for (int i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == ',' && !inQuotes) {
        out.add(buf.toString().trim());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    out.add(buf.toString().trim());
    return out;
  }

  static double _parseAmount(String raw) {
    final cleaned = raw
        .replaceAll(',', '')
        .replaceAll('₹', '')
        .replaceAll('Rs.', '')
        .replaceAll('Rs', '')
        .replaceAll('INR', '')
        .trim();
    if (cleaned.isEmpty || cleaned == '-') return 0.0;
    return double.tryParse(cleaned) ?? 0.0;
  }

  static List<Map<String, dynamic>> parseCsv(
    String rawCsv, {
    String batchName = 'Bank CSV',
  }) {
    final lines = rawCsv
        .split(RegExp(r'\r?\n'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (lines.length < 2) return [];

    int headerIndex = 0;
    List<String> headers = [];
    for (int i = 0; i < lines.length && i < 15; i++) {
      final cols = _splitCsvLine(lines[i]).map((c) => c.toLowerCase()).toList();
      final joined = cols.join(' ');
      if (joined.contains('date') &&
          (joined.contains('debit') ||
              joined.contains('withdrawal') ||
              joined.contains('credit') ||
              joined.contains('deposit') ||
              joined.contains('amount') ||
              joined.contains('narration') ||
              joined.contains('particular'))) {
        headerIndex = i;
        headers = cols;
        break;
      }
    }
    if (headers.isEmpty) {
      headers = _splitCsvLine(lines.first).map((c) => c.toLowerCase()).toList();
    }

    int findCol(List<String> keywords, {int fallback = -1}) {
      for (int i = 0; i < headers.length; i++) {
        final h = headers[i];
        for (final kw in keywords) {
          if (kw.length <= 3 && (h.contains('dr/cr') || h.contains('cr/dr'))) {
            continue;
          }
          final isMatch = (kw.contains(' ') || kw.length >= 4)
              ? h.contains(kw)
              : RegExp('(?:^|[^a-z0-9])${RegExp.escape(kw)}(?:\$|[^a-z0-9])')
                  .hasMatch(h);
          if (isMatch) return i;
        }
      }
      return fallback;
    }

    final dateCol = findCol(['txn date', 'value date', 'date'], fallback: 0);
    final descCol = findCol(
      ['narration', 'particular', 'description', 'remarks', 'details'],
      fallback: 1,
    );
    final refCol = findCol(['ref', 'chq', 'cheque', 'utr']);
    final debitCol = findCol(['debit', 'withdrawal', 'dr amt', 'dr']);
    final creditCol = findCol(['credit', 'deposit', 'cr amt', 'cr']);
    final amountCol = findCol(['amount']);
    final typeCol = findCol(['type', 'dr/cr', 'cr/dr']);
    final balCol = findCol(['balance']);

    final results = <Map<String, dynamic>>[];
    for (int r = headerIndex + 1; r < lines.length; r++) {
      final cols = _splitCsvLine(lines[r]);
      if (cols.length < 2) continue;

      String colAt(int idx) =>
          (idx >= 0 && idx < cols.length) ? cols[idx].trim() : '';

      final txnDate = colAt(dateCol);
      final desc = colAt(descCol);
      if (txnDate.isEmpty && desc.isEmpty) continue;
      if (txnDate.toLowerCase().contains('opening') ||
          desc.toLowerCase().contains('closing balance')) {
        continue;
      }

      double debit = debitCol >= 0 ? _parseAmount(colAt(debitCol)).abs() : 0.0;
      double credit =
          creditCol >= 0 ? _parseAmount(colAt(creditCol)).abs() : 0.0;

      if (debit == 0 && credit == 0 && amountCol >= 0) {
        final rawAmt = _parseAmount(colAt(amountCol));
        final kind = colAt(typeCol).toUpperCase();
        if (kind.contains('CR') || (kind.isEmpty && rawAmt > 0)) {
          credit = rawAmt.abs();
        } else {
          debit = rawAmt.abs();
        }
      }

      if (debit <= 0 && credit <= 0) continue;

      final bal = balCol >= 0 && colAt(balCol).isNotEmpty
          ? _parseAmount(colAt(balCol))
          : null;

      results.add({
        'batch_name': batchName,
        'txn_date': txnDate,
        'description': desc,
        'reference_no': refCol >= 0 ? colAt(refCol) : '',
        'credit_amount': double.parse(credit.toStringAsFixed(2)),
        'debit_amount': double.parse(debit.toStringAsFixed(2)),
        'balance': bal,
        'match_status': 'UNMATCHED',
      });
    }
    return results;
  }

  static ({
    String matchStatus,
    String? entityType,
    int? entityId,
    String? label,
  }) findAutoMatch({
    required Map<String, dynamic> bankRow,
    required List<Map<String, dynamic>> payments,
    required List<Map<String, dynamic>> expenses,
    required Set<int> usedPaymentIds,
    required Set<int> usedExpenseIds,
  }) {
    final credit = (bankRow['credit_amount'] as num?)?.toDouble() ?? 0.0;
    final debit = (bankRow['debit_amount'] as num?)?.toDouble() ?? 0.0;
    final txnDt = FinancialYear.parseDate(bankRow['txn_date']);

    bool closeDate(dynamic rawOther) {
      if (txnDt == null) return true;
      final other = FinancialYear.parseDate(rawOther);
      if (other == null) return true;
      return txnDt.difference(other).inDays.abs() <= 7;
    }

    if (credit > 0) {
      for (final p in payments) {
        final pid = (p['id'] as num?)?.toInt();
        if (pid == null || usedPaymentIds.contains(pid)) continue;
        final mode = (p['payment_mode'] ?? '').toString().trim().toLowerCase();
        if (mode == 'cash') continue;
        final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
        if ((amt - credit).abs() <= 0.5 && closeDate(p['payment_date'])) {
          usedPaymentIds.add(pid);
          return (
            matchStatus: 'MATCHED_PAYMENT',
            entityType: 'payment',
            entityId: pid,
            label:
                'Payment #$pid (${p['payment_mode'] ?? 'Bank'}) ₹${amt.toStringAsFixed(2)}',
          );
        }
      }
    }

    if (debit > 0) {
      for (final e in expenses) {
        final eid = (e['id'] as num?)?.toInt();
        if (eid == null || usedExpenseIds.contains(eid)) continue;
        final mode = (e['payment_mode'] ?? '').toString().trim().toLowerCase();
        if (mode == 'cash') continue;
        final amt = (e['amount'] as num?)?.toDouble() ?? 0.0;
        if ((amt - debit).abs() <= 0.5 && closeDate(e['expense_date'])) {
          usedExpenseIds.add(eid);
          return (
            matchStatus: 'MATCHED_EXPENSE',
            entityType: 'expense',
            entityId: eid,
            label:
                'Expense: ${e['title'] ?? '#$eid'} ₹${amt.toStringAsFixed(2)}',
          );
        }
      }
    }

    return (
      matchStatus: 'UNMATCHED',
      entityType: null,
      entityId: null,
      label: null,
    );
  }
}

class BankReconciliationScreen extends StatefulWidget {
  const BankReconciliationScreen({super.key});

  @override
  State<BankReconciliationScreen> createState() =>
      _BankReconciliationScreenState();
}

class _BankReconciliationScreenState extends State<BankReconciliationScreen> {
  bool _isLoading = true;
  String _statusFilter = 'ALL';
  List<Map<String, dynamic>> _rows = [];
  List<Map<String, dynamic>> _customers = [];
  List<Map<String, dynamic>> _invoices = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final db = DatabaseHelper.instance;
      final res = await Future.wait([
        db.getBankTransactions(),
        db.getCustomers(),
        db.getInvoices(),
      ]);
      if (!mounted) return;
      setState(() {
        _rows = res[0];
        _customers = res[1];
        _invoices = res[2];
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _importCsvFile() async {
    final picked = await AppLockGate.runWithoutLock(
      () => FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['csv', 'txt'],
      ),
    );
    if (picked.isEmpty) return;
    final pf = picked.first;
    final bytes = await pf.readAsBytes();
    final content = utf8.decode(bytes, allowMalformed: true);
    await _processImportedCsv(content, batchName: pf.name);
  }

  Future<void> _pasteCsvDialog() async {
    final ctrl = TextEditingController();
    String? content;
    try {
      content = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Paste Bank Statement CSV'),
          content: TextField(
            controller: ctrl,
            maxLines: 8,
            decoration: const InputDecoration(
              hintText:
                  'Date,Description,Ref,Withdrawal,Deposit,Balance\n25-12-2026,NEFT ABC Traders,UTR123,,5000.00,45000.00',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: const Text('Import & Match'),
            ),
          ],
        ),
      );
    } finally {
      Future.delayed(const Duration(milliseconds: 350), ctrl.dispose);
    }
    if (content != null && content.trim().isNotEmpty && mounted) {
      await _processImportedCsv(content, batchName: 'Pasted CSV');
    }
  }

  Future<void> _processImportedCsv(
    String rawCsv, {
    required String batchName,
  }) async {
    final parsed = BankStatementReconciler.parseCsv(
      rawCsv,
      batchName: batchName,
    );
    if (parsed.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not find Date/Debit/Credit rows in that CSV.',
          ),
          backgroundColor: AppColors.amber,
        ),
      );
      return;
    }

    final db = DatabaseHelper.instance;
    final payments = await db.getAllPayments();
    final expenses = await db.getExpenses();
    final usedPayments = <int>{};
    final usedExpenses = <int>{};
    for (final existing in _rows) {
      final eId = (existing['matched_entity_id'] as num?)?.toInt();
      if (eId == null) continue;
      final eType = (existing['matched_entity_type'] ?? '').toString();
      if (eType == 'payment') {
        usedPayments.add(eId);
      } else if (eType == 'expense') {
        usedExpenses.add(eId);
      }
    }

    final enriched = <Map<String, dynamic>>[];
    int matched = 0;
    for (final row in parsed) {
      final match = BankStatementReconciler.findAutoMatch(
        bankRow: row,
        payments: payments,
        expenses: expenses,
        usedPaymentIds: usedPayments,
        usedExpenseIds: usedExpenses,
      );
      if (match.matchStatus != 'UNMATCHED') matched++;
      enriched.add({
        ...row,
        'match_status': match.matchStatus,
        'matched_entity_type': match.entityType,
        'matched_entity_id': match.entityId,
        'matched_label': match.label,
      });
    }

    await db.insertBankTransactionsBatch(enriched);
    await _loadData();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Imported ${enriched.length} bank rows • Auto-matched: $matched',
        ),
        backgroundColor: AppColors.emerald,
      ),
    );
  }

  Future<void> _recordCreditAsPayment(Map<String, dynamic> bankRow) async {
    if (_customers.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please add a client first before recording a receipt.'),
            backgroundColor: AppColors.amber,
          ),
        );
      }
      return;
    }
    int selectedCustId = (_customers.first['id'] as num).toInt();
    int? selectedInvId;
    final creditAmt = (bankRow['credit_amount'] as num?)?.toDouble() ?? 0.0;
    final txnDt =
        FinancialYear.parseDate(bankRow['txn_date']) ?? DateTime.now();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final unpaidInvs = _invoices.where((inv) {
            final cid = (inv['customer_id'] as num?)?.toInt();
            final dt =
                (inv['doc_type'] ?? 'INVOICE').toString().toUpperCase();
            final tot = (inv['total'] as num?)?.toDouble() ?? 0.0;
            final paid = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
            return cid == selectedCustId &&
                (dt.isEmpty || dt == 'INVOICE') &&
                (tot - paid) > 0.01;
          }).toList();

          return AlertDialog(
            title: Text(
              'Record Credit ₹${creditAmt.toStringAsFixed(2)} as Payment',
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${bankRow['description'] ?? ''}',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(ctx)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: 0.7),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: selectedCustId,
                  decoration: const InputDecoration(
                    labelText: 'Client',
                    border: OutlineInputBorder(),
                  ),
                  items: _customers.map((c) {
                    final cid = (c['id'] as num).toInt();
                    final label = (c['business_name']
                                ?.toString()
                                .trim()
                                .isNotEmpty ==
                            true
                        ? c['business_name']
                        : c['name'])
                        .toString();
                    return DropdownMenuItem(
                      value: cid,
                      child: Text(label, overflow: TextOverflow.ellipsis),
                    );
                  }).toList(),
                  onChanged: (v) {
                    if (v != null) {
                      setModalState(() {
                        selectedCustId = v;
                        selectedInvId = null;
                      });
                    }
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int?>(
                  initialValue: selectedInvId,
                  decoration: const InputDecoration(
                    labelText: 'Invoice (Optional)',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('General Client Advance / On Account'),
                    ),
                    ...unpaidInvs.map((inv) {
                      final iid = (inv['id'] as num).toInt();
                      final due = ((inv['total'] as num?)?.toDouble() ?? 0.0) -
                          ((inv['paid_amount'] as num?)?.toDouble() ?? 0.0);
                      return DropdownMenuItem<int?>(
                        value: iid,
                        child: Text(
                          '${inv['invoice_number']} (Due ₹${due.toStringAsFixed(0)})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      );
                    }),
                  ],
                  onChanged: (v) => setModalState(() => selectedInvId = v),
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
                  backgroundColor: AppColors.emerald,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  final db = DatabaseHelper.instance;
                  int paymentId = 0;
                  if (selectedInvId != null && selectedInvId! > 0) {
                    paymentId = await db.recordInvoicePayment(
                      invoiceId: selectedInvId!,
                      amount: creditAmt,
                      paymentMode: 'Bank Transfer',
                      notes:
                          'Bank Reco: ${bankRow['description'] ?? ''} ${bankRow['reference_no'] ?? ''}',
                      paymentDate: txnDt,
                    );
                  } else {
                    paymentId = await db.insertPayment({
                      'customer_id': selectedCustId,
                      'invoice_id': null,
                      'amount': creditAmt,
                      'tds_amount': 0.0,
                      'payment_date': txnDt.toIso8601String(),
                      'payment_mode': 'Bank Transfer',
                      'notes':
                          'Bank Reco: ${bankRow['description'] ?? ''} ${bankRow['reference_no'] ?? ''}',
                    });
                  }
                  await db.updateBankTransactionMatch(
                    id: (bankRow['id'] as num).toInt(),
                    matchStatus: 'MATCHED_PAYMENT',
                    matchedEntityType: 'payment',
                    matchedEntityId: paymentId,
                    matchedLabel: 'Recorded Payment #$paymentId',
                  );
                  if (ctx.mounted) Navigator.pop(ctx, true);
                },
                child: const Text('Save & Match'),
              ),
            ],
          );
        },
      ),
    );
    if (saved == true) _loadData();
  }

  Future<void> _recordDebitAsExpense(Map<String, dynamic> bankRow) async {
    final debitAmt = (bankRow['debit_amount'] as num?)?.toDouble() ?? 0.0;
    final txnDt =
        FinancialYear.parseDate(bankRow['txn_date']) ?? DateTime.now();
    final titleCtrl = TextEditingController(
      text: (bankRow['description'] ?? 'Bank Debit').toString(),
    );
    String category = 'Miscellaneous';

    bool? saved;
    try {
      saved = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModalState) => AlertDialog(
            title: Text('Add Expense ₹${debitAmt.toStringAsFixed(2)}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Expense Title',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  decoration: const InputDecoration(
                    labelText: 'Category',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    'Office Rent',
                    'Staff Salary',
                    'Electricity & Internet',
                    'Software & Subscriptions',
                    'Travel & Conveyance',
                    'Stationery & Printing',
                    'Professional & Audit Fees',
                    'Taxes & Govt Fees',
                    'Miscellaneous',
                  ]
                      .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setModalState(() => category = v);
                  },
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
                  backgroundColor:
                      Theme.of(ctx).brightness == Brightness.dark
                          ? AppColors.sapphireBright
                          : AppColors.obsidian,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  final db = DatabaseHelper.instance;
                  final eid = await db.insertExpense({
                    'title': titleCtrl.text.trim().isNotEmpty
                        ? titleCtrl.text.trim()
                        : 'Bank Expense',
                    'category': category,
                    'amount': debitAmt,
                    'gst_amount': 0.0,
                    'gst_type': 'LOCAL',
                    'payment_mode': 'Bank Transfer',
                    'expense_date': txnDt.toIso8601String(),
                    'receipt_ref': (bankRow['reference_no'] ?? '').toString(),
                    'notes': (bankRow['description'] ?? '').toString(),
                  });
                  await db.updateBankTransactionMatch(
                    id: (bankRow['id'] as num).toInt(),
                    matchStatus: 'MATCHED_EXPENSE',
                    matchedEntityType: 'expense',
                    matchedEntityId: eid,
                    matchedLabel: 'Recorded Expense #$eid',
                  );
                  if (ctx.mounted) Navigator.pop(ctx, true);
                },
                child: const Text('Save Expense'),
              ),
            ],
          ),
        ),
      );
    } finally {
      Future.delayed(const Duration(milliseconds: 350), titleCtrl.dispose);
    }
    if (saved == true && mounted) _loadData();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final total = _rows.length;
    final matched = _rows
        .where((r) =>
            r['match_status'] == 'MATCHED_PAYMENT' ||
            r['match_status'] == 'MATCHED_EXPENSE')
        .length;
    final unmatched =
        _rows.where((r) => r['match_status'] == 'UNMATCHED').length;
    final visible = _statusFilter == 'ALL'
        ? _rows
        : _rows.where((r) => r['match_status'] == _statusFilter).toList();

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Text(
          AppStrings.t('Bank Statement Reconciliation', 'வங்கி ஸ்டேட்மென்ட் ஒப்பீடு'),
        ),
        actions: [
          if (_rows.isNotEmpty)
            IconButton(
              tooltip: 'Clear Imported Rows',
              onPressed: () async {
                final canDel =
                    await DatabaseHelper.instance.canActiveStaffDelete();
                if (!context.mounted) return;
                if (!canDel) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Delete permission is restricted for this Staff role.'),
                      backgroundColor: Colors.red,
                    ),
                  );
                  return;
                }
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: const Text('Clear Bank Statement Rows?'),
                    content: const Text(
                      'This will remove all imported bank statement rows from the reconciliation register.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dCtx, false),
                        child: const Text('Cancel'),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red.shade700,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => Navigator.pop(dCtx, true),
                        child: const Text('Clear All'),
                      ),
                    ],
                  ),
                );
                if (confirm != true) return;
                await DatabaseHelper.instance.clearBankTransactions();
                _loadData();
              },
              icon: const Icon(Icons.delete_sweep_rounded),
            ),
        ],
      ),
      body: Column(
        children: [
          Container(
            color: theme.cardColor,
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isDark
                              ? AppColors.sapphireBright
                              : AppColors.obsidian,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: _importCsvFile,
                        icon: const Icon(Icons.upload_file_rounded, size: 18),
                        label: const Text('Import Bank CSV'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: theme.colorScheme.onSurface,
                        side: BorderSide(color: theme.dividerColor),
                        padding: const EdgeInsets.symmetric(
                          vertical: 12,
                          horizontal: 14,
                        ),
                      ),
                      onPressed: _pasteCsvDialog,
                      icon: const Icon(Icons.content_paste_rounded, size: 18),
                      label: const Text('Paste CSV'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _miniStat(
                      'Total',
                      '$total',
                      isDark ? AppColors.sapphireBright : AppColors.obsidian,
                    ),
                    _miniStat('Matched', '$matched', AppColors.emerald),
                    _miniStat('Unmatched', '$unmatched', AppColors.amber),
                  ],
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ('ALL', 'All'),
                      ('UNMATCHED', 'Unmatched'),
                      ('MATCHED_PAYMENT', 'Matched Receipts'),
                      ('MATCHED_EXPENSE', 'Matched Expenses'),
                      ('IGNORED', 'Ignored'),
                    ].map((pair) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(pair.$2),
                          selected: _statusFilter == pair.$1,
                          onSelected: (_) =>
                              setState(() => _statusFilter = pair.$1),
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
                : visible.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            'Upload your bank statement CSV (SBI / HDFC / ICICI / Axis / Canara) to auto-match receipts and expenses.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: theme.colorScheme.onSurface
                                  .withValues(alpha: 0.65),
                            ),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(14),
                        itemCount: visible.length,
                        itemBuilder: (ctx, i) {
                          final row = visible[i];
                          final credit =
                              (row['credit_amount'] as num?)?.toDouble() ?? 0.0;
                          final debit =
                              (row['debit_amount'] as num?)?.toDouble() ?? 0.0;
                          final isCredit = credit > 0;
                          final status =
                              (row['match_status'] ?? 'UNMATCHED').toString();
                          final Color statusColor = switch (status) {
                            'MATCHED_PAYMENT' || 'MATCHED_EXPENSE' =>
                              AppColors.emerald,
                            'IGNORED' => Colors.grey,
                            _ => AppColors.amber,
                          };
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        '${row['txn_date']} ${(row['reference_no'] ?? '').toString().isNotEmpty ? '• Ref: ${row['reference_no']}' : ''}',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: theme.colorScheme.onSurface
                                              .withValues(alpha: 0.65),
                                        ),
                                      ),
                                      Text(
                                        isCredit
                                            ? '+ ₹${credit.toStringAsFixed(2)}'
                                            : '- ₹${debit.toStringAsFixed(2)}',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w900,
                                          fontSize: 15,
                                          color: isCredit
                                              ? AppColors.emerald
                                              : AppColors.crimson,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    (row['description'] ?? '').toString(),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: statusColor.withValues(
                                            alpha: 0.12,
                                          ),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          status == 'UNMATCHED'
                                              ? 'Unmatched'
                                              : ((row['matched_label'] ?? status)
                                                  .toString()),
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: statusColor,
                                          ),
                                        ),
                                      ),
                                      const Spacer(),
                                      if (status == 'UNMATCHED') ...[
                                        TextButton(
                                          onPressed: () async {
                                            await DatabaseHelper.instance
                                                .updateBankTransactionMatch(
                                              id: (row['id'] as num).toInt(),
                                              matchStatus: 'IGNORED',
                                              matchedLabel: 'Ignored',
                                            );
                                            _loadData();
                                          },
                                          child: const Text('Ignore'),
                                        ),
                                        const SizedBox(width: 4),
                                        ElevatedButton(
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: isCredit
                                                ? AppColors.emerald
                                                : (isDark
                                                    ? AppColors.sapphireBright
                                                    : AppColors.obsidian),
                                            foregroundColor: Colors.white,
                                            visualDensity:
                                                VisualDensity.compact,
                                          ),
                                          onPressed: () => isCredit
                                              ? _recordCreditAsPayment(row)
                                              : _recordDebitAsExpense(row),
                                          child: Text(
                                            isCredit
                                                ? 'Record Payment'
                                                : 'Add Expense',
                                          ),
                                        ),
                                      ],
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

  Widget _miniStat(String label, String val, Color color) {
    return Column(
      children: [
        Text(
          val,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w900,
            color: color,
          ),
        ),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: Theme.of(context)
                .colorScheme
                .onSurface
                .withValues(alpha: 0.65),
          ),
        ),
      ],
    );
  }
}
