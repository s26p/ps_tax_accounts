import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../services/tax_report_pdf_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';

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
              label: 'Net Cash GST Payable',
              value: TaxReportPdfService.formatRs(payable),
              accentColor: TaxReportPdfService.corporateRed,
            ),
          ],
          taxBreakdown: TaxBreakdownSummary(
            taxableValue: _d('netTaxable'),
            cgst: _d('netOutputCgst'),
            sgst: _d('netOutputSgst'),
            igst: _d('netOutputIgst'),
          ),
          grandTotalLabel: 'Net GST Payable in Cash',
          grandTotalAmount: payable,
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
    final carryForward = _d('itcCarryForward');

    return Scaffold(
      backgroundColor: AppColors.canvas,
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
                        payable > 0
                            ? 'NET CASH GST PAYABLE (GSTR-3B ESTIMATE)'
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
                        _rs(payable > 0 ? payable : carryForward),
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w900,
                          color: payable > 0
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
                _sectionCard('2. ELIGIBLE ITC FROM EXPENSES (TABLE 4A)', [
                  _rowItem(
                    'Expenses with GST (${_summary['expenseWithGstCount'] ?? 0} bills)',
                    _rs(_d('inputItcTotal')),
                    valueColor: AppColors.emerald,
                    bold: true,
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
                  const Divider(),
                  _rowItem(
                    'Net Cash GST Payable',
                    _rs(payable),
                    valueColor:
                        payable > 0 ? AppColors.crimson : AppColors.emerald,
                    bold: true,
                  ),
                  if (carryForward > 0.005)
                    _rowItem(
                      'Excess ITC Carry Forward',
                      _rs(carryForward),
                      valueColor: AppColors.emerald,
                    ),
                ]),
              ],
            ),
    );
  }

  Widget _sectionCard(String title, List<Widget> children) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: AppColors.textMuted,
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
                color: AppColors.textPrimary,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
              color: valueColor ?? AppColors.obsidian,
            ),
          ),
        ],
      ),
    );
  }
}
