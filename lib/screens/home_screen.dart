import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import 'customer_list_screen.dart';
import 'invoice_list_screen.dart';
import 'add_customer_screen.dart';
import 'settings_screen.dart';
import 'payment_management_screen.dart';
import 'reports_screen.dart';
import 'create_invoice_screen.dart';
import 'invoice_details_screen.dart';
import 'customer_details_screen.dart';
import 'greeting_studio_screen.dart';
import 'gstr3b_itc_screen.dart';
import 'festivals_screen.dart';
import 'item_catalog_screen.dart';
import 'expenses_cashbook_screen.dart';
import 'compliance_retainer_screen.dart';
import 'pdf_invoice_design_settings_screen.dart';
import 'portal_locker_notices_screen.dart';
import 'practice_registers_screen.dart';
import 'purchase_bills_screen.dart';
import 'service_jobs_screen.dart';
import 'staff_audit_screen.dart';
import 'time_tracker_screen.dart';
import '../data/daily_calendar_events.dart';
import '../services/app_update_service.dart';
import '../services/firestore_sync_service.dart';
import '../services/payment_reminder_service.dart';
import '../services/practice_digest_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';
import '../widgets/bulk_reminder_sheet.dart';
import '../widgets/executive_ui.dart';
import '../widgets/global_search_dialog.dart';

class HomeScreen extends StatefulWidget {
  final bool embeddedInShell;
  final ValueChanged<int>? onNavigateTab;
  final ValueListenable<int>? refreshSignal;
  final ValueListenable<int>? activeTabNotifier;
  final VoidCallback? onQuickExpense;
  final FocusNode? focusNode;

  const HomeScreen({
    super.key,
    this.embeddedInShell = false,
    this.onNavigateTab,
    this.refreshSignal,
    this.activeTabNotifier,
    this.onQuickExpense,
    this.focusNode,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  // ============================================================
  // MNC CORPORATE LUXURY COLOR PALETTE
  // ============================================================

  static const Color primaryRed = Color(0xFF0F172A); // Obsidian Midnight
  static const Color darkBlack = Color(0xFF0F172A); // Executive Midnight Slate

  // ============================================================
  // DASHBOARD DATA
  // ============================================================

  int customerCount = 0;
  int invoiceCount = 0;
  int _fyInvoiceCount = 0;
  int _dashboardLoadSeq = 0;

  double totalBilling = 0.0;
  double totalPaid = 0.0;
  double totalOutstanding = 0.0;

  double todaySales = 0.0;
  double thisMonthSales = 0.0;
  double todayCollected = 0.0;
  double _totalExpenses = 0.0;
  List<Map<String, dynamic>> recentInvoices = [];
  List<Map<String, dynamic>> _overdueInvoices = [];
  List<Map<String, dynamic>> _monthlySeries = [];
  List<Map<String, dynamic>> expiringDscCustomers = [];
  List<Map<String, dynamic>> _todayBirthdays = [];
  List<Map<String, dynamic>> _lowStockItems = [];
  Map<String, dynamic> _practiceDigest = const {};
  String selectedFy = FinancialYear.allTime;

  bool isDashboardLoading = true;
  String? _dashboardError;
  AppUpdateInfo? _availableUpdate;

  // ============================================================
  // INIT & DISPOSE
  // ============================================================

  @override
  void initState() {
    super.initState();
    _loadDashboardData();
    _checkAppUpdateSilently();
    widget.refreshSignal?.addListener(_onRemoteSyncReceived);
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSyncReceived);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!FirestoreSyncService.instance.isInitialized &&
          Firebase.apps.isNotEmpty &&
          FirebaseAuth.instance.currentUser != null) {
        unawaited(
          FirestoreSyncService.instance
              .initialize()
              .catchError((e) => debugPrint('Dashboard sync init error: $e')),
        );
      }
    });
  }

  Future<void> _checkAppUpdateSilently() async {
    try {
      final info = await AppUpdateService.checkForUpdate();
      if (mounted && info != null) {
        setState(() => _availableUpdate = info);
      }
    } catch (_) {}
  }

  Widget _buildAppUpdateBanner() {
    final upd = _availableUpdate;
    if (upd == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFA7F3D0)),
      ),
      child: Row(
        children: [
          const Icon(Icons.system_update_rounded, color: Color(0xFF047857)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'New App Update Available (${upd.versionTag})',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 12.5,
                    color: Color(0xFF064E3B),
                  ),
                ),
                Text(
                  upd.releaseTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF047857),
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => AppUpdateService.openDownload(context, upd),
            child: const Text('Update'),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close, size: 18, color: Color(0xFF065F46)),
            onPressed: () async {
              await AppUpdateService.dismissUpdate(upd);
              if (mounted) setState(() => _availableUpdate = null);
            },
          ),
        ],
      ),
    );
  }

  void _onRemoteSyncReceived() {
    if (mounted) {
      _loadDashboardData();
    }
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_onRemoteSyncReceived);
    FirestoreSyncService.instance.syncEventNotifier.removeListener(_onRemoteSyncReceived);
    super.dispose();
  }

  // ============================================================
  // LOAD DASHBOARD DATA
  // ============================================================

  Future<void> _loadDashboardData() async {
    final reqSeq = ++_dashboardLoadSeq;
    final requestFy = selectedFy;
    try {
      final database = DatabaseHelper.instance;

      final results = await Future.wait([
        database.getCustomerCount(),
        database.getInvoiceCount(),
        database.getDashboardTotals(fyLabel: requestFy),
        database.getTodaySales(),
        database.getThisMonthSales(),
        database.getTodayCollected(),
        database.getTotalExpenses(fyLabel: requestFy),
        database.getRecentInvoices(limit: 5),
        database.getOverdueInvoices(limit: 8),
        database.getMonthlyRevenueVsExpense(months: 6),
        database.getExpiringDscCustomers(daysThreshold: 30),
        database.getTodayBirthdays(),
        database.getLowStockCatalogItems(),
        database.getPracticeDigestSnapshot(),
      ]);

      final customers = results[0] as int;
      final invoices = results[1] as int;
      final totals = results[2] as Map<String, double>;
      final billing = totals['billing'] ?? 0.0;
      final paid = totals['paid'] ?? 0.0;
      final outstanding = totals['outstanding'] ?? 0.0;
      final tSales = results[3] as double;
      final mSales = results[4] as double;
      final tColl = results[5] as double;
      final fyExpenses = results[6] as double;
      final rInvoices = results[7] as List<Map<String, dynamic>>;
      final overdue = results[8] as List<Map<String, dynamic>>;
      final monthlySeries = results[9] as List<Map<String, dynamic>>;
      final expiring = results[10] as List<Map<String, dynamic>>;
      final birthdays = results[11] as List<Map<String, dynamic>>;
      final lowStock = results[12] as List<Map<String, dynamic>>;
      final digestSnap = results[13] as Map<String, dynamic>;

      if (!mounted || reqSeq != _dashboardLoadSeq || requestFy != selectedFy) {
        return;
      }

      setState(() {
        customerCount = customers;
        invoiceCount = invoices;
        _fyInvoiceCount = (totals['invoiceCount'] ?? invoices.toDouble()).toInt();
        totalBilling = billing;
        totalPaid = paid;
        totalOutstanding = outstanding;
        todaySales = tSales;
        thisMonthSales = mSales;
        todayCollected = tColl;
        _totalExpenses = fyExpenses;
        recentInvoices = rInvoices;
        _overdueInvoices = overdue;
        _monthlySeries = monthlySeries;
        expiringDscCustomers = expiring;
        _todayBirthdays = birthdays;
        _lowStockItems = lowStock;
        _practiceDigest = digestSnap;
        _dashboardError = null;
        isDashboardLoading = false;
      });
    } catch (e) {
      if (!mounted || reqSeq != _dashboardLoadSeq) return;

      setState(() {
        _dashboardError = 'Unable to load dashboard summary: $e';
        isDashboardLoading = false;
      });
    }
  }

  // ============================================================
  // FINANCIAL YEAR SELECTOR
  // ============================================================

  Future<void> _chooseFinancialYear() async {
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) {
        return SimpleDialog(
          title: const Text('Select Financial Year (FY)'),
          children: FinancialYear.options.map((fy) {
            final isSel = selectedFy == fy;
            return SimpleDialogOption(
              padding:
                  const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              onPressed: () => Navigator.pop(ctx, fy),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    fy,
                    style: TextStyle(
                      fontWeight:
                          isSel ? FontWeight.bold : FontWeight.normal,
                      color: isSel ? primaryRed : darkBlack,
                    ),
                  ),
                  if (isSel)
                    const Icon(Icons.check, color: primaryRed, size: 18),
                ],
              ),
            );
          }).toList(),
        );
      },
    );

    if (picked != null && picked != selectedFy && mounted) {
      setState(() {
        selectedFy = picked;
        isDashboardLoading = true;
      });
      await _loadDashboardData();
    }
  }

  // ============================================================
  // DSC EXPIRY ALERT MODAL & BANNER
  // ============================================================

  Widget _buildLowStockAlertBanner() {
    return InkWell(
      onTap: _openItemCatalog,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.crimsonSoft,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.crimsonBorder, width: 1.2),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.crimson,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.inventory_2_rounded,
                  color: Colors.white, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_lowStockItems.length} Product(s) Low on Stock',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: AppColors.crimson,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _lowStockItems
                        .take(3)
                        .map((e) => '${e['name']} (${e['stock_qty']})')
                        .join(', '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.arrow_forward_ios_rounded,
                size: 14, color: AppColors.crimson),
          ],
        ),
      ),
    );
  }

  Widget _buildDscAlertBanner() {
    return InkWell(
      onTap: _showExpiringDscModal,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.amberSoft,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.amberBorder, width: 1.2),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.amber,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.verified_user_rounded,
                  color: Colors.white, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${expiringDscCustomers.length} Client DSC Expiring Soon',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: AppColors.amber,
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Tap to view expiring digital signatures & notify clients',
                    style: TextStyle(fontSize: 11, color: Color(0xFF795548)),
                  ),
                ],
              ),
            ),
            const Icon(Icons.arrow_forward_ios_rounded,
                size: 14, color: Color(0xFFE65100)),
          ],
        ),
      ),
    );
  }

  void _showExpiringDscModal() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.verified_user_rounded,
                          color: Colors.orange),
                      SizedBox(width: 8),
                      Text(
                        'DSC Expiry Alerts',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Clients whose Digital Signature Certificates expire within 30 days or have expired.',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 350),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: expiringDscCustomers.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (ctx, i) {
                    final c = expiringDscCustomers[i];
                    final isExpired = c['is_expired'] == true;
                    final days = (c['days_remaining'] as num?)?.toInt() ?? 0;
                    final dscDateStr =
                        c['dsc_expiry_date']?.toString() ?? '';

                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: isExpired
                            ? Colors.red.shade100
                            : Colors.orange.shade100,
                        child: Icon(
                          isExpired
                              ? Icons.error_rounded
                              : Icons.warning_rounded,
                          color: isExpired
                              ? Colors.red
                              : Colors.orange.shade900,
                          size: 20,
                        ),
                      ),
                      title: Text(
                        (c['name'] ?? 'Customer').toString(),
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      subtitle: Text(
                        isExpired
                            ? 'EXPIRED ($dscDateStr)'
                            : 'Expires in $days days ($dscDateStr)',
                        style: TextStyle(
                          color: isExpired
                              ? Colors.red
                              : Colors.orange.shade800,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: AppStrings.t(
                              'Send DSC Renewal WhatsApp Alert',
                              'DSC புதுப்பித்தல் WhatsApp அனுப்ப',
                            ),
                            icon: const Icon(
                              Icons.chat_rounded,
                              color: Color(0xFF16A34A),
                              size: 20,
                            ),
                            onPressed: () {
                              final msg = PaymentReminderService
                                  .buildDscRenewalMessage(
                                clientName: (c['name'] ?? 'Client').toString(),
                                expiryDate: dscDateStr,
                                daysRemaining: days,
                                isExpired: isExpired,
                                useTamil: AppStrings.isTamil,
                              );
                              PaymentReminderService.sendWhatsApp(
                                rawPhone: (c['mobile'] ?? '').toString(),
                                message: msg,
                              );
                            },
                          ),
                          const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                        ],
                      ),
                      onTap: () async {
                        Navigator.pop(ctx);
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) =>
                                CustomerDetailsScreen(customer: c),
                          ),
                        );
                        if (mounted) _loadDashboardData();
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ============================================================
  // QUICK PAYMENT RECORDING MODAL
  // ============================================================

  Future<void> _openQuickPaymentModal() async {
    final List<Map<String, dynamic>> customers;
    final Map<int, double> customerBalances = <int, double>{};
    try {
      final results = await Future.wait([
        DatabaseHelper.instance.getCustomers(),
        DatabaseHelper.instance.getAllCustomerAccountSummaries(),
      ]);
      customers = results[0] as List<Map<String, dynamic>>;
      if (customers.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content:
                  Text('No customers found. Please add a customer first.')),
        );
        return;
      }

      final summaries = results[1] as Map<int, Map<String, double>>;
      for (final c in customers) {
        final id = int.tryParse('${c['id'] ?? ''}') ?? 0;
        if (id > 0) {
          customerBalances[id] = summaries[id]?['outstanding'] ?? 0.0;
        }
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to load customer balances: $e')),
      );
      return;
    }

    if (!mounted) return;

    // Sort customers: highest due balance first, then name
    final sortedCustomers = List<Map<String, dynamic>>.from(customers);
    sortedCustomers.sort((a, b) {
      final aId = int.tryParse('${a['id'] ?? ''}') ?? 0;
      final bId = int.tryParse('${b['id'] ?? ''}') ?? 0;
      final aDue = customerBalances[aId] ?? 0.0;
      final bDue = customerBalances[bId] ?? 0.0;
      if (aDue != bDue) return bDue.compareTo(aDue);
      final aName = (a['business_name'] ?? a['name'] ?? '').toString();
      final bName = (b['business_name'] ?? b['name'] ?? '').toString();
      return aName.compareTo(bName);
    });

    int selectedCustomerId =
        int.tryParse('${sortedCustomers.first['id'] ?? ''}') ?? 0;
    Map<String, dynamic> selectedCust = sortedCustomers.first;
    double custDue = customerBalances[selectedCustomerId] ?? 0.0;
    int? selectedInvoiceId;
    List<Map<String, dynamic>> customerPendingInvoices = [];

    try {
      final allCustInvs =
          await DatabaseHelper.instance.getCustomerInvoices(selectedCustomerId);
      customerPendingInvoices = allCustInvs.where((i) {
        final dt = (i['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
        final st = (i['payment_status'] ?? '').toString().toUpperCase();
        return (dt.isEmpty || dt == 'INVOICE') && st != 'PAID';
      }).toList();
    } catch (_) {}

    DateTime paymentDate = DateTime.now();
    final amountController = TextEditingController();
    final tdsController = TextEditingController();
    if (custDue > 0) {
      amountController.text = custDue.toStringAsFixed(2);
    }
    final notesController = TextEditingController();

    List<String> availablePaymentModes = ['UPI', 'Cash', 'Bank Transfer', 'Card', 'Cheque'];
    String paymentMode = 'UPI';
    try {
      final prefs = await SharedPreferences.getInstance();
      final defaultMode = prefs.getString('default_payment_method') ?? 'UPI';
      final upiOn = prefs.getBool('payment_upi_enabled') ?? true;
      final cashOn = prefs.getBool('payment_cash_enabled') ?? true;
      final bankOn = prefs.getBool('payment_bank_enabled') ?? true;
      final cardOn = prefs.getBool('payment_card_enabled') ?? true;
      availablePaymentModes = [
        if (upiOn) 'UPI',
        if (cashOn) 'Cash',
        if (bankOn) 'Bank Transfer',
        if (cardOn) 'Card',
        'Cheque',
      ];
      if (availablePaymentModes.isEmpty) {
        availablePaymentModes = ['Cash'];
      }
      paymentMode = availablePaymentModes.contains(defaultMode)
          ? defaultMode
          : availablePaymentModes.first;
    } catch (_) {}

    bool isSavingPayment = false;
    String? paymentModalError;
    int custFetchSeq = 0;

    if (!mounted) {
      amountController.dispose();
      tdsController.dispose();
      notesController.dispose();
      return;
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final double due = custDue;
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 12,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Handle Bar
                    Center(
                      child: Container(
                        width: 44,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFFCBD5E1),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Executive Header
                    Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                            ),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: const Color(0xFFFFD700).withValues(alpha: 0.4),
                            ),
                          ),
                          child: const Icon(
                            Icons.account_balance_wallet_rounded,
                            color: Color(0xFFFFD700),
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'TREASURY DESK',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF00897B),
                                  letterSpacing: 1.0,
                                ),
                              ),
                              Text(
                                'Record Client Inflow',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF0F172A),
                                  letterSpacing: -0.3,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, size: 22),
                          style: IconButton.styleFrom(
                            backgroundColor: const Color(0xFFF1F5F9),
                            foregroundColor: const Color(0xFF475569),
                          ),
                          onPressed:
                              isSavingPayment ? null : () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Client Financial Position Banner
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: due > 0
                              ? [const Color(0xFFFEF2F2), const Color(0xFFFFF1F2)]
                              : [const Color(0xFFF0FDF4), const Color(0xFFECFDF5)],
                        ),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: const Color(0xFFCBD5E1),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            due > 0
                                ? Icons.pending_actions_rounded
                                : Icons.verified_rounded,
                            color: due > 0
                                ? const Color(0xFF0F172A)
                                : const Color(0xFF475569),
                            size: 24,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  due > 0 ? 'Pending Receivables' : 'Fully Reconciled',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF475569),
                                    letterSpacing: 0.5,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  due > 0
                                      ? '₹${due.toStringAsFixed(2)} Balance Due'
                                      : 'No outstanding balance pending',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: due > 0
                                        ? const Color(0xFF0F172A)
                                        : const Color(0xFF334155),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: due > 0
                                  ? const Color(0xFF0F172A)
                                  : const Color(0xFFE2E8F0),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              due > 0 ? 'UNPAID' : 'PAID',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: due > 0
                                    ? Colors.white
                                    : const Color(0xFF334155),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),

                    // Customer Selector
                    const Text('CLIENT / TAXPAYER ENTITY *',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                            color: Color(0xFF64748B))),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<int>(
                      initialValue: selectedCustomerId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                      ),
                      items: sortedCustomers.map((c) {
                        final id = int.tryParse('${c['id'] ?? ''}') ?? 0;
                        final bal = customerBalances[id] ?? 0.0;
                        final bName = (c['business_name'] ?? '').toString().trim();
                        final cName = (c['name'] ?? 'Customer').toString().trim();
                        final displayName = bName.isNotEmpty ? bName : cName;
                        return DropdownMenuItem<int>(
                          value: id,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  displayName,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: bal > 0
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                    color: darkBlack,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: bal > 0
                                      ? primaryRed.withValues(alpha: 0.12)
                                      : Colors.green.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  bal > 0
                                      ? 'Due: ₹${bal.toStringAsFixed(0)}'
                                      : 'Paid',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: bal > 0
                                        ? primaryRed
                                        : Colors.green.shade700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                      onChanged: isSavingPayment
                          ? null
                          : (newId) async {
                              if (newId == null) return;
                              final reqSeq = ++custFetchSeq;
                              final cust = sortedCustomers.firstWhere(
                                (c) =>
                                    (int.tryParse('${c['id'] ?? ''}') ?? 0) ==
                                    newId,
                                orElse: () => sortedCustomers.first,
                              );
                              final newDue = customerBalances[newId] ?? 0.0;
                              List<Map<String, dynamic>> unpaidInvs = [];
                              try {
                                final allCustInvs = await DatabaseHelper
                                    .instance
                                    .getCustomerInvoices(newId);
                                unpaidInvs = allCustInvs.where((i) {
                                  final dt = (i['doc_type'] ?? 'INVOICE')
                                      .toString()
                                      .trim()
                                      .toUpperCase();
                                  final st = (i['payment_status'] ?? '')
                                      .toString()
                                      .toUpperCase();
                                  return (dt.isEmpty || dt == 'INVOICE') &&
                                      st != 'PAID';
                                }).toList();
                              } catch (_) {}

                              if (!ctx.mounted || reqSeq != custFetchSeq) return;
                              setModalState(() {
                                selectedCustomerId = newId;
                                selectedCust = cust;
                                custDue = newDue;
                                selectedInvoiceId = null;
                                customerPendingInvoices = unpaidInvs;
                                if (custDue > 0) {
                                  amountController.text =
                                      custDue.toStringAsFixed(2);
                                } else {
                                  amountController.clear();
                                }
                              });
                            },
                    ),

                    if (customerPendingInvoices.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                          AppStrings.t(
                            'Select Invoice to Settle (Optional)',
                            'கட்டணம் சேர்க்க பில்லைத் தேர்ந்தெடுக்க (விருப்பத்தேர்வு)',
                          ),
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.grey)),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<int?>(
                        key: ValueKey('inv_${selectedCustomerId}_${customerPendingInvoices.length}'),
                        initialValue: customerPendingInvoices.any((i) =>
                                (int.tryParse('${i['id'] ?? ''}') ?? 0) ==
                                selectedInvoiceId)
                            ? selectedInvoiceId
                            : null,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                        ),
                        items: [
                          DropdownMenuItem<int?>(
                            value: null,
                            child: Text(
                              AppStrings.t(
                                'Auto-settle pending invoices (Oldest first)',
                                'பழைய நிலுவை பில்களில் தானாக வரவு வை',
                              ),
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ),
                          ...customerPendingInvoices.map((inv) {
                            final invId =
                                int.tryParse('${inv['id'] ?? ''}') ?? 0;
                            final invNo =
                                (inv['invoice_number'] ?? 'INV').toString();
                            final total =
                                (inv['total'] as num?)?.toDouble() ?? 0.0;
                            final paid =
                                (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
                            final invDue =
                                (total - paid).clamp(0.0, double.infinity);
                            return DropdownMenuItem<int?>(
                              value: invId,
                              child: Text(
                                '$invNo (Due: ₹${invDue.toStringAsFixed(2)})',
                                style: const TextStyle(fontSize: 13),
                              ),
                            );
                          }),
                        ],
                        onChanged: isSavingPayment
                            ? null
                            : (invId) {
                                setModalState(() {
                                  selectedInvoiceId = invId;
                                  if (invId != null) {
                                    final matched = customerPendingInvoices
                                        .firstWhere((i) =>
                                            (int.tryParse('${i['id'] ?? ''}') ??
                                                0) ==
                                            invId);
                                    final total =
                                        (matched['total'] as num?)?.toDouble() ??
                                            0.0;
                                    final paid = (matched['paid_amount'] as num?)
                                            ?.toDouble() ??
                                        0.0;
                                    final invDue = (total - paid)
                                        .clamp(0.0, double.infinity);
                                    amountController.text =
                                        invDue.toStringAsFixed(2);
                                  } else {
                                    amountController.text = custDue > 0
                                        ? custDue.toStringAsFixed(2)
                                        : '';
                                  }
                                });
                              },
                      ),
                    ],

                    const SizedBox(height: 12),

                    // Payment Date Selector Row
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.calendar_today_rounded,
                              size: 16, color: Color(0xFF00897B)),
                          const SizedBox(width: 8),
                          Text(
                            'Value Date: ${_formatDate(paymentDate.toIso8601String())}',
                            style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF0F172A)),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () async {
                              final picked = await showDatePicker(
                                context: ctx,
                                initialDate: paymentDate,
                                firstDate: DateTime(2020),
                                lastDate:
                                    DateTime.now().add(const Duration(days: 365)),
                              );
                              if (picked != null && ctx.mounted) {
                                setModalState(() => paymentDate = picked);
                              }
                            },
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              visualDensity: VisualDensity.compact,
                            ),
                            child: const Text('Change Date',
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF00897B))),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Amount Field
                    TextField(
                      controller: amountController,
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF0F172A),
                      ),
                      decoration: InputDecoration(
                        labelText: 'Payment Amount (₹) *',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        prefixIcon: const Icon(Icons.currency_rupee_rounded,
                            color: Color(0xFF00897B)),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        focusedBorder: const OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(12)),
                          borderSide: BorderSide(color: Color(0xFF00897B), width: 1.5),
                        ),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () => amountController.clear(),
                        ),
                      ),
                    ),

                    const SizedBox(height: 10),

                    // Quick Fill Chips
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (due > 0)
                          ActionChip(
                            label: Text(
                                'Full Due (₹${due.toStringAsFixed(0)})'),
                            backgroundColor: const Color(0xFF0F172A),
                            side: const BorderSide(color: Color(0xFF0F172A)),
                            labelStyle: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                            ),
                            onPressed: () {
                              setModalState(() {
                                amountController.text =
                                    due.toStringAsFixed(2);
                              });
                            },
                          ),
                        ActionChip(
                          label: const Text('₹500'),
                          backgroundColor: const Color(0xFFF1F5F9),
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                          labelStyle: const TextStyle(
                            color: Color(0xFF334155),
                            fontWeight: FontWeight.w600,
                            fontSize: 11,
                          ),
                          onPressed: () => setModalState(
                              () => amountController.text = '500'),
                        ),
                        ActionChip(
                          label: const Text('₹1,000'),
                          backgroundColor: const Color(0xFFF1F5F9),
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                          labelStyle: const TextStyle(
                            color: Color(0xFF334155),
                            fontWeight: FontWeight.w600,
                            fontSize: 11,
                          ),
                          onPressed: () => setModalState(
                              () => amountController.text = '1000'),
                        ),
                        ActionChip(
                          label: const Text('₹2,000'),
                          backgroundColor: const Color(0xFFF1F5F9),
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                          labelStyle: const TextStyle(
                            color: Color(0xFF334155),
                            fontWeight: FontWeight.w600,
                            fontSize: 11,
                          ),
                          onPressed: () => setModalState(
                              () => amountController.text = '2000'),
                        ),
                        ActionChip(
                          label: const Text('₹5,000'),
                          backgroundColor: const Color(0xFFF1F5F9),
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                          labelStyle: const TextStyle(
                            color: Color(0xFF334155),
                            fontWeight: FontWeight.w600,
                            fontSize: 11,
                          ),
                          onPressed: () => setModalState(
                              () => amountController.text = '5000'),
                        ),
                      ],
                    ),

                    const SizedBox(height: 14),

                    // Payment Mode Selector
                    const Text('REMITTANCE CHANNEL',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                            color: Color(0xFF64748B))),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: availablePaymentModes.map((mode) {
                        final isSel = paymentMode == mode;
                        return ChoiceChip(
                          label: Text(mode),
                          selected: isSel,
                          selectedColor: const Color(0xFF0F172A),
                          backgroundColor: const Color(0xFFF1F5F9),
                          side: BorderSide(
                            color: isSel
                                ? const Color(0xFFFFD700)
                                : const Color(0xFFCBD5E1),
                            width: isSel ? 1 : 0.8,
                          ),
                          labelStyle: TextStyle(
                            color: isSel ? const Color(0xFFFFD700) : const Color(0xFF334155),
                            fontWeight: FontWeight.bold,
                            fontSize: 11.5,
                          ),
                          onSelected: isSavingPayment
                              ? null
                              : (_) => setModalState(() => paymentMode = mode),
                        );
                      }).toList(),
                    ),

                    const SizedBox(height: 14),

                    // Notes / Reference
                    TextField(
                      controller: tdsController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'TDS Deducted (₹, Optional - 194J/194C)',
                        hintText: '0.00',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        prefixIcon: const Icon(Icons.percent_rounded,
                            color: Color(0xFF00897B)),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: notesController,
                      decoration: InputDecoration(
                        labelText: 'Transaction Reference / Notes (Optional)',
                        hintText: 'e.g. UPI Ref #, NEFT/IMPS, Cheque #',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        prefixIcon: const Icon(Icons.notes_rounded,
                            color: Color(0xFF00897B)),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        focusedBorder: const OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(12)),
                          borderSide: BorderSide(color: Color(0xFF00897B), width: 1.5),
                        ),
                      ),
                    ),

                    if (paymentModalError != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: AppColors.crimsonSoft,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.crimsonBorder),
                        ),
                        child: Text(
                          paymentModalError!,
                          style: const TextStyle(
                            color: AppColors.crimson,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 18),

                    // Save Button
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0F172A),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: const BorderSide(
                              color: Color(0xFFFFD700),
                              width: 1,
                            ),
                          ),
                          elevation: 4,
                        ),
                        icon: isSavingPayment
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                    color: Color(0xFFFFD700), strokeWidth: 2.2))
                            : const Icon(Icons.check_circle_rounded,
                                color: Color(0xFFFFD700)),
                        label: Text(
                          isSavingPayment
                              ? 'Reconciling Ledger...'
                              : 'Confirm & Reconcile Payment',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                        onPressed: isSavingPayment
                            ? null
                            : () async {
                                final amt = amountController.text.trim().isEmpty
                                    ? 0.0
                                    : (double.tryParse(
                                            amountController.text.trim()) ??
                                        -1.0);
                                final tds = tdsController.text.trim().isEmpty
                                    ? 0.0
                                    : (double.tryParse(
                                            tdsController.text.trim()) ??
                                        -1.0);
                                if (amt < 0 || tds < 0 || (amt + tds) <= 0) {
                                  setModalState(() => paymentModalError =
                                      'Please enter a valid payment or TDS amount greater than 0.');
                                  return;
                                }

                                setModalState(() {
                                  paymentModalError = null;
                                  isSavingPayment = true;
                                });
                                try {
                                  await DatabaseHelper.instance
                                      .recordQuickPayment(
                                    customerId: selectedCustomerId,
                                    amount: amt,
                                    tdsAmount: tds,
                                    paymentMode: paymentMode,
                                    notes: notesController.text.trim(),
                                    paymentDate: paymentDate,
                                    specificInvoiceId: selectedInvoiceId,
                                  );

                                  FirestoreSyncService.instance
                                      .triggerBackgroundSync();

                                  if (ctx.mounted) {
                                    Navigator.pop(ctx);
                                  }
                                  await _loadDashboardData();

                                  if (!mounted) return;
                                  final bName = (selectedCust['business_name'] ??
                                          selectedCust['name'] ??
                                          'Customer')
                                      .toString();
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                          'Payment of ₹${amt.toStringAsFixed(2)} for $bName recorded successfully'),
                                      backgroundColor: Colors.green,
                                      duration: const Duration(seconds: 3),
                                    ),
                                  );
                                } catch (e) {
                                  if (ctx.mounted) {
                                    setModalState(() {
                                      isSavingPayment = false;
                                      paymentModalError = 'Payment save failed: $e';
                                    });
                                  }
                                }
                              },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      amountController.dispose();
      tdsController.dispose();
      notesController.dispose();
    });
  }

  // ============================================================
  // CUSTOMER LIST
  // ============================================================

  Future<void> _openCustomerList() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const CustomerListScreen(),
      ),
    );

    if (!mounted) return;

    await _loadDashboardData();
  }

  // ============================================================
  // QUICK CREATE INVOICE
  // ============================================================

  Future<void> _quickCreateInvoice({String docType = 'INVOICE'}) async {
    final isQuote = docType == 'QUOTATION';
    final isProforma = docType == 'PROFORMA';
    final docLabel = isQuote
        ? 'Quotation / Estimate'
        : isProforma
            ? 'Proforma Invoice'
            : 'Tax Invoice';

    final List<Map<String, dynamic>> customers;
    try {
      customers = await DatabaseHelper.instance.getCustomers();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to load customers: $e')),
      );
      return;
    }
    if (!mounted) return;

    if (customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Please add a customer first to create $docLabel'),
        ),
      );
      _addCustomer();
      return;
    }

    String searchQuery = '';
    Map<String, dynamic>? chosenCustomer;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final filtered = customers.where((c) {
              if (searchQuery.trim().isEmpty) return true;
              final q = searchQuery.toLowerCase();
              final name = (c['name'] ?? '').toString().toLowerCase();
              final bname = (c['business_name'] ?? '').toString().toLowerCase();
              final mob = (c['mobile'] ?? '').toString().toLowerCase();
              final gstin = (c['gstin'] ?? '').toString().toLowerCase();
              return name.contains(q) || bname.contains(q) || mob.contains(q) || gstin.contains(q);
            }).toList();

            return Container(
              height: MediaQuery.of(ctx).size.height * 0.72,
              padding: EdgeInsets.only(
                top: 16,
                left: 16,
                right: 16,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Select Customer for $docLabel',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: darkBlack,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: primaryRed,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        ),
                        onPressed: () async {
                          Navigator.pop(ctx);
                          final added = await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => const AddCustomerScreen(),
                            ),
                          );
                          if (added == true && mounted) {
                            try {
                              await _loadDashboardData();
                              final updatedCustomers = await DatabaseHelper.instance.getCustomers();
                              if (updatedCustomers.isNotEmpty && mounted) {
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) => CreateInvoiceScreen(
                                      customer: updatedCustomers.first,
                                      initialDocType: docType,
                                    ),
                                  ),
                                );
                                if (mounted) await _loadDashboardData();
                              }
                            } catch (e) {
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Unable to open billing: $e')),
                                );
                              }
                            }
                          }
                        },
                        icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                        label: const Text('+ New', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    decoration: InputDecoration(
                      hintText: 'Search by name, business, mobile, GSTIN...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      filled: true,
                      fillColor: Colors.grey.shade100,
                    ),
                    onChanged: (val) {
                      setModalState(() => searchQuery = val);
                    },
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: filtered.isEmpty
                        ? const Center(
                            child: Text(
                              'No matching customer found',
                              style: TextStyle(color: Colors.grey),
                            ),
                          )
                        : ListView.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (context, index) => const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final c = filtered[index];
                              return ListTile(
                                contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                leading: CircleAvatar(
                                  backgroundColor: primaryRed.withValues(alpha: 0.12),
                                  child: Text(
                                    (c['name']?.toString().isNotEmpty == true)
                                        ? c['name'][0].toUpperCase()
                                        : 'C',
                                    style: const TextStyle(color: primaryRed, fontWeight: FontWeight.bold),
                                  ),
                                ),
                                title: Text(
                                  c['name']?.toString() ?? '',
                                  style: const TextStyle(fontWeight: FontWeight.w600),
                                ),
                                subtitle: Text(
                                  c['business_name']?.toString().isNotEmpty == true
                                      ? c['business_name'].toString()
                                      : c['mobile']?.toString() ?? '',
                                ),
                                trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                                onTap: () {
                                  chosenCustomer = c;
                                  Navigator.pop(ctx);
                                },
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (chosenCustomer != null && mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => CreateInvoiceScreen(
            customer: chosenCustomer!,
            initialDocType: docType,
          ),
        ),
      );
      if (mounted) await _loadDashboardData();
    }
  }

  // ============================================================
  // INVOICE LIST
  // ============================================================

  Future<void> _openInvoiceList() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const InvoiceListScreen(),
      ),
    );

    if (!mounted) return;

    await _loadDashboardData();
  }

  // ============================================================
  // ADD CUSTOMER
  // ============================================================

  Future<void> _addCustomer() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AddCustomerScreen(),
      ),
    );

    if (!mounted) return;

    await _loadDashboardData();
  }

  // ============================================================
  // PAYMENT MANAGEMENT
  // ============================================================

  Future<void> _openPaymentManagement() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const PaymentManagementScreen(),
      ),
    );

    if (!mounted) return;

    await _loadDashboardData();
  }

  // ============================================================
  // ============================================================
  // REPORTS
  // ============================================================

  Future<void> _openReports() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const ReportsScreen(),
      ),
    );

    if (!mounted) return;

    await _loadDashboardData();
  }
  // SETTINGS
  // ============================================================

  Future<void> _openSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const SettingsScreen(),
      ),
    );

    if (!mounted) return;

    await _loadDashboardData();
  }

  // ============================================================
  // MONEY FORMAT
  // ============================================================

  String _money(double value) {
    return '\u20B9${value.toStringAsFixed(2)}';
  }

  String _formatDate(dynamic value) {
    if (value == null) return '-';
    try {
      final date = DateTime.parse(value.toString());
      final day = date.day.toString().padLeft(2, '0');
      final month = date.month.toString().padLeft(2, '0');
      final year = date.year.toString();
      return '$day-$month-$year';
    } catch (_) {
      return value.toString();
    }
  }

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    final bool hasAlerts = totalOutstanding > 0 ||
        expiringDscCustomers.isNotEmpty ||
        _todayBirthdays.isNotEmpty;

    return ValueListenableBuilder<String>(
      valueListenable: AppStrings.locale,
      builder: (context, _, _) {
        bool isHomeActive() =>
            (ModalRoute.of(context)?.isCurrent ?? true) &&
            (widget.activeTabNotifier == null ||
                widget.activeTabNotifier!.value == 0);
        void ifHomeActive(VoidCallback action) {
          if (isHomeActive()) action();
        }
        return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () async {
          if (!isHomeActive()) return;
          if (await GlobalSearchDialog.open(context) && mounted) {
            _loadDashboardData();
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyN, control: true):
            () => ifHomeActive(_quickCreateInvoice),
        const SingleActivator(LogicalKeyboardKey.keyP, control: true):
            () => ifHomeActive(_openQuickPaymentModal),
        const SingleActivator(LogicalKeyboardKey.keyL, control: true):
            () => ifHomeActive(_openCustomerList),
        const SingleActivator(LogicalKeyboardKey.keyI, control: true):
            () => ifHomeActive(_openInvoiceList),
        const SingleActivator(LogicalKeyboardKey.keyR, control: true):
            () => ifHomeActive(_loadDashboardData),
        const SingleActivator(LogicalKeyboardKey.f5):
            () => ifHomeActive(_loadDashboardData),
        const SingleActivator(LogicalKeyboardKey.comma, control: true):
            () => ifHomeActive(_openSettings),
      },
      child: Focus(
        focusNode: widget.focusNode,
        autofocus: !widget.embeddedInShell,
        child: Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,

      // ========================================================
      // APP BAR
      // ========================================================

      appBar: AppBar(
        automaticallyImplyLeading: !widget.embeddedInShell,
        backgroundColor: darkBlack,
        foregroundColor: Colors.white,
        elevation: 0,
        toolbarHeight: 76,

        titleSpacing: 12,

        title: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: const Color(0xFF475569),
                  width: 1.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: Image.asset(
                  'assets/images/logo.png',
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) {
                    return const Icon(
                      Icons.business,
                      color: Colors.white,
                      size: 26,
                    );
                  },
                ),
              ),
            ),

            const SizedBox(width: 12),

            const Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'PS Tax Consultancy',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                      letterSpacing: -0.2,
                    ),
                  ),
                  SizedBox(height: 3),
                  Text(
                    'CORPORATE TAX & ADVISORY ERP',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      color: Colors.white70,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),

        actions: [
          IconButton(
            tooltip: 'Quick Search (Ctrl+K)',
            onPressed: () async {
              if (await GlobalSearchDialog.open(context) && mounted) {
                _loadDashboardData();
              }
            },
            icon: const Icon(Icons.search_rounded, size: 24),
          ),
          TextButton(
            onPressed: AppStrings.toggleLocale,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.champagneGold,
              minimumSize: const Size(40, 36),
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
            child: Text(
              AppStrings.isTamil ? 'EN' : 'தமிழ்',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          ValueListenableBuilder<SyncState>(
            valueListenable: FirestoreSyncService.instance.stateNotifier,
            builder: (context, syncState, _) {
              if (syncState == SyncState.syncing) {
                return IconButton(
                  tooltip: 'Syncing in progress... Tap to reset',
                  onPressed: () {
                    FirestoreSyncService.instance.resetSyncState();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Sync reset. Tap again to retry.'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  },
                  icon: const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.white,
                    ),
                  ),
                );
              }
              return IconButton(
                tooltip: syncState == SyncState.error
                    ? 'Cloud Offline (Tap to retry)'
                    : 'Cloud Synced (Tap to refresh)',
                onPressed: () async {
                  await FirestoreSyncService.instance.syncAll();
                  if (context.mounted) {
                    final err =
                        FirestoreSyncService.instance.lastErrorNotifier.value;
                    if (err != null && err.isNotEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Working with offline storage. Will sync when online.',
                          ),
                          backgroundColor: Color(0xFF334155),
                          duration: Duration(seconds: 2),
                        ),
                      );
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Online Sync Complete: Cloud is up to date!',
                          ),
                          backgroundColor: Color(0xFF0F172A),
                          duration: Duration(seconds: 2),
                        ),
                      );
                    }
                  }
                },
                icon: Icon(
                  syncState == SyncState.error
                      ? Icons.cloud_off_rounded
                      : Icons.cloud_done_rounded,
                  color: syncState == SyncState.error
                      ? AppColors.champagneGold
                      : AppColors.emeraldBright,
                  size: 24,
                ),
              );
            },
          ),

          Stack(
            alignment: Alignment.center,
            children: [
              IconButton(
                tooltip: 'Compliance & Receivables Alerts',
                onPressed: _showComplianceAlertsSheet,
                icon: const Icon(
                  Icons.notifications_none_rounded,
                  size: 27,
                ),
              ),
              if (hasAlerts)
                Positioned(
                  right: 10,
                  top: 14,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),

          IconButton(
            tooltip: 'Settings',
            onPressed: _openSettings,
            icon: const Icon(
              Icons.settings_outlined,
              size: 25,
            ),
          ),

          const SizedBox(width: 6),
        ],
      ),

      // ========================================================
      // BODY
      // ========================================================

      body: LayoutBuilder(
        builder: (context, constraints) {
          final dashboardBody = RefreshIndicator(
            onRefresh: _loadDashboardData,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1100),
                child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(
                16,
                18,
                16,
                30,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              _buildAppUpdateBanner(),

              _buildBirthdayNotificationBanner(),

              // ==================================================
              // MNC CORPORATE HERO BANNER
              // ==================================================

              _buildMncHeroBanner(),

              const SizedBox(height: 14),

              _buildHybridBillingBar(),

              const SizedBox(height: 14),

              _buildPracticeDigestCard(),

              const SizedBox(height: 20),

              // ==================================================
              // EXECUTIVE FINANCIAL MATRIX
              // ==================================================

              AppSectionHeader(
                title: AppStrings.hybridOverviewTitle,
                accentColor: AppColors.sapphire,
                trailing: IconButton(
                  tooltip: 'Refresh metrics',
                  onPressed: _loadDashboardData,
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: AppColors.obsidian,
                  ),
                ),
              ),

              const SizedBox(height: 12),

              if (_dashboardError != null) ...[
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.crimsonSoft,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.crimsonBorder),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded,
                          color: AppColors.crimson, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _dashboardError!,
                          style: const TextStyle(
                            color: AppColors.crimson,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _loadDashboardData,
                        child: Text(AppStrings.t('Retry', 'மீண்டும் முயற்சி')),
                      ),
                    ],
                  ),
                ),
              ],

              _buildMncKpiMatrix(),

              const SizedBox(height: 14),

              // ==================================================
              // TODAY & MONTH OVERVIEW (SALES & COLLECTION PULSE)
              // ==================================================

              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF1E293B), Color(0xFF0F172A)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFF334155)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.15),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Row(
                            children: [
                              Icon(Icons.insights_rounded, color: Color(0xFFE2E8F0), size: 20),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Sales & Collection Pulse',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        InkWell(
                          onTap: _chooseFinancialYear,
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.2)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.date_range_rounded,
                                    size: 13, color: Color(0xFFE2E8F0)),
                                const SizedBox(width: 5),
                                Text(
                                  selectedFy,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(width: 3),
                                const Icon(Icons.arrow_drop_down,
                                    size: 15, color: Colors.white70),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.07),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text("Today's Billed", style: TextStyle(color: Colors.white70, fontSize: 11)),
                                const SizedBox(height: 4),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    _money(todaySales),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.07),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text("This Month", style: TextStyle(color: Colors.white70, fontSize: 11)),
                                const SizedBox(height: 4),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    _money(thisMonthSales),
                                    style: const TextStyle(
                                      color: AppColors.sapphireBright,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.07),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text("Today Coll.", style: TextStyle(color: Colors.white70, fontSize: 11)),
                                const SizedBox(height: 4),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    _money(todayCollected),
                                    style: const TextStyle(
                                      color: AppColors.emeraldBright,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                const Icon(Icons.money_off_csred_rounded,
                                    color: Color(0xFFFCA5A5), size: 15),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Expenses ($selectedFy): ${_money(_totalExpenses)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Builder(
                            builder: (_) {
                              final netProfit = totalBilling - _totalExpenses;
                              final isPos = netProfit >= 0;
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(
                                  color: (isPos
                                          ? AppColors.emeraldBright
                                          : AppColors.crimsonBright)
                                      .withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  'Net P&L: ${isPos ? '+' : '-'}${_money(netProfit.abs())}',
                                  style: TextStyle(
                                    color: isPos
                                        ? AppColors.emeraldBright
                                        : const Color(0xFFFCA5A5),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // ==================================================
              // VYAPAR / MYBILLBOOK QUICK ACTION STRIP
              // ==================================================

              _buildVyaparQuickActionsStrip(),

              if (_monthlySeries.isNotEmpty) ...[
                const SizedBox(height: 16),
                _buildMonthlyAnalyticsCard(),
              ],

              if (_overdueInvoices.isNotEmpty) ...[
                const SizedBox(height: 16),
                _buildOverdueBillsStrip(),
              ],

              if (_lowStockItems.isNotEmpty) ...[
                const SizedBox(height: 14),
                _buildLowStockAlertBanner(),
              ],

              const SizedBox(height: 16),

              if (expiringDscCustomers.isNotEmpty) ...[
                _buildDscAlertBanner(),
                const SizedBox(height: 14),
              ],

              // ==================================================
              // FESTIVAL POST APP FEATURED SHOWCASE
              // ==================================================
              _buildFestivalShowcaseBanner(),

              const SizedBox(height: 20),

              // ==================================================
              // RECENT INVOICES (PROFESSIONAL BILLING FEED)
              // ==================================================

              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 5,
                        height: 24,
                        decoration: BoxDecoration(
                          color: AppColors.sapphire,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'Recent Invoices',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: _openInvoiceList,
                    child: const Text('View All',
                        style: TextStyle(
                            color: AppColors.sapphire, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              if (recentInvoices.isNotEmpty) ...[
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: recentInvoices.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final inv = recentInvoices[index];
                    final invNo = inv['invoice_number']?.toString() ?? 'INV';
                    final customerName = (inv['customer_name']?.toString().trim().isNotEmpty ?? false)
                        ? inv['customer_name'].toString().trim()
                        : ((inv['business_name']?.toString().trim().isNotEmpty ?? false)
                            ? inv['business_name'].toString().trim()
                            : 'Customer');
                    final dateText = _formatDate(inv['invoice_date']?.toString());
                    final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
                    final paid = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
                    final status =
                        inv['payment_status']?.toString().toUpperCase() ??
                            'PENDING';
                    final isPaid = status == 'PAID';
                    final isPartial = status == 'PARTIAL';
                    final theme = Theme.of(context);
                    final onSurface = theme.colorScheme.onSurface;

                    return Material(
                      color: theme.cardColor,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  InvoiceDetailsScreen(invoice: inv),
                            ),
                          );
                          if (mounted) _loadDashboardData();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: theme.dividerColor),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: isPaid
                                      ? AppColors.emeraldSoft
                                      : isPartial
                                          ? AppColors.amberSoft
                                          : AppColors.crimsonSoft,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  Icons.receipt_rounded,
                                  color: isPaid
                                      ? AppColors.emerald
                                      : isPartial
                                          ? AppColors.amber
                                          : AppColors.crimson,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      customerName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14),
                                    ),
                                    const SizedBox(height: 3),
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            invNo,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: onSurface.withValues(alpha: 0.78)),
                                          ),
                                        ),
                                        if (dateText.isNotEmpty &&
                                            dateText != '-') ...[
                                          Flexible(
                                            child: Text(
                                              '  •  $dateText',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: onSurface.withValues(alpha: 0.55)),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    _money(total),
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: onSurface),
                                  ),
                                  const SizedBox(height: 3),
                                  AppStatusPill(
                                    label: isPartial
                                        ? 'PARTIAL (Due: ${_money(total - paid)})'
                                        : status,
                                    tone: isPaid
                                        ? SemanticTone.emerald
                                        : isPartial
                                            ? SemanticTone.amber
                                            : SemanticTone.crimson,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 16),
              ] else ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                      vertical: 24, horizontal: 16),
                  decoration: BoxDecoration(
                    color: Theme.of(context).cardColor,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Theme.of(context).dividerColor),
                  ),
                  child: Column(
                    children: [
                      Icon(Icons.receipt_long_outlined,
                          size: 38, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.4)),
                      const SizedBox(height: 8),
                      Text(
                        'No invoices created yet',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: Theme.of(context).colorScheme.onSurface),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Generate your first tax invoice to track billing feed',
                        style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.65)),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: _quickCreateInvoice,
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: const Text('Create Invoice'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: primaryRed,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 8),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // ==================================================
              // PRACTICE AREAS & CORPORATE ADVISORY
              // ==================================================

              Row(
                children: [
                  Container(
                    width: 5,
                    height: 25,
                    decoration: BoxDecoration(
                      color: AppColors.sapphire,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Practice Areas & Advisory',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 14),

              Row(
                children: [
                  Expanded(
                    child: _serviceCard(
                      icon: Icons.receipt_long_rounded,
                      title: 'GST',
                      subtitle: 'Registration & Returns',
                    ),
                  ),

                  const SizedBox(width: 12),

                  Expanded(
                    child: _serviceCard(
                      icon: Icons.account_balance_rounded,
                      title: 'Income Tax',
                      subtitle: 'ITR & Tax Services',
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              Row(
                children: [
                  Expanded(
                    child: _serviceCard(
                      icon: Icons.calculate_rounded,
                      title: 'Accounts',
                      subtitle: 'Accounting & Tally',
                    ),
                  ),

                  const SizedBox(width: 12),

                  Expanded(
                    child: _serviceCard(
                      icon: Icons.business_center_rounded,
                      title: 'Business',
                      subtitle: 'Registration Services',
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 28),

              // ==================================================
              // BRAND CARD
              // ==================================================

              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),

                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(18),

                  border: Border.all(
                    color: Theme.of(context).dividerColor,
                  ),

                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.04),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),

                child: Column(
                  children: [
                    Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: const Color(0xFF475569),
                          width: 1.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.18),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.asset(
                          'assets/images/logo.png',
                          fit: BoxFit.cover,
                          errorBuilder:
                              (context, error, stackTrace) {
                            return const Icon(
                              Icons.business,
                              color: Colors.white,
                              size: 38,
                            );
                          },
                        ),
                      ),
                    ),

                    const SizedBox(height: 12),

                    Text(
                      'PS Tax Consultancy',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),

                    const SizedBox(height: 5),

                    Text(
                      'Professional Tax \u2022 GST \u2022 Accounts Services',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),

              // ==================================================
              // FOOTER
              // ==================================================

              Center(
                child: Text(
                  'PS Tax Consultancy',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey.shade500,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),

              const SizedBox(height: 4),

              const Center(
                child: Text(
                  'Professional Tax & Accounting Solutions',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.textMuted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
          if (constraints.maxWidth >= 900 && !widget.embeddedInShell) {
            return Row(
              children: [
                _buildDesktopSidebar(),
                Expanded(child: dashboardBody),
              ],
            );
          }
          return dashboardBody;
        },
      ),
      ),
    ),
    );
      },
    );
  }

  Widget _buildDesktopSidebar() {
    Widget navTile({
      required IconData icon,
      required String label,
      String? shortcut,
      bool isActive = false,
      required VoidCallback onTap,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Material(
          color: isActive
              ? Colors.white.withValues(alpha: 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 18,
                    color: isActive ? Colors.white : const Color(0xFF94A3B8),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                        color: isActive ? Colors.white : const Color(0xFFCBD5E1),
                      ),
                    ),
                  ),
                  if (shortcut != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                        ),
                      ),
                      child: Text(
                        shortcut,
                        style: const TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      width: 238,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
        border: Border(
          right: BorderSide(color: Color(0xFF334155)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 18, 16, 10),
            child: Text(
              'WORKSPACE NAVIGATION',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.0,
                color: Color(0xFF94A3B8),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 4),
              children: [
                navTile(
                  icon: Icons.dashboard_rounded,
                  label: 'Executive Dashboard',
                  isActive: true,
                  onTap: _loadDashboardData,
                ),
                navTile(
                  icon: Icons.add_chart_rounded,
                  label: 'Create Invoice',
                  shortcut: 'Ctrl+N',
                  onTap: _quickCreateInvoice,
                ),
                navTile(
                  icon: Icons.payments_rounded,
                  label: 'Record Payment',
                  shortcut: 'Ctrl+P',
                  onTap: _openQuickPaymentModal,
                ),
                navTile(
                  icon: Icons.receipt_long_rounded,
                  label: 'All Invoices',
                  shortcut: 'Ctrl+I',
                  onTap: _openInvoiceList,
                ),
                navTile(
                  icon: Icons.groups_rounded,
                  label: 'Clients Directory',
                  shortcut: 'Ctrl+L',
                  onTap: _openCustomerList,
                ),
                navTile(
                  icon: Icons.person_add_alt_1_rounded,
                  label: 'Add Client',
                  onTap: _addCustomer,
                ),
                navTile(
                  icon: Icons.account_balance_wallet_rounded,
                  label: 'Payment Ledger',
                  onTap: _openPaymentManagement,
                ),
                navTile(
                  icon: Icons.bar_chart_rounded,
                  label: 'Tax Reports',
                  onTap: _openReports,
                ),
                navTile(
                  icon: Icons.auto_awesome_rounded,
                  label: 'Greetings Studio',
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => GreetingStudioScreen(initialDate: DateTime.now()),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFF334155)),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              children: [
                navTile(
                  icon: Icons.refresh_rounded,
                  label: 'Refresh Metrics',
                  shortcut: 'F5',
                  onTap: _loadDashboardData,
                ),
                navTile(
                  icon: Icons.settings_rounded,
                  label: 'Enterprise Settings',
                  shortcut: 'Ctrl+,',
                  onTap: _openSettings,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showComplianceAlertsSheet() {
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.notifications_active_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Executive Alerts & Compliance',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          Text(
                            'Live receivables, DSC renewals & client wishes',
                            style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(sheetCtx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  leading: const Icon(Icons.account_balance_wallet_outlined,
                      color: Color(0xFF0F172A)),
                  title: Text(
                    totalOutstanding > 0
                        ? 'Pending Receivables: ${_money(totalOutstanding)}'
                        : 'All Invoices Settled',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                  ),
                  subtitle: Text(
                    totalOutstanding > 0
                        ? 'Tap to review overdue client balances'
                        : 'Zero outstanding receivables in selected period',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _openPaymentManagement();
                  },
                ),
                const SizedBox(height: 8),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  leading: const Icon(Icons.verified_user_outlined,
                      color: Color(0xFF0F172A)),
                  title: Text(
                    expiringDscCustomers.isNotEmpty
                        ? '${expiringDscCustomers.length} Client DSC Expiring Soon'
                        : 'DSC Certificates Healthy',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                  ),
                  subtitle: const Text(
                    'Tap to inspect client DSC records',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _openCustomerList();
                  },
                ),
                const SizedBox(height: 8),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  leading: const Icon(Icons.celebration_outlined,
                      color: Color(0xFF0F172A)),
                  title: Text(
                    _todayBirthdays.isNotEmpty
                        ? '${_todayBirthdays.length} Client Birthday(s) Today'
                        : 'Daily Greetings Studio',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                  ),
                  subtitle: const Text(
                    'Send branded executive wishes & festival posters',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => FestivalsScreen(initialDate: DateTime.now()),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ============================================================
  // MNC CORPORATE HERO BANNER
  // ============================================================

  Widget _buildMncHeroBanner() {
    final now = DateTime.now();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final dateStr = '${now.day} ${months[now.month - 1]} ${now.year}';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF334155)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.18),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: primaryRed.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: primaryRed.withValues(alpha: 0.4)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.verified_rounded, color: Colors.amber, size: 14),
                    SizedBox(width: 5),
                    Text(
                      'MNC CORPORATE TAX ADVISORY',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  dateStr,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'PS Tax Consultancy',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Integrated Chartered Accounting, GST Filings & Client Accounts ERP',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.8),
                        fontSize: 12.5,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.7), width: 1.5),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.asset(
                    'assets/images/logo.png',
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) => const Icon(
                      Icons.account_balance_rounded,
                      color: Color(0xFFF59E0B),
                      size: 28,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ============================================================
  // INTEGRATED MNC FINANCIAL KPI MATRIX
  // ============================================================

  Widget _buildMncKpiMatrix() {
    final collectionRatio = totalBilling > 0
        ? (totalPaid / totalBilling).clamp(0.0, 1.0)
        : 1.0;
    final collectionPct = (collectionRatio * 100).toStringAsFixed(0);

    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _mncKpiCard(
                title: AppStrings.totalRevenue,
                subtitle: 'Gross Invoiced Volume',
                value: isDashboardLoading ? '...' : _money(totalBilling),
                badgeText: '$_fyInvoiceCount Bills',
                icon: Icons.account_balance_wallet_rounded,
                isDarkCard: true,
                accentColor: AppColors.sapphireBright,
                onTap: _openInvoiceList,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _mncKpiCard(
                title: AppStrings.realizedCollections,
                subtitle: 'Settled Payments',
                value: isDashboardLoading ? '...' : _money(totalPaid),
                badgeText: '$collectionPct% Realized',
                icon: Icons.check_circle_rounded,
                isDarkCard: true,
                accentColor: AppColors.emeraldBright,
                progressValue: isDashboardLoading ? null : collectionRatio,
                onTap: _openPaymentManagement,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _mncKpiCard(
                title: AppStrings.pendingReceivables,
                subtitle: 'To Collect From Parties',
                value: isDashboardLoading ? '...' : _money(totalOutstanding),
                badgeText: totalOutstanding > 0 ? 'Settle Dues' : 'Zero Due',
                icon: Icons.pending_actions_rounded,
                isDarkCard: false,
                accentColor: totalOutstanding > 0 ? AppColors.amber : AppColors.emerald,
                onTap: _openQuickPaymentModal,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _mncKpiCard(
                title: AppStrings.registeredClients,
                subtitle: 'Active Parties & Companies',
                value: isDashboardLoading ? '...' : '$customerCount Clients',
                badgeText: 'Directory',
                icon: Icons.corporate_fare_rounded,
                isDarkCard: false,
                accentColor: AppColors.sapphire,
                onTap: _openCustomerList,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _mncKpiCard({
    required String title,
    required String subtitle,
    required String value,
    required String badgeText,
    required IconData icon,
    bool isDarkCard = true,
    Color accentColor = AppColors.obsidian,
    double? progressValue,
    required VoidCallback onTap,
  }) {
    final bgGradient = isDarkCard
        ? const LinearGradient(
            colors: [Color(0xFF090D16), Color(0xFF0F172A), Color(0xFF1E293B)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          )
        : const LinearGradient(
            colors: [Color(0xFFFFFFFF), Color(0xFFF8FAFC)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          );

    final borderColor =
        isDarkCard ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final titleColor =
        isDarkCard ? Colors.white.withValues(alpha: 0.92) : darkBlack;
    final valueColor = isDarkCard ? Colors.white : darkBlack;
    final subtitleColor = isDarkCard
        ? Colors.white.withValues(alpha: 0.62)
        : const Color(0xFF64748B);
    final iconBg = isDarkCard
        ? accentColor.withValues(alpha: 0.16)
        : accentColor.withValues(alpha: 0.10);
    final iconFg = isDarkCard ? accentColor : accentColor;
    final pillBg = isDarkCard
        ? accentColor.withValues(alpha: 0.14)
        : accentColor.withValues(alpha: 0.08);
    final pillBorder = isDarkCard
        ? accentColor.withValues(alpha: 0.35)
        : accentColor.withValues(alpha: 0.25);
    final pillFg = isDarkCard ? accentColor : accentColor;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: bgGradient,
        border: Border.all(color: borderColor, width: 1.15),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A)
                .withValues(alpha: isDarkCard ? 0.22 : 0.05),
            blurRadius: isDarkCard ? 18 : 12,
            offset: Offset(0, isDarkCard ? 7 : 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: iconBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isDarkCard
                              ? accentColor.withValues(alpha: 0.35)
                              : accentColor.withValues(alpha: 0.20),
                        ),
                      ),
                      child: Icon(icon, color: iconFg, size: 20),
                    ),
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8.5,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: pillBg,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: pillBorder),
                        ),
                        child: Text(
                          badgeText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: pillFg,
                            fontSize: 9.8,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 15),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.4,
                    color: valueColor,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                    color: subtitleColor,
                  ),
                ),
                if (progressValue != null) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progressValue,
                      minHeight: 4,
                      backgroundColor: Colors.white.withValues(alpha: 0.14),
                      valueColor: AlwaysStoppedAnimation<Color>(accentColor),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ============================================================
  // SERVICE CARD
  // ============================================================

  Widget _serviceCard({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(
          color: theme.dividerColor,
        ),
        boxShadow: [
          BoxShadow(
            color: darkBlack.withValues(alpha: 0.035),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: onSurface.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(
              icon,
              color: onSurface,
              size: 22,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: onSurface,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.4,
                    color: onSurface.withValues(alpha: 0.65),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBirthdayNotificationBanner() {
    if (_todayBirthdays.isEmpty) return const SizedBox.shrink();

    final count = _todayBirthdays.length;
    final first = _todayBirthdays.first;
    final firstName = first['name']?.toString() ?? 'Client';

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.obsidian, AppColors.charcoal],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: AppColors.obsidian.withValues(alpha: 0.22),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
        border: Border.all(color: AppColors.champagneGold.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Center(
              child: Text('🎂', style: TextStyle(fontSize: 22)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  count == 1
                      ? 'Today is $firstName\'s Birthday!'
                      : '$count Clients Have Birthdays Today!',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Send festival & birthday greeting card',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.champagneGold,
              foregroundColor: AppColors.obsidian,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              elevation: 0,
            ),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => GreetingStudioScreen(
                    initialCustomer: first,
                    initialOccasion: GreetingOccasion.birthday,
                  ),
                ),
              );
            },
            child: const Text(
              'Wish Now',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // FESTIVAL POST APP FEATURED SHOWCASE BANNER
  // ============================================================

  Widget _buildFestivalShowcaseBanner() {
    final now = DateTime.now();
    final events = DailyCalendarEvents.getEventsForDate(now);
    final specialEvents = events.where((e) => e.category != 'Daily Post').toList();
    final featuredEvent = specialEvents.isNotEmpty
        ? specialEvents.first
        : (events.isNotEmpty ? events.first : DailyCalendarEvents.birthdayPoster);

    const months = [
      'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
      'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'
    ];
    final todayTag = '${now.day.toString().padLeft(2, '0')} ${months[now.month - 1]}';

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFFFD700).withValues(alpha: 0.35),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: darkBlack.withValues(alpha: 0.16),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => FestivalsScreen(
                  initialDate: now,
                ),
              ),
            );
          },
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                // Real HD Thumbnail preview
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: const Color(0xFFFFD700),
                        width: 1.4,
                      ),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.asset(
                          featuredEvent.backgroundAsset,
                          fit: BoxFit.cover,
                          alignment: Alignment.center,
                          errorBuilder: (context, error, stackTrace) => Container(
                            color: const Color(0xFF00897B),
                            child: const Icon(
                              Icons.celebration_rounded,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.55),
                              ],
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 4,
                          left: 4,
                          right: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F172A).withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              todayTag,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Color(0xFFFFD700),
                                fontSize: 8,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 13),
                // Text Description
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFD700).withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: const Color(0xFFFFD700).withValues(alpha: 0.65),
                                width: 0.8,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.auto_awesome_rounded,
                                    color: Color(0xFFFFD700), size: 10),
                                const SizedBox(width: 4),
                                Text(
                                  specialEvents.isNotEmpty
                                      ? 'TODAY • ${specialEvents.length} SPECIALS'
                                      : '365-DAY GREETINGS SUITE',
                                  style: const TextStyle(
                                    color: Color(0xFFFFE082),
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        featuredEvent.titleEnglish,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Share branded HD posters & client wishes in 1 tap',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: 10.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFD700),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.arrow_forward_rounded,
                    color: Color(0xFF0F172A),
                    size: 19,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pushAndRefresh(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    if (mounted) _loadDashboardData();
  }

  Widget _buildPracticeDigestCard() {
    final snap = _practiceDigest;
    final todayBilled = (snap['todaySales'] as num?)?.toDouble() ?? todaySales;
    final todayColl =
        (snap['todayCollected'] as num?)?.toDouble() ?? todayCollected;
    final todayExp = (snap['todayExpenses'] as num?)?.toDouble() ?? 0.0;
    final overdueCnt = (snap['overdueCount'] as num?)?.toInt() ?? 0;
    final openTasks = (snap['openTasksCount'] as num?)?.toInt() ?? 0;
    final openNotices = (snap['openNoticesCount'] as num?)?.toInt() ?? 0;
    final dscCnt = (snap['expiringDscCount'] as num?)?.toInt() ?? 0;
    final unbilledMins = (snap['unbilledMinutes'] as num?)?.toInt() ?? 0;
    final msmeCnt = (snap['msme43bAlertCount'] as num?)?.toInt() ?? 0;
    final openJobs = (snap['openServiceJobsCount'] as num?)?.toInt() ?? 0;
    final expLic = (snap['expiringLicensesCount'] as num?)?.toInt() ?? 0;
    final openLeads = (snap['pendingEnquiriesCount'] as num?)?.toInt() ?? 0;
    final docsInOffice = (snap['docsInOfficeCount'] as num?)?.toInt() ?? 0;

    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: AppColors.sapphire.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.summarize_rounded,
                  size: 18,
                  color: AppColors.sapphire,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Daily Practice EOD Digest',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: onSurface,
                      ),
                    ),
                    Text(
                      'Tap any badge to jump directly to its register & alerts',
                      style: TextStyle(
                        fontSize: 11,
                        color: muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _digestChip(
                'Billed: ${_money(todayBilled)}',
                AppColors.sapphire,
                onTap: _openInvoiceList,
              ),
              _digestChip(
                'Collected: ${_money(todayColl)}',
                AppColors.emerald,
                onTap: _openPaymentManagement,
              ),
              _digestChip(
                'Exp: ${_money(todayExp)}',
                AppColors.crimson,
                onTap: _openExpensesCashbook,
              ),
              _digestChip(
                'Overdue: $overdueCnt',
                overdueCnt > 0 ? AppColors.crimson : muted,
                onTap: _openPaymentManagement,
              ),
              _digestChip(
                'Tasks: $openTasks',
                openTasks > 0 ? AppColors.sapphire : muted,
                onTap: () => _pushAndRefresh(const StaffAuditScreen(initialTab: 1)),
              ),
              _digestChip(
                'Notices: $openNotices',
                openNotices > 0 ? AppColors.amber : muted,
                onTap: () => _pushAndRefresh(const PortalLockerNoticesScreen(initialTab: 1)),
              ),
              _digestChip(
                'DSC ≤30d: $dscCnt',
                dscCnt > 0 ? AppColors.amber : muted,
                onTap: _openCustomerList,
              ),
              _digestChip(
                'Unbilled: ${PracticeDigestService.formatHoursMinutes(unbilledMins)}',
                AppColors.sapphire,
                onTap: () => _pushAndRefresh(const TimeTrackerScreen()),
              ),
              _digestChip(
                'MSME 43B(h): $msmeCnt',
                msmeCnt > 0 ? AppColors.crimson : AppColors.emerald,
                onTap: () => _pushAndRefresh(const PurchaseBillsScreen()),
              ),
              _digestChip(
                'Jobs Open: $openJobs',
                AppColors.sapphire,
                onTap: () => _pushAndRefresh(const ServiceJobsScreen(initialTab: 0)),
              ),
              _digestChip(
                'Licenses ≤60d: $expLic',
                expLic > 0 ? AppColors.amber : muted,
                onTap: () => _pushAndRefresh(const PracticeRegistersScreen(initialTab: 0)),
              ),
              _digestChip(
                'Leads: $openLeads',
                openLeads > 0 ? AppColors.amber : muted,
                onTap: () => _pushAndRefresh(const ServiceJobsScreen(initialTab: 1)),
              ),
              _digestChip(
                'Files In: $docsInOffice',
                docsInOffice > 0 ? AppColors.sapphire : muted,
                onTap: () => _pushAndRefresh(const PracticeRegistersScreen(initialTab: 2)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final prefs = await SharedPreferences.getInstance();
                    final biz = (prefs.getString('business_name') ?? '').trim();
                    final rawPhone = (prefs.getString('business_mobile') ??
                            prefs.getString('business_phone') ??
                            '')
                        .trim();
                    final msg = PracticeDigestService.buildWhatsAppDigest(
                      snap,
                      businessName: biz.isEmpty ? null : biz,
                    );
                    bool sent = false;
                    if (rawPhone.isNotEmpty) {
                      sent = await PracticeDigestService.sendDigestToWhatsApp(
                        rawPhone: rawPhone,
                        snap: snap,
                      );
                    }
                    if (!sent) {
                      await AppLockGate.runWithoutLock(
                        () => SharePlus.instance.share(
                          ShareParams(
                            text: msg,
                            subject: 'PS Tax Daily EOD Digest',
                          ),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.chat_rounded,
                      size: 16, color: Color(0xFF16A34A)),
                  label: const Text('WhatsApp', style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final prefs = await SharedPreferences.getInstance();
                    final biz = (prefs.getString('business_name') ?? '').trim();
                    final msg = PracticeDigestService.buildWhatsAppDigest(
                      snap,
                      businessName: biz.isEmpty ? null : biz,
                    );
                    await AppLockGate.runWithoutLock(
                      () => SharePlus.instance.share(
                        ShareParams(
                          text: msg,
                          subject: 'PS Tax Daily EOD Digest',
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.share_rounded, size: 16),
                  label: const Text('Share', style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.obsidian,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () async {
                    await AppLockGate.runWithoutLock(
                      () => Printing.layoutPdf(
                        name:
                            'PSTC_EOD_Digest_${DateTime.now().toIso8601String().split('T').first}.pdf',
                        onLayout: (_) =>
                            PracticeDigestService.generateEodDigestPdf(snap),
                      ),
                    );
                  },
                  icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                  label: const Text('EOD PDF', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _digestChip(String label, Color color, {VoidCallback? onTap}) {
    return Material(
      color: color.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: color.withValues(alpha: 0.28)),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHybridBillingBar() {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.035),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: _openPaymentManagement,
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.emeraldSoft,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppColors.emerald.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.south_west_rounded,
                          size: 18,
                          color: AppColors.emerald,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                AppStrings.toCollect,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              Text(
                                isDashboardLoading
                                    ? '...'
                                    : _money(totalOutstanding),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w900,
                                  color: AppColors.emerald,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  onTap: _openExpensesCashbook,
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.crimsonSoft,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppColors.crimson.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.north_east_rounded,
                          size: 18,
                          color: AppColors.crimson,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${AppStrings.expensesOut} ($selectedFy)',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              Text(
                                isDashboardLoading
                                    ? '...'
                                    : _money(_totalExpenses),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w900,
                                  color: AppColors.crimson,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 5,
                child: ElevatedButton.icon(
                  onPressed: () => _quickCreateInvoice(docType: 'INVOICE'),
                  icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                  label: Text(
                    AppStrings.newSaleBill,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.obsidian,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 4,
                child: OutlinedButton.icon(
                  onPressed: _openQuickPaymentModal,
                  icon: const Icon(Icons.payments_outlined, size: 17),
                  label: Text(
                    AppStrings.actPaymentIn,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.emerald,
                    side: const BorderSide(color: AppColors.emerald),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: 'Invoice PDF Themes & POS Print',
                child: InkWell(
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const PdfInvoiceDesignSettingsScreen(),
                      ),
                    );
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.sapphireSoft,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppColors.sapphire.withValues(alpha: 0.25),
                      ),
                    ),
                    child: const Icon(
                      Icons.palette_rounded,
                      size: 20,
                      color: AppColors.sapphire,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openExpensesCashbook() async {
    if (widget.embeddedInShell && widget.onNavigateTab != null) {
      widget.onNavigateTab!(3);
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const ExpensesCashbookScreen(),
      ),
    );
    if (mounted) {
      _loadDashboardData();
    }
  }

  Future<void> _openItemCatalog() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const ItemCatalogScreen(),
      ),
    );
    if (mounted) {
      _loadDashboardData();
    }
  }

  Widget _buildVyaparQuickActionsStrip() {
    final actions = <({
      String label,
      IconData icon,
      Color color,
      VoidCallback onTap,
    })>[
      (
        label: AppStrings.actTaxBill,
        icon: Icons.receipt_long_rounded,
        color: AppColors.obsidian,
        onTap: () => _quickCreateInvoice(docType: 'INVOICE'),
      ),
      (
        label: AppStrings.actQuotation,
        icon: Icons.request_quote_rounded,
        color: const Color(0xFF4338CA),
        onTap: () => _quickCreateInvoice(docType: 'QUOTATION'),
      ),
      (
        label: AppStrings.actCreditNote,
        icon: Icons.assignment_return_rounded,
        color: const Color(0xFF0369A1),
        onTap: () => _quickCreateInvoice(docType: 'CREDIT_NOTE'),
      ),
      (
        label: AppStrings.actPaymentIn,
        icon: Icons.payments_rounded,
        color: AppColors.emerald,
        onTap: _openQuickPaymentModal,
      ),
      (
        label: AppStrings.actExpense,
        icon: Icons.money_off_csred_rounded,
        color: AppColors.crimson,
        onTap: widget.onQuickExpense ?? _openExpensesCashbook,
      ),
      (
        label: AppStrings.actCompliance,
        icon: Icons.fact_check_rounded,
        color: const Color(0xFFD97706),
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const ComplianceRetainerScreen(),
            ),
          );
          if (mounted) _loadDashboardData();
        },
      ),
      (
        label: AppStrings.actGstr3b,
        icon: Icons.calculate_rounded,
        color: const Color(0xFF0F766E),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const Gstr3bItcScreen(),
            ),
          );
        },
      ),
      (
        label: AppStrings.actItems,
        icon: Icons.inventory_2_rounded,
        color: AppColors.sapphire,
        onTap: _openItemCatalog,
      ),
      (
        label: AppStrings.actReports,
        icon: Icons.analytics_rounded,
        color: const Color(0xFF0369A1),
        onTap: _openReports,
      ),
      (
        label: AppStrings.actBillThemes,
        icon: Icons.palette_rounded,
        color: const Color(0xFF7E22CE),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const PdfInvoiceDesignSettingsScreen(),
            ),
          );
        },
      ),
      (
        label: AppStrings.actGreetings,
        icon: Icons.celebration_rounded,
        color: AppColors.amber,
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => GreetingStudioScreen(
                initialDate: DateTime.now(),
              ),
            ),
          );
        },
      ),
    ];

    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Icon(Icons.bolt_rounded,
                        size: 18, color: onSurface),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        AppStrings.quickBillingTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Ctrl+N Bill • Ctrl+P Pay',
                style: TextStyle(
                  fontSize: 10.5,
                  color: onSurface.withValues(alpha: 0.55),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: actions.length,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 120,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.05,
            ),
            itemBuilder: (_, index) {
              final act = actions[index];
              return InkWell(
                onTap: act.onTap,
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 6, vertical: 8),
                  decoration: BoxDecoration(
                    color: act.color.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: act.color.withValues(alpha: 0.18),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: theme.scaffoldBackgroundColor,
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: [
                            BoxShadow(
                              color: act.color.withValues(alpha: 0.12),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Icon(act.icon, color: act.color, size: 19),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        act.label,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMonthlyAnalyticsCard() {
    double maxVal = 0.0;
    for (final m in _monthlySeries) {
      final sales = (m['sales'] as num?)?.toDouble() ?? 0.0;
      final exp = (m['expense'] as num?)?.toDouble() ?? 0.0;
      if (sales > maxVal) maxVal = sales;
      if (exp > maxVal) maxVal = exp;
    }
    if (maxVal <= 0) maxVal = 1.0;

    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.bar_chart_rounded,
                      size: 19, color: AppColors.sapphire),
                  const SizedBox(width: 6),
                  Text(
                    '6-Month Billing vs Expenses',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: onSurface,
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _legendDot(AppColors.sapphire, AppStrings.t('Billed', 'பில்')),
                  const SizedBox(width: 10),
                  _legendDot(AppColors.crimson, AppStrings.t('Expense', 'செலவு')),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 112),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: _monthlySeries.map((m) {
                final label = (m['label'] ?? '').toString();
                final sales = (m['sales'] as num?)?.toDouble() ?? 0.0;
                final exp = (m['expense'] as num?)?.toDouble() ?? 0.0;
                final salesH = ((sales / maxVal) * 76).clamp(3.0, 76.0);
                final expH = ((exp / maxVal) * 76).clamp(3.0, 76.0);
                return Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Tooltip(
                            message: '$label Billed: ${_money(sales)}',
                            child: Container(
                              width: 12,
                              height: sales > 0 ? salesH : 3,
                              decoration: BoxDecoration(
                                color: sales > 0
                                    ? AppColors.sapphire
                                    : const Color(0xFFE2E8F0),
                                borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(4)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Tooltip(
                            message: '$label Expense: ${_money(exp)}',
                            child: Container(
                              width: 12,
                              height: exp > 0 ? expH : 3,
                              decoration: BoxDecoration(
                                color: exp > 0
                                    ? AppColors.crimson
                                    : const Color(0xFFE2E8F0),
                                borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(4)),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        label,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _legendDot(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildOverdueBillsStrip() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.crimsonSoft,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.crimsonBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.alarm_on_rounded,
                  color: AppColors.crimson, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${_overdueInvoices.length} Overdue Tax Invoices Need Follow-Up',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.crimson,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () =>
                    BulkReminderSheet.open(context, _overdueInvoices),
                icon: const Icon(Icons.chat_rounded, size: 14),
                label: Text(
                  AppStrings.t('Bulk Remind', 'நினைவூட்டு'),
                  style: const TextStyle(
                      fontSize: 11.5, fontWeight: FontWeight.bold),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF047857),
                  visualDensity: VisualDensity.compact,
                ),
              ),
              TextButton(
                onPressed: _openInvoiceList,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.crimson,
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(
                  AppStrings.t('View All', 'அனைத்தும்'),
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 82,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _overdueInvoices.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, index) {
                final inv = _overdueInvoices[index];
                final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
                final paid = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
                final bal = (total - paid).clamp(0.0, double.infinity);
                final days = (inv['days_overdue'] as int?) ?? 0;
                final cust = (inv['customer_name'] ??
                        inv['business_name'] ??
                        'Customer')
                    .toString();
                final invNo = (inv['invoice_number'] ?? '').toString();

                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => InvoiceDetailsScreen(
                          invoice: inv,
                        ),
                      ),
                    );
                    if (mounted) _loadDashboardData();
                  },
                  child: Container(
                    width: 190,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 11, vertical: 9),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.crimsonBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                cust,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: AppColors.crimsonSoft,
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                AppStrings.t('${days}d late', '$days நாள் தாமதம்'),
                                style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.crimson,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                invNo,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  color: AppColors.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _money(bal),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: AppColors.crimson,
                              ),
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
      ),
    );
  }
}











