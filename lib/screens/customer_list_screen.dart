import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../database/database_helper.dart';
import '../services/csv_export_service.dart';
import '../services/payment_reminder_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../widgets/app_lock_gate.dart';
import '../widgets/bulk_reminder_sheet.dart';
import '../widgets/executive_ui.dart';
import 'add_customer_screen.dart';
import 'create_invoice_screen.dart';
import 'customer_details_screen.dart';
import 'greeting_studio_screen.dart';
import '../services/firestore_sync_service.dart';

class CustomerListScreen extends StatefulWidget {
  final bool embeddedInShell;
  final ValueListenable<int>? refreshSignal;

  const CustomerListScreen({
    super.key,
    this.embeddedInShell = false,
    this.refreshSignal,
  });

  @override
  State<CustomerListScreen> createState() => _CustomerListScreenState();
}

class _CustomerListScreenState extends State<CustomerListScreen> {
  final DatabaseHelper db = DatabaseHelper.instance;

  List<Map<String, dynamic>> customers = [];
  List<Map<String, dynamic>> filteredCustomers = [];
  Map<int, double> customerBalances = {};
  bool isLoading = true;
  String _partyFilter = 'ALL'; // ALL | DUE | SETTLED | GST
  bool _sortByHighestDue = false;
  final TextEditingController searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    loadCustomers();
    widget.refreshSignal?.addListener(_onRemoteSync);
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted) {
      loadCustomers();
    }
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_onRemoteSync);
    FirestoreSyncService.instance.syncEventNotifier.removeListener(_onRemoteSync);
    searchController.dispose();
    super.dispose();
  }

  void filterCustomers(String query) {
    final lower = query.trim().toLowerCase();
    var list = customers.where((c) {
      final id = (c['id'] as num?)?.toInt() ?? 0;
      final bal = customerBalances[id] ?? 0.0;
      final gstin = (c['gstin'] ?? '').toString().trim();

      if (_partyFilter == 'DUE' && bal <= 0.01) return false;
      if (_partyFilter == 'SETTLED' && bal > 0.01) return false;
      if (_partyFilter == 'GST' && gstin.isEmpty) return false;

      if (lower.isEmpty) return true;
      final name = (c['name'] ?? '').toString().toLowerCase();
      final bName = (c['business_name'] ?? '').toString().toLowerCase();
      final mobile = (c['mobile'] ?? '').toString().toLowerCase();
      final pan = (c['pan'] ?? '').toString().toLowerCase();
      return name.contains(lower) ||
          bName.contains(lower) ||
          mobile.contains(lower) ||
          gstin.toLowerCase().contains(lower) ||
          pan.contains(lower);
    }).toList();

    if (_sortByHighestDue) {
      list.sort((a, b) {
        final idA = (a['id'] as num?)?.toInt() ?? 0;
        final idB = (b['id'] as num?)?.toInt() ?? 0;
        final balA = customerBalances[idA] ?? 0.0;
        final balB = customerBalances[idB] ?? 0.0;
        return balB.compareTo(balA);
      });
    }

    setState(() {
      filteredCustomers = list;
    });
  }

  Future<void> loadCustomers() async {
    if (!mounted) return;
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

    if (result == true && mounted) {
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

    if (result == true && mounted) {
      await loadCustomers();
    }
  }

  Future<void> confirmDeleteCustomer(
    Map<String, dynamic> customer,
  ) async {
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
      final rawId = customer['id'];
      final customerId = rawId is int
          ? rawId
          : (int.tryParse(rawId?.toString() ?? '') ?? 0);
      if (customerId <= 0) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to delete: invalid customer ID.'),
          ),
        );
        return;
      }

      await db.deleteCustomer(customerId);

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

    if (!mounted) return;
    await loadCustomers();
  }

  Future<void> _sendCustomerReminder(Map<String, dynamic> customer) async {
    final id = int.tryParse('${customer['id'] ?? ''}') ?? 0;
    if (id <= 0) return;
    try {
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
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to load balance for reminder: $e')),
      );
    }
  }

  Future<void> _launchExternalUrl(
    Uri uri, {
    LaunchMode mode = LaunchMode.platformDefault,
    required String errorMessage,
  }) async {
    try {
      final launched = await AppLockGate.runWithoutLock(() async {
        if (await canLaunchUrl(uri)) {
          return await launchUrl(uri, mode: mode);
        }
        return false;
      });
      if (launched) return;
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(errorMessage)),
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
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Theme.of(context).dividerColor, width: 1.1),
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
            if (mounted) loadCustomers();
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
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),

                      if (businessName.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          businessName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withValues(alpha: 0.65),
                          ),
                        ),
                      ],

                      if (mobile.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: () => _launchExternalUrl(
                            Uri(scheme: 'tel', path: mobile.trim()),
                            errorMessage: 'Unable to open phone dialer.',
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.phone_outlined,
                                size: 15,
                                color: Theme.of(context).colorScheme.onSurface,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                mobile,
                                style: TextStyle(
                                  fontSize: 12,
                                  color:
                                      Theme.of(context).colorScheme.onSurface,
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
                                AppStatusPill(
                                  label: due > 0
                                      ? 'Due: ₹${due.toStringAsFixed(2)}'
                                      : 'No Dues (Cleared)',
                                  tone: due > 0
                                      ? SemanticTone.amber
                                      : SemanticTone.emerald,
                                ),
                                if ((customer['gst_scheme'] ?? '')
                                    .toString()
                                    .trim()
                                    .isNotEmpty)
                                  AppStatusPill(
                                    label: customer['gst_scheme']
                                        .toString()
                                        .trim()
                                        .toUpperCase(),
                                    tone: SemanticTone.indigo,
                                  ),
                                if (gstin.isNotEmpty)
                                  AppStatusPill(
                                    label: 'GST: $gstin',
                                    tone: SemanticTone.sapphire,
                                  ),
                                if ((customer['dsc_expiry_date'] ?? '')
                                    .toString()
                                    .trim()
                                    .isNotEmpty)
                                  AppStatusPill(
                                    label:
                                        'DSC: ${customer['dsc_expiry_date'].toString().trim()}',
                                    tone: SemanticTone.crimson,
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
                  icon: Icon(
                    Icons.more_vert_rounded,
                    color: Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: 0.6),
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
                      _launchExternalUrl(
                        Uri(scheme: 'tel', path: mobile.trim()),
                        errorMessage: 'Unable to open phone dialer.',
                      );
                    } else if (value == 'whatsapp') {
                      final phoneDigits = PaymentReminderService.formatPhoneForWhatsApp(mobile);
                      if (phoneDigits.isNotEmpty) {
                        _launchExternalUrl(
                          Uri.parse('https://wa.me/$phoneDigits'),
                          mode: LaunchMode.externalApplication,
                          errorMessage: 'Unable to open WhatsApp.',
                        );
                      } else if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('No valid mobile number for WhatsApp.')),
                        );
                      }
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
                              color: AppColors.sapphire,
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
                              color: AppColors.emerald,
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
                            color: AppColors.amber,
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
                            color: AppColors.obsidian,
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
                            color: AppColors.obsidian,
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
                            color: AppColors.sapphire,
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
                            color: AppColors.crimson,
                          ),
                          SizedBox(width: 10),
                          Text(
                            'Delete',
                            style: TextStyle(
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
                  color: Theme.of(context).scaffoldBackgroundColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Theme.of(context).dividerColor.withValues(alpha: 0.7),
                  ),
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
                      size: 17,
                    ),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Edit'),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.onSurface,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      side: BorderSide(
                        color: Theme.of(context).dividerColor,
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
                      size: 17,
                    ),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Invoice'),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor:
                          Theme.of(context).brightness == Brightness.dark
                              ? AppColors.sapphireBright
                              : const Color(0xFF0F172A),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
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
          style: TextStyle(
            fontSize: 10,
            color: Theme.of(context)
                .colorScheme
                .onSurface
                .withValues(alpha: 0.55),
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurface,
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
          if (totalDues > 0) ...[
            const SizedBox(width: 8),
            InkWell(
              onTap: () async {
                try {
                  final overdue = await db.getOverdueInvoices(limit: 50);
                  if (!mounted) return;
                  if (overdue.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('No pending overdue bills found for bulk reminder.'),
                      ),
                    );
                    return;
                  }
                  await BulkReminderSheet.open(context, overdue);
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Unable to load overdue invoices: $e')),
                  );
                }
              },
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: AppColors.emerald,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.send_rounded, size: 13, color: Colors.white),
                    SizedBox(width: 4),
                    Text(
                      'Remind',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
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
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,

      appBar: AppBar(
        automaticallyImplyLeading: !widget.embeddedInShell,
        backgroundColor: theme.cardColor,
        foregroundColor: theme.colorScheme.onSurface,
        elevation: 0,
        centerTitle: false,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.screenClients,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 18,
                letterSpacing: -0.3,
              ),
            ),
            Text(
              AppStrings.t(
                '${customers.length} Registered Accounts • Tax Clients',
                '${customers.length} பதிவு கிளையன்ட்கள் • வரி கணக்குகள்',
              ),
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
            onPressed: customers.isEmpty
                ? null
                : () async {
                    final messenger = ScaffoldMessenger.of(context);
                    try {
                      final summaries = await db.getAllCustomerAccountSummaries();
                      if (!context.mounted) return;
                      await CsvExportService.saveOrShareCsv(
                        context: context,
                        fileName:
                            'PSTC_Parties_Ledger_${DateTime.now().toIso8601String().split('T').first}.csv',
                        csvContent: CsvExportService.buildPartiesCsv(
                          customers,
                          summaries,
                        ),
                      );
                    } catch (e) {
                      if (!mounted) return;
                      messenger.showSnackBar(
                        SnackBar(content: Text('Export failed: $e')),
                      );
                    }
                  },
            tooltip: 'Export Parties CSV',
            icon: Icon(
              Icons.download_rounded,
              color: theme.colorScheme.onSurface,
            ),
          ),
          IconButton(
            onPressed: loadCustomers,
            tooltip: 'Refresh',
            icon: Icon(
              Icons.refresh_rounded,
              color: theme.colorScheme.onSurface,
            ),
          ),
        ],
      ),

      body: isLoading
          ? Center(
              child: CircularProgressIndicator(
                color: theme.colorScheme.primary,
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
                          decoration: BoxDecoration(
                            color: theme.cardColor,
                            shape: BoxShape.circle,
                            border: Border.all(color: theme.dividerColor),
                          ),
                          child: Icon(
                            Icons.people_outline_rounded,
                            size: 42,
                            color: theme.colorScheme.primary,
                          ),
                        ),

                        const SizedBox(height: 18),

                        Text(
                          'No Customers Found',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),

                        const SizedBox(height: 7),

                        Text(
                          'Add your first customer to get started.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: theme.colorScheme.onSurface
                                .withValues(alpha: 0.65),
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
                            backgroundColor: AppColors.obsidian,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1180),
                    child: Column(
                      children: [
                        _buildClientPortfolioBanner(),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                          child: TextField(
                            controller: searchController,
                            onChanged: filterCustomers,
                            decoration: InputDecoration(
                              hintText:
                                  'Search by name, business, phone, GST, PAN...',
                              prefixIcon: Icon(
                                Icons.search,
                                color: theme.colorScheme.onSurface
                                    .withValues(alpha: 0.6),
                              ),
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
                              fillColor: theme.cardColor,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(color: theme.dividerColor),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(color: theme.dividerColor),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(
                                  color: theme.colorScheme.primary,
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final f in const [
                                  ('ALL', 'All'),
                                  ('DUE', 'To Collect'),
                                  ('SETTLED', 'Settled'),
                                  ('GST', 'GST Registered'),
                                ])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ChoiceChip(
                                      label: Text(
                                        f.$2,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: _partyFilter == f.$1
                                              ? Colors.white
                                              : theme.colorScheme.onSurface,
                                        ),
                                      ),
                                      selected: _partyFilter == f.$1,
                                      selectedColor: f.$1 == 'DUE'
                                          ? AppColors.amber
                                          : (theme.brightness == Brightness.dark
                                              ? AppColors.sapphireBright
                                              : AppColors.obsidian),
                                      backgroundColor: theme.cardColor,
                                      side: BorderSide(color: theme.dividerColor),
                                      showCheckmark: false,
                                      visualDensity: VisualDensity.compact,
                                      onSelected: (_) {
                                        _partyFilter = f.$1;
                                        filterCustomers(searchController.text);
                                      },
                                    ),
                                  ),
                                FilterChip(
                                  avatar: Icon(
                                    Icons.sort_rounded,
                                    size: 15,
                                    color: _sortByHighestDue
                                        ? Colors.white
                                        : theme.colorScheme.onSurface,
                                  ),
                                  label: Text(
                                    'Highest Due',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: _sortByHighestDue
                                          ? Colors.white
                                          : theme.colorScheme.onSurface,
                                    ),
                                  ),
                                  selected: _sortByHighestDue,
                                  selectedColor:
                                      theme.brightness == Brightness.dark
                                          ? AppColors.sapphireBright
                                          : AppColors.obsidian,
                                  backgroundColor: theme.cardColor,
                                  side: BorderSide(color: theme.dividerColor),
                                  showCheckmark: false,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (v) {
                                    _sortByHighestDue = v;
                                    filterCustomers(searchController.text);
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                        Expanded(
                          child: filteredCustomers.isEmpty
                              ? Center(
                                  child: Text(
                                    'No matching customers found',
                                    style: TextStyle(
                                      color: theme.colorScheme.onSurface
                                          .withValues(alpha: 0.6),
                                      fontSize: 16,
                                    ),
                                  ),
                                )
                              : LayoutBuilder(
                                  builder: (context, constraints) {
                                    final isDesktopGrid =
                                        constraints.maxWidth >= 860;
                                    final rowCount = isDesktopGrid
                                        ? (filteredCustomers.length + 1) ~/ 2
                                        : filteredCustomers.length;
                                    return RefreshIndicator(
                                      color: theme.colorScheme.primary,
                                      onRefresh: loadCustomers,
                                      child: ListView.builder(
                                        padding: const EdgeInsets.fromLTRB(
                                          16,
                                          8,
                                          16,
                                          100,
                                        ),
                                        itemCount: rowCount,
                                        itemBuilder: (context, index) {
                                          if (!isDesktopGrid) {
                                            return customerCard(
                                              filteredCustomers[index],
                                            );
                                          }
                                          final left =
                                              filteredCustomers[index * 2];
                                          final rightIdx = index * 2 + 1;
                                          final right =
                                              rightIdx < filteredCustomers.length
                                                  ? filteredCustomers[rightIdx]
                                                  : null;
                                          return Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Expanded(
                                                  child: customerCard(left)),
                                              const SizedBox(width: 14),
                                              Expanded(
                                                child: right != null
                                                    ? customerCard(right)
                                                    : const SizedBox.shrink(),
                                              ),
                                            ],
                                          );
                                        },
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                ),

      floatingActionButton: FloatingActionButton.extended(
        onPressed: addCustomer,
        backgroundColor: AppColors.obsidian,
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
