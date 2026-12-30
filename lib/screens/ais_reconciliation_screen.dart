import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../database/database_helper.dart';
import '../services/ais_reconciliation_service.dart';
import '../services/csv_export_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';

class AisReconciliationScreen extends StatefulWidget {
  final int? initialCustomerId;

  const AisReconciliationScreen({super.key, this.initialCustomerId});

  @override
  State<AisReconciliationScreen> createState() =>
      _AisReconciliationScreenState();
}

class _AisReconciliationScreenState extends State<AisReconciliationScreen> {
  bool _isLoading = true;
  String _selectedFy = FinancialYear.current;
  int? _customerId;
  String _statusFilter = 'ALL';
  List<Map<String, dynamic>> _customers = [];
  List<Map<String, dynamic>> _aisParsed = [];
  List<Map<String, dynamic>> _reconciledRows = [];
  final _pasteCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _customerId = widget.initialCustomerId;
    _loadBaseData();
  }

  @override
  void dispose() {
    _pasteCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadBaseData() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final custs = await DatabaseHelper.instance.getCustomers();
      if (!mounted) return;
      setState(() {
        _customers = custs;
        _isLoading = false;
      });
      if (_aisParsed.isNotEmpty) {
        await _runMatch();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error loading AIS workbench: $e')),
      );
    }
  }

  Future<void> _runMatch() async {
    final db = DatabaseHelper.instance;
    if (_customers.isEmpty) {
      _customers = await db.getCustomers();
    }
    final custById = <int, Map<String, dynamic>>{};
    for (final c in _customers) {
      final cid = (c['id'] as num?)?.toInt();
      if (cid != null && cid > 0) custById[cid] = c;
    }

    final invoices = _customerId != null && _customerId! > 0
        ? await db.getCustomerInvoices(_customerId!)
        : await db.getInvoices();
    final payments = await db.getAllPayments();

    final booksMap = <String, Map<String, dynamic>>{};
    for (final inv in invoices) {
      if (_selectedFy != FinancialYear.allTime &&
          !FinancialYear.matches(inv['invoice_date'], _selectedFy)) {
        continue;
      }
      final dt = (inv['doc_type'] ?? 'INVOICE').toString().toUpperCase();
      if (dt == 'QUOTATION') continue;
      final cid = (inv['customer_id'] as num?)?.toInt();
      final cust = cid != null ? custById[cid] : null;
      final invBiz = (inv['business_name'] ?? cust?['business_name'] ?? '').toString().trim();
      final invName = (inv['customer_name'] ?? cust?['name'] ?? '').toString().trim();
      final cname = invBiz.isNotEmpty
          ? invBiz
          : (invName.isNotEmpty ? invName : 'Client');
      final pan = (inv['customer_pan'] ?? cust?['pan'] ?? '')
          .toString()
          .trim()
          .toUpperCase();
      final sub = ((inv['subtotal'] as num?)?.toDouble() ?? 0.0) -
          ((inv['discount_amount'] as num?)?.toDouble() ?? 0.0);
      final sign = dt == 'CREDIT_NOTE' ? -1.0 : 1.0;
      final b = booksMap.putIfAbsent(
        cname.toLowerCase(),
        () => {
          'category': 'CONSULTANCY / SALES',
          'deductor_name': cname,
          'tan_pan': pan,
          'amount': 0.0,
          'tds_amount': 0.0,
        },
      );
      if ((b['tan_pan'] as String).isEmpty && pan.isNotEmpty) {
        b['tan_pan'] = pan;
      }
      b['amount'] = ((b['amount'] as double) + sign * sub);
    }

    for (final p in payments) {
      final cid = (p['customer_id'] as num?)?.toInt();
      if (_customerId != null && _customerId! > 0 && cid != _customerId) {
        continue;
      }
      if (_selectedFy != FinancialYear.allTime &&
          !FinancialYear.matches(p['payment_date'], _selectedFy)) {
        continue;
      }
      final tds = (p['tds_amount'] as num?)?.toDouble() ?? 0.0;
      if (tds <= 0) continue;
      final cust = cid != null ? custById[cid] : null;
      final pBiz = (cust?['business_name'] ?? '').toString().trim();
      final pName = (p['customer_name'] ?? cust?['name'] ?? '').toString().trim();
      final cname = pBiz.isNotEmpty
          ? pBiz
          : (pName.isNotEmpty ? pName : 'Client');
      final pan = (cust?['pan'] ?? '').toString().trim().toUpperCase();
      final b = booksMap.putIfAbsent(
        cname.toLowerCase(),
        () => {
          'category': '26AS TDS CREDIT',
          'deductor_name': cname,
          'tan_pan': pan,
          'amount': 0.0,
          'tds_amount': 0.0,
        },
      );
      if ((b['tan_pan'] as String).isEmpty && pan.isNotEmpty) {
        b['tan_pan'] = pan;
      }
      b['tds_amount'] = ((b['tds_amount'] as double) + tds);
    }

    final res = AisReconciliationService.reconcile(
      aisEntries: _aisParsed,
      bookEntries: booksMap.values.toList(),
    );
    if (!mounted) return;
    setState(() => _reconciledRows = res);
  }

  Future<void> _importAisFile() async {
    try {
      final picked = await AppLockGate.runWithoutLock(
        () => FilePicker.pickFile(
          dialogTitle: 'Select AIS / TIS / Form 26AS CSV or JSON',
          type: FileType.custom,
          allowedExtensions: ['csv', 'json', 'txt', 'tsv'],
        ),
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      final raw = utf8.decode(bytes, allowMalformed: true);
      final parsed = AisReconciliationService.parseAisOr26AsText(raw);
      if (parsed.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No AIS entries detected. Format: Category, Deductor Name, TAN/PAN, Amount, TDS',
            ),
          ),
        );
        return;
      }
      _aisParsed = parsed;
      await _runMatch();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to read AIS file: $e')),
      );
    }
  }

  Future<void> _openPasteDialog() async {
    _pasteCtrl.text =
        '194J,ABC Enterprises Pvt Ltd,CHE A12345B,150000,15000\n'
        'SFT-004,Bank Savings Interest,MUMC09876D,24500,0';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Paste AIS / 26AS CSV Rows'),
        content: TextField(
          controller: _pasteCtrl,
          maxLines: 7,
          decoration: const InputDecoration(
            hintText: 'Category, Deductor/Source, TAN/PAN, Amount, TDS',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Parse & Match'),
          ),
        ],
      ),
    );
    if (ok == true) {
      _aisParsed =
          AisReconciliationService.parseAisOr26AsText(_pasteCtrl.text);
      await _runMatch();
    }
  }

  String _clientLabel() {
    if (_customerId == null || _customerId! <= 0) return 'All Clients / Practice';
    final m = _customers.where((c) => (c['id'] as num?)?.toInt() == _customerId);
    if (m.isEmpty) return 'Client #$_customerId';
    return (m.first['business_name']?.toString().trim().isNotEmpty == true
            ? m.first['business_name']
            : m.first['name'])
        .toString();
  }

  String _rs(num? v) => '₹${(v ?? 0).toDouble().toStringAsFixed(0)}';

  @override
  Widget build(BuildContext context) {
    final matched =
        _reconciledRows.where((r) => r['status'] == 'MATCHED').length;
    final mismatch =
        _reconciledRows.where((r) => r['status'] == 'AMOUNT_MISMATCH').length;
    final onlyAis =
        _reconciledRows.where((r) => r['status'] == 'ONLY_IN_AIS').length;
    final onlyBooks =
        _reconciledRows.where((r) => r['status'] == 'ONLY_IN_BOOKS').length;
    final visible = _statusFilter == 'ALL'
        ? _reconciledRows
        : _reconciledRows.where((r) => r['status'] == _statusFilter).toList();

    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t(
                'AIS / TIS & 26AS Checker',
                'AIS / TIS & Form 26AS ஒப்பீடு',
              ),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const Text(
              'Cross-check Portal Income & TDS against Books',
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Export CSV',
            icon: const Icon(Icons.table_view_rounded),
            onPressed: _reconciledRows.isEmpty
                ? null
                : () {
                    final csv = CsvExportService.buildAisReconciliationCsv(
                        _reconciledRows);
                    CsvExportService.saveOrShareCsv(
                      context: context,
                      fileName: 'AIS_26AS_Reconciliation.csv',
                      csvContent: csv,
                      share: false,
                    );
                  },
          ),
          IconButton(
            tooltip: 'Print / Share PDF',
            icon: const Icon(Icons.picture_as_pdf_rounded),
            onPressed: _reconciledRows.isEmpty
                ? null
                : () async {
                    final bytes = await AisReconciliationService
                        .generateReconciliationPdf(
                      clientName: _clientLabel(),
                      fyLabel: _selectedFy,
                      rows: _reconciledRows,
                    );
                    if (!mounted) return;
                    await AppLockGate.runWithoutLock(
                      () => Printing.layoutPdf(onLayout: (_) async => bytes),
                    );
                  },
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<int?>(
                          initialValue: _customers.any((c) => c['id'] == _customerId)
                              ? _customerId
                              : null,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Assessee / Client',
                            isDense: true,
                          ),
                          items: [
                            const DropdownMenuItem<int?>(
                              value: null,
                              child: Text('All Office / Clients'),
                            ),
                            ..._customers.map((c) {
                              final cid = (c['id'] as num).toInt();
                              final label =
                                  (c['business_name']?.toString().trim().isNotEmpty == true
                                          ? c['business_name']
                                          : c['name'])
                                      .toString();
                              return DropdownMenuItem<int?>(
                                value: cid,
                                child: Text(label, overflow: TextOverflow.ellipsis),
                              );
                            }),
                          ],
                          onChanged: (v) {
                            _customerId = v;
                            _runMatch();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<String>(
                          initialValue: FinancialYear.options.contains(_selectedFy)
                              ? _selectedFy
                              : FinancialYear.allTime,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'FY',
                            isDense: true,
                          ),
                          items: FinancialYear.options
                              .map((fy) =>
                                  DropdownMenuItem(value: fy, child: Text(fy)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) {
                              _selectedFy = v;
                              _runMatch();
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _importAisFile,
                          icon: const Icon(Icons.upload_file_rounded, size: 18),
                          label: const Text('Import AIS / 26AS File'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _openPasteDialog,
                          icon: const Icon(Icons.content_paste_rounded, size: 18),
                          label: const Text('Paste Rows'),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_reconciledRows.isNotEmpty)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: Row(
                      children: [
                        ('ALL', 'All (${_reconciledRows.length})'),
                        ('MATCHED', 'Matched ($matched)'),
                        ('AMOUNT_MISMATCH', 'Mismatch ($mismatch)'),
                        ('ONLY_IN_AIS', 'Only AIS ($onlyAis)'),
                        ('ONLY_IN_BOOKS', 'Only Books ($onlyBooks)'),
                      ].map((chip) {
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(chip.$2, style: const TextStyle(fontSize: 11.5)),
                            selected: _statusFilter == chip.$1,
                            onSelected: (_) =>
                                setState(() => _statusFilter = chip.$1),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                Expanded(
                  child: _reconciledRows.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              AppStrings.t(
                                'Import AIS / TIS / Form 26AS CSV or JSON to automatically flag unreported SFT interest or TDS credit mismatches before ITR filing.',
                                'ITR தாக்கல் செய்வதற்கு முன் AIS / 26AS வருமான மற்றும் TDS வித்தியாசங்களைச் சரிபார்க்க கோப்பை இறக்குமதி செய்க.',
                              ),
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Theme.of(context).hintColor),
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                          itemCount: visible.length,
                          itemBuilder: (_, idx) {
                            final r = visible[idx];
                            final st = (r['status'] ?? '').toString();
                            final col = st == 'MATCHED'
                                ? AppColors.emerald
                                : (st == 'AMOUNT_MISMATCH'
                                    ? AppColors.amber
                                    : AppColors.crimson);
                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                title: Text(
                                  '${r['deductor_name']} (${r['category']})',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700, fontSize: 13),
                                ),
                                subtitle: Text(
                                  'TAN/PAN: ${r['tan_pan']} • AIS: ${_rs(r['ais_amount'] as num?)} (TDS ${_rs(r['ais_tds'] as num?)}) | Books: ${_rs(r['books_amount'] as num?)} (TDS ${_rs(r['books_tds'] as num?)})',
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                                trailing: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: col.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    st.replaceAll('_', ' '),
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: col,
                                    ),
                                  ),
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
