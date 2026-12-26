import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../services/csv_export_service.dart';
import '../services/final_accounts_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';

class FinalAccountsScreen extends StatefulWidget {
  final int? initialCustomerId;

  const FinalAccountsScreen({super.key, this.initialCustomerId});

  @override
  State<FinalAccountsScreen> createState() => _FinalAccountsScreenState();
}

class _FinalAccountsScreenState extends State<FinalAccountsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  String _selectedFy = FinancialYear.current;
  int? _selectedCustomerId;
  List<Map<String, dynamic>> _customers = [];
  FinalAccountsSummary? _summary;
  String _firmName = 'PS Tax Consultancy';

  final _openingCapCtrl = TextEditingController(text: '0');
  final _drawingsCtrl = TextEditingController(text: '0');
  final _openStockCtrl = TextEditingController(text: '0');
  final _closeStockCtrl = TextEditingController(text: '0');
  final _openCashCtrl = TextEditingController(text: '0');
  final _openBankCtrl = TextEditingController(text: '0');

  @override
  void initState() {
    super.initState();
    _selectedCustomerId = widget.initialCustomerId;
    _tabController = TabController(length: 3, vsync: this);
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _openingCapCtrl.dispose();
    _drawingsCtrl.dispose();
    _openStockCtrl.dispose();
    _closeStockCtrl.dispose();
    _openCashCtrl.dispose();
    _openBankCtrl.dispose();
    super.dispose();
  }

  double _d(TextEditingController c) =>
      double.tryParse(c.text.trim()) ?? 0.0;

  Future<void> _loadData() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final firm = (prefs.getString('business_name') ?? '').trim();
      final customers = await DatabaseHelper.instance.getCustomers();
      final raw = await DatabaseHelper.instance.getFinalAccountsData(
        fyLabel: _selectedFy,
        customerId: _selectedCustomerId,
      );

      String entityName = firm.isEmpty ? 'PS Tax Consultancy' : firm;
      if (_selectedCustomerId != null && _selectedCustomerId! > 0) {
        final match = customers.where(
          (c) => (c['id'] as num?)?.toInt() == _selectedCustomerId,
        );
        if (match.isNotEmpty) {
          final c = match.first;
          entityName = (c['business_name']?.toString().trim().isNotEmpty == true
                  ? c['business_name']
                  : c['name'])
              .toString();
        }
      }

      final summary = FinalAccountsService.computeStatements(
        entityName: entityName,
        fyLabel: _selectedFy,
        totalSalesTaxable:
            (raw['totalSalesTaxable'] as num?)?.toDouble() ?? 0.0,
        outputGstCollected:
            (raw['outputGstCollected'] as num?)?.toDouble() ?? 0.0,
        totalPurchasesTaxable:
            (raw['totalPurchasesTaxable'] as num?)?.toDouble() ?? 0.0,
        inputGstClaimed:
            (raw['inputGstClaimed'] as num?)?.toDouble() ?? 0.0,
        expensesByCategory: Map<String, double>.from(
          (raw['expensesByCategory'] as Map?) ?? const {},
        ),
        totalCashCollected:
            (raw['totalCashCollected'] as num?)?.toDouble() ?? 0.0,
        totalBankCollected:
            (raw['totalBankCollected'] as num?)?.toDouble() ?? 0.0,
        totalExpensesCashPaid:
            (raw['totalExpensesCashPaid'] as num?)?.toDouble() ?? 0.0,
        totalExpensesBankPaid:
            (raw['totalExpensesBankPaid'] as num?)?.toDouble() ?? 0.0,
        sundriesReceivable:
            (raw['sundriesReceivable'] as num?)?.toDouble() ?? 0.0,
        sundriesPayable:
            (raw['sundriesPayable'] as num?)?.toDouble() ?? 0.0,
        fixedAssetsClosingWdv:
            (raw['fixedAssetsClosingWdv'] as num?)?.toDouble() ?? 0.0,
        depreciationTotal:
            (raw['depreciationTotal'] as num?)?.toDouble() ?? 0.0,
        tdsReceivableAsset:
            (raw['tdsReceivableAsset'] as num?)?.toDouble() ?? 0.0,
        govtFeeNetRecoverable:
            (raw['govtFeeNetRecoverable'] as num?)?.toDouble() ?? 0.0,
        openingCapital: _d(_openingCapCtrl),
        drawings: _d(_drawingsCtrl),
        openingStock: _d(_openStockCtrl),
        closingStock: _d(_closeStockCtrl),
        openingCash: _d(_openCashCtrl),
        openingBank: _d(_openBankCtrl),
      );

      if (!mounted) return;
      setState(() {
        _firmName = firm.isEmpty ? 'PS Tax Consultancy' : firm;
        _customers = customers;
        _summary = summary;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to compile final accounts: $e')),
      );
    }
  }

  Future<void> _openAdjustmentsDialog() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Opening & Closing Adjustments'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _openingCapCtrl,
                keyboardType: TextInputType.number,
                decoration:
                    const InputDecoration(labelText: 'Opening Capital (₹)'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _drawingsCtrl,
                keyboardType: TextInputType.number,
                decoration:
                    const InputDecoration(labelText: 'Drawings During Year (₹)'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _openStockCtrl,
                      keyboardType: TextInputType.number,
                      decoration:
                          const InputDecoration(labelText: 'Opening Stock'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _closeStockCtrl,
                      keyboardType: TextInputType.number,
                      decoration:
                          const InputDecoration(labelText: 'Closing Stock'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _openCashCtrl,
                      keyboardType: TextInputType.number,
                      decoration:
                          const InputDecoration(labelText: 'Opening Cash'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _openBankCtrl,
                      keyboardType: TextInputType.number,
                      decoration:
                          const InputDecoration(labelText: 'Opening Bank'),
                    ),
                  ),
                ],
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
            child: const Text('Recalculate'),
          ),
        ],
      ),
    );
    if (ok == true) _loadData();
  }

  String _rs(num? v) => '₹${(v ?? 0).toDouble().toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    final s = _summary;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t(
                'Final Accounts Generator',
                'இறுதி கணக்குகள் (P&L / Balance Sheet)',
              ),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            Text(
              '$_firmName • Trial Balance, P&L & Balance Sheet',
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Adjust Opening / Stock',
            icon: const Icon(Icons.tune_rounded),
            onPressed: _openAdjustmentsDialog,
          ),
          IconButton(
            tooltip: 'Export CSV',
            icon: const Icon(Icons.table_view_rounded),
            onPressed: s == null
                ? null
                : () {
                    final csv = CsvExportService.buildFinalAccountsCsv(
                      entityName: s.entityName,
                      fyLabel: s.fyLabel,
                      trialBalanceRows: s.trialBalanceRows,
                      pnlRows: s.pnlRows,
                      balanceSheetRows: s.balanceSheetRows,
                    );
                    CsvExportService.saveOrShareCsv(
                      context: context,
                      fileName: 'Final_Accounts_${s.fyLabel.replaceAll(' ', '_')}.csv',
                      csvContent: csv,
                      share: false,
                    );
                  },
          ),
          IconButton(
            tooltip: 'Print / Share PDF',
            icon: const Icon(Icons.picture_as_pdf_rounded),
            onPressed: s == null
                ? null
                : () async {
                    final bytes =
                        await FinalAccountsService.generateFinalAccountsPdf(s);
                    if (!mounted) return;
                    await AppLockGate.runWithoutLock(
                      () => Printing.layoutPdf(onLayout: (_) async => bytes),
                    );
                  },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: Colors.white,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          tabs: const [
            Tab(text: 'Trading & P&L'),
            Tab(text: 'Balance Sheet'),
            Tab(text: 'Trial Balance'),
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: DropdownButtonFormField<int?>(
                    initialValue: _customers.any((c) => c['id'] == _selectedCustomerId)
                        ? _selectedCustomerId
                        : null,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Books Scope',
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('Full Office Books (Own P&L / BS)'),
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
                      _selectedCustomerId = v;
                      _loadData();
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
                      labelText: 'FY Period',
                      isDense: true,
                    ),
                    items: FinancialYear.options
                        .map((fy) => DropdownMenuItem(value: fy, child: Text(fy)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        _selectedFy = v;
                        _loadData();
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
          if (s != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.cardColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: theme.dividerColor),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _kpi('Revenue', _rs(s.grossIncome), AppColors.sapphire),
                    _kpi('Total Cost', _rs(s.totalExpenses), AppColors.crimson),
                    _kpi(
                      s.netProfit >= 0 ? 'Net Profit' : 'Net Loss',
                      _rs(s.netProfit.abs()),
                      s.netProfit >= 0 ? AppColors.emerald : AppColors.crimson,
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: _isLoading || s == null
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    controller: _tabController,
                    children: [
                      _buildRowsList(s.pnlRows, sideKey: 'side', labelKey: 'label', amtKey: 'amount'),
                      _buildBalanceSheetList(s),
                      _buildTrialBalanceList(s),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _kpi(String label, String val, Color color) {
    return Column(
      children: [
        Text(label, style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor)),
        const SizedBox(height: 2),
        Text(val, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: color)),
      ],
    );
  }

  Widget _buildRowsList(
    List<Map<String, dynamic>> rows, {
    required String sideKey,
    required String labelKey,
    required String amtKey,
  }) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
      itemCount: rows.length,
      itemBuilder: (_, idx) {
        final r = rows[idx];
        final side = (r[sideKey] ?? '').toString();
        final isIncome = side == 'INCOME' || side == 'ASSET';
        final isSummary = side == 'SUMMARY';
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            dense: true,
            leading: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: (isSummary
                        ? AppColors.obsidian
                        : (isIncome ? AppColors.emerald : AppColors.crimson))
                    .withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                side,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: isSummary
                      ? AppColors.sapphire
                      : (isIncome ? AppColors.emerald : AppColors.crimson),
                ),
              ),
            ),
            title: Text(
              (r[labelKey] ?? '').toString(),
              style: TextStyle(
                fontWeight: isSummary ? FontWeight.w900 : FontWeight.w600,
                fontSize: 13,
              ),
            ),
            trailing: Text(
              _rs(r[amtKey] as num?),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 13.5,
                color: isIncome ? AppColors.emerald : null,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBalanceSheetList(FinalAccountsSummary s) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
      children: [
        _sectionHeader('CAPITAL & LIABILITIES (${_rs(s.totalLiabilities)})'),
        ...s.balanceSheetRows
            .where((r) => r['side'] == 'LIABILITY')
            .map((r) => Card(
                  margin: const EdgeInsets.only(bottom: 6),
                  child: ListTile(
                    dense: true,
                    title: Text((r['label'] ?? '').toString(),
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                    trailing: Text(_rs(r['amount'] as num?),
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                )),
        const SizedBox(height: 12),
        _sectionHeader('ASSETS (${_rs(s.totalAssets)})'),
        ...s.balanceSheetRows
            .where((r) => r['side'] == 'ASSET')
            .map((r) => Card(
                  margin: const EdgeInsets.only(bottom: 6),
                  child: ListTile(
                    dense: true,
                    title: Text((r['label'] ?? '').toString(),
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                    trailing: Text(_rs(r['amount'] as num?),
                        style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.emerald)),
                  ),
                )),
      ],
    );
  }

  Widget _buildTrialBalanceList(FinalAccountsSummary s) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: AppColors.obsidian,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Total Dr: ${_rs(s.trialDebitTotal)}',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
              Text('Total Cr: ${_rs(s.trialCreditTotal)}',
                  style: const TextStyle(color: AppColors.emeraldBright, fontWeight: FontWeight.w800, fontSize: 13)),
            ],
          ),
        ),
        ...s.trialBalanceRows.map((r) {
          final dr = (r['debit'] as num?)?.toDouble() ?? 0.0;
          final cr = (r['credit'] as num?)?.toDouble() ?? 0.0;
          return Card(
            margin: const EdgeInsets.only(bottom: 6),
            child: ListTile(
              dense: true,
              title: Text((r['account'] ?? '').toString(),
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              subtitle: Text((r['group'] ?? '').toString(), style: const TextStyle(fontSize: 11)),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (dr > 0.005)
                    Text('Dr ${_rs(dr)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                  if (cr > 0.005)
                    Text('Cr ${_rs(cr)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: AppColors.emerald)),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _sectionHeader(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, left: 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: Theme.of(context).hintColor,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}
