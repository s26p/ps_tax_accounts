import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../services/payment_reminder_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';

class PracticeRegistersScreen extends StatefulWidget {
  final int? initialCustomerId;
  final int initialTab;

  const PracticeRegistersScreen({
    super.key,
    this.initialCustomerId,
    this.initialTab = 0,
  });

  @override
  State<PracticeRegistersScreen> createState() => _PracticeRegistersScreenState();
}

class _PracticeRegistersScreenState extends State<PracticeRegistersScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  int? _custFilterId;
  String _docStatusFilter = 'IN_OFFICE';

  List<Map<String, dynamic>> _licenses = [];
  List<Map<String, dynamic>> _govtFees = [];
  Map<String, dynamic> _feeSummary = const {};
  List<Map<String, dynamic>> _physicalDocs = [];
  List<Map<String, dynamic>> _customers = [];
  String _firmName = 'PS TAX CONSULTANCY';

  static const _licenseTypes = [
    'FSSAI',
    'SHOP_ACT',
    'TRADE_LICENSE',
    'IE_CODE',
    'EPF_ESIC',
    'POLLUTION_PCB',
    'ISO',
    'OTHER',
  ];

  static const _feeTypes = [
    'GST_CHALLAN',
    'CHALLAN_280_IT',
    'MCA_ROC_FEE',
    'FSSAI_GOVT_FEE',
    'PAN_TAN_FEE',
    'STAMP_COURT_FEE',
    'OTHER_GOVT_FEE',
  ];

  static const _docCategories = [
    'ORIGINAL_DOCS',
    'DSC_USB_TOKEN',
    'PASSBOOK_CHEQUES',
    'BILL_FILES',
    'PROPERTY_LEGAL',
    'OTHER',
  ];

  @override
  void initState() {
    super.initState();
    _custFilterId = widget.initialCustomerId;
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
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
    super.dispose();
  }

  Future<void> _loadData() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final db = DatabaseHelper.instance;
      final prefs = await SharedPreferences.getInstance();
      final res = await Future.wait([
        db.getClientLicenses(customerId: _custFilterId),
        db.getGovtFeeEntries(customerId: _custFilterId),
        db.getGovtFeeBalanceSummary(customerId: _custFilterId),
        db.getPhysicalDocuments(
          customerId: _custFilterId,
          statusFilter: _docStatusFilter,
        ),
        db.getCustomers(),
      ]);
      if (!mounted) return;
      final biz = (prefs.getString('business_name') ?? '').trim();
      setState(() {
        _licenses = res[0] as List<Map<String, dynamic>>;
        _govtFees = res[1] as List<Map<String, dynamic>>;
        _feeSummary = res[2] as Map<String, dynamic>;
        _physicalDocs = res[3] as List<Map<String, dynamic>>;
        _customers = res[4] as List<Map<String, dynamic>>;
        _firmName = biz.isEmpty ? 'PS TAX CONSULTANCY' : biz;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to load registers: $e')),
      );
    }
  }

  String _custDisplayName(Map<String, dynamic> c) {
    final bn = (c['business_name'] ?? '').toString().trim();
    return bn.isNotEmpty ? bn : (c['name'] ?? 'Client').toString();
  }

  Future<void> _confirmAndDelete(String label, Future<void> Function() action) async {
    final canDel = await DatabaseHelper.instance.canActiveStaffDelete();
    if (!canDel) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Delete permission is restricted for this Staff role.'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text('Delete $label?'),
        content: Text('Are you sure you want to delete this $label entry?'),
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
    if (confirmed != true) return;
    await action();
    FirestoreSyncService.instance.triggerBackgroundSync();
    await _loadData();
  }

  Future<void> _openLicenseDialog([Map<String, dynamic>? existing]) async {
    if (_customers.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please add a client first before creating a register entry.'),
            backgroundColor: AppColors.amber,
          ),
        );
      }
      return;
    }
    int custId = (existing?['customer_id'] as num?)?.toInt() ??
        _custFilterId ??
        (_customers.first['id'] as num).toInt();
    if (!_customers.any((c) => (c['id'] as num?)?.toInt() == custId)) {
      custId = (_customers.first['id'] as num).toInt();
    }
    String licType = (existing?['license_type'] ?? 'FSSAI').toString();
    if (!_licenseTypes.contains(licType)) licType = 'OTHER';
    final numCtrl = TextEditingController(
      text: (existing?['license_number'] ?? '').toString(),
    );
    final authCtrl = TextEditingController(
      text: (existing?['issuing_authority'] ?? '').toString(),
    );
    final expCtrl = TextEditingController(
      text: (existing?['expiry_date'] ??
              DateTime.now()
                  .add(const Duration(days: 365))
                  .toIso8601String()
                  .split('T')
                  .first)
          .toString(),
    );
    final feeCtrl = TextEditingController(
      text: existing != null
          ? ((existing['renewal_fee'] as num?)?.toDouble() ?? 0.0)
              .toStringAsFixed(0)
          : '2000',
    );
    const allowedLicStatuses = ['ACTIVE', 'RENEWAL_DUE', 'EXPIRED', 'RENEWED'];
    String status = (existing?['status'] ?? 'ACTIVE').toString();
    if (!allowedLicStatuses.contains(status)) status = 'ACTIVE';

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(existing == null ? 'Add License / Registration' : 'Update License'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: custId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Client *'),
                    items: _customers
                        .map((c) => DropdownMenuItem(
                              value: (c['id'] as num).toInt(),
                              child: Text(_custDisplayName(c),
                                  overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => custId = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: licType,
                    decoration: const InputDecoration(labelText: 'License Type'),
                    items: _licenseTypes
                        .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => licType = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: numCtrl,
                    decoration: const InputDecoration(labelText: 'License / Reg Number'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: authCtrl,
                    decoration: const InputDecoration(labelText: 'Issuing Authority (e.g. Corp / State)'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: expCtrl,
                    decoration: const InputDecoration(labelText: 'Expiry Date (YYYY-MM-DD) *'),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: feeCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Renewal Fee (₹)'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: status,
                          decoration: const InputDecoration(labelText: 'Status'),
                          items: allowedLicStatuses
                              .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setDlg(() => status = v);
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () {
                  if (expCtrl.text.trim().isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );

      if (ok == true) {
        await DatabaseHelper.instance.saveClientLicense({
          if (existing?['id'] != null) 'id': existing!['id'],
          'customer_id': custId,
          'license_type': licType,
          'license_number': numCtrl.text.trim(),
          'issuing_authority': authCtrl.text.trim(),
          'expiry_date': expCtrl.text.trim(),
          'renewal_fee': double.tryParse(feeCtrl.text.trim()) ?? 0.0,
          'status': status,
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        numCtrl.dispose();
        authCtrl.dispose();
        expCtrl.dispose();
        feeCtrl.dispose();
      });
    }
  }

  Future<void> _openGovtFeeDialog([Map<String, dynamic>? existing]) async {
    if (_customers.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please add a client first before recording a Govt Fee.'),
            backgroundColor: AppColors.amber,
          ),
        );
      }
      return;
    }
    int custId = (existing?['customer_id'] as num?)?.toInt() ??
        _custFilterId ??
        (_customers.first['id'] as num).toInt();
    if (!_customers.any((c) => (c['id'] as num?)?.toInt() == custId)) {
      custId = (_customers.first['id'] as num).toInt();
    }
    String feeType = (existing?['fee_type'] ?? 'GST_CHALLAN').toString();
    if (!_feeTypes.contains(feeType)) feeType = 'OTHER_GOVT_FEE';
    final descCtrl = TextEditingController(
      text: (existing?['description'] ?? 'GST Challan / Govt Fee').toString(),
    );
    final refCtrl = TextEditingController(
      text: (existing?['challan_ref'] ?? '').toString(),
    );
    final paidCtrl = TextEditingController(
      text: existing != null
          ? ((existing['paid_by_office'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(0)
          : '0',
    );
    final recCtrl = TextEditingController(
      text: existing != null
          ? ((existing['recovered_from_client'] as num?)?.toDouble() ?? 0.0)
              .toStringAsFixed(0)
          : '0',
    );
    final dateCtrl = TextEditingController(
      text: (existing?['fee_date'] ??
              DateTime.now().toIso8601String().split('T').first)
          .toString(),
    );

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(existing == null ? 'Govt Fee Entry (Rule 33)' : 'Edit Govt Fee'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: custId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Client *'),
                    items: _customers
                        .map((c) => DropdownMenuItem(
                              value: (c['id'] as num).toInt(),
                              child: Text(_custDisplayName(c),
                                  overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => custId = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: feeType,
                    decoration: const InputDecoration(labelText: 'Govt Fee Category'),
                    items: _feeTypes
                        .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => feeType = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: descCtrl,
                    decoration: const InputDecoration(labelText: 'Description *'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: refCtrl,
                    decoration: const InputDecoration(labelText: 'CPIN / Challan / SRN Ref'),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: paidCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Paid by Office (₹)'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: recCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Recovered (₹)'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: dateCtrl,
                    decoration: const InputDecoration(labelText: 'Date (YYYY-MM-DD)'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () {
                  if (descCtrl.text.trim().isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );

      if (ok == true) {
        await DatabaseHelper.instance.saveGovtFeeEntry({
          if (existing?['id'] != null) 'id': existing!['id'],
          'customer_id': custId,
          'fee_type': feeType,
          'description': descCtrl.text.trim(),
          'challan_ref': refCtrl.text.trim(),
          'paid_by_office': double.tryParse(paidCtrl.text.trim()) ?? 0.0,
          'recovered_from_client': double.tryParse(recCtrl.text.trim()) ?? 0.0,
          'fee_date': dateCtrl.text.trim(),
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        descCtrl.dispose();
        refCtrl.dispose();
        paidCtrl.dispose();
        recCtrl.dispose();
        dateCtrl.dispose();
      });
    }
  }

  Future<void> _openPhysicalDocDialog([Map<String, dynamic>? existing]) async {
    if (_customers.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please add a client first before receiving a physical file.'),
            backgroundColor: AppColors.amber,
          ),
        );
      }
      return;
    }
    int custId = (existing?['customer_id'] as num?)?.toInt() ??
        _custFilterId ??
        (_customers.first['id'] as num).toInt();
    if (!_customers.any((c) => (c['id'] as num?)?.toInt() == custId)) {
      custId = (_customers.first['id'] as num).toInt();
    }
    String cat = (existing?['doc_category'] ?? 'ORIGINAL_DOCS').toString();
    if (!_docCategories.contains(cat)) cat = 'OTHER';
    final itemCtrl = TextEditingController(
      text: (existing?['doc_item'] ?? '').toString(),
    );
    final rackCtrl = TextEditingController(
      text: (existing?['rack_location'] ?? 'Rack A1').toString(),
    );
    final handedCtrl = TextEditingController(
      text: (existing?['handed_by'] ?? '').toString(),
    );
    final recDateCtrl = TextEditingController(
      text: (existing?['received_date'] ??
              DateTime.now().toIso8601String().split('T').first)
          .toString(),
    );
    String status = (existing?['status'] ?? 'IN_OFFICE').toString();

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(existing == null ? 'Receive Physical File / Token' : 'Update Register'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: custId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Client *'),
                    items: _customers
                        .map((c) => DropdownMenuItem(
                              value: (c['id'] as num).toInt(),
                              child: Text(_custDisplayName(c),
                                  overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => custId = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: cat,
                    decoration: const InputDecoration(labelText: 'Document / Asset Type'),
                    items: _docCategories
                        .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => cat = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: itemCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Item Description (e.g. SBI Passbook, DSC USB) *',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: rackCtrl,
                    decoration: const InputDecoration(labelText: 'Rack / Shelf / Box No.'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: handedCtrl,
                    decoration: const InputDecoration(labelText: 'Handed Over By (Name)'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: recDateCtrl,
                    decoration: const InputDecoration(labelText: 'Received Date (YYYY-MM-DD)'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () {
                  if (itemCtrl.text.trim().isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );

      if (ok == true) {
        await DatabaseHelper.instance.savePhysicalDocument({
          if (existing?['id'] != null) 'id': existing!['id'],
          'customer_id': custId,
          'doc_category': cat,
          'doc_item': itemCtrl.text.trim(),
          'rack_location': rackCtrl.text.trim(),
          'handed_by': handedCtrl.text.trim(),
          'received_date': recDateCtrl.text.trim(),
          'status': status,
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        itemCtrl.dispose();
        rackCtrl.dispose();
        handedCtrl.dispose();
        recDateCtrl.dispose();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Text(
          AppStrings.t(
            'Licenses, Govt Fees & File Register',
            'உரிமங்கள், அரசு கட்டணம் & ஆவணப் பதிவேடு',
          ),
        ),
        bottom: TabBar(
          controller: _tabController,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          indicatorColor: AppColors.champagneGold,
          isScrollable: true,
          tabs: [
            Tab(text: 'Licenses (${_licenses.length})'),
            Tab(text: 'Govt Fees (Rule 33)'),
            Tab(text: 'Physical Files (${_physicalDocs.length})'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: isDark ? AppColors.sapphireBright : AppColors.obsidian,
        foregroundColor: Colors.white,
        onPressed: () {
          if (_tabController.index == 0) {
            _openLicenseDialog();
          } else if (_tabController.index == 1) {
            _openGovtFeeDialog();
          } else {
            _openPhysicalDocDialog();
          }
        },
        icon: const Icon(Icons.add_rounded),
        label: Text(
          _tabController.index == 0
              ? 'Add License'
              : _tabController.index == 1
                  ? 'Add Govt Fee'
                  : 'Receive File / DSC',
        ),
      ),
      body: Column(
        children: [
          if (widget.initialCustomerId == null && _customers.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
              child: DropdownButtonFormField<int?>(
                initialValue: _customers.any(
                        (c) => (c['id'] as num?)?.toInt() == _custFilterId)
                    ? _custFilterId
                    : null,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Filter by Client',
                  isDense: true,
                ),
                items: [
                  const DropdownMenuItem<int?>(
                    value: null,
                    child: Text('All Clients'),
                  ),
                  ..._customers.map((c) => DropdownMenuItem<int?>(
                        value: (c['id'] as num).toInt(),
                        child: Text(_custDisplayName(c), overflow: TextOverflow.ellipsis),
                      )),
                ],
                onChanged: (v) {
                  setState(() => _custFilterId = v);
                  _loadData();
                },
              ),
            ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    controller: _tabController,
                    children: [
                      _buildLicensesTab(),
                      _buildGovtFeesTab(),
                      _buildPhysicalDocsTab(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildLicensesTab() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 90),
        children: [
          if (_licenses.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Track client FSSAI, Shop Act, Trade License & IEC expiry dates here for 60-day renewal reminders.',
                ),
              ),
            )
          else
            ..._licenses.map((l) {
              final expDt = FinancialYear.parseDate(l['expiry_date']);
              final daysLeft = expDt?.difference(today).inDays ?? 999;
              final isRenewed = l['status'] == 'RENEWED';
              final isExpired = !isRenewed && daysLeft < 0;
              final isDueSoon = !isRenewed && daysLeft >= 0 && daysLeft <= 60;
              final badgeColor = isRenewed
                  ? AppColors.emerald
                  : isExpired
                      ? AppColors.crimson
                      : isDueSoon
                          ? AppColors.amber
                          : AppColors.sapphire;
              final mob = (l['customer_mobile'] ?? '').toString().trim();

              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  onTap: () => _openLicenseDialog(l),
                  title: Text(
                    '${l['customer_name']} • ${l['license_type']}',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'No: ${(l['license_number'] ?? '-')} • Exp: ${l['expiry_date']}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: badgeColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          isRenewed
                              ? 'RENEWED'
                              : isExpired
                                  ? 'EXPIRED (${daysLeft.abs()}d ago)'
                                  : isDueSoon
                                      ? 'RENEWAL DUE in ${daysLeft}d'
                                      : 'ACTIVE (${daysLeft}d left)',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: badgeColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (mob.isNotEmpty)
                        IconButton(
                          tooltip: 'WhatsApp Renewal Alert',
                          icon: const Icon(Icons.chat_rounded, color: Color(0xFF16A34A)),
                          onPressed: () {
                            final msg =
                                'Hello ${l['customer_name']}, Your *${l['license_type']}* (No: ${l['license_number'] ?? '-'}) is due for renewal (Expiry: ${l['expiry_date']}). Please contact $_firmName to avoid late penalty.';
                            PaymentReminderService.sendWhatsApp(rawPhone: mob, message: msg);
                          },
                        ),
                      IconButton(
                        tooltip: 'Delete',
                        icon: const Icon(Icons.delete_outline_rounded, color: AppColors.crimson),
                        onPressed: () {
                          final id = (l['id'] as num?)?.toInt();
                          if (id == null) return;
                          _confirmAndDelete(
                            'License',
                            () => DatabaseHelper.instance.deleteClientLicense(id),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildGovtFeesTab() {
    final paid = (_feeSummary['totalPaid'] as num?)?.toDouble() ?? 0.0;
    final rec = (_feeSummary['totalRecovered'] as num?)?.toDouble() ?? 0.0;
    final net = (_feeSummary['netRecoverable'] as num?)?.toDouble() ?? 0.0;

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 90),
        children: [
          Card(
            color: AppColors.obsidian,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'PURE AGENT GOVT FEE PASSBOOK (CGST RULE 33)',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.7,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _feeMetric('Office Paid', paid, Colors.white),
                      _feeMetric('Recovered', rec, const Color(0xFF34D399)),
                      _feeMetric(
                        net >= 0 ? 'Recoverable' : 'Client Adv.',
                        net.abs(),
                        net > 0 ? const Color(0xFFFBBF24) : const Color(0xFF34D399),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (_govtFees.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No Govt Fee / Challan entries yet. Record GST challans, Challan 280, FSSAI/PAN/MCA fees paid on clients\' behalf.',
                ),
              ),
            )
          else
            ..._govtFees.map((gf) {
              final p = (gf['paid_by_office'] as num?)?.toDouble() ?? 0.0;
              final r = (gf['recovered_from_client'] as num?)?.toDouble() ?? 0.0;
              final pending = (p - r).clamp(0.0, double.infinity);

              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  onTap: () => _openGovtFeeDialog(gf),
                  title: Text(
                    '${gf['customer_name']} • ${gf['description']}',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                  ),
                  subtitle: Text(
                    '${gf['fee_date']} • ${gf['fee_type']}'
                    '${(gf['challan_ref'] ?? '').toString().isNotEmpty ? ' • Ref: ${gf['challan_ref']}' : ''}\n'
                    'Paid: ₹${p.toStringAsFixed(0)} • Recovered: ₹${r.toStringAsFixed(0)}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  isThreeLine: true,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (pending > 0)
                        ActionChip(
                          label: Text('Settle ₹${pending.toStringAsFixed(0)}',
                              style: const TextStyle(fontSize: 10.5)),
                          onPressed: () async {
                            final id = (gf['id'] as num?)?.toInt();
                            if (id == null) return;
                            await DatabaseHelper.instance.saveGovtFeeEntry({
                              'id': id,
                              'recovered_from_client': p,
                            });
                            FirestoreSyncService.instance.triggerBackgroundSync();
                            await _loadData();
                          },
                        )
                      else
                        const Icon(Icons.check_circle, color: AppColors.emerald, size: 20),
                      IconButton(
                        icon: const Icon(Icons.delete_outline_rounded,
                            size: 18, color: AppColors.crimson),
                        onPressed: () {
                          final id = (gf['id'] as num?)?.toInt();
                          if (id == null) return;
                          _confirmAndDelete(
                            'Govt Fee Entry',
                            () => DatabaseHelper.instance.deleteGovtFeeEntry(id),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _feeMetric(String label, double val, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: Colors.white60, fontSize: 10.5)),
        Text(
          '₹${val.toStringAsFixed(0)}',
          style: TextStyle(color: color, fontSize: 15, fontWeight: FontWeight.w900),
        ),
      ],
    );
  }

  Widget _buildPhysicalDocsTab() {
    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 90),
        children: [
          Row(
            children: ['IN_OFFICE', 'RETURNED', 'ALL'].map((st) {
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(st, style: const TextStyle(fontSize: 11.5)),
                  selected: _docStatusFilter == st,
                  onSelected: (_) {
                    setState(() => _docStatusFilter = st);
                    _loadData();
                  },
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          if (_physicalDocs.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No physical files or DSC USB tokens recorded under this filter.',
                ),
              ),
            )
          else
            ..._physicalDocs.map((d) {
              final inOffice = d['status'] == 'IN_OFFICE';
              final mob = (d['customer_mobile'] ?? '').toString().trim();
              final rack = (d['rack_location'] ?? '').toString().trim();

              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${d['doc_item']} • ${d['customer_name']}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: (inOffice ? AppColors.amber : AppColors.emerald)
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              inOffice ? 'IN OFFICE' : 'RETURNED',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: inOffice ? AppColors.amber : AppColors.emerald,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${d['doc_category']}${rack.isNotEmpty ? ' • Loc: $rack' : ''}'
                        ' • Rec: ${d['received_date']}'
                        '${!inOffice && (d['returned_date'] ?? '').toString().isNotEmpty ? ' • Ret: ${d['returned_date']}' : ''}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context)
                              .colorScheme
                              .onSurface
                              .withValues(alpha: 0.68),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        children: [
                          if (inOffice)
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.emerald,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: () async {
                                final id = (d['id'] as num?)?.toInt();
                                if (id == null) return;
                                await DatabaseHelper.instance.savePhysicalDocument({
                                  'id': id,
                                  'status': 'RETURNED',
                                  'returned_date':
                                      DateTime.now().toIso8601String().split('T').first,
                                });
                                FirestoreSyncService.instance.triggerBackgroundSync();
                                await _loadData();
                              },
                              icon: const Icon(Icons.assignment_return_rounded, size: 15),
                              label: const Text('Mark Returned',
                                  style: TextStyle(fontSize: 11.5)),
                            ),
                          if (mob.isNotEmpty)
                            OutlinedButton.icon(
                              onPressed: () {
                                final msg = inOffice
                                    ? 'Hello ${d['customer_name']}, We have safely received your physical document/item (*${d['doc_item']}*) at $_firmName on ${d['received_date']} (Ref Location: $rack).'
                                    : 'Hello ${d['customer_name']}, Your document/item (*${d['doc_item']}*) has been returned on ${d['returned_date'] ?? 'today'}. Thank you — $_firmName.';
                                PaymentReminderService.sendWhatsApp(
                                  rawPhone: mob,
                                  message: msg,
                                );
                              },
                              icon: const Icon(Icons.chat_rounded,
                                  size: 15, color: Color(0xFF16A34A)),
                              label: const Text('WhatsApp Receipt',
                                  style: TextStyle(fontSize: 11.5)),
                            ),
                          IconButton(
                            tooltip: 'Delete Record',
                            icon: const Icon(Icons.delete_outline_rounded,
                                size: 18, color: AppColors.crimson),
                            onPressed: () {
                              final id = (d['id'] as num?)?.toInt();
                              if (id == null) return;
                              _confirmAndDelete(
                                'Physical File Record',
                                () => DatabaseHelper.instance.deletePhysicalDocument(id),
                              );
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}
