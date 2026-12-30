import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';
import 'add_payment_screen.dart';

class PaymentManagementScreen extends StatefulWidget {
  const PaymentManagementScreen({super.key});

  @override
  State<PaymentManagementScreen> createState() =>
      _PaymentManagementScreenState();
}

class _PaymentManagementScreenState
    extends State<PaymentManagementScreen> {
  final DatabaseHelper db = DatabaseHelper.instance;
  final TextEditingController _searchController = TextEditingController();

  List<Map<String, dynamic>> customers = [];
  Map<int, Map<String, double>> accountSummaries = {};
  String _selectedStatus = 'ALL';

  bool isLoading = true;

  @override
  void initState() {
    super.initState();
    loadCustomers();
    _searchController.addListener(_onFilterChanged);
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onFilterChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onRemoteSync() {
    if (mounted) {
      loadCustomers();
    }
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier.removeListener(_onRemoteSync);
    _searchController.removeListener(_onFilterChanged);
    _searchController.dispose();
    super.dispose();
  }

  // ============================================================
  // LOAD CUSTOMERS
  // ============================================================

  Future<void> loadCustomers() async {
    if (mounted) {
      setState(() {
        isLoading = true;
      });
    }

    try {
      final results = await Future.wait([
        db.getCustomers(),
        db.getAllCustomerAccountSummaries(),
      ]);
      final customerList = results[0] as List<Map<String, dynamic>>;
      final summaries = results[1] as Map<int, Map<String, double>>;

      if (!mounted) return;

      setState(() {
        customers = customerList;
        accountSummaries = summaries;
        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      _showMessage(
        'Unable to load customers.',
        isError: true,
      );
    }
  }

  List<Map<String, dynamic>> get _filteredCustomers {
    final query = _searchController.text.trim().toLowerCase();

    return customers.where((customer) {
      final id = (customer['id'] as num?)?.toInt() ??
          int.tryParse('${customer['id'] ?? ''}') ??
          0;
      final summary = accountSummaries[id];
      final totalInvoiced = summary?['invoiced'] ?? 0.0;
      final totalPaid = summary?['paid'] ?? 0.0;
      final totalSettled = totalPaid +
          (summary?['tds'] ?? 0.0) +
          (summary?['credit_notes'] ?? 0.0);
      final outstanding = summary?['outstanding'] ?? 0.0;
      final status =
          statusText(totalInvoiced, outstanding, totalPaid: totalSettled);

      if (_selectedStatus != 'ALL' && status != _selectedStatus) {
        return false;
      }

      if (query.isEmpty) return true;

      final name = (customer['name'] ?? '').toString().toLowerCase();
      final businessName = (customer['business_name'] ?? '').toString().toLowerCase();
      final mobile = (customer['mobile'] ?? '').toString().toLowerCase();

      return name.contains(query) ||
          businessName.contains(query) ||
          mobile.contains(query);
    }).toList();
  }

  // ============================================================
  // MONEY
  // ============================================================

  String money(double amount) {
    return '₹ ${amount.toStringAsFixed(2)}';
  }

  // ============================================================
  // STATUS COLOR
  // ============================================================

  Color statusColor(double total, double outstanding, {double totalPaid = -1}) {
    if (total <= 0) {
      return AppColors.textMuted;
    }

    if (outstanding <= 0.01) {
      return AppColors.emerald;
    }

    if (outstanding < total - 0.01 && (totalPaid < 0 || totalPaid > 0.01)) {
      return AppColors.amber;
    }

    return AppColors.crimson;
  }

  // ============================================================
  // STATUS TEXT
  // ============================================================

  String statusText(double total, double outstanding, {double totalPaid = -1}) {
    if (total <= 0) {
      return 'NO INVOICE';
    }

    if (outstanding <= 0.01) {
      return 'PAID';
    }

    if (outstanding < total - 0.01 && (totalPaid < 0 || totalPaid > 0.01)) {
      return 'PARTIALLY PAID';
    }

    return 'PENDING';
  }

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,

      // ========================================================
      // APP BAR
      // ========================================================

      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        elevation: 0,

        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Payment Management',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              'Customer-wise payment tracking',
              style: TextStyle(
                fontSize: 11,
                color: Colors.white70,
              ),
            ),
          ],
        ),

        actions: [
          IconButton(
            onPressed: loadCustomers,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
          ),
        ],
      ),

      // ========================================================
      // BODY
      // ========================================================

      body: isLoading
          ? const Center(
              child: CircularProgressIndicator(
                color: Color(0xFF0F172A),
              ),
            )
          : Builder(
              builder: (_) {
                if (customers.isEmpty) {
                  return RefreshIndicator(
                    onRefresh: loadCustomers,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        SizedBox(
                          height: MediaQuery.of(context).size.height * 0.65,
                          child: _buildEmptyState(),
                        ),
                      ],
                    ),
                  );
                }
                final filtered = _filteredCustomers;
                return Column(
                  children: [
                    _buildMncCollectionBanner(),
                    _buildSearchAndFilters(),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: loadCustomers,
                        child: filtered.isEmpty
                            ? ListView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                children: [
                                  SizedBox(
                                    height: MediaQuery.of(context).size.height *
                                        0.45,
                                    child: Center(
                                      child: Text(
                                        'No matching customers found.',
                                        style: TextStyle(
                                            color: Colors.grey.shade600),
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : ListView.builder(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 4, 16, 16),
                                itemCount: filtered.length,
                                itemBuilder: (context, index) {
                                  return _buildCustomerCard(filtered[index]);
                                },
                              ),
                      ),
                    ),
                  ],
                );
              },
            ),
    );
  }

  Widget _buildMncCollectionBanner() {
    double totalInvoicedAll = 0.0;
    double totalPaidAll = 0.0;
    double totalPendingAll = 0.0;
    for (final s in accountSummaries.values) {
      final inv = s['invoiced'] ?? 0.0;
      final cn = s['credit_notes'] ?? 0.0;
      totalInvoicedAll += (inv - cn).clamp(0.0, double.infinity);
      totalPaidAll += s['paid'] ?? 0.0;
      final custOut = s['outstanding'] ?? 0.0;
      if (custOut > 0) {
        totalPendingAll += custOut;
      }
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF090D16), Color(0xFF0F172A), Color(0xFF1E293B)],
          stops: [0.0, 0.58, 1.0],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFF334155),
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.20),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: _bannerStat('BILLED', money(totalInvoicedAll), Colors.white),
          ),
          Container(width: 1, height: 30, color: Colors.white24),
          Expanded(
            child: _bannerStat(
              'REALIZED',
              money(totalPaidAll),
              AppColors.emeraldBright,
            ),
          ),
          Container(width: 1, height: 30, color: Colors.white24),
          Expanded(
            child: _bannerStat(
              'PENDING',
              money(totalPendingAll),
              totalPendingAll > 0 ? AppColors.champagneGold : AppColors.emeraldBright,
            ),
          ),
        ],
      ),
    );
  }

  Widget _bannerStat(String label, String value, Color valueColor) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.7,
              color: Colors.white.withValues(alpha: 0.70),
            ),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w900,
                color: valueColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchAndFilters() {
    const statuses = <String>[
      'ALL',
      'PENDING',
      'PARTIALLY PAID',
      'PAID',
      'NO INVOICE',
    ];

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      color: theme.cardColor,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Column(
        children: [
          TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: 'Search by customer, business, or mobile...',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () => _searchController.clear(),
                    )
                  : null,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 10,
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 34,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: statuses.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final status = statuses[index];
                final selected = _selectedStatus == status;
                return ChoiceChip(
                  label: Text(
                    status,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: selected
                          ? Colors.white
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                  selected: selected,
                  selectedColor: isDark
                      ? AppColors.sapphireBright
                      : const Color(0xFF0F172A),
                  backgroundColor: isDark
                      ? theme.scaffoldBackgroundColor
                      : const Color(0xFFF1F5F9),
                  onSelected: (_) {
                    setState(() => _selectedStatus = status);
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // CUSTOMER CARD
  // ============================================================

  Widget _buildCustomerCard(
    Map<String, dynamic> customer,
  ) {
    final int customerId =
        (customer['id'] as num?)?.toInt() ??
        int.tryParse('${customer['id'] ?? ''}') ??
        0;

    final String customerName =
        (customer['name'] ?? '').toString();

    final String businessName =
        (customer['business_name'] ?? '').toString();

    final String mobile =
        (customer['mobile'] ?? '').toString();

    final summary = accountSummaries[customerId];
    final totalInvoiced = summary?['invoiced'] ?? 0.0;
    final totalPaid = summary?['paid'] ?? 0.0;
    final totalSettled = totalPaid +
        (summary?['tds'] ?? 0.0) +
        (summary?['credit_notes'] ?? 0.0);
    final outstanding = summary?['outstanding'] ?? 0.0;
    final netBalance = summary?['net_balance'] ?? outstanding;

    final color =
        statusColor(totalInvoiced, outstanding, totalPaid: totalSettled);
    final status =
        statusText(totalInvoiced, outstanding, totalPaid: totalSettled);

    return Card(
          margin: const EdgeInsets.only(bottom: 14),
          elevation: 2,

          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),

          child: Padding(
            padding: const EdgeInsets.all(16),

            child: Column(
              crossAxisAlignment:
                  CrossAxisAlignment.start,

              children: [
                // ==================================================
                // CUSTOMER HEADER
                // ==================================================

                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,

                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF0F172A), Color(0xFF334155)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(14),
                      ),

                      child: const Icon(
                        Icons.person,
                        color: Colors.white,
                      ),
                    ),

                    const SizedBox(width: 12),

                    Expanded(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,

                        children: [
                          Text(
                            customerName.isEmpty
                                ? 'Customer'
                                : customerName,

                            style: TextStyle(
                              fontSize: 17,
                              fontWeight:
                                  FontWeight.bold,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),

                          if (businessName.isNotEmpty)
                            Padding(
                              padding:
                                  const EdgeInsets.only(
                                top: 3,
                              ),

                              child: Text(
                                businessName,
                                style:
                                    const TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey,
                                ),
                              ),
                            ),

                          if (mobile.isNotEmpty)
                            Padding(
                              padding:
                                  const EdgeInsets.only(
                                top: 3,
                              ),

                              child: Text(
                                mobile,
                                style:
                                    const TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),

                    // ==================================================
                    // STATUS
                    // ==================================================

                    Container(
                      padding:
                          const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),

                      decoration: BoxDecoration(
                        color: color.withValues(
                          alpha: 0.10,
                        ),

                        borderRadius:
                            BorderRadius.circular(20),
                      ),

                      child: Text(
                        status,

                        style: TextStyle(
                          color: color,
                          fontSize: 10,
                          fontWeight:
                              FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 18),

                const Divider(height: 1),

                const SizedBox(height: 15),

                // ==================================================
                // AMOUNT SUMMARY
                // ==================================================

                Row(
                  children: [
                    Expanded(
                      child: _amountBox(
                        title: 'Invoiced',
                        amount: totalInvoiced,
                        icon: Icons.receipt_long,
                        accentColor: const Color(0xFF0F172A),
                      ),
                    ),

                    const SizedBox(width: 8),

                    Expanded(
                      child: _amountBox(
                        title: 'Paid',
                        amount: totalPaid,
                        icon: Icons.check_circle,
                        accentColor: AppColors.emerald,
                      ),
                    ),

                    const SizedBox(width: 8),

                    Expanded(
                      child: _amountBox(
                        title: netBalance < -0.005 ? 'Advance' : 'Pending',
                        amount: netBalance < -0.005
                            ? netBalance.abs()
                            : netBalance,
                        icon: Icons.pending,
                        accentColor: netBalance > 0.005
                            ? AppColors.amber
                            : AppColors.emerald,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 15),

                // ==================================================
                // VIEW PAYMENT DETAILS
                // ==================================================

                SizedBox(
                  width: double.infinity,

                  child: OutlinedButton.icon(
                    onPressed: () {
                      _showCustomerPaymentDetails(
                        customer,
                        totalInvoiced,
                        totalPaid,
                        netBalance,
                      );
                    },

                    icon: const Icon(
                      Icons.account_balance_wallet,
                      size: 18,
                    ),

                    label: const Text(
                      'View Payment Details',
                    ),

                    style:
                        OutlinedButton.styleFrom(
                      foregroundColor:
                          Theme.of(context).colorScheme.onSurface,

                      side: BorderSide(
                        color: Theme.of(context).dividerColor,
                      ),

                      shape:
                          RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
  }

  // ============================================================
  // AMOUNT BOX
  // ============================================================

  Widget _amountBox({
    required String title,
    required double amount,
    required IconData icon,
    Color accentColor = const Color(0xFF0F172A),
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final effectiveAccent =
        (isDark && accentColor == const Color(0xFF0F172A))
            ? AppColors.sapphireBright
            : accentColor;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark ? theme.scaffoldBackgroundColor : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.dividerColor,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: effectiveAccent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Icon(
              icon,
              size: 16,
              color: effectiveAccent,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              money(amount),
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: effectiveAccent,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // CUSTOMER PAYMENT DETAILS
  // ============================================================

  void _showCustomerPaymentDetails(
    Map<String, dynamic> customer,
    double totalInvoiced,
    double totalPaid,
    double outstanding,
  ) {
    final customerName =
        (customer['name'] ?? '').toString();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardColor,

      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(22),
        ),
      ),

      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),

            child: Column(
              mainAxisSize: MainAxisSize.min,

              crossAxisAlignment:
                  CrossAxisAlignment.start,

              children: [
                // ==================================================
                // HANDLE
                // ==================================================

                Center(
                  child: Container(
                    width: 45,
                    height: 5,

                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius:
                          BorderRadius.circular(10),
                    ),
                  ),
                ),

                const SizedBox(height: 20),

                // ==================================================
                // CUSTOMER NAME
                // ==================================================

                Text(
                  customerName.isEmpty
                      ? 'Customer'
                      : customerName,

                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),

                const SizedBox(height: 5),

                const Text(
                  'Payment Summary',
                  style: TextStyle(
                    color: Colors.grey,
                  ),
                ),

                const SizedBox(height: 20),

                _summaryRow(
                  'Total Invoiced',
                  totalInvoiced,
                ),

                _summaryRow(
                  'Total Paid',
                  totalPaid,
                ),

                _summaryRow(
                  outstanding < -0.005 ? 'Advance Credit' : 'Outstanding',
                  outstanding < -0.005 ? outstanding.abs() : outstanding,
                ),

                const SizedBox(height: 15),

                // ==================================================
                // ADD PAYMENT BUTTON
                // ==================================================

                SizedBox(
                  width: double.infinity,

                  child: ElevatedButton.icon(
                    onPressed: () async {
                      // Close bottom sheet first.
                      Navigator.pop(context);

                      // Open Add Payment Screen.
                      final result =
                          await Navigator.push(
                        this.context,

                        MaterialPageRoute(
                          builder: (context) =>
                              AddPaymentScreen(
                            customer: customer,
                          ),
                        ),
                      );

                      // Refresh Payment Management
                      // after payment is saved.
                      if (!mounted) return;

                      if (result == true) {
                        await loadCustomers();
                      }
                    },

                    icon: const Icon(
                      Icons.add,
                    ),

                    label: const Text(
                      'Add Payment',
                    ),

                    style:
                        ElevatedButton.styleFrom(
                      backgroundColor:
                          const Color(0xFF0F172A),

                      foregroundColor:
                          Colors.white,

                      padding:
                          const EdgeInsets.symmetric(
                        vertical: 14,
                      ),

                      shape:
                          RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 10),
              ],
            ),
          ),
        );
      },
    );
  }

  // ============================================================
  // SUMMARY ROW
  // ============================================================

  Widget _summaryRow(
    String title,
    double amount,
  ) {
    return Padding(
      padding:
          const EdgeInsets.symmetric(vertical: 8),

      child: Row(
        mainAxisAlignment:
            MainAxisAlignment.spaceBetween,

        children: [
          Text(
            title,

            style: TextStyle(
              fontSize: 14,
              color: Theme.of(context)
                  .colorScheme
                  .onSurface
                  .withValues(alpha: 0.78),
            ),
          ),

          Text(
            money(amount),

            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // EMPTY STATE
  // ============================================================

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),

        child: Column(
          mainAxisAlignment:
              MainAxisAlignment.center,

          children: [
            Icon(
              Icons.people_outline,
              size: 70,
              color: Colors.grey.shade400,
            ),

            const SizedBox(height: 15),

            const Text(
              'No Customers Found',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),

            const SizedBox(height: 8),

            const Text(
              'Add a customer first to manage payments.',
              textAlign: TextAlign.center,

              style: TextStyle(
                color: Colors.grey,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // MESSAGE
  // ============================================================

  void _showMessage(
    String message, {
    bool isError = false,
  }) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor:
            isError ? AppColors.crimson : AppColors.obsidian,
      ),
    );
  }
}