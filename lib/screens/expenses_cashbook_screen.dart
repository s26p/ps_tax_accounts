import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../database/database_helper.dart';
import '../services/csv_export_service.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';

class ExpensesCashbookScreen extends StatefulWidget {
  final bool embeddedInShell;
  final ValueListenable<int>? refreshSignal;
  final ValueListenable<int>? addExpenseSignal;

  const ExpensesCashbookScreen({
    super.key,
    this.embeddedInShell = false,
    this.refreshSignal,
    this.addExpenseSignal,
  });

  @override
  State<ExpensesCashbookScreen> createState() => _ExpensesCashbookScreenState();
}

class _ExpensesCashbookScreenState extends State<ExpensesCashbookScreen> {
  String _selectedFy = FinancialYear.allTime;
  String _modeFilter = 'All';
  String _expenseCategoryFilter = 'All';
  int _activeTab = 0; // 0: Daybook/Cashbook, 1: Expenses, 2: Profit & Loss

  bool _isLoading = true;
  bool _canViewProfit = true;
  double _totalIn = 0.0;
  double _totalOut = 0.0;
  double _fyTotalIn = 0.0;
  double _fyTotalOut = 0.0;
  double _totalBilling = 0.0;
  double _totalOutstanding = 0.0;

  List<Map<String, dynamic>> _cashbookEntries = [];
  List<Map<String, dynamic>> _expenses = [];
  Map<String, double> _categoryBreakdown = {};

  static const List<String> _expenseCategories = [
    'Office Rent',
    'Staff Salary',
    'Electricity & Internet',
    'Software & Subscriptions',
    'Travel & Conveyance',
    'Stationery & Printing',
    'Professional & Audit Fees',
    'Taxes & Govt Fees',
    'Miscellaneous',
  ];

  static const List<String> _paymentModes = [
    'Cash',
    'UPI / GPay',
    'Bank Transfer',
    'Card',
  ];

  @override
  void initState() {
    super.initState();
    _loadData();
    widget.refreshSignal?.addListener(_onSignalRefresh);
    widget.addExpenseSignal?.addListener(_onOpenExpenseTrigger);
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onSignalRefresh);
  }

  void _onSignalRefresh() {
    if (mounted) {
      _loadData();
    }
  }

  void _onOpenExpenseTrigger() {
    if (mounted) {
      _openExpenseModal();
    }
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_onSignalRefresh);
    widget.addExpenseSignal?.removeListener(_onOpenExpenseTrigger);
    FirestoreSyncService.instance.syncEventNotifier.removeListener(_onSignalRefresh);
    super.dispose();
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final db = DatabaseHelper.instance;
      final cashbook = await db.getCashbookData(
        fyLabel: _selectedFy,
        modeFilter: _modeFilter,
      );
      final unfilteredCashbook = _modeFilter == 'All'
          ? cashbook
          : await db.getCashbookData(
              fyLabel: _selectedFy,
              modeFilter: 'All',
            );
      final expenses = await db.getExpenses(
        fyLabel: _selectedFy,
        category: _expenseCategoryFilter,
      );
      final breakdown = await db.getExpenseBreakdownByCategory(
        fyLabel: _selectedFy,
      );
      final totals = await db.getDashboardTotals(fyLabel: _selectedFy);
      final perms = await db.getActiveOperatorPermissions();

      if (!mounted) return;
      setState(() {
        _canViewProfit = perms['canViewProfit'] ?? true;
        _cashbookEntries =
            (cashbook['entries'] as List).cast<Map<String, dynamic>>();
        _totalIn = (cashbook['totalIn'] as num?)?.toDouble() ?? 0.0;
        _totalOut = (cashbook['totalOut'] as num?)?.toDouble() ?? 0.0;
        _fyTotalIn =
            (unfilteredCashbook['totalIn'] as num?)?.toDouble() ?? _totalIn;
        _fyTotalOut =
            (unfilteredCashbook['totalOut'] as num?)?.toDouble() ?? _totalOut;
        _expenses = expenses;
        _categoryBreakdown = breakdown;
        _totalBilling = totals['billing'] ?? 0.0;
        _totalOutstanding = totals['outstanding'] ?? 0.0;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to load Cashbook & Expenses: $e')),
      );
    }
  }

  String _formatDate(String raw) {
    final dt = FinancialYear.parseDate(raw);
    if (dt == null) return raw;
    return '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year}';
  }

  String _rs(double val) => '₹${val.toStringAsFixed(2)}';

  Future<void> _deleteContra(int id) async {
    final canDel = await DatabaseHelper.instance.canActiveStaffDelete();
    if (!canDel) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Delete permission is restricted for this Staff role.'),
            backgroundColor: AppColors.crimson,
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Delete Contra Transfer?'),
        content: const Text(
          'Are you sure you want to permanently remove this Cash/Bank contra transfer?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.crimson),
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await DatabaseHelper.instance.deleteContraTransfer(id);
    FirestoreSyncService.instance.triggerBackgroundSync();
    if (!mounted) return;
    await _loadData();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Contra transfer deleted.')),
    );
  }

  Future<void> _openContraModal({Map<String, dynamic>? existing}) async {
    const baseAccounts = ['Cash', 'Bank', 'UPI'];
    String fromAcc = (existing?['from_account'] ?? 'Cash').toString().trim();
    if (fromAcc.isEmpty) fromAcc = 'Cash';
    String toAcc = (existing?['to_account'] ?? 'Bank').toString().trim();
    if (toAcc.isEmpty) toAcc = 'Bank';
    final fromOptions = <String>[
      ...baseAccounts,
      if (!baseAccounts.contains(fromAcc)) fromAcc,
    ];
    final toOptions = <String>[
      ...baseAccounts,
      if (!baseAccounts.contains(toAcc)) toAcc,
    ];
    final amountCtrl = TextEditingController(
      text: existing != null
          ? ((existing['amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)
          : '',
    );
    final refCtrl = TextEditingController(
      text: (existing?['reference_no'] ?? '').toString(),
    );
    final notesCtrl = TextEditingController(
      text: (existing?['notes'] ?? '').toString(),
    );
    DateTime transferDate =
        FinancialYear.parseDate(existing?['transfer_date']) ?? DateTime.now();
    String? modalError;
    bool isSaving = false;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            18,
            18,
            MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  existing == null
                      ? 'Contra Transfer (Cash ↔ Bank)'
                      : 'Edit Contra Transfer',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Theme.of(ctx).colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: fromAcc,
                        decoration:
                            const InputDecoration(labelText: 'From Account'),
                        items: fromOptions
                            .map((a) =>
                                DropdownMenuItem(value: a, child: Text(a)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setModal(() => fromAcc = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: toAcc,
                        decoration:
                            const InputDecoration(labelText: 'To Account'),
                        items: toOptions
                            .map((a) =>
                                DropdownMenuItem(value: a, child: Text(a)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setModal(() => toAcc = v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: amountCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Transfer Amount (₹)',
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: ctx,
                            initialDate: transferDate,
                            firstDate: DateTime(2020),
                            lastDate: DateTime(2035),
                          );
                          if (picked != null) {
                            setModal(() => transferDate = picked);
                          }
                        },
                        icon: const Icon(Icons.calendar_today_rounded, size: 16),
                        label: Text(
                          'Date: ${_formatDate(transferDate.toIso8601String().split('T').first)}',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: refCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Reference / UTR / Slip No. (Optional)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: notesCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Notes (Optional)',
                  ),
                ),
                if (modalError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    modalError!,
                    style: const TextStyle(
                      color: AppColors.crimson,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: isSaving
                        ? null
                        : () async {
                            if (fromAcc.toLowerCase() == toAcc.toLowerCase()) {
                              setModal(() => modalError =
                                  'From & To accounts must be different.');
                              return;
                            }
                            final amt =
                                double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                            if (amt <= 0) {
                              setModal(() =>
                                  modalError = 'Enter a valid amount > 0.');
                              return;
                            }
                            setModal(() {
                              modalError = null;
                              isSaving = true;
                            });
                            await DatabaseHelper.instance.saveContraTransfer({
                              if (existing?['id'] != null) 'id': existing!['id'],
                              'transfer_date': transferDate
                                  .toIso8601String()
                                  .split('T')
                                  .first,
                              'from_account': fromAcc,
                              'to_account': toAcc,
                              'amount': amt,
                              'reference_no': refCtrl.text.trim(),
                              'notes': notesCtrl.text.trim(),
                            });
                            FirestoreSyncService.instance
                                .triggerBackgroundSync();
                            if (ctx.mounted) Navigator.pop(ctx, true);
                          },
                    icon: const Icon(Icons.swap_horiz_rounded),
                    label: Text(
                      isSaving ? 'Saving...' : 'Save Contra Transfer',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    Future.delayed(const Duration(milliseconds: 350), () {
      amountCtrl.dispose();
      refCtrl.dispose();
      notesCtrl.dispose();
    });

    if (saved == true && mounted) {
      await _loadData();
    }
  }

  Future<void> _openExpenseModal({Map<String, dynamic>? existing}) async {
    final titleCtrl = TextEditingController(
      text: (existing?['title'] ?? '').toString(),
    );
    final vendorCtrl = TextEditingController(
      text: (existing?['vendor_name'] ?? '').toString(),
    );
    final amountCtrl = TextEditingController(
      text: existing != null
          ? ((existing['amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)
          : '',
    );
    final gstCtrl = TextEditingController(
      text: existing != null
          ? ((existing['gst_amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)
          : '0',
    );
    final notesCtrl = TextEditingController(
      text: (existing?['notes'] ?? '').toString(),
    );

    String category =
        (existing?['category'] ?? _expenseCategories.first).toString().trim();
    if (category.isEmpty) category = _expenseCategories.first;
    final categoryOptions = <String>[
      ..._expenseCategories,
      if (!_expenseCategories.contains(category)) category,
    ];
    String mode = (existing?['payment_mode'] ?? 'Cash').toString().trim();
    if (mode.isEmpty) mode = 'Cash';
    final modeOptions = <String>[
      ..._paymentModes,
      if (!_paymentModes.contains(mode)) mode,
    ];
    String gstType = (existing?['gst_type'] ?? 'LOCAL')
        .toString()
        .trim()
        .toUpperCase();
    if (gstType != 'INTERSTATE') {
      gstType = (gstType == 'INTER-STATE' ||
              gstType == 'INTER_STATE' ||
              gstType == 'IGST')
          ? 'INTERSTATE'
          : 'LOCAL';
    }
    DateTime expenseDate = FinancialYear.parseDate(existing?['expense_date']) ??
        DateTime.now();
    if (expenseDate.isBefore(DateTime(2020))) expenseDate = DateTime(2020);
    if (expenseDate.isAfter(DateTime(2035))) expenseDate = DateTime(2035);
    String? modalError;
    bool isSaving = false;
    String receiptPath = (existing?['receipt_path'] ?? '').toString();
    String receiptName = (existing?['receipt_name'] ?? '').toString();
    String receiptB64 = (existing?['receipt_b64'] ?? '').toString();

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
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
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          existing == null
                              ? 'Record Business Expense'
                              : 'Edit Expense',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: Theme.of(ctx).colorScheme.onSurface,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.pop(ctx, false),
                        ),
                      ],
                    ),
                    if (modalError != null) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: AppColors.crimsonSoft,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.crimsonBorder),
                        ),
                        child: Text(
                          modalError!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.crimson,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: titleCtrl,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Expense Title *',
                        hintText: 'e.g. Monthly Office Rent / Internet Bill',
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: category,
                      decoration: const InputDecoration(labelText: 'Category'),
                      items: categoryOptions
                          .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setModalState(() => category = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: amountCtrl,
                            keyboardType:
                                const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Amount (₹) *',
                              prefixText: '₹ ',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: gstCtrl,
                            keyboardType:
                                const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Input GST (₹)',
                              prefixText: '₹ ',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: gstType,
                      decoration: const InputDecoration(
                        labelText: 'Input GST Credit Type',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'LOCAL',
                          child: Text('Intra-State (CGST + SGST)'),
                        ),
                        DropdownMenuItem(
                          value: 'INTERSTATE',
                          child: Text('Inter-State (IGST)'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) setModalState(() => gstType = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: mode,
                            decoration:
                                const InputDecoration(labelText: 'Payment Mode'),
                            items: modeOptions
                                .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setModalState(() => mode = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final picked = await showDatePicker(
                                context: ctx,
                                initialDate: expenseDate,
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2035),
                              );
                              if (picked != null && ctx.mounted) {
                                setModalState(() => expenseDate = picked);
                              }
                            },
                            child: InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'Expense Date',
                                suffixIcon: Icon(Icons.calendar_today_rounded, size: 17),
                              ),
                              child: Text(
                                '${expenseDate.day.toString().padLeft(2, '0')}-${expenseDate.month.toString().padLeft(2, '0')}-${expenseDate.year}',
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: vendorCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Paid To / Vendor (Optional)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: notesCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Notes / Bill Ref (Optional)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await AppLockGate.runWithoutLock(
                          () => FilePicker.pickFiles(
                            type: FileType.custom,
                            allowedExtensions: const [
                              'jpg',
                              'jpeg',
                              'png',
                              'pdf',
                            ],
                          ),
                        );
                        if (picked.isEmpty) return;
                        final pf = picked.first;
                        final bytes = await pf.readAsBytes();
                        String targetPath = pf.path ?? '';
                        if (!kIsWeb) {
                          final appDir = await getApplicationDocumentsDirectory();
                          final dir = Directory(
                            p.join(appDir.path, 'expense_receipts'),
                          );
                          if (!await dir.exists()) {
                            await dir.create(recursive: true);
                          }
                          final safe = pf.name.replaceAll(
                            RegExp(r'[^a-zA-Z0-9._-]'),
                            '_',
                          );
                          final dest = File(
                            p.join(
                              dir.path,
                              '${DateTime.now().millisecondsSinceEpoch}_$safe',
                            ),
                          );
                          await dest.writeAsBytes(bytes, flush: true);
                          targetPath = dest.path;
                        }
                        if (!ctx.mounted) return;
                        setModalState(() {
                          receiptName = pf.name;
                          receiptPath = targetPath;
                          receiptB64 = bytes.length <= 180 * 1024
                              ? base64Encode(bytes)
                              : '';
                        });
                      },
                      icon: const Icon(Icons.camera_alt_outlined, size: 18),
                      label: Text(
                        receiptName.isEmpty
                            ? 'Attach Bill Photo / Receipt (Optional)'
                            : 'Attached: $receiptName',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.obsidian,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: isSaving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    color: Colors.white, strokeWidth: 2),
                              )
                            : const Icon(Icons.check_circle_outline_rounded),
                        label: Text(
                          isSaving
                              ? 'Saving...'
                              : (existing == null ? 'Save Expense' : 'Update Expense'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        onPressed: isSaving
                            ? null
                            : () async {
                                final cleanTitle = titleCtrl.text.trim();
                                final amt =
                                    double.tryParse(amountCtrl.text.trim());
                                final gstRaw = gstCtrl.text.trim();
                                final gstAmt = gstRaw.isEmpty
                                    ? 0.0
                                    : double.tryParse(gstRaw);

                                if (cleanTitle.isEmpty) {
                                  setModalState(() =>
                                      modalError = 'Please enter an expense title.');
                                  return;
                                }
                                if (amt == null || amt <= 0) {
                                  setModalState(() =>
                                      modalError = 'Enter a valid amount greater than 0.');
                                  return;
                                }
                                if (gstAmt == null || gstAmt < 0) {
                                  setModalState(() =>
                                      modalError = 'GST amount cannot be negative.');
                                  return;
                                }
                                if (gstAmt > amt) {
                                  setModalState(() => modalError =
                                      'Input GST cannot exceed total expense amount.');
                                  return;
                                }

                                setModalState(() {
                                  modalError = null;
                                  isSaving = true;
                                });
                                try {
                                  final payload = {
                                    'title': cleanTitle,
                                    'category': category,
                                    'vendor_name': vendorCtrl.text.trim(),
                                    'amount': amt,
                                    'gst_amount': gstAmt,
                                    'gst_type': gstType,
                                    'payment_mode': mode,
                                    'expense_date': expenseDate
                                        .toIso8601String()
                                        .split('T')
                                        .first,
                                    'receipt_path': receiptPath,
                                    'receipt_name': receiptName,
                                    'receipt_b64': receiptB64,
                                    'notes': notesCtrl.text.trim(),
                                  };
                                  if (existing == null) {
                                    await DatabaseHelper.instance
                                        .insertExpense(payload);
                                  } else {
                                    final id =
                                        (existing['id'] as num?)?.toInt() ?? 0;
                                    if (id <= 0) {
                                      throw StateError('Invalid expense ID.');
                                    }
                                    await DatabaseHelper.instance
                                        .updateExpense(id, payload);
                                  }
                                  FirestoreSyncService.instance
                                      .triggerBackgroundSync();
                                  if (ctx.mounted) Navigator.pop(ctx, true);
                                } catch (e) {
                                  if (ctx.mounted) {
                                    setModalState(() {
                                      isSaving = false;
                                      modalError = 'Failed to save expense: $e';
                                    });
                                  }
                                }
                              },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    Future.delayed(const Duration(milliseconds: 350), () {
      titleCtrl.dispose();
      vendorCtrl.dispose();
      amountCtrl.dispose();
      gstCtrl.dispose();
      notesCtrl.dispose();
    });

    if (saved == true) {
      await _loadData();
    }
  }

  Future<void> _deleteExpense(Map<String, dynamic> exp) async {
    final canDel = await DatabaseHelper.instance.canActiveStaffDelete();
    if (!mounted) return;
    if (!canDel) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Delete permission is restricted for this Staff role.'),
          backgroundColor: AppColors.crimson,
        ),
      );
      return;
    }
    final id = (exp['id'] as num?)?.toInt() ?? 0;
    if (id <= 0) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Delete Expense?'),
        content: Text('Delete "${exp['title']}" (${_rs((exp['amount'] as num?)?.toDouble() ?? 0)})?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.crimson),
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await DatabaseHelper.instance.deleteExpense(id);
      FirestoreSyncService.instance.triggerBackgroundSync();
      await _loadData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to delete expense: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool useModeTotals = _activeTab == 0;
    final double heroIn = useModeTotals ? _totalIn : _fyTotalIn;
    final double heroOut = useModeTotals ? _totalOut : _fyTotalOut;
    final double netCash = heroIn - heroOut;
    final String heroPeriodBadge = (useModeTotals && _modeFilter != 'All')
        ? '$_selectedFy • $_modeFilter'
        : _selectedFy;

    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        automaticallyImplyLeading: !widget.embeddedInShell,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.screenCashbook,
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
            ),
            Text(
              AppStrings.t(
                'Daybook, Business Expenses & P&L Statement',
                'தினசரி பதிவேடு, செலவுகள் & லாப-நஷ்ட அறிக்கை',
              ),
              style: const TextStyle(fontSize: 10.5, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Filter Financial Year',
            icon: const Icon(Icons.date_range_rounded),
            onSelected: (fy) {
              setState(() => _selectedFy = fy);
              _loadData();
            },
            itemBuilder: (_) => FinancialYear.options
                .map(
                  (fy) => PopupMenuItem<String>(
                    value: fy,
                    child: Row(
                      children: [
                        if (fy == _selectedFy)
                          Icon(
                            Icons.check_rounded,
                            size: 16,
                            color: Theme.of(context).colorScheme.primary,
                          )
                        else
                          const SizedBox(width: 16),
                        const SizedBox(width: 8),
                        Text(fy),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
          IconButton(
            tooltip: 'Export CSV (Cashbook / Expenses)',
            icon: const Icon(Icons.download_rounded),
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              final isExpTab = _activeTab == 1;
              final content = isExpTab
                  ? CsvExportService.buildExpensesCsv(_expenses)
                  : CsvExportService.buildCashbookCsv(_cashbookEntries);
              final prefix = isExpTab ? 'PSTC_Expenses' : 'PSTC_Cashbook';
              try {
                await CsvExportService.saveOrShareCsv(
                  context: context,
                  fileName:
                      '${prefix}_${DateTime.now().toIso8601String().split('T').first}.csv',
                  csvContent: content,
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
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadData,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        onPressed: () => _openExpenseModal(),
        icon: const Icon(Icons.remove_circle_outline_rounded),
        label: const Text(
          'Add Expense',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _loadData,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 96),
          children: [
            // Hero Net Cashbook Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [AppColors.deepInk, AppColors.obsidian, AppColors.charcoal],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(18),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.obsidian.withValues(alpha: 0.2),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'NET CASH FLOW ($heroPeriodBadge)',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.champagneGold,
                          letterSpacing: 0.8,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          netCash >= 0 ? 'SURPLUS' : 'DEFICIT',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: netCash >= 0
                                ? AppColors.emeraldBright
                                : AppColors.crimsonBright,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _rs(netCash),
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: _summaryPill(
                          'MONEY IN (RECEIPTS)',
                          _rs(heroIn),
                          AppColors.emeraldBright,
                          Icons.arrow_downward_rounded,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _summaryPill(
                          'EXPENSES OUT',
                          _rs(heroOut),
                          AppColors.crimsonBright,
                          Icons.arrow_upward_rounded,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Segmented Tabs
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: theme.cardColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: theme.dividerColor),
              ),
              child: Row(
                children: [
                  _tabBtn(0, 'Daybook', Icons.menu_book_rounded),
                  _tabBtn(1, 'Expenses', Icons.receipt_long_outlined),
                  _tabBtn(2, 'Profit & Loss', Icons.analytics_outlined),
                ],
              ),
            ),
            const SizedBox(height: 14),

            if (_isLoading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_activeTab == 0)
              _buildDaybookTab()
            else if (_activeTab == 1)
              _buildExpensesTab()
            else
              _buildProfitLossTab(),
          ],
        ),
      ),
    );
  }

  Widget _summaryPill(String label, String val, Color col, IconData icon) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: col),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9.2,
                    fontWeight: FontWeight.w700,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            val,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: col,
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabBtn(int idx, String label, IconData icon) {
    final sel = _activeTab == idx;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _activeTab = idx),
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: sel ? AppColors.obsidian : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon,
                  size: 15,
                  color: sel ? Colors.white : onSurface.withValues(alpha: 0.7)),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.8,
                  fontWeight: FontWeight.w700,
                  color: sel ? Colors.white : onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDaybookTab() {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final m in const ['All', 'Cash', 'UPI', 'Bank', 'Card'])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(
                      m,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _modeFilter == m ? Colors.white : onSurface,
                      ),
                    ),
                    selected: _modeFilter == m,
                    selectedColor: AppColors.obsidian,
                    backgroundColor: theme.cardColor,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      setState(() => _modeFilter = m);
                      _loadData();
                    },
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton.icon(
            onPressed: () => _openContraModal(),
            icon: const Icon(Icons.swap_horiz_rounded, size: 17),
            label: const Text('Contra (Cash ↔ Bank)'),
          ),
        ),
        const SizedBox(height: 8),
        if (_cashbookEntries.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(
                  'No cashbook transactions recorded for this filter yet.',
                  style: TextStyle(color: onSurface.withValues(alpha: 0.65)),
                ),
              ),
            ),
          )
        else
          ..._cashbookEntries.map((entry) {
            final typeStr = (entry['type'] ?? '').toString();
            final amt = (entry['amount'] as num?)?.toDouble() ?? 0.0;
            if (typeStr == 'CONTRA') {
              final rawCt = entry['raw'] is Map
                  ? Map<String, dynamic>.from(entry['raw'] as Map)
                  : null;
              final ctId = (entry['id'] as num?)?.toInt();
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.cardColor,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: AppColors.sapphire.withValues(alpha: 0.3),
                  ),
                ),
                child: InkWell(
                  onTap: rawCt == null
                      ? null
                      : () => _openContraModal(existing: rawCt),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor:
                            AppColors.sapphire.withValues(alpha: 0.12),
                        child: const Icon(
                          Icons.swap_horiz_rounded,
                          size: 18,
                          color: AppColors.sapphire,
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              (entry['title'] ?? 'Contra Transfer').toString(),
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                                color: onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${_formatDate((entry['date'] ?? '').toString())}'
                              '${(entry['subtitle'] ?? '').toString().trim().isNotEmpty ? ' • ${entry['subtitle']}' : ''}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: onSurface.withValues(alpha: 0.65),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        _rs(amt),
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                          color: AppColors.sapphire,
                        ),
                      ),
                      if (ctId != null && ctId > 0)
                        IconButton(
                          tooltip: 'Delete Contra',
                          onPressed: () => _deleteContra(ctId),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: AppColors.crimson,
                          ),
                        ),
                    ],
                  ),
                ),
              );
            }
            final isIn = typeStr == 'IN';
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.cardColor,
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: theme.dividerColor),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor:
                        isIn ? AppColors.emeraldSoft : AppColors.crimsonSoft,
                    child: Icon(
                      isIn
                          ? Icons.south_west_rounded
                          : Icons.north_east_rounded,
                      size: 18,
                      color: isIn ? AppColors.emerald : AppColors.crimson,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          (entry['title'] ?? '').toString(),
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: onSurface,
                          ),
                        ),
                        Text(
                          '${entry['subtitle']} • ${entry['mode']} • ${_formatDate((entry['date'] ?? '').toString())}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${isIn ? '+' : '-'} ${_rs(amt)}',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                      color: isIn ? AppColors.emerald : AppColors.crimson,
                    ),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildExpensesTab() {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final cat in ['All', ..._expenseCategories])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(
                      cat,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _expenseCategoryFilter == cat
                            ? Colors.white
                            : onSurface,
                      ),
                    ),
                    selected: _expenseCategoryFilter == cat,
                    selectedColor: AppColors.obsidian,
                    backgroundColor: theme.cardColor,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      setState(() => _expenseCategoryFilter = cat);
                      _loadData();
                    },
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (_expenses.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Text(
                    'No business expenses recorded yet.',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.obsidian,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => _openExpenseModal(),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Record First Expense'),
                  ),
                ],
              ),
            ),
          )
        else
          ..._expenses.map((exp) {
            final amt = (exp['amount'] as num?)?.toDouble() ?? 0.0;
            final gst = (exp['gst_amount'] as num?)?.toDouble() ?? 0.0;
            final expGt =
                (exp['gst_type'] ?? 'LOCAL').toString().trim().toUpperCase();
            final gstLabel = expGt == 'INTERSTATE' ? 'IGST' : 'Input GST';
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: theme.cardColor,
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: theme.dividerColor),
              ),
              child: ListTile(
                onTap: () => _openExpenseModal(existing: exp),
                leading: CircleAvatar(
                  backgroundColor: AppColors.crimsonSoft,
                  child: const Icon(
                    Icons.receipt_long_rounded,
                    color: AppColors.crimson,
                    size: 19,
                  ),
                ),
                title: Text(
                  (exp['title'] ?? 'Expense').toString(),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                  ),
                ),
                subtitle: Text(
                  '${exp['category']} • ${exp['payment_mode']} • ${_formatDate((exp['expense_date'] ?? '').toString())}'
                  '${gst > 0 ? ' • $gstLabel ₹${gst.toStringAsFixed(0)}' : ''}'
                  '${(exp['receipt_name'] ?? '').toString().trim().isNotEmpty ? ' • Receipt' : ''}',
                  style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if ((exp['receipt_path'] ?? '').toString().trim().isNotEmpty ||
                        (exp['receipt_b64'] ?? '').toString().trim().isNotEmpty)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'View Receipt',
                        icon: const Icon(
                          Icons.attachment_rounded,
                          size: 18,
                          color: AppColors.sapphire,
                        ),
                        onPressed: () => _previewExpenseReceipt(exp),
                      ),
                    Text(
                      '- ${_rs(amt)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 13.5,
                        color: AppColors.crimson,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        size: 18,
                        color: AppColors.textMuted,
                      ),
                      onPressed: () => _deleteExpense(exp),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Future<void> _previewExpenseReceipt(Map<String, dynamic> exp) async {
    final rPath = (exp['receipt_path'] ?? '').toString().trim();
    final rB64 = (exp['receipt_b64'] ?? '').toString().trim();
    final rName = (exp['receipt_name'] ?? 'Receipt').toString().trim();
    Uint8List? bytes;
    if (rPath.isNotEmpty) {
      final f = File(rPath);
      if (await f.exists()) {
        bytes = await f.readAsBytes();
      }
    }
    if (bytes == null && rB64.isNotEmpty) {
      bytes = base64Decode(rB64);
    }
    if (bytes == null || !mounted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Receipt file is not available on this device.')),
        );
      }
      return;
    }
    final isPdf = rName.toLowerCase().endsWith('.pdf');
    if (isPdf) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(rName),
          content: Text(
            'PDF Receipt (${(bytes!.length / 1024).toStringAsFixed(1)} KB) attached.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        ),
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppBar(
              title: Text(rName, overflow: TextOverflow.ellipsis),
              automaticallyImplyLeading: false,
              actions: [
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
            Flexible(
              child: InteractiveViewer(
                child: Image.memory(bytes!, fit: BoxFit.contain),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProfitLossTab() {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    if (!_canViewProfit) {
      return Card(
        child: const Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            children: [
              Icon(Icons.lock_outline_rounded, size: 40, color: AppColors.amber),
              SizedBox(height: 10),
              Text(
                'Profit & Loss Restricted',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              SizedBox(height: 6),
              Text(
                'Current Staff operator does not have permission to view P&L figures. Switch to Owner in Staff Roles to unlock.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      );
    }
    final double netProfit = _totalBilling - _fyTotalOut;
    final double realizedSurplus = _fyTotalIn - _fyTotalOut;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: theme.dividerColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'PROFIT & LOSS SUMMARY',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: onSurface.withValues(alpha: 0.6),
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(height: 12),
              _plRow('Gross Tax Invoice Billing', _rs(_totalBilling), onSurface),
              _plRow('Realized Receipts (Payments In)', _rs(_fyTotalIn), AppColors.emerald),
              _plRow('Pending Receivables', _rs(_totalOutstanding), AppColors.amber),
              const Divider(height: 18),
              _plRow('Less: Total Operating Expenses', '- ${_rs(_fyTotalOut)}', AppColors.crimson),
              const Divider(height: 18),
              _plRow(
                'Net Accrual Profit (Billing - Expenses)',
                _rs(netProfit),
                netProfit >= 0 ? AppColors.emerald : AppColors.crimson,
                bold: true,
              ),
              _plRow(
                'Net Cash Profit (Receipts - Expenses)',
                _rs(realizedSurplus),
                realizedSurplus >= 0 ? AppColors.emerald : AppColors.crimson,
                bold: true,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: theme.dividerColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'EXPENSE BREAKDOWN BY CATEGORY',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: onSurface.withValues(alpha: 0.6),
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(height: 10),
              if (_categoryBreakdown.isEmpty)
                Text(
                  'No expenses logged yet.',
                  style: TextStyle(
                    fontSize: 12,
                    color: onSurface.withValues(alpha: 0.6),
                  ),
                )
              else
                ..._categoryBreakdown.entries.map((e) {
                  final ratio = _fyTotalOut > 0
                      ? (e.value / _fyTotalOut).clamp(0.0, 1.0)
                      : 0.0;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              e.key,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${_rs(e.value)} (${(ratio * 100).toStringAsFixed(0)}%)',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: AppColors.crimson,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        LinearProgressIndicator(
                          value: ratio,
                          minHeight: 6,
                          borderRadius: BorderRadius.circular(4),
                          backgroundColor: theme.dividerColor,
                          color: AppColors.crimson,
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _plRow(String label, String value, Color valColor, {bool bold = false}) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: bold ? 13 : 12.2,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                color: onSurface,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: bold ? 14.5 : 13,
              fontWeight: FontWeight.w800,
              color: valColor,
            ),
          ),
        ],
      ),
    );
  }
}
