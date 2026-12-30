import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import '../widgets/executive_ui.dart';
import 'create_invoice_screen.dart';
import 'invoice_details_screen.dart';
import '../services/firestore_sync_service.dart';

class InvoiceListScreen extends StatefulWidget {
  final bool embeddedInShell;
  final String initialDocFilter;
  final ValueListenable<int>? refreshSignal;

  const InvoiceListScreen({
    super.key,
    this.embeddedInShell = false,
    this.initialDocFilter = 'ALL',
    this.refreshSignal,
  });

  @override
  State<InvoiceListScreen> createState() =>
      _InvoiceListScreenState();
}

class _InvoiceListScreenState extends State<InvoiceListScreen> {
  List<Map<String, dynamic>> invoices = [];
  List<Map<String, dynamic>> filteredInvoices = [];

  final TextEditingController searchController =
      TextEditingController();

  bool isLoading = true;

  String selectedFilter = 'ALL';
  String selectedDocTypeFilter = 'ALL'; // ALL | INVOICE | QUOTATION
  final Set<int> _convertingIds = {};
  double _bannerBilling = 0.0;
  double _bannerRealized = 0.0;
  double _bannerPending = 0.0;

  bool _matchesDocType(Map<String, dynamic> inv, String filterKey) {
    final dt = (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
    if (filterKey == 'INVOICE') return dt.isEmpty || dt == 'INVOICE';
    if (filterKey == 'QUOTATION') return dt == 'QUOTATION' || dt == 'PROFORMA';
    if (filterKey == 'CREDIT_NOTE') return dt == 'CREDIT_NOTE';
    return true;
  }

  bool _matchesStatus(Map<String, dynamic> inv, String filterKey) {
    if (filterKey == 'ALL') return true;
    final dt = (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
    if (dt.isNotEmpty && dt != 'INVOICE') return false;
    final st =
        (inv['payment_status'] ?? 'PENDING').toString().trim().toUpperCase();
    return st == filterKey;
  }

  @override
  void initState() {
    super.initState();
    selectedDocTypeFilter = widget.initialDocFilter;
    loadInvoices();

    searchController.addListener(_applyFilters);

    widget.refreshSignal?.addListener(_onRemoteSync);
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted) {
      loadInvoices();
    }
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_onRemoteSync);
    FirestoreSyncService.instance.syncEventNotifier.removeListener(_onRemoteSync);
    searchController.removeListener(_applyFilters);
    searchController.dispose();
    super.dispose();
  }

  // =====================================================
  // LOAD INVOICES
  // =====================================================

  Future<void> loadInvoices() async {
    if (mounted) {
      setState(() {
        isLoading = true;
      });
    }

    try {
      final results = await Future.wait([
        DatabaseHelper.instance.getInvoices(),
        DatabaseHelper.instance.getDashboardTotals(),
      ]);
      final data = results[0] as List<Map<String, dynamic>>;
      final totals = results[1] as Map<String, double>;

      if (!mounted) return;

      setState(() {
        invoices = data;
        _bannerBilling = totals['billing'] ?? 0.0;
        _bannerRealized = totals['paid'] ?? 0.0;
        _bannerPending = totals['outstanding'] ?? 0.0;
        isLoading = false;
      });
      _applyFilters();
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to load invoices: $e'),
          backgroundColor: const Color(0xFF334155),
        ),
      );
    }
  }

  // =====================================================
  // APPLY FILTERS (SEARCH & STATUS)
  // =====================================================

  void _applyFilters() {
    final search = searchController.text.trim().toLowerCase();

    List<Map<String, dynamic>> results = invoices;

    // 0. Document Type Filter
    if (selectedDocTypeFilter != 'ALL') {
      results = results
          .where((inv) => _matchesDocType(inv, selectedDocTypeFilter))
          .toList();
    }

    // 1. Status Filter
    if (selectedFilter != 'ALL') {
      results =
          results.where((inv) => _matchesStatus(inv, selectedFilter)).toList();
    }

    // 2. Search Text
    if (search.isNotEmpty) {
      results = results.where((invoice) {
        final invoiceNumber =
            (invoice['invoice_number'] ?? '').toString().toLowerCase();
        final service =
            (invoice['service'] ?? '').toString().toLowerCase();
        final gstType =
            (invoice['gst_type'] ?? '').toString().toLowerCase();
        final customerName =
            (invoice['customer_name'] ?? '').toString().toLowerCase();
        final businessName =
            (invoice['business_name'] ?? '').toString().toLowerCase();
        final personName =
            (invoice['person_name'] ?? '').toString().toLowerCase();
        final mobile =
            (invoice['customer_mobile'] ?? invoice['mobile'] ?? '')
                .toString()
                .toLowerCase();

        return invoiceNumber.contains(search) ||
            service.contains(search) ||
            gstType.contains(search) ||
            customerName.contains(search) ||
            businessName.contains(search) ||
            personName.contains(search) ||
            mobile.contains(search);
      }).toList();
    }

    setState(() {
      filteredInvoices = results;
    });
  }

  void searchInvoices(String query) {
    _applyFilters();
  }

  // =====================================================
  // OPEN INVOICE
  // =====================================================

  Future<void> openInvoice(
    Map<String, dynamic> invoice,
  ) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => InvoiceDetailsScreen(
          invoice: invoice,
        ),
      ),
    );

    if (!mounted) return;

    await loadInvoices();
  }

  // =====================================================
  // EDIT INVOICE
  // =====================================================

  Future<void> editInvoice(
    Map<String, dynamic> invoice,
  ) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => CreateInvoiceScreen(
          customer: {
            'id': invoice['customer_id'],
            'name': invoice['person_name'] ??
                invoice['customer_name'] ??
                invoice['name'] ??
                '',
            'business_name': invoice['business_name'] ??
                invoice['customer_business_name'] ??
                '',
            'mobile': invoice['customer_mobile'] ??
                invoice['mobile'] ??
                '',
            'email': invoice['customer_email'] ??
                invoice['email'] ??
                '',
            'address': invoice['customer_address'] ??
                invoice['address'] ??
                '',
            'gstin': invoice['customer_gstin'] ??
                invoice['gstin'] ??
                '',
            'pan': invoice['customer_pan'] ??
                invoice['pan'] ??
                '',
          },
          invoice: invoice,
        ),
      ),
    );

    if (!mounted) return;

    await loadInvoices();
  }

  // =====================================================
  // DELETE INVOICE
  // =====================================================

  Future<void> deleteInvoice(
    Map<String, dynamic> invoice,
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
    final invoiceId = invoice['id'];

    if (invoiceId == null) {
      return;
    }

    final invoiceNumber =
        (invoice['invoice_number'] ?? '-').toString();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: Row(
            children: [
              Icon(
                Icons.delete_outline_rounded,
                color: Theme.of(dialogContext).brightness == Brightness.dark
                    ? Colors.redAccent
                    : const Color(0xFF0F172A),
              ),
              const SizedBox(width: 10),
              const Text(
                'Delete Invoice?',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          content: Text(
            'Are you sure you want to delete invoice $invoiceNumber?\n\n'
            'This will also delete the invoice items linked to this invoice.',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext, false);
              },
              child: const Text(
                'Cancel',
                style: TextStyle(
                  color: Colors.grey,
                ),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () {
                Navigator.pop(dialogContext, true);
              },
              child: const Text(
                'Delete',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true) {
      return;
    }

    try {
      final id = (invoiceId is int)
          ? invoiceId
          : (int.tryParse(invoiceId?.toString() ?? '') ?? 0);
      if (id <= 0) return;
      await DatabaseHelper.instance.deleteInvoice(id);

      FirestoreSyncService.instance.triggerBackgroundSync();

      if (!mounted) return;

      await loadInvoices();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Invoice $invoiceNumber deleted successfully',
          ),
          backgroundColor: AppColors.obsidian,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Unable to delete invoice: $e',
          ),
          backgroundColor: AppColors.crimson,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  // =====================================================
  // INVOICE MENU
  // =====================================================

  Future<void> showInvoiceMenu(
    Map<String, dynamic> invoice,
  ) async {
    final theme = Theme.of(context);
    await showModalBottomSheet(
      context: context,
      backgroundColor: theme.cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              20,
              12,
              20,
              20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 45,
                  height: 5,
                  decoration: BoxDecoration(
                    color: theme.dividerColor,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),

                const SizedBox(height: 18),

                Text(
                  (invoice['invoice_number'] ?? '-').toString(),
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.onSurface,
                  ),
                ),

                const SizedBox(height: 18),

                // VIEW
                ListTile(
                  leading: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: AppColors.sapphireSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.visibility_outlined,
                      color: AppColors.sapphire,
                    ),
                  ),
                  title: const Text(
                    'View Invoice',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: const Text(
                    'View invoice details and PDF',
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    openInvoice(invoice);
                  },
                ),

                const SizedBox(height: 5),

                // EDIT
                ListTile(
                  leading: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: AppColors.amberSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.edit_outlined,
                      color: AppColors.amber,
                    ),
                  ),
                  title: const Text(
                    'Edit Invoice',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: const Text(
                    'Modify invoice services and amounts',
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    editInvoice(invoice);
                  },
                ),

                const SizedBox(height: 5),

                // DELETE
                ListTile(
                  leading: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: AppColors.crimsonSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.delete_outline_rounded,
                      color: AppColors.crimson,
                    ),
                  ),
                  title: const Text(
                    'Delete Invoice',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.crimson,
                    ),
                  ),
                  subtitle: const Text(
                    'Permanently delete this invoice',
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    deleteInvoice(invoice);
                  },
                ),

                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }

  // =====================================================
  // FORMAT DATE
  // =====================================================

  String formatDate(dynamic value) {
    if (value == null) {
      return '-';
    }

    final text = value.toString().trim();
    if (text.isEmpty) return '-';

    final date = FinancialYear.parseDate(text);
    if (date == null) return text;

    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    final year = date.year.toString();

    return '$day-$month-$year';
  }

  Widget _buildDocTypeChip(String key, String label) {
    final theme = Theme.of(context);
    final isSelected = selectedDocTypeFilter == key;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      selectedColor: theme.colorScheme.primary,
      backgroundColor: theme.cardColor,
      showCheckmark: false,
      labelStyle: TextStyle(
        color: isSelected
            ? theme.colorScheme.onPrimary
            : theme.colorScheme.onSurface,
        fontWeight: FontWeight.w700,
        fontSize: 12,
      ),
      side: BorderSide(
        color: isSelected ? theme.colorScheme.primary : theme.dividerColor,
      ),
      onSelected: (val) {
        if (val) {
          setState(() => selectedDocTypeFilter = key);
          _applyFilters();
        }
      },
    );
  }

  Future<void> _convertQuotation(Map<String, dynamic> inv) async {
    final id = (inv['id'] as num?)?.toInt();
    if (id == null || _convertingIds.contains(id)) return;
    setState(() => _convertingIds.add(id));
    try {
      final newId = await DatabaseHelper.instance.convertQuotationToInvoice(id);
      FirestoreSyncService.instance.triggerBackgroundSync();
      await loadInvoices();
      final newInv = await DatabaseHelper.instance.getInvoiceById(newId);
      if (!mounted || newInv == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Converted to Tax Invoice ${newInv['invoice_number']}'),
          backgroundColor: Colors.green,
        ),
      );
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => InvoiceDetailsScreen(invoice: newInv)),
      );
      if (mounted) loadInvoices();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Convert failed: $e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) {
        setState(() => _convertingIds.remove(id));
      }
    }
  }

  Future<void> _startNewVoucher() async {
    final List<Map<String, dynamic>> customers;
    try {
      customers = await DatabaseHelper.instance.getCustomers();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to load customers: $e'), backgroundColor: Colors.red),
      );
      return;
    }
    if (!mounted) return;
    if (customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add a party / customer first.')),
      );
      return;
    }

    String chosenDocType =
        selectedDocTypeFilter == 'QUOTATION' ? 'QUOTATION' : 'INVOICE';
    String q = '';

    final theme = Theme.of(context);
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: theme.cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final sheetTheme = Theme.of(ctx);
          final filtered = q.trim().isEmpty
              ? customers
              : customers.where((c) {
                  final n = (c['name'] ?? '').toString().toLowerCase();
                  final b = (c['business_name'] ?? '').toString().toLowerCase();
                  final m = (c['mobile'] ?? '').toString().toLowerCase();
                  final low = q.trim().toLowerCase();
                  return n.contains(low) || b.contains(low) || m.contains(low);
                }).toList();
          return Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.78,
            ),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Create Bill / Quotation',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: sheetTheme.colorScheme.onSurface,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final dt in const [
                        ('INVOICE', 'Tax Invoice'),
                        ('QUOTATION', 'Quotation'),
                        ('PROFORMA', 'Proforma'),
                        ('CREDIT_NOTE', 'Credit Note'),
                      ])
                        Padding(
                          padding: EdgeInsets.only(
                              right: dt.$1 == 'CREDIT_NOTE' ? 0 : 6),
                          child: ChoiceChip(
                            label: Text(dt.$2, style: const TextStyle(fontSize: 11.5)),
                            selected: chosenDocType == dt.$1,
                            selectedColor: sheetTheme.colorScheme.primary,
                            backgroundColor: sheetTheme.cardColor,
                            labelStyle: TextStyle(
                              color: chosenDocType == dt.$1
                                  ? sheetTheme.colorScheme.onPrimary
                                  : sheetTheme.colorScheme.onSurface,
                              fontWeight: FontWeight.w700,
                            ),
                            showCheckmark: false,
                            onSelected: (_) => setModalState(() => chosenDocType = dt.$1),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  decoration: const InputDecoration(
                    hintText: 'Search party / client...',
                    prefixIcon: Icon(Icons.search_rounded),
                    isDense: true,
                  ),
                  onChanged: (v) => setModalState(() => q = v),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, idx) {
                      final cust = filtered[idx];
                      final label = (cust['business_name']?.toString().trim().isNotEmpty == true)
                          ? '${cust['business_name']} (${cust['name'] ?? ''})'
                          : (cust['name'] ?? 'Client').toString();
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: AppColors.divider,
                          child: const Icon(Icons.person_outline_rounded, color: AppColors.obsidian),
                        ),
                        title: Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                        subtitle: Text((cust['mobile'] ?? '-').toString(), style: const TextStyle(fontSize: 11.5)),
                        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                        onTap: () async {
                          Navigator.pop(ctx);
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => CreateInvoiceScreen(
                                customer: cust,
                                initialDocType: chosenDocType,
                              ),
                            ),
                          );
                          if (mounted) loadInvoices();
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildFilterChip(String filterKey, String label) {
    final theme = Theme.of(context);
    final isSelected = selectedFilter == filterKey;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      selectedColor: theme.colorScheme.primary,
      backgroundColor: theme.cardColor,
      labelStyle: TextStyle(
        color: isSelected
            ? theme.colorScheme.onPrimary
            : theme.colorScheme.onSurface,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
        fontSize: 12,
      ),
      side: BorderSide(
        color: isSelected ? theme.colorScheme.primary : theme.dividerColor,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      onSelected: (val) {
        if (val) {
          setState(() {
            selectedFilter = filterKey;
          });
          _applyFilters();
        }
      },
    );
  }

  // =====================================================
  // INVOICE CARD
  // =====================================================

  Widget invoiceCard(
    Map<String, dynamic> invoice,
  ) {
    final invoiceNumber =
        (invoice['invoice_number'] ?? '-').toString();

    final customerName = (invoice['customer_name'] ??
            invoice['business_name'] ??
            invoice['person_name'] ??
            '')
        .toString()
        .trim();

    final service =
        (invoice['service'] ?? '-').toString();

    final date =
        formatDate(invoice['invoice_date']);

    final gstType =
        (invoice['gst_type'] ?? 'LOCAL').toString();

    final totalValue =
        invoice['total'] ?? 0;

    final total = totalValue is num
        ? totalValue.toDouble()
        : double.tryParse(
              totalValue.toString(),
            ) ??
            0;

    final normDocType =
        (invoice['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
    final isRealInvoiceDoc = normDocType.isEmpty || normDocType == 'INVOICE';
    final paidAmount = (invoice['paid_amount'] as num?)?.toDouble() ?? 0.0;
    final paymentStatus = (invoice['payment_status'] ?? 'PENDING')
        .toString()
        .toUpperCase();
    final isPaid =
        paymentStatus == 'PAID' || (paidAmount >= (total - 0.001) && total > 0);
    final isPartial = !isPaid && (paymentStatus == 'PARTIAL' || paidAmount > 0);
    final due = (total - paidAmount).clamp(0.0, double.infinity);

    final isInterState =
        gstType == 'INTERSTATE';
    final isNoGst = gstType == 'WITHOUT_GST' ||
        gstType == 'NO_GST' ||
        gstType == 'NO GST' ||
        gstType == 'WITHOUT GST';

    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Container(
      margin: const EdgeInsets.only(
        bottom: 14,
      ),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: theme.dividerColor,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => openInvoice(invoice),
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Column(
            children: [
              Row(
                crossAxisAlignment:
                    CrossAxisAlignment.start,
                children: [
                  // INVOICE ICON
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [
                          Color(0xFF0F172A),
                          Color(0xFF334155),
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: const Icon(
                      Icons.receipt_long_rounded,
                      color: Colors.white,
                      size: 25,
                    ),
                  ),

                  const SizedBox(width: 14),

                  // INVOICE INFORMATION
                  Expanded(
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                invoiceNumber,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: onSurface,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: AppStatusPill(
                                label: !isRealInvoiceDoc
                                    ? (normDocType == 'CREDIT_NOTE'
                                        ? 'CREDIT NOTE'
                                        : normDocType)
                                    : (isPaid
                                        ? 'PAID'
                                        : isPartial
                                            ? 'PARTIAL (Due: ₹${due.toStringAsFixed(0)})'
                                            : 'PENDING'),
                                tone: !isRealInvoiceDoc
                                    ? (normDocType == 'CREDIT_NOTE'
                                        ? SemanticTone.emerald
                                        : SemanticTone.amber)
                                    : (isPaid
                                        ? SemanticTone.emerald
                                        : isPartial
                                            ? SemanticTone.amber
                                            : SemanticTone.crimson),
                              ),
                            ),
                          ],
                        ),

                        if (customerName.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Icon(
                                Icons.person_outline_rounded,
                                size: 14,
                                color: onSurface.withValues(alpha: 0.65),
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  customerName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],

                        const SizedBox(height: 3),

                        Text(
                          service,
                          maxLines: 1,
                          overflow:
                              TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: onSurface.withValues(alpha: 0.65),
                            fontWeight:
                                FontWeight.w400,
                          ),
                        ),

                        const SizedBox(height: 6),

                        Row(
                          children: [
                            Icon(
                              Icons.calendar_today_outlined,
                              size: 13,
                              color: onSurface.withValues(alpha: 0.6),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              date,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: onSurface.withValues(alpha: 0.6),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(width: 8),

                  // TOTAL + MENU
                  Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.end,
                    children: [
                      Row(
                        mainAxisSize:
                            MainAxisSize.min,
                        children: [
                          Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.end,
                            children: [
                              const Text(
                                'TOTAL',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight:
                                      FontWeight.bold,
                                  color: Colors.grey,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '₹ ${total.toStringAsFixed(2)}',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                  color: onSurface,
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(width: 3),

                          // THREE DOT MENU
                          IconButton(
                            tooltip: 'Invoice Options',
                            onPressed: () =>
                                showInvoiceMenu(invoice),
                            padding: EdgeInsets.zero,
                            constraints:
                                const BoxConstraints(
                              minWidth: 36,
                              minHeight: 36,
                            ),
                            icon: Icon(
                              Icons.more_vert_rounded,
                              color: onSurface.withValues(alpha: 0.6),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 14),

              Divider(
                height: 1,
                color: theme.dividerColor,
              ),

              const SizedBox(height: 12),

              // GST TYPE + VIEW / CONVERT
              Builder(
                builder: (_) {
                  final normDoc = (invoice['doc_type'] ?? 'INVOICE')
                      .toString()
                      .trim()
                      .toUpperCase();
                  final isConvertible =
                      normDoc == 'QUOTATION' || normDoc == 'PROFORMA';
                  final isNonInvoice =
                      normDoc.isNotEmpty && normDoc != 'INVOICE';
                  final invId = (invoice['id'] as num?)?.toInt() ?? 0;
                  final isConvertingThis = _convertingIds.contains(invId);
                  return SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isNonInvoice) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 5),
                                margin: const EdgeInsets.only(right: 6),
                                decoration: BoxDecoration(
                                  color: AppColors.amberSoft,
                                  borderRadius: BorderRadius.circular(8),
                                  border:
                                      Border.all(color: AppColors.amberBorder),
                                ),
                                child: Text(
                                  normDoc,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w900,
                                    color: AppColors.amber,
                                  ),
                                ),
                              ),
                            ],
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: theme.scaffoldBackgroundColor,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: theme.dividerColor),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    isNoGst
                                        ? Icons.receipt_outlined
                                        : (isInterState
                                            ? Icons.local_shipping_outlined
                                            : Icons.home_work_outlined),
                                    size: 14,
                                    color: onSurface,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    isNoGst
                                        ? 'Without GST'
                                        : (isInterState
                                            ? 'IGST'
                                            : 'CGST + SGST'),
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: onSurface,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (isConvertible)
                          TextButton.icon(
                            onPressed: isConvertingThis
                                ? null
                                : () => _convertQuotation(invoice),
                            style: TextButton.styleFrom(
                              foregroundColor: AppColors.emerald,
                            ),
                            icon: const Icon(Icons.transform_rounded, size: 17),
                            label: Text(
                              isConvertingThis ? 'Converting...' : 'Convert',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w800),
                            ),
                          )
                        else
                          TextButton.icon(
                            onPressed: () => openInvoice(invoice),
                            style: TextButton.styleFrom(
                              foregroundColor: theme.colorScheme.onSurface,
                            ),
                            icon: const Icon(
                              Icons.visibility_outlined,
                              size: 18,
                            ),
                            label: const Text(
                              'View Details',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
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
      ),
    );
  }

  // =====================================================
  // EMPTY VIEW
  // =====================================================

  Widget emptyView() {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    final isSearching =
        searchController.text.trim().isNotEmpty;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),
        child: Column(
          mainAxisAlignment:
              MainAxisAlignment.center,
          children: [
            Container(
              width: 90,
              height: 90,
              decoration: BoxDecoration(
                color: theme.cardColor,
                borderRadius:
                    BorderRadius.circular(28),
                border: Border.all(color: theme.dividerColor),
              ),
              child: Icon(
                Icons.receipt_long_outlined,
                size: 48,
                color: theme.colorScheme.primary,
              ),
            ),

            const SizedBox(height: 20),

            Text(
              isSearching
                  ? 'No Invoices Found'
                  : 'No Invoices Yet',
              style: TextStyle(
                fontSize: 20,
                fontWeight:
                    FontWeight.bold,
                color: onSurface,
              ),
            ),

            const SizedBox(height: 8),

            Text(
              isSearching
                  ? 'Try a different invoice number or service.'
                  : 'Create your first invoice to see it here.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: onSurface.withValues(alpha: 0.65),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // =====================================================
  // BUILD
  // =====================================================

  Widget _ledgerMetric(String label, String value) {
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
                fontSize: 13.5,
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
    final onSurface = theme.colorScheme.onSurface;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,

      // APP BAR
      appBar: AppBar(
        backgroundColor:
            const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        elevation: 0,
        automaticallyImplyLeading: !widget.embeddedInShell,

        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.screenInvoices,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              AppStrings.t(
                'Tax Invoices, Estimates & Proforma',
                'வரி பில்கள், மதிப்பீடுகள் & புரோஃபார்மா',
              ),
              style: const TextStyle(
                fontSize: 10,
                color: Colors.white60,
              ),
            ),
          ],
        ),

        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: loadInvoices,
            icon: const Icon(
              Icons.refresh_rounded,
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        onPressed: _startNewVoucher,
        icon: const Icon(Icons.add_rounded),
        label: const Text(
          'New Bill / Quote',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),

      // BODY
      body: isLoading
          ? Center(
              child: CircularProgressIndicator(
                color: theme.colorScheme.primary,
              ),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final maxW = constraints.maxWidth;
                final hPad = maxW > 1180 ? (maxW - 1148) / 2 : 16.0;
                final isDesktopGrid = maxW >= 880;
                final rowCount = isDesktopGrid
                    ? (filteredInvoices.length + 1) ~/ 2
                    : filteredInvoices.length;
                return RefreshIndicator(
                  color: theme.colorScheme.primary,
                  onRefresh: loadInvoices,
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      // HEADER
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(hPad, 18, hPad, 0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Builder(
                                builder: (context) {
                                  final totalVolume = _bannerBilling;
                                  final realized = _bannerRealized;
                                  final pending = _bannerPending;
                                  return Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(18),
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        colors: [
                                          Color(0xFF090D16),
                                          Color(0xFF0F172A),
                                          Color(0xFF1E293B),
                                        ],
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                      ),
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color: const Color(0xFF334155),
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: const Color(0xFF0F172A)
                                              .withValues(alpha: 0.20),
                                          blurRadius: 16,
                                          offset: const Offset(0, 6),
                                        ),
                                      ],
                                    ),
                                    child: Column(
                                      children: [
                                        Row(
                                          children: [
                                            Container(
                                              width: 48,
                                              height: 48,
                                              decoration: BoxDecoration(
                                                color: Colors.white
                                                    .withValues(alpha: 0.10),
                                                borderRadius:
                                                    BorderRadius.circular(14),
                                                border: Border.all(
                                                  color: Colors.white
                                                      .withValues(alpha: 0.18),
                                                ),
                                              ),
                                              child: const Icon(
                                                Icons.receipt_long_rounded,
                                                color: Colors.white,
                                                size: 24,
                                              ),
                                            ),
                                            const SizedBox(width: 14),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  const Text(
                                                    'Total Revenue Ledger',
                                                    style: TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 17.5,
                                                      fontWeight:
                                                          FontWeight.w900,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 3),
                                                  Text(
                                                    '${invoices.length} invoice${invoices.length == 1 ? '' : 's'} on record',
                                                    style: const TextStyle(
                                                      color: Colors.white70,
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 14),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 10,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.white
                                                .withValues(alpha: 0.06),
                                            borderRadius:
                                                BorderRadius.circular(12),
                                            border: Border.all(
                                              color: Colors.white
                                                  .withValues(alpha: 0.10),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: _ledgerMetric(
                                                  'BILLED',
                                                  '₹${totalVolume.toStringAsFixed(0)}',
                                                ),
                                              ),
                                              Container(
                                                width: 1,
                                                height: 26,
                                                color: Colors.white24,
                                              ),
                                              Expanded(
                                                child: _ledgerMetric(
                                                  'REALIZED',
                                                  '₹${realized.toStringAsFixed(0)}',
                                                ),
                                              ),
                                              Container(
                                                width: 1,
                                                height: 26,
                                                color: Colors.white24,
                                              ),
                                              Expanded(
                                                child: _ledgerMetric(
                                                  'PENDING',
                                                  '₹${pending.toStringAsFixed(0)}',
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),

                              const SizedBox(height: 16),

                              // SEARCH
                              TextField(
                                controller: searchController,
                                decoration: InputDecoration(
                                  hintText: 'Search invoice number or service',
                                  prefixIcon:
                                      const Icon(Icons.search_rounded),
                                  suffixIcon: searchController.text.isNotEmpty
                                      ? IconButton(
                                          onPressed: () {
                                            searchController.clear();
                                          },
                                          icon:
                                              const Icon(Icons.clear_rounded),
                                        )
                                      : null,
                                  filled: true,
                                  fillColor: theme.cardColor,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(15),
                                    borderSide: BorderSide(
                                      color: theme.dividerColor,
                                    ),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(15),
                                    borderSide: BorderSide(
                                      color: theme.dividerColor,
                                    ),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(15),
                                    borderSide: BorderSide(
                                      color: theme.colorScheme.primary,
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                              ),

                              const SizedBox(height: 12),

                              // VOUCHER DOCUMENT TYPE PILLS
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    _buildDocTypeChip(
                                      'ALL',
                                      'All Vouchers (${invoices.length})',
                                    ),
                                    const SizedBox(width: 8),
                                    _buildDocTypeChip(
                                      'INVOICE',
                                      'Tax Invoices (${invoices.where((i) => _matchesDocType(i, 'INVOICE')).length})',
                                    ),
                                    const SizedBox(width: 8),
                                    _buildDocTypeChip(
                                      'QUOTATION',
                                      'Quotations / Est. (${invoices.where((i) => _matchesDocType(i, 'QUOTATION')).length})',
                                    ),
                                    const SizedBox(width: 8),
                                    _buildDocTypeChip(
                                      'CREDIT_NOTE',
                                      'Credit Notes (${invoices.where((i) => _matchesDocType(i, 'CREDIT_NOTE')).length})',
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),

                              // STATUS FILTER CHIPS
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    _buildFilterChip(
                                      'ALL',
                                      'All (${invoices.length})',
                                    ),
                                    const SizedBox(width: 8),
                                    _buildFilterChip(
                                      'PENDING',
                                      'Pending (${invoices.where((i) => _matchesStatus(i, 'PENDING')).length})',
                                    ),
                                    const SizedBox(width: 8),
                                    _buildFilterChip(
                                      'PARTIAL',
                                      'Partial (${invoices.where((i) => _matchesStatus(i, 'PARTIAL')).length})',
                                    ),
                                    const SizedBox(width: 8),
                                    _buildFilterChip(
                                      'PAID',
                                      'Paid (${invoices.where((i) => _matchesStatus(i, 'PAID')).length})',
                                    ),
                                  ],
                                ),
                              ),

                              const SizedBox(height: 16),

                              // SECTION TITLE
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    searchController.text.isEmpty
                                        ? 'All Invoices'
                                        : 'Search Results',
                                    style: TextStyle(
                                      fontSize: 19,
                                      fontWeight: FontWeight.bold,
                                      color: onSurface,
                                    ),
                                  ),
                                  Text(
                                    '${filteredInvoices.length}',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: onSurface,
                                    ),
                                  ),
                                ],
                              ),

                              const SizedBox(height: 12),
                            ],
                          ),
                        ),
                      ),

                      // LIST OR 2-COLUMN DESKTOP GRID
                      if (filteredInvoices.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: emptyView(),
                        )
                      else
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 100),
                          sliver: SliverList(
                            delegate: SliverChildBuilderDelegate(
                              (context, index) {
                                if (!isDesktopGrid) {
                                  return invoiceCard(filteredInvoices[index]);
                                }
                                final left = filteredInvoices[index * 2];
                                final rightIdx = index * 2 + 1;
                                final right = rightIdx < filteredInvoices.length
                                    ? filteredInvoices[rightIdx]
                                    : null;
                                return Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: invoiceCard(left)),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: right != null
                                          ? invoiceCard(right)
                                          : const SizedBox.shrink(),
                                    ),
                                  ],
                                );
                              },
                              childCount: rowCount,
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
