import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../services/csv_export_service.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';

class TdsWorkbenchScreen extends StatefulWidget {
  final int? initialCustomerId;

  const TdsWorkbenchScreen({super.key, this.initialCustomerId});

  @override
  State<TdsWorkbenchScreen> createState() => _TdsWorkbenchScreenState();
}

class _TdsWorkbenchScreenState extends State<TdsWorkbenchScreen> {
  bool _isLoading = true;
  String _selectedFy = FinancialYear.current;
  String _formFilter = 'ALL';
  String _quarterFilter = 'ALL';
  List<Map<String, dynamic>> _entries = [];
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
        db.getTdsReturns(
          customerId: widget.initialCustomerId,
          fyLabel: _selectedFy,
          formType: _formFilter,
          quarter: _quarterFilter,
        ),
        db.getCustomers(),
      ]);
      if (!mounted) return;
      setState(() {
        _entries = res[0];
        _customers = res[1];
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _openEntryDialog([Map<String, dynamic>? existing]) async {
    if (_customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add a deductor client first.')),
      );
      return;
    }
    int custId = (existing?['customer_id'] as num?)?.toInt() ??
        widget.initialCustomerId ??
        (_customers.first['id'] as num).toInt();
    String formType = (existing?['form_type'] ?? '26Q').toString();
    if (!const ['24Q', '26Q', '27Q'].contains(formType)) formType = '26Q';
    String quarter = (existing?['quarter'] ?? 'Q1').toString();
    if (!const ['Q1', 'Q2', 'Q3', 'Q4'].contains(quarter)) quarter = 'Q1';
    String status = (existing?['status'] ?? 'DRAFT').toString();
    if (!const ['DRAFT', 'CHALLAN_PAID', 'FILED'].contains(status)) {
      status = 'DRAFT';
    }
    String fy = (existing?['fy_label'] ?? _selectedFy).toString();
    if (fy == FinancialYear.allTime) fy = FinancialYear.current;

    final bsrCtrl = TextEditingController(text: (existing?['bsr_code'] ?? '').toString());
    final serCtrl = TextEditingController(text: (existing?['challan_serial_no'] ?? '').toString());
    final chAmtCtrl = TextEditingController(
      text: existing != null
          ? ((existing['challan_amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(0)
          : '0',
    );
    final panCtrl = TextEditingController(text: (existing?['deductee_pan'] ?? '').toString());
    final dedNameCtrl = TextEditingController(text: (existing?['deductee_name'] ?? '').toString());
    final secCtrl = TextEditingController(text: (existing?['section_code'] ?? '194J').toString());
    final grossCtrl = TextEditingController(
      text: existing != null
          ? ((existing['gross_paid'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(0)
          : '0',
    );
    final tdsCtrl = TextEditingController(
      text: existing != null
          ? ((existing['tds_deducted'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(0)
          : '0',
    );
    final ackCtrl = TextEditingController(text: (existing?['ack_token_no'] ?? '').toString());

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(
              existing == null ? 'Add TDS Return Entry (24Q/26Q/27Q)' : 'Edit TDS Entry',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: _customers.any((c) => c['id'] == custId)
                        ? custId
                        : null,
                    decoration: const InputDecoration(labelText: 'Deductor Client *'),
                    items: _customers.map((c) {
                      final cid = (c['id'] as num).toInt();
                      final label = (c['business_name']?.toString().trim().isNotEmpty == true
                              ? c['business_name']
                              : c['name'])
                          .toString();
                      return DropdownMenuItem(
                        value: cid,
                        child: Text(label, overflow: TextOverflow.ellipsis),
                      );
                    }).toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => custId = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: formType,
                          decoration: const InputDecoration(labelText: 'Form'),
                          items: const ['24Q', '26Q', '27Q']
                              .map((f) => DropdownMenuItem(value: f, child: Text(f)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setDlg(() => formType = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: quarter,
                          decoration: const InputDecoration(labelText: 'Quarter'),
                          items: const ['Q1', 'Q2', 'Q3', 'Q4']
                              .map((q) => DropdownMenuItem(value: q, child: Text(q)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setDlg(() => quarter = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: dedNameCtrl,
                    decoration: const InputDecoration(labelText: 'Deductee Name *'),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: panCtrl,
                          textCapitalization: TextCapitalization.characters,
                          decoration: const InputDecoration(labelText: 'Deductee PAN'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: secCtrl,
                          decoration: const InputDecoration(labelText: 'Section (194J/C)'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: grossCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Gross Paid (₹)'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: tdsCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'TDS Deducted (₹)'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: bsrCtrl,
                          decoration: const InputDecoration(labelText: 'ITNS 281 BSR Code'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: serCtrl,
                          decoration: const InputDecoration(labelText: 'Challan Sl No'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: chAmtCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Challan Amt (₹)'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: status,
                          decoration: const InputDecoration(labelText: 'Status'),
                          items: const ['DRAFT', 'CHALLAN_PAID', 'FILED']
                              .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setDlg(() => status = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: ackCtrl,
                    decoration: const InputDecoration(labelText: 'PRN / Token Ack No.'),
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
                  if (dedNameCtrl.text.trim().isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save Entry'),
              ),
            ],
          ),
        ),
      );

      if (ok == true) {
        await DatabaseHelper.instance.saveTdsReturn({
          if (existing?['id'] != null) 'id': existing!['id'],
          'customer_id': custId,
          'fy_label': fy,
          'quarter': quarter,
          'form_type': formType,
          'bsr_code': bsrCtrl.text.trim(),
          'challan_serial_no': serCtrl.text.trim(),
          'challan_amount': double.tryParse(chAmtCtrl.text.trim()) ?? 0.0,
          'deductee_pan': panCtrl.text.trim().toUpperCase(),
          'deductee_name': dedNameCtrl.text.trim(),
          'section_code': secCtrl.text.trim().toUpperCase(),
          'gross_paid': double.tryParse(grossCtrl.text.trim()) ?? 0.0,
          'tds_deducted': double.tryParse(tdsCtrl.text.trim()) ?? 0.0,
          'status': status,
          'ack_token_no': ackCtrl.text.trim(),
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      bsrCtrl.dispose();
      serCtrl.dispose();
      chAmtCtrl.dispose();
      panCtrl.dispose();
      dedNameCtrl.dispose();
      secCtrl.dispose();
      grossCtrl.dispose();
      tdsCtrl.dispose();
      ackCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final totalTds = _entries.fold<double>(
      0.0,
      (s, e) => s + ((e['tds_deducted'] as num?)?.toDouble() ?? 0.0),
    );
    final totalChallan = _entries.fold<double>(
      0.0,
      (s, e) => s + ((e['challan_amount'] as num?)?.toDouble() ?? 0.0),
    );
    final diff = totalChallan - totalTds;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Text(
          AppStrings.t('TDS Return Workbench (24Q/26Q)', 'TDS 24Q/26Q கண்காணிப்பு'),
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
          if (_entries.isNotEmpty)
            IconButton(
              tooltip: 'Export TDS Register CSV',
              icon: const Icon(Icons.download_rounded),
              onPressed: () {
                final buf = StringBuffer();
                buf.writeln('Deductor,FY,Quarter,Form,Deductee,PAN,Section,Gross Paid,TDS Deducted,BSR,Challan Sl,Challan Amt,Status,Ack No');
                for (final r in _entries) {
                  buf.writeln([
                    r['customer_name'],
                    r['fy_label'],
                    r['quarter'],
                    r['form_type'],
                    r['deductee_name'],
                    r['deductee_pan'],
                    r['section_code'],
                    r['gross_paid'],
                    r['tds_deducted'],
                    r['bsr_code'],
                    r['challan_serial_no'],
                    r['challan_amount'],
                    r['status'],
                    r['ack_token_no'],
                  ].map(CsvExportService.sanitizeCsvCell).join(','));
                }
                CsvExportService.saveOrShareCsv(
                  context: context,
                  fileName: 'PSTC_TDS_Return_Register.csv',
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
        onPressed: () => _openEntryDialog(),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Deductee / Challan'),
      ),
      body: Column(
        children: [
          Container(
            color: theme.cardColor,
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _kpi(
                        'Deductee TDS',
                        '₹${totalTds.toStringAsFixed(0)}',
                        isDark ? AppColors.sapphireBright : AppColors.obsidian,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(child: _kpi('Challan Paid', '₹${totalChallan.toStringAsFixed(0)}', AppColors.emerald)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _kpi(
                        diff >= 0 ? 'Challan Bal' : 'Shortfall',
                        '₹${diff.abs().toStringAsFixed(0)}',
                        diff >= 0 ? AppColors.sapphire : AppColors.crimson,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final f in ['ALL', '24Q', '26Q', '27Q'])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(f),
                            selected: _formFilter == f,
                            onSelected: (_) {
                              _formFilter = f;
                              _loadData();
                            },
                          ),
                        ),
                      for (final q in ['ALL', 'Q1', 'Q2', 'Q3', 'Q4'])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(q),
                            selected: _quarterFilter == q,
                            onSelected: (_) {
                              _quarterFilter = q;
                              _loadData();
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _entries.isEmpty
                    ? Center(
                        child: Text(
                          'No 24Q / 26Q / 27Q TDS entries logged for this filter.',
                          style: TextStyle(
                            color: theme.colorScheme.onSurface
                                .withValues(alpha: 0.68),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 90),
                        itemCount: _entries.length,
                        itemBuilder: (_, i) {
                          final e = _entries[i];
                          final id = (e['id'] as num).toInt();
                          final tds = (e['tds_deducted'] as num?)?.toDouble() ?? 0.0;
                          final st = (e['status'] ?? 'DRAFT').toString();
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: ListTile(
                              onTap: () => _openEntryDialog(e),
                              title: Text(
                                '${e['customer_name']} • ${e['form_type']} ${e['quarter']} (${e['section_code']})',
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                              ),
                              subtitle: Text(
                                '${e['deductee_name']} (${e['deductee_pan'] ?? 'PAN'}) • BSR: ${e['bsr_code'] ?? '-'}',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              trailing: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '₹${tds.toStringAsFixed(0)}',
                                    style: const TextStyle(fontWeight: FontWeight.w900),
                                  ),
                                  Text(
                                    st,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: st == 'FILED' ? AppColors.emerald : AppColors.amber,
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
                                    title: const Text('Delete TDS Return Entry?'),
                                    content: Text('Remove ${e['deductee_name']} (${e['form_type']} ${e['quarter']})?'),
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
                                await DatabaseHelper.instance.deleteTdsReturn(id);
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
