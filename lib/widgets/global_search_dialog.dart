import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../screens/advance_tax_cheques_screen.dart';
import '../screens/ais_reconciliation_screen.dart';
import '../screens/audit_checklist_screen.dart';
import '../screens/bank_reconciliation_screen.dart';
import '../screens/client_vault_screen.dart';
import '../screens/cloud_sync_settings_screen.dart';
import '../screens/compliance_retainer_screen.dart';
import '../screens/customer_details_screen.dart';
import '../screens/expenses_cashbook_screen.dart';
import '../screens/final_accounts_screen.dart';
import '../screens/fixed_assets_screen.dart';
import '../screens/gstr3b_itc_screen.dart';
import '../screens/invoice_details_screen.dart';
import '../screens/item_catalog_screen.dart';
import '../screens/portal_locker_notices_screen.dart';
import '../screens/practice_registers_screen.dart';
import '../screens/purchase_bills_screen.dart';
import '../screens/reports_screen.dart';
import '../screens/service_jobs_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/staff_audit_screen.dart';
import '../screens/staff_payroll_screen.dart';
import '../screens/statutory_calendar_screen.dart';
import '../screens/tax_calculators_screen.dart';
import '../screens/tds_workbench_screen.dart';
import '../screens/time_tracker_screen.dart';
import '../screens/whatsapp_templates_screen.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';

class GlobalSearchDialog extends StatefulWidget {
  const GlobalSearchDialog({super.key});

  static Future<bool> open(BuildContext context) async {
    final navigator = Navigator.of(context);
    final routeBuilder = await showDialog<WidgetBuilder>(
      context: context,
      builder: (_) => const GlobalSearchDialog(),
    );
    if (routeBuilder == null || !navigator.mounted) return false;
    await navigator.push(MaterialPageRoute<void>(builder: routeBuilder));
    return true;
  }

  @override
  State<GlobalSearchDialog> createState() => _GlobalSearchDialogState();
}

class _GlobalSearchDialogState extends State<GlobalSearchDialog> {
  final TextEditingController _ctrl = TextEditingController();
  bool _loading = false;
  Map<String, List<Map<String, dynamic>>> _results = const {
    'customers': [],
    'invoices': [],
    'catalog': [],
    'expenses': [],
    'filings': [],
    'jobs': [],
    'enquiries': [],
    'licenses': [],
    'notices': [],
    'physical_docs': [],
  };

  static final List<({
    String title,
    String subtitle,
    IconData icon,
    List<String> keywords,
    WidgetBuilder builder,
  })> _quickScreens = [
    (
      title: 'Final Accounts (Trial Bal, P&L, Balance Sheet)',
      subtitle: 'Generate Trial Balance, Trading & P&L & B/S PDF/CSV',
      icon: Icons.account_balance_wallet_outlined,
      keywords: ['final', 'accounts', 'trial balance', 'trading', 'p&l', 'profit', 'balance sheet'],
      builder: (_) => const FinalAccountsScreen(),
    ),
    (
      title: 'AIS / TIS & Form 26AS Checker',
      subtitle: 'Match IT Portal AIS/26AS CSV/JSON vs Client Books',
      icon: Icons.compare_arrows_rounded,
      keywords: ['ais', 'tis', '26as', 'reconcil', 'mismatch', 'income tax'],
      builder: (_) => const AisReconciliationScreen(),
    ),
    (
      title: 'GSTR-3B, GSTR-2B, CMP-08 & PMT-06',
      subtitle: 'GST liability, 2B vs Purchase+Expense ITC, QRMP & Composition',
      icon: Icons.calculate_rounded,
      keywords: ['gst', '3b', 'gstr3b', '2b', 'gstr2b', 'cmp08', 'cmp-08', 'pmt06', 'pmt-06', 'qrmp', 'composition', 'itc'],
      builder: (_) => const Gstr3bItcScreen(),
    ),
    (
      title: 'ITR Computation PDF & Tax Calculators',
      subtitle: '5-Head ITR PDF, New/Old regime, 44AD/44ADA, 234A/B, HRA, EMI',
      icon: Icons.calculate_outlined,
      keywords: ['itr', '44ad', '44ada', 'hra', 'emi', 'capital gain', '234', 'tax', 'regime', 'calculator'],
      builder: (_) => const TaxCalculatorsScreen(),
    ),
    (
      title: 'TDS Return Workbench (24Q/26Q/27Q)',
      subtitle: 'Quarterly deductee entries, ITNS 281 challans & CSV export',
      icon: Icons.receipt_long_outlined,
      keywords: ['tds', '24q', '26q', '27q', 'challan', 'itns', '281', '194'],
      builder: (_) => const TdsWorkbenchScreen(),
    ),
    (
      title: 'Staff Attendance, Commission & Salary Slip PDF',
      subtitle: 'Staff payroll calculator, payslip PDF & 1-tap expense post',
      icon: Icons.payments_outlined,
      keywords: ['payroll', 'salary', 'payslip', 'attendance', 'commission', 'bonus'],
      builder: (_) => const StaffPayrollScreen(),
    ),
    (
      title: 'WhatsApp Templates & Cohort Broadcast',
      subtitle: 'Bilingual EN/TA message templates & client cohort queue',
      icon: Icons.chat_rounded,
      keywords: ['whatsapp', 'template', 'broadcast', 'cohort', 'message', 'tamil'],
      builder: (_) => const WhatsappTemplatesScreen(),
    ),
    (
      title: 'Service Desk & Leads CRM',
      subtitle: 'GST Reg, PAN, Udyam, FSSAI jobs & ARN tracking',
      icon: Icons.assignment_turned_in_outlined,
      keywords: ['service', 'job', 'arn', 'lead', 'enquiry', 'crm', 'udyam'],
      builder: (_) => const ServiceJobsScreen(),
    ),
    (
      title: 'Licenses, Govt Fees & File Register',
      subtitle: 'FSSAI/Trade renewals, Rule 33 Challans & Rack/File log',
      icon: Icons.folder_special_outlined,
      keywords: ['license', 'fssai', 'trade', 'govt fee', 'challan', 'rule 33', 'rack', 'file'],
      builder: (_) => const PracticeRegistersScreen(),
    ),
    (
      title: 'Portal Passwords & Tax Notices',
      subtitle: 'IT/GST/TRACES logins, DSC PIN & scrutiny notice tracker',
      icon: Icons.vpn_key_rounded,
      keywords: ['portal', 'password', 'notice', 'scrutiny', 'dsc', 'pin', 'traces', 'mca'],
      builder: (_) => const PortalLockerNoticesScreen(),
    ),
    (
      title: 'Client Document Vault',
      subtitle: 'PAN, GST Certificate, ITR-V ACK & Challan storage',
      icon: Icons.folder_shared_rounded,
      keywords: ['vault', 'document', 'pan', 'itr-v', 'ack'],
      builder: (_) => const ClientVaultScreen(),
    ),
    (
      title: 'Purchase Bills, Debit Notes & RCM',
      subtitle: 'Vendor purchases, MSME 43B(h) alerts & RCM GST',
      icon: Icons.shopping_bag_outlined,
      keywords: ['purchase', 'vendor', 'rcm', 'msme', '43b', 'debit note'],
      builder: (_) => const PurchaseBillsScreen(),
    ),
    (
      title: 'Cheques (PDC) & Advance Tax',
      subtitle: 'Post-dated cheques & quarterly advance tax challans',
      icon: Icons.payments_outlined,
      keywords: ['pdc', 'cheque', 'advance tax', 'quarterly'],
      builder: (_) => const AdvanceTaxChequesScreen(),
    ),
    (
      title: 'Fixed Assets & WDV Depreciation',
      subtitle: 'Sec 32 IT Act block depreciation schedule PDF/CSV',
      icon: Icons.domain_rounded,
      keywords: ['fixed asset', 'depreciation', 'wdv', 'sec 32'],
      builder: (_) => const FixedAssetsScreen(),
    ),
    (
      title: 'Bank Statement Reconciliation',
      subtitle: 'Match bank CSV with receipts and office expenses',
      icon: Icons.account_balance_rounded,
      keywords: ['bank', 'statement', 'reconcil'],
      builder: (_) => const BankReconciliationScreen(),
    ),
    (
      title: 'Audit Checklists & Engagement Letter',
      subtitle: '44AB / ITR / GST readiness checklists & letter PDF',
      icon: Icons.fact_check_outlined,
      keywords: ['audit', 'checklist', '44ab', 'engagement'],
      builder: (_) => const AuditChecklistScreen(),
    ),
    (
      title: 'Time Tracker & Billable Hours',
      subtitle: 'Consultation timer & 1-tap invoice billing',
      icon: Icons.timer_outlined,
      keywords: ['time', 'timer', 'billable', 'hours'],
      builder: (_) => const TimeTrackerScreen(),
    ),
    (
      title: 'Statutory Tax Calendar',
      subtitle: 'Monthly GSTR-1/3B, TDS, Advance Tax & Notice due dates',
      icon: Icons.event_available_rounded,
      keywords: ['calendar', 'due date', 'statutory'],
      builder: (_) => const StatutoryCalendarScreen(),
    ),
    (
      title: 'GSTR-1 JSON, Tally XML & Reports',
      subtitle: 'GSTR-1 export, GSTR-9, HSN/SAC, Aging & Ledger PDFs',
      icon: Icons.analytics_rounded,
      keywords: ['report', 'gstr1', 'gstr9', 'tally', 'xml', 'json', 'aging', 'hsn'],
      builder: (_) => const ReportsScreen(),
    ),
    (
      title: 'Staff Roles, Tasks & Audit Log',
      subtitle: 'Operator switch, RBAC permissions & task kanban',
      icon: Icons.badge_outlined,
      keywords: ['staff', 'task', 'role', 'operator'],
      builder: (_) => const StaffAuditScreen(),
    ),
    (
      title: 'Cloud Sync & Diagnostics',
      subtitle: 'Firestore real-time sync status & diagnostics',
      icon: Icons.cloud_done_rounded,
      keywords: ['sync', 'cloud', 'firestore'],
      builder: (_) => const CloudSyncSettingsScreen(),
    ),
    (
      title: 'Office Profile, Backup & Settings',
      subtitle: 'Firm GSTIN, UPI QR, dark mode, backup & app lock',
      icon: Icons.settings_rounded,
      keywords: ['settings', 'gstin', 'backup', 'theme', 'dark', 'upi', 'lock'],
      builder: (_) => const SettingsScreen(),
    ),
  ];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _runSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _loading = false;
        _results = const {
          'customers': [],
          'invoices': [],
          'catalog': [],
          'expenses': [],
          'filings': [],
          'jobs': [],
          'enquiries': [],
          'licenses': [],
          'notices': [],
          'physical_docs': [],
        };
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final data = await DatabaseHelper.instance.globalSearch(trimmed);
      if (!mounted || _ctrl.text.trim() != trimmed) return;
      setState(() {
        _results = data;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || _ctrl.text.trim() != trimmed) return;
      setState(() {
        _loading = false;
      });
    }
  }

  List<({
    String title,
    String subtitle,
    IconData icon,
    List<String> keywords,
    WidgetBuilder builder,
  })> get _matchedScreens {
    final q = _ctrl.text.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return _quickScreens.where((s) {
      return s.title.toLowerCase().contains(q) ||
          s.subtitle.toLowerCase().contains(q) ||
          s.keywords.any((k) => k.contains(q) || q.contains(k));
    }).toList();
  }

  int get _totalHits =>
      _matchedScreens.length +
      (_results['customers']?.length ?? 0) +
      (_results['invoices']?.length ?? 0) +
      (_results['catalog']?.length ?? 0) +
      (_results['expenses']?.length ?? 0) +
      (_results['filings']?.length ?? 0) +
      (_results['jobs']?.length ?? 0) +
      (_results['enquiries']?.length ?? 0) +
      (_results['licenses']?.length ?? 0) +
      (_results['notices']?.length ?? 0) +
      (_results['physical_docs']?.length ?? 0);

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              TextField(
                controller: _ctrl,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: AppStrings.quickSearchHint,
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () {
                      if (_ctrl.text.isNotEmpty) {
                        _ctrl.clear();
                        _runSearch('');
                      } else {
                        Navigator.pop(context);
                      }
                    },
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onChanged: _runSearch,
              ),
              const SizedBox(height: 10),
              if (_loading)
                const LinearProgressIndicator(minHeight: 2)
              else
                const SizedBox(height: 2),
              Expanded(
                child: _ctrl.text.trim().isEmpty
                    ? Center(
                        child: Text(
                          AppStrings.t(
                            'Search client, GSTIN, ARN, notice, rack location, invoice, OR jump to module (AIS, Final Accounts, Payroll, CMP-08)...',
                            'கிளையன்ட், GSTIN, ARN, நோட்டீஸ், கோப்பு அடுக்கு அல்லது பிரிவின் பெயரை உள்ளிடவும்...',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withValues(alpha: 0.6),
                          ),
                        ),
                      )
                    : (_loading && _totalHits == 0)
                        ? const Center(child: CircularProgressIndicator())
                        : _totalHits == 0
                            ? Center(
                                child: Text(
                                  'No matching records or modules found',
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurface
                                        .withValues(alpha: 0.6),
                                  ),
                                ),
                              )
                            : ListView(
                            children: [
                              if (_matchedScreens.isNotEmpty) ...[
                                _header('App Modules & Tools Quick-Jump'),
                                ..._matchedScreens.map((s) => ListTile(
                                      leading: Icon(s.icon,
                                          color: AppColors.sapphire),
                                      title: Text(s.title,
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w700)),
                                      subtitle: Text(s.subtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis),
                                      trailing: const Icon(
                                          Icons.arrow_forward_rounded,
                                          size: 16),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        s.builder,
                                      ),
                                    )),
                              ],
                              if ((_results['customers'] ?? []).isNotEmpty) ...[
                                _header('Clients / Parties'),
                                ...(_results['customers']!).map((c) => ListTile(
                                      leading: const Icon(Icons.person_rounded,
                                          color: AppColors.sapphire),
                                      title: Text((c['business_name']?.toString().isNotEmpty == true)
                                          ? c['business_name'].toString()
                                          : (c['name'] ?? '').toString()),
                                      subtitle: Text(
                                          '${c['mobile'] ?? ''} ${c['gstin'] ?? ''} ${c['pan'] ?? ''}'.trim()),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => CustomerDetailsScreen(customer: c),
                                      ),
                                    )),
                              ],
                              if ((_results['invoices'] ?? []).isNotEmpty) ...[
                                _header('Invoices, Quotes & Credit Notes'),
                                ...(_results['invoices']!).map((inv) => ListTile(
                                      leading: Icon(
                                          Icons.receipt_long_rounded,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurface),
                                      title: Text(
                                          '${inv['invoice_number']} • ₹${((inv['total'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(0)}'),
                                      subtitle: Text(
                                          '${inv['doc_type'] ?? 'INVOICE'} • ${inv['customer_name'] ?? ''}'),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => InvoiceDetailsScreen(invoice: inv),
                                      ),
                                    )),
                              ],
                              if ((_results['jobs'] ?? []).isNotEmpty) ...[
                                _header('Service Jobs & Registrations'),
                                ...(_results['jobs']!).map((j) => ListTile(
                                      leading: const Icon(
                                          Icons.assignment_turned_in_outlined,
                                          color: AppColors.sapphire),
                                      title: Text(
                                          '${j['job_title'] ?? j['job_type'] ?? 'Job'} • ${j['display_client'] ?? j['client_name'] ?? ''}'),
                                      subtitle: Text(
                                          'Status: ${j['status'] ?? ''}${(j['arn_reference'] ?? '').toString().trim().isNotEmpty ? ' • ARN: ${j['arn_reference']}' : ''}'),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => const ServiceJobsScreen(initialTab: 0),
                                      ),
                                    )),
                              ],
                              if ((_results['enquiries'] ?? []).isNotEmpty) ...[
                                _header('Client Enquiries & Leads'),
                                ...(_results['enquiries']!).map((enq) => ListTile(
                                      leading: const Icon(
                                          Icons.contact_phone_outlined,
                                          color: AppColors.amber),
                                      title: Text(
                                          '${enq['prospect_name'] ?? ''} • ${enq['service_needed'] ?? ''}'),
                                      subtitle: Text(
                                          '${enq['mobile'] ?? ''} • ${enq['status'] ?? ''}'),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => const ServiceJobsScreen(initialTab: 1),
                                      ),
                                    )),
                              ],
                              if ((_results['licenses'] ?? []).isNotEmpty) ...[
                                _header('Client Licenses & Renewals'),
                                ...(_results['licenses']!).map((lic) => ListTile(
                                      leading: const Icon(
                                          Icons.verified_outlined,
                                          color: AppColors.emerald),
                                      title: Text(
                                          '${lic['license_type'] ?? ''} • ${lic['license_number'] ?? ''}'),
                                      subtitle: Text(
                                          '${lic['customer_name'] ?? ''} • Exp: ${lic['expiry_date'] ?? '-'}'),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => const PracticeRegistersScreen(initialTab: 0),
                                      ),
                                    )),
                              ],
                              if ((_results['notices'] ?? []).isNotEmpty) ...[
                                _header('Tax Notices & Scrutiny'),
                                ...(_results['notices']!).map((n) => ListTile(
                                      leading: const Icon(
                                          Icons.gavel_rounded,
                                          color: AppColors.crimson),
                                      title: Text(
                                          '${n['authority'] ?? ''} ${n['section_code'] ?? ''}'),
                                      subtitle: Text(
                                          '${n['customer_name'] ?? ''} • Due: ${n['due_date'] ?? '-'} (${n['status'] ?? ''})'),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => const PortalLockerNoticesScreen(initialTab: 1),
                                      ),
                                    )),
                              ],
                              if ((_results['physical_docs'] ?? []).isNotEmpty) ...[
                                _header('Physical Files & Rack Register'),
                                ...(_results['physical_docs']!).map((doc) => ListTile(
                                      leading: const Icon(
                                          Icons.folder_copy_outlined,
                                          color: AppColors.sapphire),
                                      title: Text(
                                          '${doc['doc_item'] ?? ''} (${doc['status'] ?? ''})'),
                                      subtitle: Text(
                                          '${doc['customer_name'] ?? ''} • Rack: ${doc['rack_location'] ?? '-'}'),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => const PracticeRegistersScreen(initialTab: 2),
                                      ),
                                    )),
                              ],
                              if ((_results['filings'] ?? []).isNotEmpty) ...[
                                _header('Compliance Filings'),
                                ...(_results['filings']!).map((f) => ListTile(
                                      leading: const Icon(
                                          Icons.fact_check_rounded,
                                          color: AppColors.amber),
                                      title: Text(
                                          '${f['filing_type']} • ${f['period_label']}'),
                                      subtitle: Text(
                                          '${f['client_name']} (${f['status']})'),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => const ComplianceRetainerScreen(),
                                      ),
                                    )),
                              ],
                              if ((_results['catalog'] ?? []).isNotEmpty) ...[
                                _header('Items & Services Master'),
                                ...(_results['catalog']!).map((cat) => ListTile(
                                      leading: const Icon(
                                          Icons.inventory_2_rounded,
                                          color: AppColors.emerald),
                                      title: Text((cat['name'] ?? '').toString()),
                                      subtitle: Text(
                                          'SAC/HSN: ${cat['hsn_sac']} • ₹${cat['rate']}'),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => const ItemCatalogScreen(),
                                      ),
                                    )),
                              ],
                              if ((_results['expenses'] ?? []).isNotEmpty) ...[
                                _header('Expenses'),
                                ...(_results['expenses']!).map((ex) => ListTile(
                                      leading: const Icon(
                                          Icons.money_off_csred_rounded,
                                          color: AppColors.crimson),
                                      title: Text(
                                          '${ex['title']} • ₹${ex['amount']}'),
                                      subtitle: Text('${ex['category']}'),
                                      onTap: () => Navigator.pop<WidgetBuilder>(
                                        context,
                                        (_) => const ExpensesCashbookScreen(),
                                      ),
                                    )),
                              ],
                            ],
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          color: AppColors.textMuted,
          letterSpacing: 0.7,
        ),
      ),
    );
  }
}
