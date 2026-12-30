import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../database/database_helper.dart';
import '../services/engagement_letter_pdf_service.dart';
import '../services/firestore_sync_service.dart';
import '../services/payment_reminder_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';

class AuditChecklistScreen extends StatefulWidget {
  final int? initialCustomerId;

  const AuditChecklistScreen({super.key, this.initialCustomerId});

  @override
  State<AuditChecklistScreen> createState() => _AuditChecklistScreenState();
}

class _AuditChecklistScreenState extends State<AuditChecklistScreen> {
  static const Map<String, List<String>> _templates = {
    'ITR': [
      'PAN & Aadhaar Card Copy',
      'Form 16 / 16A / Salary Slips',
      'All Bank Statements (Apr–Mar)',
      'AIS / TIS / Form 26AS Reconciliation',
      'Capital Gains Statement (Shares/MF)',
      '80C / 80D / Home Loan Interest Proofs',
    ],
    'TAX_AUDIT_44AB': [
      'Trial Balance, P&L & Balance Sheet',
      'GST Annual GSTR-1 / 3B vs Books Reconciliation',
      'Bank Reconciliation & Loan Statements',
      'TDS Returns (24Q/26Q) vs Ledger Match',
      'MSME Vendor List & 45-Day 43B(h) Check',
      'Fixed Asset Additions Invoices & Dep Schedule',
      'Stock Valuation & Cash Balance Certificate',
    ],
    'GST_REG': [
      'PAN Card of Proprietor / Partners / Company',
      'Aadhaar Card & Passport Photo',
      'Electricity Bill / Property Tax Receipt',
      'Rental Agreement & Landlord NOC',
      'Cancelled Cheque / Bank Passbook Copy',
    ],
    'ROC': [
      'DSC Validity & DIN KYC (DIR-3 KYC)',
      'Audited Financial Statements (AOC-4)',
      'Annual Return Draft (MGT-7 / 7A)',
      'Board Minutes & Shareholding Register',
    ],
  };

  bool _isLoading = true;
  int? _customerFilterId;
  String _selectedFy = FinancialYear.current;
  String _engagementType = 'TAX_AUDIT_44AB';

  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _customers = [];

  @override
  void initState() {
    super.initState();
    _customerFilterId = widget.initialCustomerId;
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
        db.getCustomers(),
        db.getAuditChecklists(
          customerId: _customerFilterId,
          fyLabel: _selectedFy,
          engagementType: _engagementType,
        ),
      ]);
      final customers = res[0];
      _customerFilterId ??= customers.isNotEmpty
          ? (customers.first['id'] as num).toInt()
          : null;
      final items = _customerFilterId == null
          ? res[1]
          : await db.getAuditChecklists(
              customerId: _customerFilterId,
              fyLabel: _selectedFy,
              engagementType: _engagementType,
            );
      if (!mounted) return;
      setState(() {
        _customers = customers;
        _items = items;
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _loadTemplateItems() async {
    final cid = _customerFilterId;
    if (cid == null || cid <= 0) return;
    final presets = _templates[_engagementType] ?? const [];
    final existingTitles = _items
        .map((e) => (e['item_title'] ?? '').toString().trim().toLowerCase())
        .toSet();
    int added = 0;
    for (final title in presets) {
      if (!existingTitles.contains(title.toLowerCase())) {
        await DatabaseHelper.instance.saveAuditChecklistItem({
          'customer_id': cid,
          'fy_label': _selectedFy,
          'engagement_type': _engagementType,
          'item_title': title,
          'status': 'PENDING',
        });
        added++;
      }
    }
    if (added > 0) {
      FirestoreSyncService.instance.triggerBackgroundSync();
      await _loadData();
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(added > 0
              ? 'Loaded $added checklist items for $_engagementType'
              : 'All standard items are already loaded.'),
        ),
      );
    }
  }

  Future<void> _openEngagementLetterDialog() async {
    final cid = _customerFilterId;
    if (cid == null) return;
    final cust = _customers.firstWhere(
      (c) => c['id'] == cid,
      orElse: () => <String, dynamic>{},
    );
    if (cust.isEmpty) return;

    final scopeCtrl = TextEditingController(
      text:
          'Preparation, verification & e-filing of $_engagementType returns and statutory statements for $_selectedFy.',
    );
    final feeCtrl = TextEditingController(text: '10000');

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Generate Engagement Letter PDF'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: scopeCtrl,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Scope of Work'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: feeCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Quoted Fee (₹)'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Generate PDF'),
            ),
          ],
        ),
      );
      if (ok == true && mounted) {
        final bytes =
            await EngagementLetterPdfService.generateEngagementLetterPdf(
          customer: cust,
          engagementType: _engagementType,
          fyLabel: _selectedFy,
          scopeSummary: scopeCtrl.text.trim(),
          quotedFee: double.tryParse(feeCtrl.text.trim()) ?? 0.0,
        );
        if (!mounted) return;
        await AppLockGate.runWithoutLock(
          () => Printing.layoutPdf(onLayout: (_) async => bytes),
        );
      }
    } finally {
      scopeCtrl.dispose();
      feeCtrl.dispose();
    }
  }

  Future<void> _sharePendingOnWhatsApp() async {
    final cid = _customerFilterId;
    if (cid == null) return;
    final cust = _customers.firstWhere(
      (c) => c['id'] == cid,
      orElse: () => <String, dynamic>{},
    );
    final phone = (cust['mobile'] ?? '').toString();
    final name = (cust['business_name']?.toString().trim().isNotEmpty == true
            ? cust['business_name']
            : (cust['name'] ?? 'Client'))
        .toString();
    final pending = _items
        .where((i) => i['status'] == 'PENDING')
        .map((i) => '• ${i['item_title']}')
        .toList();
    if (pending.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No pending documents left!')),
      );
      return;
    }
    final msg =
        'Vanakkam $name,\nFor $_engagementType ($_selectedFy), please share these pending documents:\n${pending.join('\n')}\n\n- PS Tax Consultancy';
    final launched =
        await PaymentReminderService.sendWhatsApp(rawPhone: phone, message: msg);
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open WhatsApp on this device.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final done = _items
        .where((i) => i['status'] == 'COLLECTED' || i['status'] == 'VERIFIED')
        .length;
    final total = _items.length;
    final ratio = total > 0 ? done / total : 0.0;
    const stages = ['PENDING', 'COLLECTED', 'VERIFIED', 'NA'];

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Text(
          AppStrings.t('Audit Checklists & Engagement', 'தணிக்கை பட்டியல் & ஒப்பந்தம்'),
        ),
        actions: [
          IconButton(
            tooltip: 'Engagement Letter PDF',
            icon: const Icon(Icons.assignment_ind_rounded),
            onPressed: _openEngagementLetterDialog,
          ),
          IconButton(
            tooltip: 'WhatsApp Pending List',
            icon: const Icon(Icons.chat_rounded),
            onPressed: _sharePendingOnWhatsApp,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: isDark ? AppColors.sapphireBright : AppColors.obsidian,
        foregroundColor: Colors.white,
        onPressed: _loadTemplateItems,
        icon: const Icon(Icons.playlist_add_check_rounded),
        label: const Text('Load Checklist'),
      ),
      body: Column(
        children: [
          Container(
            color: theme.cardColor,
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                if (_customers.isNotEmpty)
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<int>(
                          initialValue: _customers.any((c) => c['id'] == _customerFilterId)
                              ? _customerFilterId
                              : null,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Client', isDense: true),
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
                            _customerFilterId = v;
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
                              : FinancialYear.current,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'FY', isDense: true),
                          items: FinancialYear.options
                              .where((fy) => fy != FinancialYear.allTime)
                              .map((fy) => DropdownMenuItem(
                                    value: fy,
                                    child: Text(fy, overflow: TextOverflow.ellipsis),
                                  ))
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
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _templates.keys.map((k) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(k),
                          selected: _engagementType == k,
                          onSelected: (_) {
                            _engagementType = k;
                            _loadData();
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: ratio,
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(4),
                  color: AppColors.emerald,
                  backgroundColor: AppColors.divider,
                ),
                const SizedBox(height: 4),
                Text(
                  '$done / $total items Collected/Verified (${(ratio * 100).toStringAsFixed(0)}%)',
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _items.isEmpty
                    ? Center(
                        child: Text(
                          'Tap + Load Checklist to generate standard ITR / 44AB Audit / GST documents.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: theme.colorScheme.onSurface
                                .withValues(alpha: 0.68),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 90),
                        itemCount: _items.length,
                        itemBuilder: (_, i) {
                          final item = _items[i];
                          final st = (item['status'] ?? 'PENDING').toString();
                          final idx = stages.indexOf(st);
                          final next = stages[(idx < 0 ? 0 : idx + 1) % stages.length];
                          final Color c = switch (st) {
                            'VERIFIED' => AppColors.emerald,
                            'COLLECTED' => AppColors.sapphire,
                            'NA' => Colors.grey,
                            _ => AppColors.amber,
                          };
                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              title: Text(
                                (item['item_title'] ?? '').toString(),
                                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                              ),
                              trailing: ActionChip(
                                backgroundColor: c.withValues(alpha: 0.12),
                                label: Text(
                                  st,
                                  style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.w800),
                                ),
                                onPressed: () async {
                                  await DatabaseHelper.instance.saveAuditChecklistItem({
                                    'id': item['id'],
                                    'status': next,
                                  });
                                  FirestoreSyncService.instance.triggerBackgroundSync();
                                  _loadData();
                                },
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
