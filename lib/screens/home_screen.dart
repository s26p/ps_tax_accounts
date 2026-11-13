import 'package:flutter/material.dart';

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
import '../services/firestore_sync_service.dart';
import '../utils/financial_year.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  // ============================================================
  // MNC CORPORATE LUXURY COLOR PALETTE
  // ============================================================

  static const Color primaryRed = Color(0xFFB91C1C); // MNC Corporate Crimson
  static const Color darkBlack = Color(0xFF0F172A); // Executive Midnight Slate
  static const Color background = Color(0xFFF8FAFC); // Clean Corporate Canvas
  static const Color cardBorder = Color(0xFFE2E8F0); // Subtle Slate Stroke

  // ============================================================
  // DASHBOARD DATA
  // ============================================================

  int customerCount = 0;
  int invoiceCount = 0;

  double totalBilling = 0.0;
  double totalPaid = 0.0;
  double totalOutstanding = 0.0;

  double todaySales = 0.0;
  double thisMonthSales = 0.0;
  double todayCollected = 0.0;
  List<Map<String, dynamic>> recentInvoices = [];
  List<Map<String, dynamic>> expiringDscCustomers = [];
  String selectedFy = FinancialYear.allTime;

  bool isDashboardLoading = true;

  // ============================================================
  // INIT & DISPOSE
  // ============================================================

  @override
  void initState() {
    super.initState();
    _loadDashboardData();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSyncReceived);
  }

  void _onRemoteSyncReceived() {
    if (mounted) {
      _loadDashboardData();
    }
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier.removeListener(_onRemoteSyncReceived);
    super.dispose();
  }

  // ============================================================
  // LOAD DASHBOARD DATA
  // ============================================================

  Future<void> _loadDashboardData() async {
    try {
      final database = DatabaseHelper.instance;

      final customers = await database.getCustomerCount();
      final invoices = await database.getInvoiceCount();

      double billing;
      double paid;
      double outstanding;

      if (selectedFy == FinancialYear.allTime) {
        billing = await database.getTotalInvoiceAmount();
        paid = await database.getTotalPaidAmount();
        outstanding = await database.getTotalOutstandingAmount();
      } else {
        final allInvs = await database.getInvoices();
        final allPays = await database.getAllPayments();

        final fyInvs = allInvs
            .where((inv) =>
                FinancialYear.matches(inv['invoice_date'], selectedFy))
            .toList();
        final fyPays = allPays
            .where((pay) =>
                FinancialYear.matches(pay['payment_date'], selectedFy))
            .toList();

        billing = fyInvs.fold<double>(
            0.0, (sum, i) => sum + ((i['total'] as num?)?.toDouble() ?? 0.0));
        paid = fyPays.fold<double>(
            0.0, (sum, p) => sum + ((p['amount'] as num?)?.toDouble() ?? 0.0));
        outstanding = (billing - paid) < 0 ? 0.0 : (billing - paid);
      }

      final tSales = await database.getTodaySales();
      final mSales = await database.getThisMonthSales();
      final tColl = await database.getTodayCollected();
      final rInvoices = await database.getRecentInvoices(limit: 5);
      final expiring =
          await database.getExpiringDscCustomers(daysThreshold: 30);

      if (!mounted) return;

      setState(() {
        customerCount = customers;
        invoiceCount = invoices;
        totalBilling = billing;
        totalPaid = paid;
        totalOutstanding = outstanding;
        todaySales = tSales;
        thisMonthSales = mSales;
        todayCollected = tColl;
        recentInvoices = rInvoices;
        expiringDscCustomers = expiring;
        isDashboardLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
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

    if (picked != null && picked != selectedFy) {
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

  Widget _buildDscAlertBanner() {
    return InkWell(
      onTap: _showExpiringDscModal,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF3E0),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFFFB74D), width: 1.2),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFF9800),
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
                      color: Color(0xFFE65100),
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
                    final days = c['days_remaining'] as int;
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
                      trailing: const Icon(Icons.arrow_forward_ios_rounded,
                          size: 14),
                      onTap: () {
                        Navigator.pop(ctx);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) =>
                                CustomerDetailsScreen(customer: c),
                          ),
                        ).then((_) => _loadDashboardData());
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
    final customers = await DatabaseHelper.instance.getCustomers();
    if (customers.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content:
                Text('No customers found. Please add a customer first.')),
      );
      return;
    }

    final customerBalances = <int, double>{};
    for (final c in customers) {
      final id = (c['id'] as num).toInt();
      customerBalances[id] =
          await DatabaseHelper.instance.getCustomerOutstanding(id);
    }

    if (!mounted) return;

    // Sort customers: highest due balance first, then name
    final sortedCustomers = List<Map<String, dynamic>>.from(customers);
    sortedCustomers.sort((a, b) {
      final aDue = customerBalances[(a['id'] as num).toInt()] ?? 0.0;
      final bDue = customerBalances[(b['id'] as num).toInt()] ?? 0.0;
      if (aDue != bDue) return bDue.compareTo(aDue);
      final aName = (a['business_name'] ?? a['name'] ?? '').toString();
      final bName = (b['business_name'] ?? b['name'] ?? '').toString();
      return aName.compareTo(bName);
    });

    int selectedCustomerId = (sortedCustomers.first['id'] as num).toInt();
    Map<String, dynamic> selectedCust = sortedCustomers.first;
    double custDue = customerBalances[selectedCustomerId] ?? 0.0;
    int? selectedInvoiceId;
    List<Map<String, dynamic>> customerPendingInvoices = [];

    try {
      final allCustInvs =
          await DatabaseHelper.instance.getCustomerInvoices(selectedCustomerId);
      customerPendingInvoices = allCustInvs.where((i) {
        final st = (i['payment_status'] ?? '').toString().toUpperCase();
        return st != 'PAID';
      }).toList();
    } catch (_) {}

    DateTime paymentDate = DateTime.now();
    final amountController = TextEditingController();
    if (custDue > 0) {
      amountController.text = custDue.toStringAsFixed(2);
    }
    final notesController = TextEditingController();
    String paymentMode = 'UPI / GPay';
    bool isSavingPayment = false;

    if (!mounted) return;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final double due = custDue;
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.payments_rounded, color: primaryRed),
                            SizedBox(width: 8),
                            Text(
                              'Quick Record Payment',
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
                    const SizedBox(height: 14),

                    // Customer Selector
                    const Text('Select Customer',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey)),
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
                        final id = (c['id'] as num).toInt();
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
                      onChanged: (newId) async {
                        if (newId != null) {
                          final cust = sortedCustomers.firstWhere(
                            (c) => (c['id'] as num).toInt() == newId,
                            orElse: () => sortedCustomers.first,
                          );
                          final newDue = customerBalances[newId] ?? 0.0;
                          List<Map<String, dynamic>> unpaidInvs = [];
                          try {
                            final allCustInvs = await DatabaseHelper.instance
                                .getCustomerInvoices(newId);
                            unpaidInvs = allCustInvs.where((i) {
                              final st = (i['payment_status'] ?? '')
                                  .toString()
                                  .toUpperCase();
                              return st != 'PAID';
                            }).toList();
                          } catch (_) {}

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
                        }
                      },
                    ),

                    if (customerPendingInvoices.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const Text('Select Invoice to Settle (Optional)',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.grey)),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<int?>(
                        initialValue: selectedInvoiceId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                        ),
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text(
                              'Auto-settle pending invoices (Oldest first)',
                              style: TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ),
                          ...customerPendingInvoices.map((inv) {
                            final invId = (inv['id'] as num).toInt();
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
                        onChanged: (invId) {
                          setModalState(() {
                            selectedInvoiceId = invId;
                            if (invId != null) {
                              final matched = customerPendingInvoices
                                  .firstWhere((i) =>
                                      (i['id'] as num).toInt() == invId);
                              final total =
                                  (matched['total'] as num?)?.toDouble() ?? 0.0;
                              final paid =
                                  (matched['paid_amount'] as num?)?.toDouble() ??
                                      0.0;
                              final invDue =
                                  (total - paid).clamp(0.0, double.infinity);
                              amountController.text = invDue.toStringAsFixed(2);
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
                    Row(
                      children: [
                        const Icon(Icons.calendar_today_rounded,
                            size: 16, color: Colors.grey),
                        const SizedBox(width: 6),
                        Text(
                          'Payment Date: ${_formatDate(paymentDate.toIso8601String())}',
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600),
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
                            if (picked != null) {
                              setModalState(() => paymentDate = picked);
                            }
                          },
                          child: const Text('Change Date',
                              style: TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),

                    const SizedBox(height: 10),

                    // Amount Field
                    TextField(
                      controller: amountController,
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true),
                      decoration: InputDecoration(
                        labelText: 'Payment Amount (₹) *',
                        prefixIcon: const Icon(Icons.currency_rupee),
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () => amountController.clear(),
                        ),
                      ),
                    ),

                    const SizedBox(height: 10),

                    // Quick Fill Chips
                    Wrap(
                      spacing: 8,
                      children: [
                        if (due > 0)
                          ActionChip(
                            label: Text(
                                'Full Due (₹${due.toStringAsFixed(0)})'),
                            backgroundColor: Colors.red.shade50,
                            side: BorderSide(color: Colors.red.shade200),
                            onPressed: () {
                              setModalState(() {
                                amountController.text =
                                    due.toStringAsFixed(2);
                              });
                            },
                          ),
                        ActionChip(
                          label: const Text('₹500'),
                          onPressed: () => setModalState(
                              () => amountController.text = '500'),
                        ),
                        ActionChip(
                          label: const Text('₹1,000'),
                          onPressed: () => setModalState(
                              () => amountController.text = '1000'),
                        ),
                        ActionChip(
                          label: const Text('₹2,000'),
                          onPressed: () => setModalState(
                              () => amountController.text = '2000'),
                        ),
                        ActionChip(
                          label: const Text('₹5,000'),
                          onPressed: () => setModalState(
                              () => amountController.text = '5000'),
                        ),
                      ],
                    ),

                    const SizedBox(height: 14),

                    // Payment Mode Selector
                    const Text('Payment Mode',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        'UPI / GPay',
                        'Cash',
                        'Bank Transfer',
                        'Cheque'
                      ].map((mode) {
                        final isSel = paymentMode == mode;
                        return ChoiceChip(
                          label: Text(mode),
                          selected: isSel,
                          selectedColor: primaryRed,
                          labelStyle: TextStyle(
                            color: isSel ? Colors.white : darkBlack,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                          onSelected: (_) =>
                              setModalState(() => paymentMode = mode),
                        );
                      }).toList(),
                    ),

                    const SizedBox(height: 14),

                    // Notes / Reference
                    TextField(
                      controller: notesController,
                      decoration: const InputDecoration(
                        labelText: 'Notes / Txn Reference (Optional)',
                        hintText: 'e.g. GPay UPI Ref #, Cheque #, Advance',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.notes_rounded),
                      ),
                    ),

                    const SizedBox(height: 20),

                    // Save Button
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                           backgroundColor: primaryRed,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                        icon: isSavingPayment
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    color: Colors.white, strokeWidth: 2))
                            : const Icon(Icons.check_circle_rounded),
                        label: Text(
                          isSavingPayment
                              ? 'Recording...'
                              : 'Confirm & Save Payment',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                        onPressed: isSavingPayment
                            ? null
                            : () async {
                                final amt = double.tryParse(
                                        amountController.text.trim()) ??
                                    0.0;
                                if (amt <= 0) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        content: Text(
                                            'Please enter a valid amount')),
                                  );
                                  return;
                                }

                                setModalState(() => isSavingPayment = true);

                                await DatabaseHelper.instance
                                    .recordQuickPayment(
                                  customerId: selectedCustomerId,
                                  amount: amt,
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

  Future<void> _quickCreateInvoice() async {
    final customers = await DatabaseHelper.instance.getCustomers();
    if (!mounted) return;

    if (customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add a customer first to create invoice')),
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
                      const Expanded(
                        child: Text(
                          'Select Customer for Invoice',
                          style: TextStyle(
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
                            await _loadDashboardData();
                            final updatedCustomers = await DatabaseHelper.instance.getCustomers();
                            if (updatedCustomers.isNotEmpty && mounted) {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => CreateInvoiceScreen(customer: updatedCustomers.first),
                                ),
                              );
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
          builder: (context) => CreateInvoiceScreen(customer: chosenCustomer!),
        ),
      );
      _loadDashboardData();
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
    return Scaffold(
      backgroundColor: background,

      // ========================================================
      // APP BAR
      // ========================================================

      appBar: AppBar(
        backgroundColor: darkBlack,
        foregroundColor: Colors.white,
        elevation: 0,
        toolbarHeight: 76,

        titleSpacing: 12,

        title: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
              ),
              padding: const EdgeInsets.all(5),
              child: Image.asset(
                'assets/images/ps_tax_consultancy_logo.png',
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) {
                  return const Icon(
                    Icons.business,
                    color: primaryRed,
                    size: 30,
                  );
                },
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
                      color: Colors.greenAccent,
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
                          backgroundColor: Colors.orange,
                          duration: Duration(seconds: 2),
                        ),
                      );
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Online Sync Complete: Cloud is up to date!',
                          ),
                          backgroundColor: Colors.green,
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
                      ? Colors.orangeAccent
                      : Colors.greenAccent,
                  size: 24,
                ),
              );
            },
          ),

          IconButton(
            tooltip: 'Notifications',
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'No new notifications',
                  ),
                ),
              );
            },
            icon: const Icon(
              Icons.notifications_none_rounded,
              size: 27,
            ),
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

      body: RefreshIndicator(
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
              // ==================================================
              // MNC CORPORATE HERO BANNER
              // ==================================================

              _buildMncHeroBanner(),

              const SizedBox(height: 22),

              // ==================================================
              // EXECUTIVE FINANCIAL MATRIX
              // ==================================================

              Row(
                children: [
                  Container(
                    width: 5,
                    height: 26,
                    decoration: BoxDecoration(
                      color: primaryRed,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Executive Financial Matrix',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: darkBlack,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh metrics',
                    onPressed: _loadDashboardData,
                    icon: const Icon(
                      Icons.refresh_rounded,
                      color: primaryRed,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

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
                        const Row(
                          children: [
                            Icon(Icons.insights_rounded, color: Colors.amber, size: 20),
                            SizedBox(width: 8),
                            Text(
                              'Sales & Collection Pulse',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ),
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
                                    size: 13, color: Colors.cyanAccent),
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
                                Text(
                                  _money(todaySales),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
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
                                Text(
                                  _money(thisMonthSales),
                                  style: const TextStyle(
                                    color: Colors.cyanAccent,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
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
                                Text(
                                  _money(todayCollected),
                                  style: const TextStyle(
                                    color: Colors.greenAccent,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),

              if (expiringDscCustomers.isNotEmpty) ...[
                _buildDscAlertBanner(),
                const SizedBox(height: 14),
              ],

              // ==================================================
              // QUICK OPERATIONS
              // ==================================================

              Row(
                children: [
                  Container(
                    width: 5,
                    height: 26,
                    decoration: BoxDecoration(
                      color: primaryRed,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Quick Operations',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: darkBlack,
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 14),

              Row(
                children: [
                  Expanded(
                    child: _actionCard(
                      title: 'Add Customer',
                      subtitle: 'Client setup & GST auto-fetch',
                      icon: Icons.person_add_alt_1_rounded,
                      onTap: _addCustomer,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _actionCard(
                      title: 'Create Invoice',
                      subtitle: 'Custom numbering & MNC billing',
                      icon: Icons.receipt_long_rounded,
                      onTap: _quickCreateInvoice,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _actionCard(
                      title: 'Record Payment',
                      subtitle: 'Auto-settle pending invoices',
                      icon: Icons.payments_rounded,
                      onTap: _openQuickPaymentModal,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _actionCard(
                      title: 'Tax Reports',
                      subtitle: 'GSTR-1, billing & ledgers',
                      icon: Icons.analytics_rounded,
                      onTap: _openReports,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 24),

              const SizedBox(height: 14),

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
                          color: primaryRed,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Text(
                        'Recent Invoices',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                          color: darkBlack,
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: _openInvoiceList,
                    child: const Text('View All',
                        style: TextStyle(
                            color: primaryRed, fontWeight: FontWeight.bold)),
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

                    return Material(
                      color: Colors.white,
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
                          _loadDashboardData();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.grey.shade200),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: isPaid
                                      ? Colors.green.withValues(alpha: 0.12)
                                      : isPartial
                                          ? Colors.orange
                                              .withValues(alpha: 0.12)
                                          : primaryRed
                                              .withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  Icons.receipt_rounded,
                                  color: isPaid
                                      ? Colors.green
                                      : isPartial
                                          ? Colors.orange
                                          : primaryRed,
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
                                        Text(
                                          invNo,
                                          style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.grey.shade800),
                                        ),
                                        if (dateText.isNotEmpty &&
                                            dateText != '-') ...[
                                          Text(
                                            '  •  $dateText',
                                            style: TextStyle(
                                                fontSize: 11.5,
                                                color: Colors.grey.shade500),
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
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: darkBlack),
                                  ),
                                  const SizedBox(height: 3),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 7, vertical: 2.5),
                                    decoration: BoxDecoration(
                                      color: isPaid
                                          ? Colors.green
                                              .withValues(alpha: 0.12)
                                          : isPartial
                                              ? Colors.orange
                                                  .withValues(alpha: 0.12)
                                              : primaryRed
                                                  .withValues(alpha: 0.12),
                                      borderRadius:
                                          BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      isPartial
                                          ? 'PARTIAL (Due: ${_money(total - paid)})'
                                          : status,
                                      style: TextStyle(
                                        color: isPaid
                                            ? Colors.green
                                            : isPartial
                                                ? Colors.orange
                                                : primaryRed,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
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
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.grey.shade200),
                  ),
                  child: Column(
                    children: [
                      Icon(Icons.receipt_long_outlined,
                          size: 38, color: Colors.grey.shade400),
                      const SizedBox(height: 8),
                      const Text(
                        'No invoices created yet',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: darkBlack),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Generate your first tax invoice to track billing feed',
                        style: TextStyle(
                            fontSize: 12, color: Colors.grey.shade600),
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
                      color: primaryRed,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'Practice Areas & Advisory',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                      color: darkBlack,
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
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),

                  border: Border.all(
                    color: Colors.grey.shade200,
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
                      width: 68,
                      height: 68,

                      padding: const EdgeInsets.all(7),

                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: Colors.grey.shade200,
                        ),
                      ),

                      child: Image.asset(
                        'assets/images/ps_tax_consultancy_logo.png',
                        fit: BoxFit.contain,
                        errorBuilder:
                            (context, error, stackTrace) {
                          return const Icon(
                            Icons.business,
                            color: primaryRed,
                            size: 38,
                          );
                        },
                      ),
                    ),

                    const SizedBox(height: 12),

                    const Text(
                      'PS Tax Consultancy',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                        color: darkBlack,
                      ),
                    ),

                    const SizedBox(height: 5),

                    Text(
                      'Professional Tax \u2022 GST \u2022 Accounts Services',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade600,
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

              Center(
                child: Text(
                  'Professional Tax & Accounting Solutions',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey.shade400,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  ),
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
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFB91C1C), Color(0xFF991B1B)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: primaryRed.withValues(alpha: 0.4),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.account_balance_rounded,
                  color: Colors.white,
                  size: 28,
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
    final collectionPct = totalBilling > 0
        ? ((totalPaid / totalBilling) * 100).clamp(0.0, 100.0).toStringAsFixed(0)
        : '100';

    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _mncKpiCard(
                title: 'Total Revenue',
                subtitle: 'Gross Invoiced Volume',
                value: isDashboardLoading ? '...' : _money(totalBilling),
                badgeText: '$invoiceCount Bills',
                icon: Icons.account_balance_wallet_rounded,
                accentColor: primaryRed,
                onTap: _openInvoiceList,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _mncKpiCard(
                title: 'Realized Collections',
                subtitle: 'Settled Payments',
                value: isDashboardLoading ? '...' : _money(totalPaid),
                badgeText: '$collectionPct% Realized',
                icon: Icons.check_circle_rounded,
                accentColor: const Color(0xFF059669),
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
                title: 'Outstanding Dues',
                subtitle: 'Pending Receivables',
                value: isDashboardLoading ? '...' : _money(totalOutstanding),
                badgeText: totalOutstanding > 0 ? 'Settle Dues' : 'Zero Due',
                icon: Icons.pending_actions_rounded,
                accentColor: totalOutstanding > 0
                    ? const Color(0xFFDC2626)
                    : const Color(0xFF059669),
                onTap: _openQuickPaymentModal,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _mncKpiCard(
                title: 'Corporate Portfolio',
                subtitle: 'Active Client Companies',
                value: isDashboardLoading ? '...' : '$customerCount Clients',
                badgeText: 'Directory',
                icon: Icons.corporate_fare_rounded,
                accentColor: const Color(0xFF2563EB),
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
    required Color accentColor,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: cardBorder),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0F172A).withValues(alpha: 0.035),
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
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, color: accentColor, size: 20),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.09),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badgeText,
                      style: TextStyle(
                        color: accentColor,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.4,
                  color: darkBlack,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Colors.grey.shade800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================
  // DASHBOARD CARD
  // ============================================================

  Widget _dashboardCard({
    required String title,
    required String value,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(17),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: primaryRed.withValues(alpha: 0.10),
            ),
            boxShadow: [
              BoxShadow(
                color: darkBlack.withValues(alpha: 0.045),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: primaryRed.withValues(alpha: 0.09),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      icon,
                      color: primaryRed,
                      size: 24,
                    ),
                  ),
                  Container(
                    width: 27,
                    height: 27,
                    decoration: BoxDecoration(
                      color: Colors.grey.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(
                      Icons.arrow_outward_rounded,
                      size: 15,
                      color: Colors.grey,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 17),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  color: darkBlack,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: Colors.grey.shade700,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================
  // BILLING CARD
  // ============================================================

  Widget _billingCard() {
    return Container(
      width: double.infinity,

      padding: const EdgeInsets.all(20),

      decoration: BoxDecoration(
        color: primaryRed,
        borderRadius: BorderRadius.circular(18),

        boxShadow: [
          BoxShadow(
            color: primaryRed.withValues(alpha: 0.20),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),

      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,

            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(14),
            ),

            child: const Icon(
              Icons.currency_rupee_rounded,
              color: Colors.white,
              size: 28,
            ),
          ),

          const SizedBox(width: 16),

          Expanded(
            child: Column(
              crossAxisAlignment:
                  CrossAxisAlignment.start,

              children: [
                const Text(
                  'Total Billing',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                  ),
                ),

                const SizedBox(height: 5),

                Text(
                  isDashboardLoading
                      ? 'Loading...'
                      : _money(totalBilling),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 23,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),

          const Icon(
            Icons.trending_up_rounded,
            color: Colors.white,
            size: 30,
          ),
        ],
      ),
    );
  }

  // ============================================================
  // PAYMENT SUMMARY CARD
  // ============================================================

  Widget _paymentSummaryCard() {
    return Container(
      width: double.infinity,

      padding: const EdgeInsets.all(18),

      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),

        border: Border.all(
          color: Colors.grey.shade200,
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
        crossAxisAlignment:
            CrossAxisAlignment.start,

        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,

                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(12),
                ),

                child: const Icon(
                  Icons.payments_rounded,
                  color: Colors.green,
                  size: 24,
                ),
              ),

              const SizedBox(width: 12),

              const Expanded(
                child: Text(
                  'Payment Summary',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: darkBlack,
                  ),
                ),
              ),

              InkWell(
                onTap: _openPaymentManagement,
                borderRadius: BorderRadius.circular(20),

                child: const Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 15,
                    color: Colors.grey,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 18),

          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(14),

                  decoration: BoxDecoration(
                    color: Colors.green.withValues(alpha: 0.07),
                    borderRadius: BorderRadius.circular(14),
                  ),

                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,

                    children: [
                      Text(
                        'Paid',
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 12,
                        ),
                      ),

                      const SizedBox(height: 5),

                      Text(
                        isDashboardLoading
                            ? '...'
                            : _money(totalPaid),
                        style: const TextStyle(
                          color: Colors.green,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(width: 12),

              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(14),

                  decoration: BoxDecoration(
                    color: primaryRed.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(14),
                  ),

                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,

                    children: [
                      Text(
                        'Outstanding',
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 12,
                        ),
                      ),

                      const SizedBox(height: 5),

                      Text(
                        isDashboardLoading
                            ? '...'
                            : _money(totalOutstanding),
                        style: const TextStyle(
                          color: primaryRed,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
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
  // QUICK ACTION CARD
  // ============================================================

  Widget _actionCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: cardBorder,
            ),
            boxShadow: [
              BoxShadow(
                color: darkBlack.withValues(alpha: 0.04),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: primaryRed.withValues(alpha: 0.09),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      icon,
                      color: primaryRed,
                      size: 24,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    Icons.arrow_outward_rounded,
                    color: Colors.grey.shade500,
                    size: 19,
                  ),
                ],
              ),
              const SizedBox(height: 15),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: darkBlack,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.4,
                  color: Colors.grey.shade600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================
  // PAYMENT MANAGEMENT ACTION
  // ============================================================

  Widget _paymentManagementAction() {
    return InkWell(
      onTap: _openPaymentManagement,

      borderRadius: BorderRadius.circular(18),

      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),

        decoration: BoxDecoration(
          color: darkBlack,
          borderRadius: BorderRadius.circular(18),

          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.08),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),

        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,

              decoration: BoxDecoration(
                color: primaryRed,
                borderRadius: BorderRadius.circular(13),
              ),

              child: const Icon(
                Icons.account_balance_wallet_rounded,
                color: Colors.white,
                size: 25,
              ),
            ),

            const SizedBox(width: 14),

            const Expanded(
              child: Column(
                crossAxisAlignment:
                    CrossAxisAlignment.start,

                children: [
                  Text(
                    'Payment Management',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  SizedBox(height: 4),

                  Text(
                    'Track customer-wise payments',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),

            const Icon(
              Icons.arrow_forward_ios_rounded,
              color: Colors.white70,
              size: 17,
            ),
          ],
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
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(
          color: cardBorder,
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
              color: primaryRed.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(
              icon,
              color: primaryRed,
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
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: darkBlack,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.4,
                    color: Colors.grey.shade600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}











