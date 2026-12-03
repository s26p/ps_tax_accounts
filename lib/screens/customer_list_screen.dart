import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../database/database_helper.dart';
import '../services/payment_reminder_service.dart';
import 'add_customer_screen.dart';
import 'create_invoice_screen.dart';
import 'customer_details_screen.dart';
import 'greeting_studio_screen.dart';
import '../services/firestore_sync_service.dart';

class CustomerListScreen extends StatefulWidget {
  const CustomerListScreen({super.key});

  @override
  State<CustomerListScreen> createState() => _CustomerListScreenState();
}

class _CustomerListScreenState extends State<CustomerListScreen> {
  final DatabaseHelper db = DatabaseHelper.instance;

  List<Map<String, dynamic>> customers = [];
  List<Map<String, dynamic>> filteredCustomers = [];
  Map<int, double> customerBalances = {};
  bool isLoading = true;
  final TextEditingController searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    loadCustomers();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted) {
      loadCustomers();
    }
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier.removeListener(_onRemoteSync);
    searchController.dispose();
    super.dispose();
  }

  void filterCustomers(String query) {
    if (query.trim().isEmpty) {
      setState(() {
        filteredCustomers = customers;
      });
      return;
    }

    final lower = query.toLowerCase();
    setState(() {
      filteredCustomers = customers.where((c) {
        final name = (c['name'] ?? '').toString().toLowerCase();
        final bName = (c['business_name'] ?? '').toString().toLowerCase();
        final mobile = (c['mobile'] ?? '').toString().toLowerCase();
        final gstin = (c['gstin'] ?? '').toString().toLowerCase();
        final pan = (c['pan'] ?? '').toString().toLowerCase();
        return name.contains(lower) ||
            bName.contains(lower) ||
            mobile.contains(lower) ||
            gstin.contains(lower) ||
            pan.contains(lower);
      }).toList();
    });
  }

  Future<void> loadCustomers() async {
    setState(() {
      isLoading = true;
    });

    try {
      final results = await Future.wait([
        db.getCustomers(),
        db.getAllCustomerAccountSummaries(),
      ]);
      final data = results[0] as List<Map<String, dynamic>>;
      final summaries = results[1] as Map<int, Map<String, double>>;

      final balances = <int, double>{};
      for (final c in data) {
        final id = (c['id'] as num?)?.toInt() ?? 0;
        if (id > 0) {
          balances[id] = summaries[id]?['outstanding'] ?? 0.0;
        }
      }

      if (!mounted) return;

      setState(() {
        customers = data;
        customerBalances = balances;
        isLoading = false;
      });
      filterCustomers(searchController.text);
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to load customers: $e'),
        ),
      );
    }
  }

  Future<void> addCustomer() async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const AddCustomerScreen(),
      ),
    );

    if (result == true) {
      await loadCustomers();
    }
  }

  Future<void> editCustomer(
    Map<String, dynamic> customer,
  ) async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AddCustomerScreen(
          customer: customer,
        ),
      ),
    );

    if (result == true) {
      await loadCustomers();
    }
  }

  Future<void> confirmDeleteCustomer(
    Map<String, dynamic> customer,
  ) async {
    final name = customer['name']?.toString() ?? 'Customer';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text(
            'Delete Customer?',
            style: TextStyle(
              fontWeight: FontWeight.bold,
            ),
          ),
          content: Text(
            'Are you sure you want to delete "$name"?\n\n'
            'Customer details, related invoices and payment records '
            'will also be deleted.',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext, false);
              },
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogContext, true);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red,
                foregroundColor: Colors.white,
              ),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) {
      return;
    }

    try {
      final customerId = customer['id'];

      await db.deleteCustomer(
        customerId is int
            ? customerId
            : (int.tryParse(customerId?.toString() ?? '') ?? 0),
      );

      FirestoreSyncService.instance.triggerBackgroundSync();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Customer deleted successfully',
          ),
        ),
      );

      await loadCustomers();
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Unable to delete customer: $e',
          ),
        ),
      );
    }
  }

  Future<void> createInvoice(
    Map<String, dynamic> customer,
  ) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CreateInvoiceScreen(
          customer: customer,
        ),
      ),
    );

    await loadCustomers();
  }

  Future<void> _sendCustomerReminder(Map<String, dynamic> customer) async {
    final id = int.tryParse('${customer['id'] ?? ''}') ?? 0;
    if (id <= 0) return;
    final due = await DatabaseHelper.instance.getCustomerOutstanding(id);
    if (!mounted) return;

    if (due <= 0.009) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This customer has no outstanding balance.'),
        ),
      );
      return;
    }

    await PaymentReminderService.showReminderSheet(
      context,
      customer: customer,
      pendingAmount: due,
    );
  }

  Widget customerCard(
    Map<String, dynamic> customer,
  ) {
    final customerName =
        customer['name']?.toString().trim().isNotEmpty == true
            ? customer['name'].toString()
            : 'Unknown Customer';

    final businessName =
        customer['business_name']?.toString() ?? '';

    final mobile =
        customer['mobile']?.toString() ?? '';

    final gstin =
        customer['gstin']?.toString() ?? '';

    final pan =
        customer['pan']?.toString() ?? '';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.1),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => CustomerDetailsScreen(customer: customer),
              ),
            );
            loadCustomers();
          },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Center(
                    child: Text(
                      customerName.isNotEmpty
                          ? customerName[0].toUpperCase()
                          : 'C',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),

                const SizedBox(width: 13),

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
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF0F172A),
                        ),
                      ),

                      if (businessName.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          businessName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Colors.black54,
                          ),
                        ),
                      ],

                      if (mobile.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: () async {
                            final uri = Uri(scheme: 'tel', path: mobile.trim());
                            if (await canLaunchUrl(uri)) {
                              await launchUrl(uri);
                            }
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.phone_outlined,
                                size: 15,
                                color: Color(0xFF0F172A),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                mobile,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF0F172A),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      Builder(
                        builder: (context) {
                          final int cId = (customer['id'] as num?)?.toInt() ?? 0;
                          final double due = customerBalances[cId] ?? 0.0;
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: due > 0
                                        ? const Color(0xFF0F172A)
                                        : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: due > 0
                                          ? const Color(0xFF0F172A)
                                          : const Color(0xFFE2E8F0),
                                    ),
                                  ),
                                  child: Text(
                                    due > 0 ? 'Due: ₹${due.toStringAsFixed(2)}' : 'No Dues (Cleared)',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: due > 0 ? Colors.white : const Color(0xFF334155),
                                    ),
                                  ),
                                ),
                                if (gstin.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: const Color(0xFFE2E8F0)),
                                    ),
                                    child: Text(
                                      'GST: $gstin',
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF334155),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),

                PopupMenuButton<String>(
                  icon: const Icon(
                    Icons.more_vert_rounded,
                    color: Colors.black54,
                  ),
                  onSelected: (value) {
                    if (value == 'edit') {
                      editCustomer(customer);
                    } else if (value == 'delete') {
                      confirmDeleteCustomer(customer);
                    } else if (value == 'invoice') {
                      createInvoice(customer);
                    } else if (value == 'reminder') {
                      _sendCustomerReminder(customer);
                    } else if (value == 'call') {
                      final uri = Uri(scheme: 'tel', path: mobile.trim());
                      canLaunchUrl(uri).then((ok) {
                        if (ok) launchUrl(uri);
                      });
                    } else if (value == 'whatsapp') {
                      final phoneDigits = mobile.replaceAll(RegExp(r'\D'), '');
                      final waUrl = Uri.parse('https://wa.me/91$phoneDigits');
                      launchUrl(waUrl, mode: LaunchMode.externalApplication);
                    } else if (value == 'greeting') {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => GreetingStudioScreen(
                            initialCustomer: customer,
                          ),
                        ),
                      );
                    }
                  },
                  itemBuilder: (context) => [
                    if (mobile.isNotEmpty) ...[
                      const PopupMenuItem<String>(
                        value: 'call',
                        child: Row(
                          children: [
                            Icon(
                              Icons.phone_rounded,
                              size: 20,
                              color: Color(0xFF0F172A),
                            ),
                            SizedBox(width: 10),
                            Text('Call Customer'),
                          ],
                        ),
                      ),
                      const PopupMenuItem<String>(
                        value: 'whatsapp',
                        child: Row(
                          children: [
                            Icon(
                              Icons.chat_rounded,
                              size: 20,
                              color: Color(0xFF0F172A),
                            ),
                            SizedBox(width: 10),
                            Text('WhatsApp Customer'),
                          ],
                        ),
                      ),
                    ],
                    const PopupMenuItem<String>(
                      value: 'greeting',
                      child: Row(
                        children: [
                          Icon(
                            Icons.celebration_rounded,
                            size: 20,
                            color: Color(0xFF0F172A),
                          ),
                          SizedBox(width: 10),
                          Text('Send Greeting'),
                        ],
                      ),
                    ),
                    const PopupMenuItem<String>(
                      value: 'reminder',
                      child: Row(
                        children: [
                          Icon(
                            Icons.notifications_active_outlined,
                            size: 20,
                            color: Color(0xFF0F172A),
                          ),
                          SizedBox(width: 10),
                          Text('Payment Reminder'),
                        ],
                      ),
                    ),
                    const PopupMenuItem<String>(
                      value: 'edit',
                      child: Row(
                        children: [
                          Icon(
                            Icons.edit_outlined,
                            size: 20,
                            color: Color(0xFF0F172A),
                          ),
                          SizedBox(width: 10),
                          Text('Edit'),
                        ],
                      ),
                    ),
                    const PopupMenuItem<String>(
                      value: 'invoice',
                      child: Row(
                        children: [
                          Icon(
                            Icons.receipt_long_outlined,
                            size: 20,
                            color: Color(0xFF0F172A),
                          ),
                          SizedBox(width: 10),
                          Text('Create Invoice'),
                        ],
                      ),
                    ),
                    const PopupMenuItem<String>(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(
                            Icons.delete_outline,
                            size: 20,
                            color: Color(0xFF475569),
                          ),
                          SizedBox(width: 10),
                          Text(
                            'Delete',
                            style: TextStyle(
                              color: Color(0xFF0F172A),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),

            if (gstin.isNotEmpty || pan.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    if (gstin.isNotEmpty)
                      Expanded(
                        child: _infoItem(
                          'GSTIN',
                          gstin,
                        ),
                      ),
                    if (pan.isNotEmpty)
                      Expanded(
                        child: _infoItem(
                          'PAN',
                          pan,
                        ),
                      ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 13),

            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      editCustomer(customer);
                    },
                    icon: const Icon(
                      Icons.edit_outlined,
                      size: 18,
                    ),
                    label: const Text('Edit'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor:
                          const Color(0xFF0F172A),
                      side: const BorderSide(
                        color: Colors.black12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(11),
                      ),
                    ),
                  ),
                ),

                const SizedBox(width: 8),

                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () {
                      createInvoice(customer);
                    },
                    icon: const Icon(
                      Icons.receipt_long_outlined,
                      size: 18,
                    ),
                    label: const Text('Invoice'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor:
                          const Color(0xFF0F172A),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(11),
                      ),
                    ),
                  ),
                ),

                const SizedBox(width: 8),

                IconButton(
                  onPressed: () {
                    _sendCustomerReminder(customer);
                  },
                  tooltip: 'Send Payment Reminder',
                  style: IconButton.styleFrom(
                    backgroundColor:
                        const Color(0xFF0288D1).withValues(alpha: 0.1),
                  ),
                  icon: const Icon(
                    Icons.notifications_active_outlined,
                    color: Color(0xFF0288D1),
                  ),
                ),

                const SizedBox(width: 8),

                IconButton(
                  onPressed: () {
                    confirmDeleteCustomer(customer);
                  },
                  tooltip: 'Delete',
                  style: IconButton.styleFrom(
                    backgroundColor:
                        Colors.red.withValues(alpha: 0.08),
                  ),
                  icon: const Icon(
                    Icons.delete_outline,
                    color: Colors.red,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  ),
);
  }

  Widget _infoItem(
    String label,
    String value,
  ) {
    return Column(
      crossAxisAlignment:
          CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            color: Colors.black45,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 12,
            color: Color(0xFF0F172A),
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildClientPortfolioBanner() {
    final totalDues = customerBalances.values.fold<double>(0.0, (a, b) => a + b);
    final gstCount = customers
        .where((c) => (c['gstin'] ?? '').toString().trim().isNotEmpty)
        .length;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 2),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF090D16), Color(0xFF0F172A), Color(0xFF1E293B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF334155)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.16),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: _clientBannerStat('CLIENTS', '${customers.length}'),
          ),
          Container(width: 1, height: 28, color: Colors.white24),
          Expanded(
            child: _clientBannerStat('GST ENTITIES', '$gstCount'),
          ),
          Container(width: 1, height: 28, color: Colors.white24),
          Expanded(
            child: _clientBannerStat(
              'RECEIVABLES',
              '₹${totalDues.toStringAsFixed(0)}',
            ),
          ),
        ],
      ),
    );
  }

  Widget _clientBannerStat(String label, String value) {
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
              color: Colors.white.withValues(alpha: 0.65),
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w900,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),

      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0,
        centerTitle: false,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Client Directory',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 18,
                letterSpacing: -0.3,
              ),
            ),
            Text(
              '${customers.length} Registered Accounts • Tax Clients',
              style: const TextStyle(
                fontSize: 10.5,
                color: Color(0xFF64748B),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: Color(0xFFE2E8F0)),
        ),
        actions: [
          IconButton(
            onPressed: loadCustomers,
            tooltip: 'Refresh',
            icon: const Icon(
              Icons.refresh_rounded,
              color: Color(0xFF0F172A),
            ),
          ),
        ],
      ),

      body: isLoading
          ? const Center(
              child: CircularProgressIndicator(
                color: Color(0xFF0F172A),
              ),
            )
          : customers.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(30),
                    child: Column(
                      mainAxisAlignment:
                          MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 85,
                          height: 85,
                          decoration: const BoxDecoration(
                            color: Color(0xFFF1F5F9),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.people_outline_rounded,
                            size: 42,
                            color: Color(0xFF0F172A),
                          ),
                        ),

                        const SizedBox(height: 18),

                        const Text(
                          'No Customers Found',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),

                        const SizedBox(height: 7),

                        const Text(
                          'Add your first customer to get started.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.black54,
                          ),
                        ),

                        const SizedBox(height: 22),

                        ElevatedButton.icon(
                          onPressed: addCustomer,
                          icon: const Icon(
                            Icons.person_add_alt_1_rounded,
                          ),
                          label: const Text(
                            'Add Customer',
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0F172A),
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    _buildClientPortfolioBanner(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                      child: TextField(
                        controller: searchController,
                        onChanged: filterCustomers,
                        decoration: InputDecoration(
                          hintText: 'Search by name, business, phone, GST, PAN...',
                          prefixIcon: const Icon(Icons.search, color: Color(0xFF64748B)),
                          suffixIcon: searchController.text.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear, size: 20),
                                  onPressed: () {
                                    searchController.clear();
                                    filterCustomers('');
                                  },
                                )
                              : null,
                          filled: true,
                          fillColor: Colors.white,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(color: Color(0xFF0F172A), width: 1.5),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: filteredCustomers.isEmpty
                          ? Center(
                              child: Text(
                                'No matching customers found',
                                style: TextStyle(
                                  color: Colors.grey.shade600,
                                  fontSize: 16,
                                ),
                              ),
                            )
                          : RefreshIndicator(
                              color: const Color(0xFF0F172A),
                              onRefresh: loadCustomers,
                              child: ListView.builder(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  8,
                                  16,
                                  100,
                                ),
                                itemCount: filteredCustomers.length,
                                itemBuilder: (context, index) {
                                  return customerCard(
                                    filteredCustomers[index],
                                  );
                                },
                              ),
                            ),
                    ),
                  ],
                ),

      floatingActionButton: FloatingActionButton.extended(
        onPressed: addCustomer,
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        icon: const Icon(
          Icons.person_add_alt_1_rounded,
        ),
        label: const Text(
          'Add Customer',
          style: TextStyle(
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}
