import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../database/database_helper.dart';
import '../services/csv_export_service.dart';
import '../services/firestore_sync_service.dart';
import '../services/tax_report_pdf_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';

class FixedAssetsScreen extends StatefulWidget {
  final int? initialCustomerId;

  const FixedAssetsScreen({super.key, this.initialCustomerId});

  @override
  State<FixedAssetsScreen> createState() => _FixedAssetsScreenState();
}

class _FixedAssetsScreenState extends State<FixedAssetsScreen> {
  static const Map<String, ({String label, double rate})> _blocks = {
    'COMPUTER_40': (label: 'Computers & Software (40%)', rate: 40.0),
    'FURNITURE_10': (label: 'Furniture & Fixtures (10%)', rate: 10.0),
    'PLANT_15': (label: 'Plant & Office Equipment (15%)', rate: 15.0),
    'VEHICLE_15': (label: 'Motor Vehicles (15%)', rate: 15.0),
    'BUILDING_10': (label: 'Building (10%)', rate: 10.0),
    'INTANGIBLE_25': (label: 'Intangible Assets (25%)', rate: 25.0),
  };

  bool _isLoading = true;
  String _selectedFy = FinancialYear.current;
  List<Map<String, dynamic>> _assets = [];
  List<Map<String, dynamic>> _customers = [];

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
      final db = DatabaseHelper.instance;
      final res = await Future.wait([
        db.getFixedAssets(
          customerId: widget.initialCustomerId,
          fyLabel: _selectedFy,
        ),
        db.getCustomers(),
      ]);
      if (!mounted) return;
      setState(() {
        _assets = res[0];
        _customers = res[1];
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _openAssetDialog([Map<String, dynamic>? existing]) async {
    final nameCtrl = TextEditingController(
      text: (existing?['asset_name'] ?? '').toString(),
    );
    String block = (existing?['asset_block'] ?? 'COMPUTER_40').toString();
    if (!_blocks.containsKey(block)) block = 'COMPUTER_40';
    final rateCtrl = TextEditingController(
      text: existing != null
          ? ((existing['rate_percent'] as num?)?.toDouble() ?? 40.0).toStringAsFixed(0)
          : (_blocks[block]!.rate.toStringAsFixed(0)),
    );
    final openCtrl = TextEditingController(
      text: existing != null
          ? ((existing['opening_wdv'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)
          : '0',
    );
    final addMoreCtrl = TextEditingController(
      text: existing != null
          ? ((existing['additions_more_180'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)
          : '0',
    );
    final addLessCtrl = TextEditingController(
      text: existing != null
          ? ((existing['additions_less_180'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)
          : '0',
    );
    final delCtrl = TextEditingController(
      text: existing != null
          ? ((existing['deletions'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)
          : '0',
    );
    int? custId = (existing?['customer_id'] as num?)?.toInt() ??
        widget.initialCustomerId;
    String fy = (existing?['fy_label'] ?? _selectedFy).toString();
    if (fy == FinancialYear.allTime) fy = FinancialYear.current;

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(
              existing == null ? 'Add Fixed Asset Block' : 'Edit Fixed Asset',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Asset Description *',
                      hintText: 'e.g. Dell Laptops / Office Furniture',
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<int?>(
                    initialValue: _customers.any((c) => c['id'] == custId)
                        ? custId
                        : null,
                    decoration: const InputDecoration(labelText: 'Entity (Client / Office)'),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('Own Office Asset'),
                      ),
                      ..._customers.map((c) {
                        final cid = (c['id'] as num).toInt();
                        final label = (c['business_name']?.toString().trim().isNotEmpty == true
                                ? c['business_name']
                                : c['name'])
                            .toString();
                        return DropdownMenuItem<int?>(
                          value: cid,
                          child: Text(label, overflow: TextOverflow.ellipsis),
                        );
                      }),
                    ],
                    onChanged: (v) => setDlg(() => custId = v),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _blocks.containsKey(block)
                        ? block
                        : _blocks.keys.first,
                    decoration: const InputDecoration(labelText: 'IT Act Asset Block'),
                    items: _blocks.entries
                        .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value.label)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        setDlg(() {
                          block = v;
                          rateCtrl.text = _blocks[v]!.rate.toStringAsFixed(0);
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: rateCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Dep Rate %'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: openCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Opening WDV (₹)'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: addMoreCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Add >=180d (Full)'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: addLessCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Add <180d (Half)'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: delCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Deletions / Sale (₹)'),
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
                  if (nameCtrl.text.trim().isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save Asset'),
              ),
            ],
          ),
        ),
      );

      if (ok == true) {
        await DatabaseHelper.instance.saveFixedAsset({
          if (existing?['id'] != null) 'id': existing!['id'],
          'customer_id': custId,
          'asset_name': nameCtrl.text.trim(),
          'asset_block': block,
          'rate_percent': double.tryParse(rateCtrl.text.trim()) ?? 15.0,
          'opening_wdv': double.tryParse(openCtrl.text.trim()) ?? 0.0,
          'additions_more_180': double.tryParse(addMoreCtrl.text.trim()) ?? 0.0,
          'additions_less_180': double.tryParse(addLessCtrl.text.trim()) ?? 0.0,
          'deletions': double.tryParse(delCtrl.text.trim()) ?? 0.0,
          'fy_label': fy,
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        nameCtrl.dispose();
        rateCtrl.dispose();
        openCtrl.dispose();
        addMoreCtrl.dispose();
        addLessCtrl.dispose();
        delCtrl.dispose();
      });
    }
  }

  Future<void> _exportSchedulePdf(double totalDep, double totalClosing) async {
    final rows = _assets.map((a) {
      final calc = DatabaseHelper.computeAssetDepreciation(a);
      return [
        (a['asset_name'] ?? '').toString(),
        '${((a['rate_percent'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}%',
        TaxReportPdfService.formatRs(calc['openingWdv']!),
        TaxReportPdfService.formatRs(calc['totalAdditions']!),
        TaxReportPdfService.formatRs(calc['deletions']!),
        TaxReportPdfService.formatRs(calc['depreciation']!),
        TaxReportPdfService.formatRs(calc['closingWdv']!),
      ];
    }).toList();

    final bytes = await TaxReportPdfService.createReportPdf(
      TaxReportDocumentData(
        reportTitle: 'Income Tax Depreciation Schedule (Sec 32)',
        periodLabel: _selectedFy,
        financialYear: _selectedFy,
        reportReference: 'DEP-${DateTime.now().year}',
        headers: const [
          'Asset Description',
          'Rate',
          'Opening WDV',
          'Additions',
          'Deletions',
          'Depreciation',
          'Closing WDV',
        ],
        rows: rows,
        rightAlignedColumns: const {1, 2, 3, 4, 5, 6},
        kpis: [
          TaxReportKpi(
            label: 'Total Depreciation',
            value: TaxReportPdfService.formatRs(totalDep),
            accentColor: TaxReportPdfService.corporateRed,
          ),
          TaxReportKpi(
            label: 'Closing Block WDV',
            value: TaxReportPdfService.formatRs(totalClosing),
            accentColor: TaxReportPdfService.emerald,
          ),
        ],
        grandTotalLabel: 'Total Closing WDV ($_selectedFy)',
        grandTotalAmount: totalClosing,
        landscape: true,
      ),
    );
    if (!mounted) return;
    await AppLockGate.runWithoutLock(
      () => Printing.layoutPdf(onLayout: (_) async => bytes),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    double sumOpen = 0, sumDep = 0, sumClose = 0;
    for (final a in _assets) {
      final calc = DatabaseHelper.computeAssetDepreciation(a);
      sumOpen += calc['openingWdv']!;
      sumDep += calc['depreciation']!;
      sumClose += calc['closingWdv']!;
    }

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Text(
          AppStrings.t('Fixed Assets & Depreciation', 'சொத்து & தேய்மான அட்டவணை'),
        ),
        actions: [
          DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              dropdownColor: AppColors.obsidian,
              value: FinancialYear.options.contains(_selectedFy)
                  ? _selectedFy
                  : FinancialYear.allTime,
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
          if (_assets.isNotEmpty)
            IconButton(
              tooltip: 'Export Depreciation PDF',
              icon: const Icon(Icons.picture_as_pdf_rounded),
              onPressed: () => _exportSchedulePdf(sumDep, sumClose),
            ),
          if (_assets.isNotEmpty)
            IconButton(
              tooltip: 'Export CSV',
              icon: const Icon(Icons.download_rounded),
              onPressed: () {
                final buf = StringBuffer();
                buf.writeln('Asset,Entity,Block,Rate%,Opening WDV,Additions >=180d,Additions <180d,Deletions,Depreciation,Closing WDV');
                for (final a in _assets) {
                  final calc = DatabaseHelper.computeAssetDepreciation(a);
                  buf.writeln([
                    a['asset_name'],
                    a['customer_name'],
                    a['asset_block'],
                    a['rate_percent'],
                    calc['openingWdv']!.toStringAsFixed(2),
                    a['additions_more_180'],
                    a['additions_less_180'],
                    calc['deletions']!.toStringAsFixed(2),
                    calc['depreciation']!.toStringAsFixed(2),
                    calc['closingWdv']!.toStringAsFixed(2),
                  ].map(CsvExportService.sanitizeCsvCell).join(','));
                }
                CsvExportService.saveOrShareCsv(
                  context: context,
                  fileName: 'PSTC_Depreciation_Schedule.csv',
                  csvContent: buf.toString(),
                  share: false,
                );
              },
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: isDark ? AppColors.sapphireBright : AppColors.obsidian,
        foregroundColor: Colors.white,
        onPressed: () => _openAssetDialog(),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Fixed Asset'),
      ),
      body: Column(
        children: [
          Container(
            color: theme.cardColor,
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: _kpi(
                    'Opening WDV',
                    '₹${sumOpen.toStringAsFixed(0)}',
                    isDark ? AppColors.sapphireBright : AppColors.obsidian,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(child: _kpi('Depreciation', '₹${sumDep.toStringAsFixed(0)}', AppColors.crimson)),
                const SizedBox(width: 6),
                Expanded(child: _kpi('Closing WDV', '₹${sumClose.toStringAsFixed(0)}', AppColors.emerald)),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _assets.isEmpty
                    ? Center(
                        child: Text(
                          'No fixed assets added for this FY. Tap + Add Fixed Asset.',
                          style: TextStyle(
                            color: theme.colorScheme.onSurface
                                .withValues(alpha: 0.68),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 90),
                        itemCount: _assets.length,
                        itemBuilder: (_, i) {
                          final a = _assets[i];
                          final id = (a['id'] as num).toInt();
                          final calc = DatabaseHelper.computeAssetDepreciation(a);
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: ListTile(
                              onTap: () => _openAssetDialog(a),
                              title: Text(
                                '${a['asset_name']} (${((a['rate_percent'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}%)',
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                              ),
                              subtitle: Text(
                                '${a['customer_name']} • Open: ₹${calc['openingWdv']!.toStringAsFixed(0)} • Add: ₹${calc['totalAdditions']!.toStringAsFixed(0)} • Dep: ₹${calc['depreciation']!.toStringAsFixed(0)}',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              trailing: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  const Text('Closing', style: TextStyle(fontSize: 10, color: AppColors.textMuted)),
                                  Text(
                                    '₹${calc['closingWdv']!.toStringAsFixed(0)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 13.5,
                                      color: AppColors.emerald,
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
                                      content: Text('Delete permission is restricted for this Staff role.'),
                                      backgroundColor: AppColors.crimson,
                                    ),
                                  );
                                  return;
                                }
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (dCtx) => AlertDialog(
                                    title: const Text('Delete Fixed Asset?'),
                                    content: Text('Remove "${a['asset_name']}" from this FY depreciation schedule?'),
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
                                        child: const Text('Delete'),
                                      ),
                                    ],
                                  ),
                                );
                                if (ok != true) return;
                                await DatabaseHelper.instance.deleteFixedAsset(id);
                                FirestoreSyncService.instance.triggerBackgroundSync();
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

  Widget _kpi(String label, String val, Color c) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          Text(val, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: c)),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              color: Theme.of(context)
                  .colorScheme
                  .onSurface
                  .withValues(alpha: 0.68),
            ),
          ),
        ],
      ),
    );
  }
}
