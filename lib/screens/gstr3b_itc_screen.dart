import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../database/database_helper.dart';
import '../services/csv_export_service.dart';
import '../services/firestore_sync_service.dart';
import '../services/tax_calculator_service.dart';
import '../services/tax_report_pdf_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';

class Gstr2bReconciler {
  static List<Map<String, dynamic>> parsePortalFileContent(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return [];
    final results = <Map<String, dynamic>>[];

    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        final decoded = jsonDecode(trimmed);
        final root = decoded is Map
            ? ((decoded['data'] is Map) ? decoded['data'] as Map : decoded)
            : null;
        final docData = (root?['docdata'] is Map) ? root!['docdata'] as Map : root;
        final b2b = docData?['b2b'];
        if (b2b is List) {
          for (final supplier in b2b) {
            if (supplier is! Map) continue;
            final gstin = (supplier['ctin'] ?? supplier['gstin'] ?? '')
                .toString()
                .trim()
                .toUpperCase();
            final supplierName =
                (supplier['trdnm'] ?? supplier['supplier_name'] ?? gstin)
                    .toString()
                    .trim();
            final invList = supplier['inv'];
            if (invList is List) {
              for (final inv in invList) {
                if (inv is! Map) continue;
                final invNo = (inv['inum'] ?? inv['invoice_no'] ?? '')
                    .toString()
                    .trim();
                double igst =
                    ((inv['igst'] ?? inv['iamt']) as num?)?.toDouble() ?? 0.0;
                double cgst =
                    ((inv['cgst'] ?? inv['camt']) as num?)?.toDouble() ?? 0.0;
                double sgst =
                    ((inv['sgst'] ?? inv['samt']) as num?)?.toDouble() ?? 0.0;
                double txVal = (inv['txval'] as num?)?.toDouble() ?? 0.0;
                final itemsList = inv['items'];
                if (itemsList is List && itemsList.isNotEmpty) {
                  for (final rawItem in itemsList) {
                    if (rawItem is! Map) continue;
                    final det = rawItem['itm_det'] is Map
                        ? rawItem['itm_det'] as Map
                        : rawItem;
                    txVal += (det['txval'] as num?)?.toDouble() ?? 0.0;
                    igst +=
                        ((det['igst'] ?? det['iamt']) as num?)?.toDouble() ??
                            0.0;
                    cgst +=
                        ((det['cgst'] ?? det['camt']) as num?)?.toDouble() ??
                            0.0;
                    sgst +=
                        ((det['sgst'] ?? det['samt']) as num?)?.toDouble() ??
                            0.0;
                  }
                }
                results.add({
                  'gstin': gstin,
                  'supplier_name': supplierName,
                  'invoice_no': invNo,
                  'taxable': txVal,
                  'tax': igst + cgst + sgst,
                });
              }
            }
          }
        } else if (decoded is List) {
          for (final row in decoded) {
            if (row is! Map) continue;
            final tax = ((row['tax'] ?? row['itc'] ?? row['gst_amount']) as num?)
                    ?.toDouble() ??
                0.0;
            results.add({
              'gstin': (row['gstin'] ?? '').toString().trim().toUpperCase(),
              'supplier_name':
                  (row['supplier_name'] ?? row['vendor_name'] ?? '').toString().trim(),
              'invoice_no': (row['invoice_no'] ?? row['inum'] ?? '').toString().trim(),
              'taxable': (row['taxable'] as num?)?.toDouble() ?? 0.0,
              'tax': tax,
            });
          }
        }
        if (results.isNotEmpty) return results;
      } catch (_) {}
    }

    // CSV fallback: GSTIN, Supplier Name, Invoice No, Tax/ITC Amount
    final lines = trimmed
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    for (int i = 0; i < lines.length; i++) {
      final cols = lines[i]
          .split(',')
          .map((c) => c.replaceAll('"', '').trim())
          .toList();
      if (cols.length < 3) continue;
      if (i == 0 && cols.first.toLowerCase().contains('gstin')) continue;
      final gstin = cols[0].toUpperCase();
      final supplier = cols[1];
      final invNo = cols[2];
      final tax = cols.length > 3 ? (double.tryParse(cols[3]) ?? 0.0) : 0.0;
      results.add({
        'gstin': gstin,
        'supplier_name': supplier,
        'invoice_no': invNo,
        'taxable': 0.0,
        'tax': tax,
      });
    }
    return results;
  }

  static List<Map<String, dynamic>> reconcile({
    required List<Map<String, dynamic>> portalDocs,
    required List<Map<String, dynamic>> bookExpenses,
  }) {
    final unmatchedBooks = bookExpenses
        .where((e) => ((e['gst_amount'] as num?)?.toDouble() ?? 0.0) > 0.0)
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final matchedBookKeys = <String>{};
    final out = <Map<String, dynamic>>[];

    String bookKeyFor(Map<String, dynamic> b, int index) {
      final src = (b['source_type'] ?? 'BOOK').toString();
      final idPart = b['id']?.toString() ?? 'idx_$index';
      return '${src}_$idPart';
    }

    for (final p in portalDocs) {
      final pGstin = (p['gstin'] ?? '').toString().trim().toUpperCase();
      final pInv = (p['invoice_no'] ?? '').toString().trim().toUpperCase();
      final pSup = (p['supplier_name'] ?? '').toString().trim().toLowerCase();
      final pTax = (p['tax'] as num?)?.toDouble() ?? 0.0;

      Map<String, dynamic>? match;
      for (int i = 0; i < unmatchedBooks.length; i++) {
        final b = unmatchedBooks[i];
        final bKey = bookKeyFor(b, i);
        if (matchedBookKeys.contains(bKey)) continue;
        final bGstin =
            (b['vendor_gstin'] ?? '').toString().trim().toUpperCase();
        final bInv =
            (b['invoice_no'] ?? b['receipt_ref'] ?? '').toString().trim().toUpperCase();
        final bVendor =
            (b['vendor_name'] ?? b['title'] ?? '').toString().trim().toLowerCase();
        final exactInvMatch =
            pGstin.isNotEmpty &&
            bGstin == pGstin &&
            pInv.isNotEmpty &&
            bInv == pInv;
        final softMatch = pSup.isNotEmpty &&
            bVendor.isNotEmpty &&
            (bVendor.contains(pSup) || pSup.contains(bVendor)) &&
            (((b['gst_amount'] as num?)?.toDouble() ?? 0.0) - pTax).abs() <= 5.0;
        if (exactInvMatch || softMatch) {
          match = b;
          matchedBookKeys.add(bKey);
          break;
        }
      }

      if (match == null) {
        out.add({
          'status': 'ONLY_IN_2B',
          'gstin': pGstin,
          'supplier_name': p['supplier_name'] ?? pGstin,
          'invoice_no': pInv,
          'portal_tax': pTax,
          'books_tax': 0.0,
        });
      } else {
        final bTax = (match['gst_amount'] as num?)?.toDouble() ?? 0.0;
        final matchedExact = (pTax - bTax).abs() <= 2.0;
        out.add({
          'status': matchedExact ? 'MATCHED' : 'MISMATCH',
          'gstin': pGstin,
          'supplier_name': p['supplier_name'] ?? match['vendor_name'] ?? '',
          'invoice_no': pInv.isNotEmpty
              ? pInv
              : (match['invoice_no'] ?? match['receipt_ref'] ?? '').toString(),
          'portal_tax': pTax,
          'books_tax': bTax,
        });
      }
    }

    for (int i = 0; i < unmatchedBooks.length; i++) {
      final b = unmatchedBooks[i];
      if (matchedBookKeys.contains(bookKeyFor(b, i))) continue;
      final bTax = (b['gst_amount'] as num?)?.toDouble() ?? 0.0;
      out.add({
        'status': 'ONLY_IN_BOOKS',
        'gstin': (b['vendor_gstin'] ?? '').toString().toUpperCase(),
        'supplier_name': (b['vendor_name'] ?? b['title'] ?? 'Expense').toString(),
        'invoice_no':
            (b['invoice_no'] ?? b['receipt_ref'] ?? '#${b['id'] ?? ''}').toString(),
        'portal_tax': 0.0,
        'books_tax': bTax,
      });
    }

    return out;
  }
}

class Gstr3bItcScreen extends StatefulWidget {
  const Gstr3bItcScreen({super.key});

  @override
  State<Gstr3bItcScreen> createState() => _Gstr3bItcScreenState();
}

class _Gstr3bItcScreenState extends State<Gstr3bItcScreen> {
  bool _byMonth = false;
  DateTime _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month, 1);
  String _selectedFy = FinancialYear.allTime;
  bool _isLoading = true;
  Map<String, dynamic> _summary = {};
  List<Map<String, dynamic>> _reconRows = [];
  String _reconFilter = 'ALL';
  final Set<String> _heldItcKeys = <String>{};

  // Composition CMP-08 & QRMP PMT-06 Estimators
  final _cmpTurnCtrl = TextEditingController(text: '1200000');
  String _cmpBizType = 'TRADER_MANUFACTURER';
  final _pmtPrevCashCtrl = TextEditingController(text: '60000');
  final _pmtOutTaxCtrl = TextEditingController(text: '45000');
  final _pmtItcCtrl = TextEditingController(text: '28000');
  final _pmtCashLedgCtrl = TextEditingController(text: '0');
  final _pmtCrLedgCtrl = TextEditingController(text: '0');
  bool _pmtPrevQuarterly = true;

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  @override
  void initState() {
    super.initState();
    _load();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted) _load();
  }

  @override
  void dispose() {
    _cmpTurnCtrl.dispose();
    _pmtPrevCashCtrl.dispose();
    _pmtOutTaxCtrl.dispose();
    _pmtItcCtrl.dispose();
    _pmtCashLedgCtrl.dispose();
    _pmtCrLedgCtrl.dispose();
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final data = await DatabaseHelper.instance.getGstr3bItcSummary(
        fyLabel: _byMonth ? null : _selectedFy,
        month: _byMonth ? _selectedMonth : null,
      );
      if (!mounted) return;
      setState(() {
        _summary = data;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to load GSTR-3B summary: $e')),
      );
    }
  }

  String _rs(num? v) => '₹${(v ?? 0).toStringAsFixed(2)}';
  double _d(String k) => (_summary[k] as num?)?.toDouble() ?? 0.0;

  Future<void> _exportPdf() async {
    try {
      final periodLabel = _byMonth
          ? '${_months[_selectedMonth.month - 1]} ${_selectedMonth.year}'
          : _selectedFy;
      final fyString = _byMonth
          ? FinancialYear.forDate(_selectedMonth)
          : _selectedFy;
      final outNet = _d('netOutputTotal');
      final itc = _d('inputItcTotal');
      final payable = _d('netGstPayable');
      final rcm = _d('rcmPayableTotal');
      final cashTotal = rcm > 0
          ? (_d('totalCashWithRcm') > 0 ? _d('totalCashWithRcm') : payable + rcm)
          : payable;

      final bytes = await TaxReportPdfService.createReportPdf(
        TaxReportDocumentData(
          reportTitle: 'GSTR-3B Tax Liability & ITC Summary',
          periodLabel: periodLabel,
          financialYear: fyString,
          reportReference:
              'GSTR3B-${DateTime.now().toIso8601String().split('T').first}',
          headers: const ['Component', 'Taxable Base', 'CGST', 'SGST', 'IGST', 'Total Tax'],
          rows: [
            [
              'Outward Supplies (Tax Invoices)',
              TaxReportPdfService.formatRs(_d('outwardTaxable')),
              TaxReportPdfService.formatRs(_d('outwardCgst')),
              TaxReportPdfService.formatRs(_d('outwardSgst')),
              TaxReportPdfService.formatRs(_d('outwardIgst')),
              TaxReportPdfService.formatRs(
                _d('outwardCgst') + _d('outwardSgst') + _d('outwardIgst'),
              ),
            ],
            [
              'Less: Credit Notes Issued',
              '- ${TaxReportPdfService.formatRs(_d('creditNoteTaxable'))}',
              '- ${TaxReportPdfService.formatRs(_d('creditNoteCgst'))}',
              '- ${TaxReportPdfService.formatRs(_d('creditNoteSgst'))}',
              '- ${TaxReportPdfService.formatRs(_d('creditNoteIgst'))}',
              '- ${TaxReportPdfService.formatRs(_d('creditNoteTaxTotal'))}',
            ],
            [
              'Net Output GST Liability',
              TaxReportPdfService.formatRs(_d('netTaxable')),
              TaxReportPdfService.formatRs(_d('netOutputCgst')),
              TaxReportPdfService.formatRs(_d('netOutputSgst')),
              TaxReportPdfService.formatRs(_d('netOutputIgst')),
              TaxReportPdfService.formatRs(outNet),
            ],
            [
              'Less: Eligible Expense ITC (3B 4A)',
              '-',
              TaxReportPdfService.formatRs(_d('inputItcCgst')),
              TaxReportPdfService.formatRs(_d('inputItcSgst')),
              TaxReportPdfService.formatRs(_d('inputItcIgst')),
              '- ${TaxReportPdfService.formatRs(itc)}',
            ],
            [
              'Net Cash GST Payable (Rule 88A / Sec 49(5))',
              '-',
              TaxReportPdfService.formatRs(_d('cashPayableCgst')),
              TaxReportPdfService.formatRs(_d('cashPayableSgst')),
              TaxReportPdfService.formatRs(_d('cashPayableIgst')),
              TaxReportPdfService.formatRs(payable),
            ],
            if (rcm > 0)
              [
                'Add: RCM Cash Liability (Table 3.1(d))',
                '-',
                '-',
                '-',
                '-',
                TaxReportPdfService.formatRs(rcm),
              ],
          ],
          rightAlignedColumns: const {1, 2, 3, 4, 5},
          kpis: [
            TaxReportKpi(
              label: 'Net Output GST',
              value: TaxReportPdfService.formatRs(outNet),
            ),
            TaxReportKpi(
              label: 'Input Tax Credit (ITC)',
              value: TaxReportPdfService.formatRs(itc),
              accentColor: TaxReportPdfService.emerald,
            ),
            TaxReportKpi(
              label: rcm > 0 ? 'Total Cash GST + RCM' : 'Net Cash GST Payable',
              value: TaxReportPdfService.formatRs(cashTotal),
              accentColor: TaxReportPdfService.corporateRed,
            ),
          ],
          taxBreakdown: TaxBreakdownSummary(
            taxableValue: _d('netTaxable'),
            cgst: _d('netOutputCgst'),
            sgst: _d('netOutputSgst'),
            igst: _d('netOutputIgst'),
          ),
          grandTotalLabel: rcm > 0
              ? 'Total Cash GST + RCM Payable'
              : 'Net GST Payable in Cash',
          grandTotalAmount: cashTotal,
          landscape: true,
        ),
      );
      if (!mounted) return;
      await AppLockGate.runWithoutLock(
        () => Printing.layoutPdf(onLayout: (_) async => bytes),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to export GSTR-3B PDF: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final payable = _d('netGstPayable');
    final rcm = _d('rcmPayableTotal');
    final cashTotal = rcm > 0
        ? (_d('totalCashWithRcm') > 0 ? _d('totalCashWithRcm') : payable + rcm)
        : payable;
    final carryForward = _d('itcCarryForward');

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t(
                'GSTR-3B & ITC Estimator',
                'GSTR-3B வரி & ITC கணக்கீடு',
              ),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const Text(
              'Output Tax minus Credit Notes & Expense ITC',
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: AppStrings.t('Import GSTR-2B JSON/CSV', 'GSTR-2B கோப்பு இறக்குமதி'),
            icon: const Icon(Icons.upload_file_rounded),
            onPressed: _isLoading ? null : _importAndReconcile2b,
          ),
          IconButton(
            tooltip: 'Print / Save GSTR-3B PDF',
            icon: const Icon(Icons.picture_as_pdf_rounded),
            onPressed: _isLoading ? null : _exportPdf,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('Financial Year'),
                          selected: !_byMonth,
                          onSelected: (_) {
                            setState(() => _byMonth = false);
                            _load();
                          },
                        ),
                        ChoiceChip(
                          label: const Text('Specific Month'),
                          selected: _byMonth,
                          onSelected: (_) {
                            setState(() => _byMonth = true);
                            _load();
                          },
                        ),
                      ],
                    ),
                    if (!_byMonth)
                      DropdownButton<String>(
                        value: _selectedFy,
                        items: FinancialYear.options
                            .map((fy) =>
                                DropdownMenuItem(value: fy, child: Text(fy)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) {
                            _selectedFy = v;
                            _load();
                          }
                        },
                      )
                    else
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.chevron_left),
                            onPressed: () {
                              _selectedMonth = DateTime(
                                _selectedMonth.year,
                                _selectedMonth.month - 1,
                                1,
                              );
                              _load();
                            },
                          ),
                          Text(
                            '${_months[_selectedMonth.month - 1]} ${_selectedMonth.year}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          IconButton(
                            icon: const Icon(Icons.chevron_right),
                            onPressed: () {
                              _selectedMonth = DateTime(
                                _selectedMonth.year,
                                _selectedMonth.month + 1,
                                1,
                              );
                              _load();
                            },
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                    ),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        cashTotal > 0
                            ? (rcm > 0
                                ? 'TOTAL CASH GST + RCM PAYABLE (GSTR-3B)'
                                : 'NET CASH GST PAYABLE (GSTR-3B ESTIMATE)')
                            : 'EXCESS INPUT TAX CREDIT CARRY FORWARD',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white70,
                          letterSpacing: 0.7,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _rs(cashTotal > 0 ? cashTotal : carryForward),
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w900,
                          color: cashTotal > 0
                              ? AppColors.champagneGold
                              : AppColors.emeraldBright,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Net Output Tax: ${_rs(_d('netOutputTotal'))}',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              'Expense ITC: ${_rs(_d('inputItcTotal'))}',
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                color: AppColors.emeraldBright,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _sectionCard('1. OUTWARD SUPPLIES (TABLE 3.1)', [
                  _rowItem('Taxable Sales (${_summary['invoiceCount'] ?? 0} Invoices)',
                      _rs(_d('outwardTaxable'))),
                  _rowItem('Output CGST', _rs(_d('outwardCgst'))),
                  _rowItem('Output SGST', _rs(_d('outwardSgst'))),
                  _rowItem('Output IGST', _rs(_d('outwardIgst'))),
                  if ((_summary['creditNoteCount'] as int? ?? 0) > 0) ...[
                    const Divider(),
                    _rowItem(
                      'Less: Credit Notes (${_summary['creditNoteCount']} CN)',
                      '- ${_rs(_d('creditNoteTaxTotal'))}',
                      valueColor: AppColors.crimson,
                    ),
                  ],
                  const Divider(),
                  _rowItem('Net Output Tax Liability', _rs(_d('netOutputTotal')),
                      bold: true),
                ]),
                const SizedBox(height: 14),
                _sectionCard('2. ELIGIBLE ITC: EXPENSES + PURCHASES (TABLE 4A)', [
                  _rowItem(
                    'Total Eligible ITC (${_summary['expenseWithGstCount'] ?? 0} exp + ${_summary['purchaseBillsCount'] ?? 0} pur)',
                    _rs(_d('inputItcTotal')),
                    valueColor: AppColors.emerald,
                    bold: true,
                  ),
                  if (_d('purchaseItcTotal') > 0)
                    _rowItem(
                      'Purchase Bills ITC Included',
                      _rs(_d('purchaseItcTotal')),
                      valueColor: AppColors.emerald,
                    ),
                  _rowItem('CGST Input Credit', _rs(_d('inputItcCgst'))),
                  _rowItem('SGST Input Credit', _rs(_d('inputItcSgst'))),
                  _rowItem('IGST Input Credit', _rs(_d('inputItcIgst'))),
                ]),
                const SizedBox(height: 14),
                _sectionCard(
                    '3. CASH PAYABLE BREAKDOWN (RULE 88A / SEC 49(5))', [
                  _rowItem('IGST Cash Payable', _rs(_d('cashPayableIgst'))),
                  _rowItem('CGST Cash Payable', _rs(_d('cashPayableCgst'))),
                  _rowItem('SGST Cash Payable', _rs(_d('cashPayableSgst'))),
                  if (_d('rcmPayableTotal') > 0)
                    _rowItem(
                      'Add: RCM Cash Liability (Table 3.1(d))',
                      _rs(_d('rcmPayableTotal')),
                      valueColor: AppColors.amber,
                    ),
                  const Divider(),
                  _rowItem(
                    _d('rcmPayableTotal') > 0
                        ? 'Total Cash GST + RCM Payable'
                        : 'Net Cash GST Payable',
                    _rs(_d('rcmPayableTotal') > 0
                        ? _d('totalCashWithRcm')
                        : payable),
                    valueColor:
                        (payable + _d('rcmPayableTotal')) > 0
                            ? AppColors.crimson
                            : AppColors.emerald,
                    bold: true,
                  ),
                  if (carryForward > 0.005)
                    _rowItem(
                      'Excess ITC Carry Forward',
                      _rs(carryForward),
                      valueColor: AppColors.emerald,
                    ),
                ]),
                const SizedBox(height: 14),
                _buildGstr2bCard(),
                const SizedBox(height: 14),
                _buildCmpAndPmt06Card(),
              ],
            ),
    );
  }

  Future<void> _importAndReconcile2b() async {
    try {
      final picked = await AppLockGate.runWithoutLock(
        () => FilePicker.pickFile(
          dialogTitle: 'Select GSTR-2B JSON or CSV File',
          type: FileType.custom,
          allowedExtensions: ['json', 'csv', 'txt'],
        ),
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      final rawText = utf8.decode(bytes, allowMalformed: true);
      final portalDocs = Gstr2bReconciler.parsePortalFileContent(rawText);
      final booksDocs = await DatabaseHelper.instance.getGstr2bMatchableBooks(
        fyLabel: _byMonth ? null : _selectedFy,
        month: _byMonth ? _selectedMonth : null,
      );
      final matched = Gstr2bReconciler.reconcile(
        portalDocs: portalDocs,
        bookExpenses: booksDocs,
      );
      if (!mounted) return;
      setState(() {
        _reconRows = matched;
        _heldItcKeys.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Parsed ${portalDocs.length} GSTR-2B entries against ${booksDocs.length} book purchase bills & GST expenses.',
          ),
          backgroundColor: AppColors.obsidian,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to import GSTR-2B: $e')),
      );
    }
  }

  Widget _buildCmpAndPmt06Card() {
    final cmp = TaxCalculatorService.computeCompositionTax(
      quarterlyTurnover: double.tryParse(_cmpTurnCtrl.text.trim()) ?? 0.0,
      businessType: _cmpBizType,
    );
    final pmt = TaxCalculatorService.computeQrmpPmt06(
      previousPeriodNetCashTax:
          double.tryParse(_pmtPrevCashCtrl.text.trim()) ?? 0.0,
      currentMonthOutwardTax:
          double.tryParse(_pmtOutTaxCtrl.text.trim()) ?? 0.0,
      currentMonthItc: double.tryParse(_pmtItcCtrl.text.trim()) ?? 0.0,
      existingCashLedgerBalance:
          double.tryParse(_pmtCashLedgCtrl.text.trim()) ?? 0.0,
      existingCreditLedgerBalance:
          double.tryParse(_pmtCrLedgCtrl.text.trim()) ?? 0.0,
      isPreviousQuarterly: _pmtPrevQuarterly,
    );

    return _sectionCard(
      '5. CMP-08 (COMPOSITION) & QRMP PMT-06 CALCULATOR',
      [
        const Text(
          'Composition Taxpayer CMP-08 / GSTR-4 Quarterly Tax',
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _cmpBizType,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Business Type',
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'TRADER_MANUFACTURER',
                    child: Text('Trader / Mfg (1%)'),
                  ),
                  DropdownMenuItem(
                    value: 'RESTAURANT',
                    child: Text('Restaurant (5%)'),
                  ),
                  DropdownMenuItem(
                    value: 'SERVICE_SEC10_2A',
                    child: Text('Service 10(2A) (6%)'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _cmpBizType = v);
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _cmpTurnCtrl,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Qtr Turnover (₹)',
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _rowItem(
          'CMP-08 Tax @ ${(cmp['ratePercent'] as num).toStringAsFixed(0)}% (CGST ₹${(cmp['cgst'] as num).toStringAsFixed(0)} + SGST ₹${(cmp['sgst'] as num).toStringAsFixed(0)})',
          _rs(cmp['totalTax'] as num),
          valueColor: Theme.of(context).brightness == Brightness.dark
              ? AppColors.sapphireBright
              : AppColors.sapphire,
          bold: true,
        ),
        const Divider(height: 22),
        const Text(
          'QRMP Monthly Challan PMT-06 (35% Fixed Sum vs Self-Assessment)',
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _pmtPrevCashCtrl,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Prev Qtr/Mo Cash Tax (₹)',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _pmtOutTaxCtrl,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Cur Mo Output Tax (₹)',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _pmtItcCtrl,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Cur Mo Eligible ITC (₹)',
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _pmtCashLedgCtrl,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Cash Ledger Bal (₹)',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _pmtCrLedgCtrl,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Credit Ledger Bal (₹)',
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text(
            'Preceding period was Quarterly (35% Fixed Sum)',
            style: TextStyle(fontSize: 12),
          ),
          value: _pmtPrevQuarterly,
          onChanged: (v) => setState(() => _pmtPrevQuarterly = v),
        ),
        _rowItem(
          'Fixed Sum Method (35% / 100%)',
          _rs(pmt['fixedSumPayable'] as num),
        ),
        _rowItem(
          'Self-Assessment Method (Net after ITC)',
          _rs(pmt['selfAssessmentPayable'] as num),
        ),
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppColors.emerald.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: AppColors.emerald.withValues(alpha: 0.35),
            ),
          ),
          child: Text(
            'Optimal PMT-06: ${pmt['recommendedMethod'] == 'FIXED_SUM_35' ? 'Fixed Sum (35%)' : 'Self-Assessment'} -> Pay ${_rs(pmt['recommendedPayable'] as num)} (Cash Outflow Saved: ${_rs(pmt['potentialCashSaved'] as num)})',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: AppColors.emerald,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildGstr2bCard() {
    final matchedCnt =
        _reconRows.where((r) => r['status'] == 'MATCHED').length;
    final mismatchCnt =
        _reconRows.where((r) => r['status'] == 'MISMATCH').length;
    final only2bCnt =
        _reconRows.where((r) => r['status'] == 'ONLY_IN_2B').length;
    final onlyBookCnt =
        _reconRows.where((r) => r['status'] == 'ONLY_IN_BOOKS').length;
    final filtered = _reconFilter == 'ALL'
        ? _reconRows
        : _reconRows.where((r) => r['status'] == _reconFilter).toList();

    return _sectionCard(
      '4. GSTR-2B VS BOOKS ITC RECONCILIATION',
      [
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).brightness == Brightness.dark
                      ? AppColors.sapphireBright
                      : AppColors.obsidian,
                  foregroundColor: Colors.white,
                ),
                onPressed: _importAndReconcile2b,
                icon: const Icon(Icons.file_upload_outlined, size: 18),
                label: Text(AppStrings.t(
                  'Import GSTR-2B JSON / CSV',
                  'GSTR-2B கோப்பு இறக்குமதி செய்க',
                )),
              ),
            ),
            if (_reconRows.isNotEmpty) ...[
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Export Reconciliation CSV',
                icon: const Icon(Icons.download_rounded),
                onPressed: () {
                  final csv = CsvExportService.buildGstr2bReconciliationCsv(
                    _reconRows,
                  );
                  CsvExportService.saveOrShareCsv(
                    context: context,
                    fileName: 'GSTR2B_Reconciliation.csv',
                    csvContent: csv,
                    share: false,
                  );
                },
              ),
            ],
          ],
        ),
        if (_reconRows.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              'Upload GST Portal GSTR-2B JSON or CSV (GSTIN, Supplier, InvNo, TaxAmount) to auto-match against Expense Input GST bills.',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context)
                    .colorScheme
                    .onSurface
                    .withValues(alpha: 0.65),
              ),
            ),
          )
        else ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ('ALL', 'All (${_reconRows.length})'),
              ('MATCHED', 'Matched ($matchedCnt)'),
              ('MISMATCH', 'Mismatch ($mismatchCnt)'),
              ('ONLY_IN_2B', 'Only 2B ($only2bCnt)'),
              ('ONLY_IN_BOOKS', 'Only Books ($onlyBookCnt)'),
            ].map((f) {
              return ChoiceChip(
                label: Text(f.$2, style: const TextStyle(fontSize: 11)),
                selected: _reconFilter == f.$1,
                onSelected: (_) => setState(() => _reconFilter = f.$1),
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          ...filtered.take(25).map((r) {
            final st = (r['status'] ?? '').toString();
            final rowKey = '${r['gstin']}_${r['invoice_no']}_$st';
            final isHeld = _heldItcKeys.contains(rowKey);
            final stColor = isHeld
                ? AppColors.amber
                : (st == 'MATCHED'
                    ? AppColors.emerald
                    : (st == 'MISMATCH'
                        ? AppColors.amber
                        : AppColors.crimson));
            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${r['supplier_name']} • ${r['invoice_no']}',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 12.5,
                ),
              ),
              subtitle: Text(
                '${r['gstin'] ?? 'No GSTIN'} • 2B: ₹${((r['portal_tax'] as num?)?.toDouble() ?? 0).toStringAsFixed(2)} | Books: ₹${((r['books_tax'] as num?)?.toDouble() ?? 0).toStringAsFixed(2)}'
                '${isHeld ? ' • Held per Sec 16(2)(aa)' : (st == 'ONLY_IN_BOOKS' ? ' • Hold ITC (Not in 2B)' : '')}',
                style: const TextStyle(fontSize: 11.5),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (st == 'ONLY_IN_BOOKS' || st == 'MISMATCH')
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      onPressed: () {
                        setState(() {
                          if (isHeld) {
                            _heldItcKeys.remove(rowKey);
                          } else {
                            _heldItcKeys.add(rowKey);
                          }
                        });
                      },
                      child: Text(
                        isHeld ? 'UNHOLD' : 'HOLD ITC',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: isHeld ? AppColors.emerald : AppColors.amber,
                        ),
                      ),
                    ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: stColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      isHeld ? 'HOLD ITC' : st.replaceAll('_', ' '),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: stColor,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ],
    );
  }

  Widget _sectionCard(String title, List<Widget> children) {
    final theme = Theme.of(context);
    return Container(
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
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
              letterSpacing: 0.7,
            ),
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }

  Widget _rowItem(
    String label,
    String value, {
    Color? valueColor,
    bool bold = false,
  }) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
                color: onSurface,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
              color: valueColor ?? onSurface,
            ),
          ),
        ],
      ),
    );
  }
}
