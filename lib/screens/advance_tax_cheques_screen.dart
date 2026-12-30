import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';

class AdvanceTaxChequesScreen extends StatefulWidget {
  final int initialTab;
  final int? initialCustomerId;
  final String? initialCustomerName;

  const AdvanceTaxChequesScreen({
    super.key,
    this.initialTab = 0,
    this.initialCustomerId,
    this.initialCustomerName,
  });

  @override
  State<AdvanceTaxChequesScreen> createState() =>
      _AdvanceTaxChequesScreenState();
}

class _AdvanceTaxChequesScreenState extends State<AdvanceTaxChequesScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  String _chequeStatusFilter = 'ALL';
  String _selectedFy = FinancialYear.current;
  int? _customerFilterId;

  List<Map<String, dynamic>> _cheques = [];
  List<Map<String, dynamic>> _challans = [];
  List<Map<String, dynamic>> _customers = [];
  List<Map<String, dynamic>> _invoices = [];

  final TextEditingController _annualTaxCtrl =
      TextEditingController(text: '100000');
  final TextEditingController _alreadyPaidTaxCtrl =
      TextEditingController(text: '0');

  @override
  void initState() {
    super.initState();
    _customerFilterId = widget.initialCustomerId;
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1),
    );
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
    _tabController.dispose();
    _annualTaxCtrl.dispose();
    _alreadyPaidTaxCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final db = DatabaseHelper.instance;
      final res = await Future.wait([
        db.getChequePdcEntries(
          customerId: _customerFilterId,
          statusFilter: _chequeStatusFilter,
        ),
        db.getAdvanceTaxChallans(
          customerId: _customerFilterId,
          fyLabel: _selectedFy,
        ),
        db.getCustomers(),
        db.getInvoices(),
      ]);
      if (!mounted) return;
      setState(() {
        _cheques = res[0];
        _challans = res[1];
        _customers = res[2];
        _invoices = res[3];
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _openAddChequeDialog([Map<String, dynamic>? existing]) async {
    if (_customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add a client first.')),
      );
      return;
    }
    int custId = (existing?['customer_id'] as num?)?.toInt() ??
        _customerFilterId ??
        (_customers.first['id'] as num).toInt();
    int? invId = (existing?['invoice_id'] as num?)?.toInt();
    final chqCtrl = TextEditingController(
      text: (existing?['cheque_number'] ?? '').toString(),
    );
    final bankCtrl = TextEditingController(
      text: (existing?['bank_name'] ?? '').toString(),
    );
    final amtCtrl = TextEditingController(
      text: existing != null
          ? ((existing['amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)
          : '',
    );
    final notesCtrl = TextEditingController(
      text: (existing?['notes'] ?? '').toString(),
    );
    DateTime issueDate =
        FinancialYear.parseDate(existing?['issue_date']) ?? DateTime.now();
    DateTime depositDate =
        FinancialYear.parseDate(existing?['deposit_date']) ?? DateTime.now();
    String status = (existing?['status'] ?? 'PENDING').toString().toUpperCase();
    const allowedChqStatuses = [
      'PENDING',
      'DEPOSITED',
      'CLEARED',
      'BOUNCED',
      'CANCELLED',
    ];
    if (!allowedChqStatuses.contains(status)) status = 'PENDING';

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) {
            final custInvs = _invoices.where((inv) {
              final dt =
                  (inv['doc_type'] ?? 'INVOICE').toString().toUpperCase();
              return (inv['customer_id'] as num?)?.toInt() == custId &&
                  (dt.isEmpty || dt == 'INVOICE');
            }).toList();

            return AlertDialog(
              title: Text(
                existing == null ? 'Add Cheque / PDC' : 'Edit Cheque / PDC',
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<int>(
                      initialValue: _customers.any((c) => c['id'] == custId)
                          ? custId
                          : null,
                      decoration: const InputDecoration(
                        labelText: 'Client *',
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
                          setDlg(() {
                            custId = v;
                            invId = null;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<int?>(
                      initialValue: custInvs.any((i) => i['id'] == invId)
                          ? invId
                          : null,
                      decoration: const InputDecoration(
                        labelText: 'Against Invoice (Optional)',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        const DropdownMenuItem<int?>(
                          value: null,
                          child: Text('General / On Account'),
                        ),
                        ...custInvs.map((i) {
                          final iid = (i['id'] as num).toInt();
                          return DropdownMenuItem<int?>(
                            value: iid,
                            child: Text(
                              '${i['invoice_number']} (₹${((i['total'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }),
                      ],
                      onChanged: (v) => setDlg(() => invId = v),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: chqCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Cheque No *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: amtCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Amount (₹) *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: bankCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Drawer Bank Name',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () async {
                              final p = await showDatePicker(
                                context: ctx,
                                initialDate: issueDate,
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2035),
                              );
                              if (p != null) setDlg(() => issueDate = p);
                            },
                            child: Text(
                              'Issue\n${issueDate.toIso8601String().split('T').first}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () async {
                              final p = await showDatePicker(
                                context: ctx,
                                initialDate: depositDate,
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2035),
                              );
                              if (p != null) setDlg(() => depositDate = p);
                            },
                            child: Text(
                              'Deposit Date\n${depositDate.toIso8601String().split('T').first}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: const [
                        'PENDING',
                        'DEPOSITED',
                        'CLEARED',
                        'BOUNCED',
                        'CANCELLED',
                      ].contains(status)
                          ? status
                          : 'PENDING',
                      decoration: const InputDecoration(
                        labelText: 'Status',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        'PENDING',
                        'DEPOSITED',
                        'CLEARED',
                        'BOUNCED',
                        'CANCELLED',
                      ]
                          .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setDlg(() => status = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Notes',
                        border: OutlineInputBorder(),
                      ),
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
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.obsidian,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () {
                    final amt = double.tryParse(amtCtrl.text.trim()) ?? 0;
                    if (chqCtrl.text.trim().isEmpty || amt <= 0) return;
                    Navigator.pop(ctx, true);
                  },
                  child: const Text('Save Cheque'),
                ),
              ],
            );
          },
        ),
      );
      if (ok == true) {
        await DatabaseHelper.instance.saveChequePdcEntry({
          if (existing?['id'] != null) 'id': existing!['id'],
          'customer_id': custId,
          'invoice_id': invId,
          'cheque_number': chqCtrl.text.trim(),
          'bank_name': bankCtrl.text.trim(),
          'amount': double.tryParse(amtCtrl.text.trim()) ?? 0.0,
          'issue_date': issueDate.toIso8601String().split('T').first,
          'deposit_date': depositDate.toIso8601String().split('T').first,
          'status': status,
          'notes': notesCtrl.text.trim(),
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      chqCtrl.dispose();
      bankCtrl.dispose();
      amtCtrl.dispose();
      notesCtrl.dispose();
    }
  }

  Future<void> _openAddChallanDialog([Map<String, dynamic>? existing]) async {
    if (_customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add a client first.')),
      );
      return;
    }
    int custId = (existing?['customer_id'] as num?)?.toInt() ??
        _customerFilterId ??
        (_customers.first['id'] as num).toInt();
    String quarter = (existing?['quarter'] ?? 'Q1_JUN15').toString();
    String fy = (existing?['fy_label'] ?? _selectedFy).toString();
    if (fy == FinancialYear.allTime) fy = FinancialYear.current;
    String status = (existing?['status'] ?? 'PLANNED').toString().toUpperCase();
    final amtCtrl = TextEditingController(
      text: existing != null
          ? ((existing['challan_amount'] as num?)?.toDouble() ?? 0.0)
              .toStringAsFixed(2)
          : '',
    );
    final bsrCtrl = TextEditingController(
      text: (existing?['bsr_code'] ?? '').toString(),
    );
    final serialCtrl = TextEditingController(
      text: (existing?['challan_no'] ?? '').toString(),
    );
    final payDateCtrl = TextEditingController(
      text: (existing?['payment_date']?.toString().trim().isNotEmpty == true)
          ? existing!['payment_date'].toString()
          : DateTime.now().toIso8601String().split('T').first,
    );
    final notesCtrl = TextEditingController(
      text: (existing?['notes'] ?? '').toString(),
    );

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(
              existing == null ? 'Add Advance Tax / Challan' : 'Update Challan',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: _customers.any((c) => c['id'] == custId)
                        ? custId
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Client *',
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
                      if (v != null) setDlg(() => custId = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: const [
                            'Q1_JUN15',
                            'Q2_SEP15',
                            'Q3_DEC15',
                            'Q4_MAR15',
                            'SELF_ASSESSMENT',
                          ].contains(quarter)
                              ? quarter
                              : 'Q1_JUN15',
                          decoration: const InputDecoration(
                            labelText: 'Installment',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'Q1_JUN15', child: Text('15 Jun (Q1)')),
                            DropdownMenuItem(value: 'Q2_SEP15', child: Text('15 Sep (Q2)')),
                            DropdownMenuItem(value: 'Q3_DEC15', child: Text('15 Dec (Q3)')),
                            DropdownMenuItem(value: 'Q4_MAR15', child: Text('15 Mar (Q4)')),
                            DropdownMenuItem(value: 'SELF_ASSESSMENT', child: Text('Self Asst.')),
                          ],
                          onChanged: (v) {
                            if (v != null) setDlg(() => quarter = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: const ['PLANNED', 'PAID'].contains(status)
                              ? status
                              : 'PLANNED',
                          decoration: const InputDecoration(
                            labelText: 'Status',
                            border: OutlineInputBorder(),
                          ),
                          items: const ['PLANNED', 'PAID']
                              .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setDlg(() => status = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: amtCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Tax Amount (₹) *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: bsrCtrl,
                          decoration: const InputDecoration(
                            labelText: 'BSR Code (7 digits)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: serialCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Challan No.',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: payDateCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Deposit Date (YYYY-MM-DD)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Remarks',
                      border: OutlineInputBorder(),
                    ),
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
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.obsidian,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  final amt = double.tryParse(amtCtrl.text.trim()) ?? 0;
                  if (amt <= 0) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save Challan'),
              ),
            ],
          ),
        ),
      );
      if (ok == true) {
        await DatabaseHelper.instance.saveAdvanceTaxChallan({
          if (existing?['id'] != null) 'id': existing!['id'],
          'customer_id': custId,
          'fy_label': fy,
          'quarter': quarter,
          'estimated_total_tax':
              double.tryParse(_annualTaxCtrl.text.trim()) ?? 0.0,
          'challan_amount': double.tryParse(amtCtrl.text.trim()) ?? 0.0,
          'bsr_code': bsrCtrl.text.trim(),
          'challan_no': serialCtrl.text.trim(),
          'payment_date': payDateCtrl.text.trim(),
          'status': status,
          'notes': notesCtrl.text.trim(),
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      amtCtrl.dispose();
      bsrCtrl.dispose();
      serialCtrl.dispose();
      payDateCtrl.dispose();
      notesCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Text(
          widget.initialCustomerName != null
              ? '${widget.initialCustomerName} • PDC & Adv Tax'
              : AppStrings.t('Cheques (PDC) & Advance Tax', 'காசோலை & Advance Tax'),
        ),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: Colors.white,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          tabs: [
            Tab(text: AppStrings.t('Cheques / PDC (${_cheques.length})', 'காசோலைகள் (${_cheques.length})')),
            Tab(text: AppStrings.t('Advance Tax (${_challans.length})', 'Advance Tax (${_challans.length})')),
          ],
        ),
      ),
      floatingActionButton: AnimatedBuilder(
        animation: _tabController,
        builder: (_, _) => FloatingActionButton.extended(
          backgroundColor: isDark ? AppColors.sapphireBright : AppColors.obsidian,
          foregroundColor: Colors.white,
          onPressed: () => _tabController.index == 0
              ? _openAddChequeDialog()
              : _openAddChallanDialog(),
          icon: const Icon(Icons.add_rounded),
          label: Text(
            _tabController.index == 0 ? 'Add Cheque / PDC' : 'Add Challan',
          ),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildChequesTab(),
                _buildAdvanceTaxTab(),
              ],
            ),
    );
  }

  Widget _buildChequesTab() {
    final pendingTotal = _cheques
        .where((c) => c['status'] == 'PENDING' || c['status'] == 'DEPOSITED')
        .fold<double>(0.0, (s, c) => s + ((c['amount'] as num?)?.toDouble() ?? 0.0));
    final clearedTotal = _cheques
        .where((c) => c['status'] == 'CLEARED')
        .fold<double>(0.0, (s, c) => s + ((c['amount'] as num?)?.toDouble() ?? 0.0));
    final today = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Column(
      children: [
        Container(
          color: theme.cardColor,
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: _chipStat(
                      'In Pipeline (PDC)',
                      '₹${pendingTotal.toStringAsFixed(0)}',
                      AppColors.amber,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _chipStat(
                      'Cleared',
                      '₹${clearedTotal.toStringAsFixed(0)}',
                      AppColors.emerald,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    'ALL',
                    'PENDING',
                    'DEPOSITED',
                    'CLEARED',
                    'BOUNCED',
                  ].map((st) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(st),
                        selected: _chequeStatusFilter == st,
                        onSelected: (_) {
                          _chequeStatusFilter = st;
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
          child: _cheques.isEmpty
              ? Center(
                  child: Text(
                    'No Cheques or Post-Dated Cheques (PDC) recorded.',
                    style: TextStyle(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.68),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 90),
                  itemCount: _cheques.length,
                  itemBuilder: (_, i) {
                    final c = _cheques[i];
                    final id = (c['id'] as num).toInt();
                    final status = (c['status'] ?? 'PENDING').toString().toUpperCase();
                    final amt = (c['amount'] as num?)?.toDouble() ?? 0.0;
                    final depDt = FinancialYear.parseDate(c['deposit_date']);
                    final isDueToDeposit = status == 'PENDING' &&
                        depDt != null &&
                        !DateTime(depDt.year, depDt.month, depDt.day).isAfter(today);
                    final Color stColor = switch (status) {
                      'CLEARED' => AppColors.emerald,
                      'BOUNCED' => AppColors.crimson,
                      'DEPOSITED' => AppColors.sapphire,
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
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    'Chq #${c['cheque_number']} • ${c['customer_name'] ?? 'Client'}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                                Text(
                                  '₹${amt.toStringAsFixed(2)}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 15,
                                    color: isDark
                                        ? AppColors.sapphireBright
                                        : AppColors.obsidian,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Bank: ${(c['bank_name'] ?? '').toString().isNotEmpty ? c['bank_name'] : '-'} • Deposit Date: ${c['deposit_date'] ?? '-'}'
                              '${c['invoice_number'] != null ? ' • Inv: ${c['invoice_number']}' : ''}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: theme.colorScheme.onSurface
                                    .withValues(alpha: 0.68),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: stColor.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    status,
                                    style: TextStyle(
                                      color: stColor,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                if (isDueToDeposit)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.crimsonSoft,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      'READY TO DEPOSIT',
                                      style: TextStyle(
                                        color: AppColors.crimson,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                if (status == 'PENDING')
                                  ActionChip(
                                    label: const Text('Deposit', style: TextStyle(fontSize: 11)),
                                    onPressed: () async {
                                      await DatabaseHelper.instance.saveChequePdcEntry({
                                        'id': id,
                                        'status': 'DEPOSITED',
                                      });
                                      FirestoreSyncService.instance.triggerBackgroundSync();
                                      _loadData();
                                    },
                                  ),
                                if (status == 'PENDING' || status == 'DEPOSITED')
                                  ActionChip(
                                    backgroundColor: AppColors.emeraldSoft,
                                    label: const Text(
                                      'Clear & Record Payment',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.emerald,
                                      ),
                                    ),
                                    onPressed: () async {
                                      await DatabaseHelper.instance
                                          .markChequeClearedAndRecordPayment(
                                        chequeId: id,
                                      );
                                      FirestoreSyncService.instance.triggerBackgroundSync();
                                      _loadData();
                                      if (!mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text('Cheque cleared & payment recorded!'),
                                          backgroundColor: AppColors.emerald,
                                        ),
                                      );
                                    },
                                  ),
                                if (status != 'BOUNCED' && status != 'CLEARED')
                                  ActionChip(
                                    label: const Text(
                                      'Bounced',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: AppColors.crimson,
                                      ),
                                    ),
                                    onPressed: () async {
                                      await DatabaseHelper.instance.saveChequePdcEntry({
                                        'id': id,
                                        'status': 'BOUNCED',
                                      });
                                      FirestoreSyncService.instance.triggerBackgroundSync();
                                      _loadData();
                                    },
                                  ),
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                  onPressed: () => _openAddChequeDialog(c),
                                ),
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
    );
  }

  Widget _buildAdvanceTaxTab() {
    final estTax = double.tryParse(_annualTaxCtrl.text.trim()) ?? 0.0;
    final tdsCredit =
        double.tryParse(_alreadyPaidTaxCtrl.text.trim()) ?? 0.0;
    final paidChallans = _challans
        .where((c) => (c['status'] ?? '').toString().toUpperCase() == 'PAID')
        .fold<double>(
            0.0, (s, c) => s + ((c['challan_amount'] as num?)?.toDouble() ?? 0.0));
    final schedule = DatabaseHelper.buildAdvanceTaxSchedule(
      estTax,
      tdsCredit: tdsCredit,
      alreadyPaidCumulative: paidChallans,
    );

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 90),
      children: [
        Card(
          color: theme.cardColor,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text(
                        'Advance Tax Installment Calculator',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14.5,
                        ),
                      ),
                    ),
                    DropdownButton<String>(
                      value: FinancialYear.options.contains(_selectedFy)
                          ? _selectedFy
                          : FinancialYear.current,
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
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _annualTaxCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Est. Annual Tax (₹)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _alreadyPaidTaxCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'TDS / TCS Credit (₹)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ...schedule.map((row) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${row['due_label']} (${row['cumulative_percent']}%)',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          'Net Payable: ₹${(row['balance_payable'] as double).toStringAsFixed(0)}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: isDark
                                ? AppColors.sapphireBright
                                : AppColors.obsidian,
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Client Challan Register',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
        ),
        const SizedBox(height: 8),
        if (_challans.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'No Advance Tax / Self-Assessment Challans recorded for this FY.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.68),
                ),
              ),
            ),
          )
        else
          ..._challans.map((ch) {
            final isPaid = (ch['status'] ?? 'PLANNED').toString() == 'PAID';
            final amt = (ch['challan_amount'] as num?)?.toDouble() ?? 0.0;
            final bsr = (ch['bsr_code'] ?? '').toString().trim();
            final sno = (ch['challan_no'] ?? '').toString().trim();
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              child: ListTile(
                onTap: () => _openAddChallanDialog(ch),
                leading: CircleAvatar(
                  backgroundColor:
                      isPaid ? AppColors.emeraldSoft : AppColors.amber.withValues(alpha: 0.14),
                  child: Icon(
                    isPaid ? Icons.verified_rounded : Icons.schedule_rounded,
                    color: isPaid ? AppColors.emerald : AppColors.amber,
                  ),
                ),
                title: Text(
                  '${ch['customer_name'] ?? 'Client'} • ${ch['quarter']}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                subtitle: Text(
                  '${ch['fy_label']} • ${isPaid ? 'PAID' : 'PLANNED'}'
                  '${bsr.isNotEmpty || sno.isNotEmpty ? ' • BSR: $bsr | No: $sno' : ''}'
                  '${(ch['payment_date'] ?? '').toString().isNotEmpty ? ' • ${ch['payment_date']}' : ''}',
                  style: const TextStyle(fontSize: 11.5),
                ),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '₹${amt.toStringAsFixed(0)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 14,
                      ),
                    ),
                    if (!isPaid)
                      const Text(
                        'Tap to Record Paid',
                        style: TextStyle(fontSize: 10, color: AppColors.sapphire),
                      ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _chipStat(String label, String val, Color col) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: col.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: col.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context)
                  .colorScheme
                  .onSurface
                  .withValues(alpha: 0.68),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            val,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: col,
            ),
          ),
        ],
      ),
    );
  }
}
