import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../services/payment_reminder_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import 'invoice_details_screen.dart';

class ServiceJobsScreen extends StatefulWidget {
  final int? initialCustomerId;
  final int initialTab;

  const ServiceJobsScreen({
    super.key,
    this.initialCustomerId,
    this.initialTab = 0,
  });

  @override
  State<ServiceJobsScreen> createState() => _ServiceJobsScreenState();
}

class _ServiceJobsScreenState extends State<ServiceJobsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  String _jobStatusFilter = 'ALL';
  String _leadStatusFilter = 'ALL';

  List<Map<String, dynamic>> _jobs = [];
  List<Map<String, dynamic>> _enquiries = [];
  List<Map<String, dynamic>> _customers = [];
  String _firmName = 'PS TAX CONSULTANCY';

  static const _jobTypes = <String, String>{
    'GST_REG': 'New GST Registration',
    'PAN_TAN': 'PAN / TAN Apply & Correction',
    'MSME_UDYAM': 'MSME / Udyam Reg.',
    'FSSAI': 'FSSAI Food License',
    'SHOP_ACT': 'Shop & Establishment / Trade Lic.',
    'IEC': 'Import Export Code (IEC)',
    'DSC_TOKEN': 'DSC Token Issue / Renewal',
    'PT_PF_ESI': 'PT / EPF / ESIC Reg.',
    'OTHER': 'Other Consultancy Work',
  };

  static const _jobStages = [
    'DOCS_PENDING',
    'APPLIED',
    'ARN_GENERATED',
    'CLARIFICATION',
    'APPROVED',
    'CANCELLED',
  ];

  static const _leadStatuses = [
    'NEW',
    'QUOTED',
    'FOLLOW_UP',
    'WON',
    'LOST',
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1),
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
        db.getServiceJobs(
          customerId: widget.initialCustomerId,
          statusFilter: _jobStatusFilter,
        ),
        db.getClientEnquiries(statusFilter: _leadStatusFilter),
        db.getCustomers(),
      ]);
      if (!mounted) return;
      final biz = (prefs.getString('business_name') ?? '').trim();
      setState(() {
        _jobs = res[0];
        _enquiries = res[1];
        _customers = res[2];
        _firmName = biz.isEmpty ? 'PS TAX CONSULTANCY' : biz;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to load Service Desk: $e')),
      );
    }
  }

  Color _stageColor(String status) {
    switch (status.toUpperCase()) {
      case 'APPROVED':
        return AppColors.emerald;
      case 'ARN_GENERATED':
        return AppColors.sapphire;
      case 'APPLIED':
        return const Color(0xFF4338CA);
      case 'CLARIFICATION':
        return AppColors.crimson;
      case 'CANCELLED':
        return AppColors.textMuted;
      default:
        return AppColors.amber;
    }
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
        content: Text('Are you sure you want to delete this $label?'),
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

  Future<void> _openJobDialog([Map<String, dynamic>? existing]) async {
    int? custId = (existing?['customer_id'] as num?)?.toInt() ??
        widget.initialCustomerId;
    if (custId != null &&
        !_customers.any((c) => (c['id'] as num?)?.toInt() == custId)) {
      custId = null;
    }
    final clientNameCtrl = TextEditingController(
      text: (existing?['client_name'] ?? '').toString(),
    );
    final mobileCtrl = TextEditingController(
      text: (existing?['client_mobile'] ?? '').toString(),
    );
    String jobType = (existing?['job_type'] ?? 'GST_REG').toString();
    if (!_jobTypes.containsKey(jobType)) jobType = 'OTHER';
    final titleCtrl = TextEditingController(
      text: (existing?['job_title'] ?? _jobTypes[jobType] ?? '').toString(),
    );
    String status = (existing?['status'] ?? 'DOCS_PENDING').toString();
    if (!_jobStages.contains(status)) status = 'DOCS_PENDING';
    final arnCtrl = TextEditingController(
      text: (existing?['arn_reference'] ?? '').toString(),
    );
    final targetCtrl = TextEditingController(
      text: (existing?['target_date'] ??
              DateTime.now()
                  .add(const Duration(days: 7))
                  .toIso8601String()
                  .split('T')
                  .first)
          .toString(),
    );
    final feeCtrl = TextEditingController(
      text: existing != null
          ? ((existing['fee_quoted'] as num?)?.toDouble() ?? 0.0)
              .toStringAsFixed(0)
          : '1500',
    );
    final govtFeeCtrl = TextEditingController(
      text: existing != null
          ? ((existing['govt_fee'] as num?)?.toDouble() ?? 0.0)
              .toStringAsFixed(0)
          : '0',
    );
    final notesCtrl = TextEditingController(
      text: (existing?['notes'] ?? '').toString(),
    );

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(existing == null ? 'New Service / Reg Job' : 'Update Service Job'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int?>(
                    initialValue: custId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Existing Client (or Walk-in below)',
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('Walk-in / Non-Customer'),
                      ),
                      ..._customers.map((c) {
                        final cid = (c['id'] as num?)?.toInt();
                        final cname = (c['business_name']?.toString().trim().isNotEmpty == true
                                ? c['business_name']
                                : c['name'])
                            .toString();
                        return DropdownMenuItem<int?>(
                          value: cid,
                          child: Text(cname, overflow: TextOverflow.ellipsis),
                        );
                      }),
                    ],
                    onChanged: (v) {
                      setDlg(() {
                        custId = v;
                        if (v != null) {
                          final match = _customers.where((c) => c['id'] == v);
                          if (match.isNotEmpty) {
                            clientNameCtrl.text =
                                (match.first['business_name']?.toString().trim().isNotEmpty == true
                                        ? match.first['business_name']
                                        : match.first['name'])
                                    .toString();
                            mobileCtrl.text = (match.first['mobile'] ?? '').toString();
                          }
                        }
                      });
                    },
                  ),
                  if (custId == null) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: clientNameCtrl,
                      decoration: const InputDecoration(labelText: 'Walk-in Client Name *'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: mobileCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(labelText: 'Mobile Number'),
                    ),
                  ],
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: jobType,
                    decoration: const InputDecoration(labelText: 'Registration / Service Type'),
                    items: _jobTypes.entries
                        .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        setDlg(() {
                          jobType = v;
                          if (existing == null) {
                            titleCtrl.text = _jobTypes[v] ?? '';
                          }
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(labelText: 'Job Description *'),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: status,
                    decoration: const InputDecoration(labelText: 'Current Stage'),
                    items: _jobStages
                        .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => status = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: arnCtrl,
                    decoration: const InputDecoration(
                      labelText: 'ARN / Application Ref / Ack No.',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: feeCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Fee Quoted (₹)'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: govtFeeCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Govt Fee (₹)'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: targetCtrl,
                    decoration: const InputDecoration(labelText: 'Target Date (YYYY-MM-DD)'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(labelText: 'Remarks / Missing Docs'),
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
                  if (titleCtrl.text.trim().isEmpty) return;
                  if (custId == null && clientNameCtrl.text.trim().isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save Job'),
              ),
            ],
          ),
        ),
      );

      if (ok == true) {
        await DatabaseHelper.instance.saveServiceJob({
          if (existing?['id'] != null) 'id': existing!['id'],
          'customer_id': custId,
          'client_name': clientNameCtrl.text.trim(),
          'client_mobile': mobileCtrl.text.trim(),
          'job_type': jobType,
          'job_title': titleCtrl.text.trim(),
          'status': status,
          'arn_reference': arnCtrl.text.trim(),
          'applied_date': existing?['applied_date'] ??
              DateTime.now().toIso8601String().split('T').first,
          'target_date': targetCtrl.text.trim(),
          'fee_quoted': double.tryParse(feeCtrl.text.trim()) ?? 0.0,
          'govt_fee': double.tryParse(govtFeeCtrl.text.trim()) ?? 0.0,
          'notes': notesCtrl.text.trim(),
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        clientNameCtrl.dispose();
        mobileCtrl.dispose();
        titleCtrl.dispose();
        arnCtrl.dispose();
        targetCtrl.dispose();
        feeCtrl.dispose();
        govtFeeCtrl.dispose();
        notesCtrl.dispose();
      });
    }
  }

  Future<void> _convertJobToBill(Map<String, dynamic> job) async {
    final jobId = (job['id'] as num?)?.toInt();
    if (jobId == null) return;
    final hasGst = ((job['fee_quoted'] as num?)?.toDouble() ?? 0.0) > 0;
    final gstCtrl = TextEditingController(text: hasGst ? '18' : '0');
    bool? proceed;
    double gstPct = 18.0;
    try {
      proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Convert Job to Invoice'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Client: ${job['display_client']}'),
              Text('Consultancy Fee: ₹${((job['fee_quoted'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}'),
              Text('Govt Fee (Pure Agent u/r 33, No GST): ₹${((job['govt_fee'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}'),
              const SizedBox(height: 10),
              TextField(
                controller: gstCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'GST % on Consultancy Fee (0 for No-GST)'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Create Invoice')),
          ],
        ),
      );
      gstPct = double.tryParse(gstCtrl.text.trim()) ?? 18.0;
    } finally {
      Future.delayed(const Duration(milliseconds: 350), gstCtrl.dispose);
    }
    if (proceed != true || !mounted) return;
    final invId = await DatabaseHelper.instance.convertServiceJobToInvoice(
      jobId: jobId,
      gstPercent: gstPct,
    );
    FirestoreSyncService.instance.triggerBackgroundSync();
    final inv = await DatabaseHelper.instance.getInvoiceById(invId);
    await _loadData();
    if (!mounted || inv == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => InvoiceDetailsScreen(invoice: inv)),
    );
    await _loadData();
  }

  Future<void> _openEnquiryDialog([Map<String, dynamic>? existing]) async {
    final nameCtrl = TextEditingController(
      text: (existing?['prospect_name'] ?? '').toString(),
    );
    final bizCtrl = TextEditingController(
      text: (existing?['business_name'] ?? '').toString(),
    );
    final mobCtrl = TextEditingController(
      text: (existing?['mobile'] ?? '').toString(),
    );
    final srvCtrl = TextEditingController(
      text: (existing?['service_needed'] ?? 'New GST Registration').toString(),
    );
    final feeCtrl = TextEditingController(
      text: existing != null
          ? ((existing['quoted_fee'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(0)
          : '1500',
    );
    final followCtrl = TextEditingController(
      text: (existing?['follow_up_date'] ??
              DateTime.now().add(const Duration(days: 2)).toIso8601String().split('T').first)
          .toString(),
    );
    final srcCtrl = TextEditingController(
      text: (existing?['source'] ?? 'Walk-in / Call').toString(),
    );
    final notesCtrl = TextEditingController(
      text: (existing?['notes'] ?? '').toString(),
    );
    String status = (existing?['status'] ?? 'NEW').toString();
    if (!_leadStatuses.contains(status)) status = 'NEW';

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(existing == null ? 'New Client Enquiry / Lead' : 'Update Enquiry'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Prospect Name *'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: bizCtrl,
                    decoration: const InputDecoration(labelText: 'Business / Shop Name'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: mobCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Mobile Number *'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: srvCtrl,
                    decoration: const InputDecoration(labelText: 'Service Needed *'),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: feeCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Quoted Fee (₹)'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: status,
                          decoration: const InputDecoration(labelText: 'Lead Status'),
                          items: _leadStatuses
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
                    controller: followCtrl,
                    decoration: const InputDecoration(labelText: 'Follow-up Date (YYYY-MM-DD)'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: srcCtrl,
                    decoration: const InputDecoration(labelText: 'Source (Referral / Walk-in / Google)'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(labelText: 'Notes'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () {
                  if (nameCtrl.text.trim().isEmpty || mobCtrl.text.trim().isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save Lead'),
              ),
            ],
          ),
        ),
      );

      if (ok == true) {
        await DatabaseHelper.instance.saveClientEnquiry({
          if (existing?['id'] != null) 'id': existing!['id'],
          'prospect_name': nameCtrl.text.trim(),
          'business_name': bizCtrl.text.trim(),
          'mobile': mobCtrl.text.trim(),
          'service_needed': srvCtrl.text.trim(),
          'quoted_fee': double.tryParse(feeCtrl.text.trim()) ?? 0.0,
          'follow_up_date': followCtrl.text.trim(),
          'status': status,
          'source': srcCtrl.text.trim(),
          'notes': notesCtrl.text.trim(),
        });
        FirestoreSyncService.instance.triggerBackgroundSync();
        await _loadData();
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        nameCtrl.dispose();
        bizCtrl.dispose();
        mobCtrl.dispose();
        srvCtrl.dispose();
        feeCtrl.dispose();
        followCtrl.dispose();
        srcCtrl.dispose();
        notesCtrl.dispose();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final openJobs = _jobs
        .where((j) => j['status'] != 'APPROVED' && j['status'] != 'CANCELLED')
        .length;
    final activeLeads = _enquiries
        .where((e) => e['status'] != 'WON' && e['status'] != 'LOST')
        .length;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Text(
          AppStrings.t('Service Desk & Leads CRM', 'சேவை மேசை & வாடிக்கையாளர் Leads'),
        ),
        bottom: TabBar(
          controller: _tabController,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          indicatorColor: AppColors.champagneGold,
          tabs: [
            Tab(text: 'Service Jobs ($openJobs)'),
            Tab(text: 'Enquiries / Leads ($activeLeads)'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: isDark ? AppColors.sapphireBright : AppColors.obsidian,
        foregroundColor: Colors.white,
        onPressed: () {
          if (_tabController.index == 0) {
            _openJobDialog();
          } else {
            _openEnquiryDialog();
          }
        },
        icon: Icon(_tabController.index == 0
            ? Icons.add_task_rounded
            : Icons.person_add_alt_1_rounded),
        label: Text(_tabController.index == 0 ? 'New Service Job' : 'Add Enquiry'),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildJobsTab(),
                _buildEnquiriesTab(),
              ],
            ),
    );
  }

  Widget _buildJobsTab() {
    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: ['ALL', ..._jobStages].map((st) {
                final sel = _jobStatusFilter == st;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(st, style: const TextStyle(fontSize: 11.5)),
                    selected: sel,
                    onSelected: (_) {
                      setState(() => _jobStatusFilter = st);
                      _loadData();
                    },
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 10),
          if (_jobs.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No registration/service jobs yet. Tap "New Service Job" to track New GST, PAN, Udyam, FSSAI or DSC applications.',
                ),
              ),
            )
          else
            ..._jobs.map((j) {
              final status = (j['status'] ?? 'DOCS_PENDING').toString();
              final sCol = _stageColor(status);
              final mobile = (j['display_mobile'] ?? '').toString().trim();
              final arn = (j['arn_reference'] ?? '').toString().trim();
              final invId = (j['invoice_id'] as num?)?.toInt();
              final fee = (j['fee_quoted'] as num?)?.toDouble() ?? 0.0;
              final govtFee = (j['govt_fee'] as num?)?.toDouble() ?? 0.0;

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
                              '${j['job_title']} • ${j['display_client']}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: sCol.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              status,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: sCol,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${_jobTypes[j['job_type']] ?? j['job_type']}'
                        '${arn.isNotEmpty ? ' • ARN: $arn' : ''}'
                        ' • Fee: ₹${fee.toStringAsFixed(0)}'
                        '${govtFee > 0 ? ' + Govt: ₹${govtFee.toStringAsFixed(0)}' : ''}',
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
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _openJobDialog(j),
                            icon: const Icon(Icons.edit_outlined, size: 15),
                            label: const Text('Update', style: TextStyle(fontSize: 11.5)),
                          ),
                          if (mobile.isNotEmpty)
                            OutlinedButton.icon(
                              onPressed: () {
                                final msg = [
                                  'Hello ${j['display_client']},',
                                  'Update on your *${j['job_title']}*:',
                                  'Status: *$status*',
                                  if (arn.isNotEmpty) 'ARN / Ack Reference: *$arn*',
                                  '— $_firmName',
                                ].join('\n');
                                PaymentReminderService.sendWhatsApp(
                                  rawPhone: mobile,
                                  message: msg,
                                );
                              },
                              icon: const Icon(Icons.chat_rounded,
                                  size: 15, color: Color(0xFF16A34A)),
                              label: const Text('WhatsApp Status',
                                  style: TextStyle(fontSize: 11.5)),
                            ),
                          if (invId == null)
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Theme.of(context).brightness ==
                                        Brightness.dark
                                    ? AppColors.sapphireBright
                                    : AppColors.obsidian,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: () => _convertJobToBill(j),
                              icon: const Icon(Icons.receipt_long_rounded, size: 15),
                              label: const Text('Bill Job',
                                  style: TextStyle(fontSize: 11.5)),
                            )
                          else
                            Chip(
                              avatar: const Icon(Icons.check_circle,
                                  size: 15, color: AppColors.emerald),
                              label: Text('Billed (#$invId)',
                                  style: const TextStyle(fontSize: 11)),
                            ),
                          IconButton(
                            tooltip: 'Delete Job',
                            onPressed: () {
                              final jid = (j['id'] as num?)?.toInt();
                              if (jid == null) return;
                              _confirmAndDelete(
                                'Service Job',
                                () => DatabaseHelper.instance.deleteServiceJob(jid),
                              );
                            },
                            icon: const Icon(Icons.delete_outline_rounded,
                                size: 18, color: AppColors.crimson),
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

  Widget _buildEnquiriesTab() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: ['ALL', ..._leadStatuses].map((st) {
                final sel = _leadStatusFilter == st;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(st, style: const TextStyle(fontSize: 11.5)),
                    selected: sel,
                    onSelected: (_) {
                      setState(() => _leadStatusFilter = st);
                      _loadData();
                    },
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 10),
          if (_enquiries.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No enquiries logged yet. Tap "Add Enquiry" to track walk-in or phone quotes and follow-ups.',
                ),
              ),
            )
          else
            ..._enquiries.map((e) {
              final status = (e['status'] ?? 'NEW').toString();
              final fupDt = FinancialYear.parseDate(e['follow_up_date']);
              final isDue = fupDt != null &&
                  !fupDt.isAfter(today) &&
                  status != 'WON' &&
                  status != 'LOST';
              final quoted = (e['quoted_fee'] as num?)?.toDouble() ?? 0.0;
              final convId = (e['converted_customer_id'] as num?)?.toInt();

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
                              '${e['prospect_name']}${(e['business_name'] ?? '').toString().trim().isNotEmpty ? ' (${e['business_name']})' : ''}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                          Chip(
                            label: Text(status, style: const TextStyle(fontSize: 10.5)),
                          ),
                        ],
                      ),
                      Text(
                        '${e['service_needed']} • Quote: ₹${quoted.toStringAsFixed(0)} • Ph: ${e['mobile']}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context)
                              .colorScheme
                              .onSurface
                              .withValues(alpha: 0.68),
                        ),
                      ),
                      if ((e['follow_up_date'] ?? '').toString().isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            'Follow-up: ${e['follow_up_date']}${isDue ? ' (DUE TODAY / OVERDUE)' : ''}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: isDue ? FontWeight.w800 : FontWeight.w600,
                              color: isDue
                                  ? AppColors.crimson
                                  : Theme.of(context)
                                      .colorScheme
                                      .onSurface
                                      .withValues(alpha: 0.68),
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _openEnquiryDialog(e),
                            icon: const Icon(Icons.edit_outlined, size: 15),
                            label: const Text('Edit', style: TextStyle(fontSize: 11.5)),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              final msg =
                                  'Hello ${e['prospect_name']}, Thank you for contacting $_firmName regarding *${e['service_needed']}*. Our estimated consultancy fee is ₹${quoted.toStringAsFixed(0)}. Please share documents to proceed.';
                              PaymentReminderService.sendWhatsApp(
                                rawPhone: (e['mobile'] ?? '').toString(),
                                message: msg,
                              );
                            },
                            icon: const Icon(Icons.chat_rounded,
                                size: 15, color: Color(0xFF16A34A)),
                            label: const Text('WhatsApp Quote',
                                style: TextStyle(fontSize: 11.5)),
                          ),
                          if (convId == null && status != 'WON')
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.emerald,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: () async {
                                final eid = (e['id'] as num?)?.toInt();
                                if (eid == null) return;
                                await DatabaseHelper.instance
                                    .convertEnquiryToCustomer(eid);
                                FirestoreSyncService.instance
                                    .triggerBackgroundSync();
                                await _loadData();
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Lead converted to Client Master!'),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.person_add_alt_rounded, size: 15),
                              label: const Text('Convert to Client',
                                  style: TextStyle(fontSize: 11.5)),
                            )
                          else if (convId != null)
                            const Chip(
                              avatar: Icon(Icons.verified,
                                  size: 15, color: AppColors.emerald),
                              label: Text('Client Created',
                                  style: TextStyle(fontSize: 11)),
                            ),
                          IconButton(
                            tooltip: 'Delete Lead',
                            onPressed: () {
                              final eid = (e['id'] as num?)?.toInt();
                              if (eid == null) return;
                              _confirmAndDelete(
                                'Enquiry',
                                () => DatabaseHelper.instance.deleteClientEnquiry(eid),
                              );
                            },
                            icon: const Icon(Icons.delete_outline_rounded,
                                size: 18, color: AppColors.crimson),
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
