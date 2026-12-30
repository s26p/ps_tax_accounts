import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../services/itr_computation_service.dart';
import '../services/tax_calculator_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';

class TaxCalculatorsScreen extends StatefulWidget {
  final int initialTab;

  const TaxCalculatorsScreen({super.key, this.initialTab = 0});

  @override
  State<TaxCalculatorsScreen> createState() => _TaxCalculatorsScreenState();
}

class _TaxCalculatorsScreenState extends State<TaxCalculatorsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // Tab 0: Income Tax
  final _clientCtrl = TextEditingController(text: 'Taxpayer');
  final _grossCtrl = TextEditingController(text: '1400000');
  final _ded80CCtrl = TextEditingController(text: '150000');
  final _ded80DCtrl = TextEditingController(text: '25000');
  final _dedNpsCtrl = TextEditingController(text: '50000');
  final _homeLoanCtrl = TextEditingController(text: '0');
  bool _isSalaried = true;
  String _ageCat = 'BELOW_60';

  // Tab 1: GST & Reverse GST + CMP-08 / PMT-06
  final _gstDaysCtrl = TextEditingController(text: '10');
  final _gstCashTaxCtrl = TextEditingController(text: '25000');
  bool _gstNilReturn = false;
  final _revTotalCtrl = TextEditingController(text: '11800');
  double _revRate = 18.0;
  bool _revInterstate = false;
  final _cmpTurnCtrl = TextEditingController(text: '1000000');
  String _cmpBizType = 'TRADER_MANUFACTURER';
  final _pmtPrevCashCtrl = TextEditingController(text: '50000');
  final _pmtOutCtrl = TextEditingController(text: '36000');
  final _pmtItcCtrl = TextEditingController(text: '22000');

  // Tab 2: ITR 234 & TDS Lookup
  final _itrGtiCtrl = TextEditingController(text: '900000');
  final _itrTaxCtrl = TextEditingController(text: '120000');
  final _itrTdsCtrl = TextEditingController(text: '40000');
  final _itrAdvCtrl = TextEditingController(text: '20000');
  final _itrMaCtrl = TextEditingController(text: '2');
  final _itrMbCtrl = TextEditingController(text: '4');
  String _tdsQuery = '';

  // Tab 3: HRA, Capital Gains & Loan EMI
  final _hraBasicCtrl = TextEditingController(text: '600000');
  final _hraRecvCtrl = TextEditingController(text: '240000');
  final _hraRentCtrl = TextEditingController(text: '180000');
  bool _hraMetro = false;
  String _cgAssetType = 'PROPERTY';
  final _cgSaleCtrl = TextEditingController(text: '5000000');
  final _cgBuyCtrl = TextEditingController(text: '2000000');
  final _cgBuyCiiCtrl = TextEditingController(text: '280');
  final _cgSaleCiiCtrl = TextEditingController(text: '381');
  final _emiPrincipalCtrl = TextEditingController(text: '1000000');
  final _emiRateCtrl = TextEditingController(text: '9.0');
  final _emiMonthsCtrl = TextEditingController(text: '60');

  // Tab 4: Complete ITR Computation Sheet PDF & Advance Tax Splitter
  final _itrCompNameCtrl = TextEditingController(text: 'Taxpayer');
  final _itrCompPanCtrl = TextEditingController();
  String _itrPrefRegime = 'AUTO';
  final _itrSalCtrl = TextEditingController(text: '0');
  final _itrHpCtrl = TextEditingController(text: '0');
  String _itrPresumpScheme = '44AD_8';
  final _itrTurnCtrl = TextEditingController(text: '4500000');
  final _itrManualBizCtrl = TextEditingController(text: '0');
  final _itrCgCtrl = TextEditingController(text: '0');
  final _itrOtherCtrl = TextEditingController(text: '50000');
  final _itr80cCtrl = TextEditingController(text: '150000');
  final _itr80dCtrl = TextEditingController(text: '25000');
  final _itrTdsCredCtrl = TextEditingController(text: '15000');
  final _itrAdvPaidCtrl = TextEditingController(text: '0');

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 5,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 4),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    _clientCtrl.dispose();
    _grossCtrl.dispose();
    _ded80CCtrl.dispose();
    _ded80DCtrl.dispose();
    _dedNpsCtrl.dispose();
    _homeLoanCtrl.dispose();
    _gstDaysCtrl.dispose();
    _gstCashTaxCtrl.dispose();
    _revTotalCtrl.dispose();
    _cmpTurnCtrl.dispose();
    _pmtPrevCashCtrl.dispose();
    _pmtOutCtrl.dispose();
    _pmtItcCtrl.dispose();
    _itrGtiCtrl.dispose();
    _itrTaxCtrl.dispose();
    _itrTdsCtrl.dispose();
    _itrAdvCtrl.dispose();
    _itrMaCtrl.dispose();
    _itrMbCtrl.dispose();
    _hraBasicCtrl.dispose();
    _hraRecvCtrl.dispose();
    _hraRentCtrl.dispose();
    _cgSaleCtrl.dispose();
    _cgBuyCtrl.dispose();
    _cgBuyCiiCtrl.dispose();
    _cgSaleCiiCtrl.dispose();
    _emiPrincipalCtrl.dispose();
    _emiRateCtrl.dispose();
    _emiMonthsCtrl.dispose();
    _itrCompNameCtrl.dispose();
    _itrCompPanCtrl.dispose();
    _itrSalCtrl.dispose();
    _itrHpCtrl.dispose();
    _itrTurnCtrl.dispose();
    _itrManualBizCtrl.dispose();
    _itrCgCtrl.dispose();
    _itrOtherCtrl.dispose();
    _itr80cCtrl.dispose();
    _itr80dCtrl.dispose();
    _itrTdsCredCtrl.dispose();
    _itrAdvPaidCtrl.dispose();
    super.dispose();
  }

  double _val(TextEditingController c) =>
      double.tryParse(c.text.trim()) ?? 0.0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Text(
          AppStrings.t('Tax Office Calculators', 'வரி கால்குலேட்டர்கள்'),
        ),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          indicatorColor: Colors.white,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          tabs: const [
            Tab(text: 'Income Tax (New vs Old)'),
            Tab(text: 'GST Interest & Reverse'),
            Tab(text: '234A/B/F & TDS Rates'),
            Tab(text: 'HRA / Cap Gains / EMI'),
            Tab(text: 'ITR Computation PDF'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildIncomeTaxTab(),
          _buildGstTab(),
          _buildItrTdsTab(),
          _buildHraCgEmiTab(),
          _buildItrComputationTab(),
        ],
      ),
    );
  }

  Widget _buildIncomeTaxTab() {
    final gross = _val(_grossCtrl);
    final res = TaxCalculatorService.compareIncomeTax(
      grossIncome: gross,
      isSalaried: _isSalaried,
      deduction80C: _val(_ded80CCtrl),
      deduction80D: _val(_ded80DCtrl),
      deductionNps80Ccd1b: _val(_dedNpsCtrl),
      homeLoanInterest24b: _val(_homeLoanCtrl),
      ageCategory: _ageCat,
    );

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          color: AppColors.obsidian,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Recommended: ${res.recommendedRegime} REGIME',
                  style: const TextStyle(
                    color: AppColors.champagneGold,
                    fontWeight: FontWeight.w900,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Estimated Tax Savings: ₹${res.taxSavings.toStringAsFixed(0)}',
                  style: const TextStyle(
                    color: AppColors.emeraldBright,
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                  ),
                ),
                const Divider(color: Colors.white24, height: 18),
                Row(
                  children: [
                    Expanded(
                      child: _regimeBox(
                        'NEW REGIME',
                        res.newTaxableIncome,
                        res.newTotalTax,
                        highlight: res.recommendedRegime == 'NEW',
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _regimeBox(
                        'OLD REGIME',
                        res.oldTaxableIncome,
                        res.oldTotalTax,
                        highlight: res.recommendedRegime == 'OLD',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                    ),
                    onPressed: () async {
                      final bytes =
                          await TaxCalculatorService.buildTaxComparisonPdf(
                        clientName: _clientCtrl.text.trim(),
                        financialYear: FinancialYear.current == FinancialYear.allTime
                            ? 'FY 2026-27'
                            : FinancialYear.current,
                        result: res,
                        isSalaried: _isSalaried,
                      );
                      if (!mounted) return;
                      await AppLockGate.runWithoutLock(
                        () => Printing.layoutPdf(onLayout: (_) async => bytes),
                      );
                    },
                    icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
                    label: const Text('Export / Share Estimate PDF'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                TextField(
                  controller: _clientCtrl,
                  decoration: const InputDecoration(labelText: 'Client Name (for PDF)'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _grossCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Annual Gross Income (₹)',
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Salaried Taxpayer (Standard Deduction 75k/50k)'),
                  value: _isSalaried,
                  onChanged: (v) => setState(() => _isSalaried = v),
                ),
                DropdownButtonFormField<String>(
                  initialValue: _ageCat,
                  decoration: const InputDecoration(labelText: 'Age Category (Old Regime)'),
                  items: const [
                    DropdownMenuItem(value: 'BELOW_60', child: Text('Below 60 Years')),
                    DropdownMenuItem(value: 'SENIOR_60_80', child: Text('Senior Citizen (60-80)')),
                    DropdownMenuItem(value: 'SUPER_80_PLUS', child: Text('Super Senior (80+)')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _ageCat = v);
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ded80CCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: '80C (max 1.5L)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _ded80DCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: '80D Medical'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _dedNpsCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'NPS 80CCD(1B)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _homeLoanCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Home Loan 24(b)'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _regimeBox(
    String title,
    double taxable,
    double totalTax, {
    required bool highlight,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: highlight
            ? AppColors.emerald.withValues(alpha: 0.22)
            : Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: highlight ? AppColors.emeraldBright : Colors.white24,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Tax: ₹${totalTax.toStringAsFixed(0)}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w900,
            ),
          ),
          Text(
            'Taxable: ₹${taxable.toStringAsFixed(0)}',
            style: const TextStyle(color: Colors.white70, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildGstTab() {
    final gstRes = TaxCalculatorService.computeGstLateFee(
      daysLate: _val(_gstDaysCtrl).round(),
      netCashTaxPayable: _val(_gstCashTaxCtrl),
      isNilReturn: _gstNilReturn,
    );
    final revRes = TaxCalculatorService.reverseGst(
      inclusiveTotal: _val(_revTotalCtrl),
      gstPercent: _revRate,
      isInterstate: _revInterstate,
    );
    final cmpRes = TaxCalculatorService.computeCompositionTax(
      quarterlyTurnover: _val(_cmpTurnCtrl),
      businessType: _cmpBizType,
    );
    final pmtRes = TaxCalculatorService.computeQrmpPmt06(
      previousPeriodNetCashTax: _val(_pmtPrevCashCtrl),
      currentMonthOutwardTax: _val(_pmtOutCtrl),
      currentMonthItc: _val(_pmtItcCtrl),
    );

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'GST Late Fee & Section 50 Interest (18% p.a.)',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _gstDaysCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Days Delayed'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _gstCashTaxCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Net Cash GST (₹)'),
                      ),
                    ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('NIL Return (Rs 20/day vs Rs 50/day)'),
                  value: _gstNilReturn,
                  onChanged: (v) => setState(() => _gstNilReturn = v),
                ),
                const Divider(),
                Text(
                  'Late Fee: ₹${gstRes['totalLateFee']!.toStringAsFixed(2)} (CGST ₹${gstRes['cgstLateFee']!.toStringAsFixed(0)} + SGST ₹${gstRes['sgstLateFee']!.toStringAsFixed(0)})',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  'Interest (u/s 50): ₹${gstRes['interest']!.toStringAsFixed(2)}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  'Total Extra Payable: ₹${gstRes['totalPayableExtra']!.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 15,
                    color: AppColors.crimson,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Reverse GST Calculator (Inclusive -> Base + Tax)',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _revTotalCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Total Bill Amount (₹)'),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [5.0, 12.0, 18.0, 28.0].map((r) {
                    return ChoiceChip(
                      label: Text('${r.toStringAsFixed(0)}%'),
                      selected: (_revRate - r).abs() < 0.01,
                      onSelected: (_) => setState(() => _revRate = r),
                    );
                  }).toList(),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Inter-State (IGST)'),
                  value: _revInterstate,
                  onChanged: (v) => setState(() => _revInterstate = v),
                ),
                const Divider(),
                Text(
                  'Taxable Base Value: ₹${revRes['base']!.toStringAsFixed(2)}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
                Text(
                  _revInterstate
                      ? 'IGST: ₹${revRes['igst']!.toStringAsFixed(2)}'
                      : 'CGST: ₹${revRes['cgst']!.toStringAsFixed(2)} • SGST: ₹${revRes['sgst']!.toStringAsFixed(2)}',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Composition Scheme (CMP-08 / GSTR-4)',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _cmpBizType,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Category'),
                        items: const [
                          DropdownMenuItem(
                              value: 'TRADER_MANUFACTURER',
                              child: Text('Trader / Mfg (1%)')),
                          DropdownMenuItem(
                              value: 'RESTAURANT', child: Text('Restaurant (5%)')),
                          DropdownMenuItem(
                              value: 'SERVICE_SEC10_2A',
                              child: Text('Service 10(2A) (6%)')),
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
                        decoration:
                            const InputDecoration(labelText: 'Quarterly Turnover (₹)'),
                      ),
                    ),
                  ],
                ),
                const Divider(),
                Text(
                  'CMP-08 Liability (${(cmpRes['ratePercent'] as num).toStringAsFixed(0)}%): ₹${(cmpRes['totalTax'] as num).toStringAsFixed(2)} (CGST ₹${(cmpRes['cgst'] as num).toStringAsFixed(2)} + SGST ₹${(cmpRes['sgst'] as num).toStringAsFixed(2)})',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: AppColors.sapphire,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'QRMP Monthly PMT-06 (35% FSM vs Self-Assessment)',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _pmtPrevCashCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration:
                            const InputDecoration(labelText: 'Prev Qtr Cash Tax'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _pmtOutCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Month Out Tax'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _pmtItcCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Month ITC'),
                      ),
                    ),
                  ],
                ),
                const Divider(),
                Text(
                  '35% Fixed Sum: ₹${(pmtRes['fixedSumPayable'] as num).toStringAsFixed(0)}  •  Self-Assessment: ₹${(pmtRes['selfAssessmentPayable'] as num).toStringAsFixed(0)}',
                ),
                Text(
                  'Best Option: ${pmtRes['recommendedMethod'] == 'FIXED_SUM_35' ? '35% Fixed Sum' : 'Self-Assessment'} -> Pay ₹${(pmtRes['recommendedPayable'] as num).toStringAsFixed(0)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    color: AppColors.emerald,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildItrTdsTab() {
    final itrRes = TaxCalculatorService.computeItrInterestAndFee(
      assessedTax: _val(_itrTaxCtrl),
      tdsTcsCredit: _val(_itrTdsCtrl),
      advanceTaxPaid: _val(_itrAdvCtrl),
      monthsDelay234A: _val(_itrMaCtrl).round(),
      monthsDelay234B: _val(_itrMbCtrl).round(),
      grossTotalIncome: _val(_itrGtiCtrl),
    );

    final sections = TaxCalculatorService.tdsSections.where((s) {
      if (_tdsQuery.trim().isEmpty) return true;
      final q = _tdsQuery.trim().toLowerCase();
      return s.section.toLowerCase().contains(q) ||
          s.nature.toLowerCase().contains(q);
    }).toList();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'ITR Interest (u/s 234A / 234B) & Late Fee (234F)',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _itrGtiCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                            labelText: 'Gross Total Income (₹)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _itrTaxCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Total Tax (₹)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _itrTdsCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'TDS / TCS (₹)'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _itrAdvCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Advance Tax Paid (₹)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _itrMaCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: '234A Delay (Mo)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _itrMbCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: '234B Months'),
                      ),
                    ),
                  ],
                ),
                const Divider(),
                Text(
                  '234A: ₹${itrRes['interest234A']!.toStringAsFixed(0)} • 234B: ₹${itrRes['interest234B']!.toStringAsFixed(0)} • 234F: ₹${itrRes['lateFee234F']!.toStringAsFixed(0)}',
                ),
                Text(
                  'Total Interest & Fee: ₹${itrRes['totalInterestAndFee']!.toStringAsFixed(0)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 15,
                    color: AppColors.crimson,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          onChanged: (v) => setState(() => _tdsQuery = v),
          decoration: const InputDecoration(
            labelText: 'TDS Section Finder (Search 194C, Rent, Prof...)',
            prefixIcon: Icon(Icons.search_rounded),
          ),
        ),
        const SizedBox(height: 8),
        ...sections.map((s) {
          return Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: AppColors.sapphireSoft,
                child: Text(
                  s.rate,
                  style: const TextStyle(
                    color: AppColors.sapphire,
                    fontWeight: FontWeight.w900,
                    fontSize: 11.5,
                  ),
                ),
              ),
              title: Text(
                'Sec ${s.section} • ${s.nature}',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
              subtitle: Text(
                'Threshold: ${s.threshold}',
                style: const TextStyle(fontSize: 11.5),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildHraCgEmiTab() {
    final hra = TaxCalculatorService.computeHraExemption(
      basicPlusDaAnnual: _val(_hraBasicCtrl),
      hraReceivedAnnual: _val(_hraRecvCtrl),
      rentPaidAnnual: _val(_hraRentCtrl),
      isMetro: _hraMetro,
    );
    final cg = TaxCalculatorService.computeCapitalGains(
      assetType: _cgAssetType,
      saleConsideration: _val(_cgSaleCtrl),
      purchaseCost: _val(_cgBuyCtrl),
      purchaseCii: _val(_cgBuyCiiCtrl).round(),
      saleCii: _val(_cgSaleCiiCtrl).round(),
    );
    final emi = TaxCalculatorService.computeLoanEmi(
      principal: _val(_emiPrincipalCtrl),
      annualRatePercent: _val(_emiRateCtrl),
      tenureMonths: _val(_emiMonthsCtrl).round(),
    );

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'HRA Exemption u/s 10(13A)',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _hraBasicCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Basic + DA (Yr)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _hraRecvCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'HRA Received'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _hraRentCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Annual Rent Paid (₹)'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Metro City (Chennai/Delhi/Mumbai/Kolkata 50%)'),
                  value: _hraMetro,
                  onChanged: (v) => setState(() => _hraMetro = v),
                ),
                const Divider(),
                Text(
                  'Exempt HRA: ₹${hra['exemptHra']!.toStringAsFixed(0)}  •  Taxable HRA: ₹${hra['taxableHra']!.toStringAsFixed(0)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    color: AppColors.emerald,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Capital Gains (LTCG 12.5% / STCG 20% / Property Index)',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _cgAssetType,
                  decoration: const InputDecoration(labelText: 'Asset Class'),
                  items: const [
                    DropdownMenuItem(value: 'PROPERTY', child: Text('Immovable Property (20% Index vs 12.5%)')),
                    DropdownMenuItem(value: 'EQUITY_LTCG', child: Text('Equity / MF LTCG (12.5% > 1.25L)')),
                    DropdownMenuItem(value: 'EQUITY_STCG', child: Text('Equity / MF STCG (20%)')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _cgAssetType = v);
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _cgSaleCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Sale Value (₹)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _cgBuyCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Purchase Cost (₹)'),
                      ),
                    ),
                  ],
                ),
                if (_cgAssetType == 'PROPERTY') ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _cgBuyCiiCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(labelText: 'Buy Year CII (e.g. 280)'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _cgSaleCiiCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(labelText: 'Sale Year CII (381)'),
                        ),
                      ),
                    ],
                  ),
                ],
                const Divider(),
                if (_cgAssetType == 'PROPERTY') ...[
                  Text('20% Indexed Tax: ₹${(cg['taxWithIndex'] as num).toStringAsFixed(0)}'),
                  Text('12.5% Flat Tax: ₹${(cg['taxWithoutIndex'] as num).toStringAsFixed(0)}'),
                  Text(
                    'Better: ${cg['recommended']} (Saves ₹${(cg['savings'] as num).toStringAsFixed(0)})',
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      color: AppColors.emerald,
                    ),
                  ),
                ] else ...[
                  Text(
                    'Capital Gains Tax (incl. Cess): ₹${(cg['taxWithoutIndex'] as num).toStringAsFixed(0)}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      color: AppColors.crimson,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Loan / EMI & Interest Calculator',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _emiPrincipalCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Loan Amt (₹)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _emiRateCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Rate % p.a.'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _emiMonthsCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Months'),
                      ),
                    ),
                  ],
                ),
                const Divider(),
                Text(
                  'Monthly EMI: ₹${emi['emi']!.toStringAsFixed(0)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 15,
                    color: AppColors.sapphire,
                  ),
                ),
                Text(
                  'Total Interest: ₹${emi['totalInterest']!.toStringAsFixed(0)}  •  Total Payable: ₹${emi['totalPayment']!.toStringAsFixed(0)}',
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildItrComputationTab() {
    final comp = ItrComputationService.computeItrSummary(
      clientName: _itrCompNameCtrl.text.trim(),
      pan: _itrCompPanCtrl.text.trim(),
      fyLabel: FinancialYear.current,
      preferredRegime: _itrPrefRegime,
      salaryGross: _val(_itrSalCtrl),
      housePropertyIncome: _val(_itrHpCtrl),
      presumptiveScheme: _itrPresumpScheme,
      presumptiveTurnover: _val(_itrTurnCtrl),
      manualBusinessProfit: _val(_itrManualBizCtrl),
      capitalGains: _val(_itrCgCtrl),
      otherSources: _val(_itrOtherCtrl),
      deduction80C: _val(_itr80cCtrl),
      deduction80D: _val(_itr80dCtrl),
      tdsPaid: _val(_itrTdsCredCtrl),
      advanceTaxPaid: _val(_itrAdvPaidCtrl),
    );
    final isRefund = comp.netPayableOrRefund < -0.5;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '5-Head ITR Computation + 44AD / 44ADA & Advance Tax Split',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _itrCompNameCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Client / Assessee Name'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _itrCompPanCtrl,
                        textCapitalization: TextCapitalization.characters,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'PAN'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _itrPresumpScheme,
                        decoration: const InputDecoration(labelText: 'Business / Presumptive'),
                        items: const [
                          DropdownMenuItem(value: '44AD_8', child: Text('44AD 8% (Cash)')),
                          DropdownMenuItem(value: '44AD_6', child: Text('44AD 6% (Digital)')),
                          DropdownMenuItem(value: '44ADA_50', child: Text('44ADA 50% (Prof.)')),
                          DropdownMenuItem(value: 'NONE', child: Text('Normal Profit')),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _itrPresumpScheme = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _itrPresumpScheme == 'NONE'
                            ? _itrManualBizCtrl
                            : _itrTurnCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: _itrPresumpScheme == 'NONE'
                              ? 'Net Biz Profit (₹)'
                              : 'Turnover / Receipts (₹)',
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
                        controller: _itrSalCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Gross Salary (₹)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _itrHpCtrl,
                        keyboardType: const TextInputType.numberWithOptions(signed: true),
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'House Prop (+/-)'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _itrCgCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Capital Gains (₹)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _itrOtherCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Other Sources (₹)'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _itr80cCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: '80C (Old)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _itr80dCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: '80D (Old)'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _itrTdsCredCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'TDS/TCS Paid (₹)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _itrAdvPaidCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Adv Tax Paid (₹)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _itrPrefRegime,
                        decoration: const InputDecoration(labelText: 'Regime'),
                        items: const [
                          DropdownMenuItem(value: 'AUTO', child: Text('Best')),
                          DropdownMenuItem(value: 'NEW', child: Text('New')),
                          DropdownMenuItem(value: 'OLD', child: Text('Old')),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _itrPrefRegime = v);
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          color: AppColors.obsidian,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'GTI: ₹${comp.grossTotalNew.toStringAsFixed(0)}  •  Recommended: ${comp.recommendedRegime} (${comp.chosenRegime} chosen)',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 6),
                Text(
                  'New Tax: ₹${comp.newTaxWithCess.toStringAsFixed(0)}  |  Old Tax: ₹${comp.oldTaxWithCess.toStringAsFixed(0)}',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                const SizedBox(height: 6),
                Text(
                  isRefund
                      ? 'Estimated Refund Due: ₹${comp.netPayableOrRefund.abs().toStringAsFixed(0)}'
                      : 'Net Tax Payable: ₹${comp.netPayableOrRefund.toStringAsFixed(0)}',
                  style: TextStyle(
                    color: isRefund ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                if (comp.advanceTaxSchedule.isNotEmpty) ...[
                  const Divider(color: Colors.white24, height: 18),
                  const Text(
                    'Quarterly Advance Tax Plan (Sec 208):',
                    style: TextStyle(color: Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  ...comp.advanceTaxSchedule.map((row) => Text(
                        '${row['quarter']} (${row['pct']}): Pay ₹${(row['installment'] as num).toStringAsFixed(0)} (Cum: ₹${(row['cumulative'] as num).toStringAsFixed(0)})',
                        style: const TextStyle(color: Colors.white, fontSize: 11.5),
                      )),
                ],
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: AppColors.obsidian,
                    ),
                    onPressed: () async {
                      await AppLockGate.runWithoutLock(
                        () => Printing.layoutPdf(
                          name: 'ITR_Computation_${comp.clientName}.pdf',
                          onLayout: (_) =>
                              ItrComputationService.generateComputationPdf(comp),
                        ),
                      );
                    },
                    icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
                    label: const Text('Export ITR Computation Sheet PDF'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
