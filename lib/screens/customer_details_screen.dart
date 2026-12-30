import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';

import '../database/database_helper.dart';
import '../services/balance_confirmation_pdf_service.dart';
import '../services/customer_ledger_pdf_service.dart';
import '../services/dossier_and_payslip_pdf_service.dart';
import '../services/engagement_letter_pdf_service.dart';
import '../services/firestore_sync_service.dart';
import '../services/payment_reminder_service.dart';
import '../theme/app_theme.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';
import 'add_customer_screen.dart';
import 'add_payment_screen.dart';
import 'advance_tax_cheques_screen.dart';
import 'ais_reconciliation_screen.dart';
import 'audit_checklist_screen.dart';
import 'client_vault_screen.dart';
import 'create_invoice_screen.dart';
import 'final_accounts_screen.dart';
import 'greeting_studio_screen.dart';
import 'invoice_details_screen.dart';
import 'payment_history_screen.dart';
import 'portal_locker_notices_screen.dart';
import 'practice_registers_screen.dart';
import 'service_jobs_screen.dart';
import 'time_tracker_screen.dart';

class CustomerDetailsScreen extends StatefulWidget {
  final Map<String, dynamic> customer;

  const CustomerDetailsScreen({
    super.key,
    required this.customer,
  });

  @override
  State<CustomerDetailsScreen> createState() =>
      _CustomerDetailsScreenState();
}

class _CustomerDetailsScreenState
    extends State<CustomerDetailsScreen> {
  bool isLoading = true;

  late Map<String, dynamic> _customerData;
  double totalInvoiced = 0.0;
  double totalPaid = 0.0;
  double outstanding = 0.0;
  List<Map<String, dynamic>> _customerInvoices = [];
  Map<String, dynamic>? _dossier;

  @override
  void initState() {
    super.initState();
    _customerData = Map<String, dynamic>.from(widget.customer);
    loadPaymentSummary();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted) {
      loadPaymentSummary();
    }
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    super.dispose();
  }

  // ============================================================
  // LOAD PAYMENT SUMMARY
  // ============================================================

  Future<void> loadPaymentSummary() async {
    try {
      int customerId = int.tryParse(
            '${_customerData['id'] ?? _customerData['customer_id'] ?? ''}',
          ) ??
          0;

      if (customerId <= 0 && _customerData['sync_id'] != null) {
        final resolvedId = await DatabaseHelper.instance
            .getCustomerIdBySyncId(_customerData['sync_id'].toString());
        if (resolvedId != null) {
          customerId = resolvedId;
        }
      }

      if (customerId > 0) {
        final fresh =
            await DatabaseHelper.instance.getCustomerById(customerId);
        if (fresh != null) {
          _customerData = Map<String, dynamic>.from(fresh);
        }

        totalInvoiced =
            await DatabaseHelper.instance.getCustomerTotalInvoiced(customerId);
        totalPaid =
            await DatabaseHelper.instance.getCustomerTotalPaid(customerId);
        outstanding =
            await DatabaseHelper.instance.getCustomerOutstanding(customerId);
        _customerInvoices =
            await DatabaseHelper.instance.getCustomerInvoices(customerId);
        try {
          _dossier = await DatabaseHelper.instance
              .getClientComplianceDossier(customerId);
        } catch (_) {
          _dossier = null;
        }
      }
    } catch (e) {
      totalInvoiced = 0.0;
      totalPaid = 0.0;
      outstanding = 0.0;
      _customerInvoices = [];
      _dossier = null;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unable to load payment summary: $e')),
        );
      }
    }

    if (!mounted) return;

    setState(() {
      isLoading = false;
    });
  }

  // ============================================================
  // UPDATE DSC EXPIRY DATE
  // ============================================================

  Future<void> _updateDscExpiry() async {
    final currentStr = _customerData['dsc_expiry_date']?.toString();
    DateTime initial = DateTime.now();
    if (currentStr != null && currentStr.isNotEmpty) {
      initial = FinancialYear.parseDate(currentStr) ?? DateTime.now();
    }
    if (initial.isBefore(DateTime(2020))) initial = DateTime(2020);
    if (initial.isAfter(DateTime(2040))) initial = DateTime(2040);

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2040),
      helpText: 'Select DSC Expiry Date',
    );

    if (picked == null || !mounted) return;

    final formattedDate = picked.toIso8601String().split('T').first;
    final customerId = int.tryParse(_customerData['id']?.toString() ?? '') ?? 0;
    if (customerId <= 0) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to update DSC Expiry: invalid customer ID.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    try {
      await DatabaseHelper.instance.updateCustomer(
        customerId,
        {
          'dsc_expiry_date': formattedDate,
        },
      );

      FirestoreSyncService.instance.triggerBackgroundSync();
      await loadPaymentSummary();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('DSC Expiry updated to $formattedDate'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to update DSC Expiry: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _launchExternal(
    Uri uri, {
    LaunchMode mode = LaunchMode.platformDefault,
    required String errorText,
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
      SnackBar(content: Text(errorText)),
    );
  }

  // ============================================================
  // OPEN CUSTOMER STATEMENT (LEDGER) MODAL
  // ============================================================

  Future<void> _openLedgerOptions() async {
    final customerId = int.tryParse('${_customerData['id'] ?? ''}') ?? 0;
    if (customerId <= 0) return;

    String selectedFy = FinancialYear.allTime;
    final fyOptions = FinancialYear.options;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Customer Statement (Ledger)',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Formal A4 account statement with billings, payments, and bank remittance QR.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    initialValue: selectedFy,
                    decoration: const InputDecoration(
                      labelText: 'Select Period / Financial Year',
                      border: OutlineInputBorder(),
                    ),
                    items: fyOptions.map((fy) {
                      return DropdownMenuItem(value: fy, child: Text(fy));
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setModalState(() => selectedFy = val);
                      }
                    },
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            side: const BorderSide(color: Color(0xFF0F172A)),
                            foregroundColor: const Color(0xFF0F172A),
                          ),
                          icon: const Icon(Icons.picture_as_pdf_rounded),
                          label: const Text('Preview / Print'),
                          onPressed: () async {
                            Navigator.pop(ctx);
                            try {
                              final ledgerData = await DatabaseHelper.instance
                                  .getCustomerLedgerData(customerId);
                              if (!mounted) return;
                              await AppLockGate.runWithoutLock(
                                () => CustomerLedgerPdfService.previewLedger(
                                  context,
                                  ledgerData: ledgerData,
                                  fyFilter: selectedFy,
                                ),
                              );
                            } catch (e) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Failed to generate PDF statement: $e'),
                                  backgroundColor: Colors.red,
                                ),
                              );
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF25D366),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          icon: const Icon(Icons.share_rounded),
                          label: const Text('Share PDF'),
                          onPressed: () async {
                            Navigator.pop(ctx);
                            try {
                              final ledgerData = await DatabaseHelper.instance
                                  .getCustomerLedgerData(customerId);
                              await AppLockGate.runWithoutLock(
                                () => CustomerLedgerPdfService.shareLedgerPdf(
                                  ledgerData: ledgerData,
                                  fyFilter: selectedFy,
                                ),
                              );
                            } catch (e) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Failed to share PDF statement: $e'),
                                  backgroundColor: Colors.red,
                                ),
                              );
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  // ============================================================
  // OPEN ADD PAYMENT
  // ============================================================

  Future<void> openAddPayment() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) =>
            AddPaymentScreen(
          customer: _customerData,
        ),
      ),
    );

    if (!mounted) return;

    await loadPaymentSummary();
  }

  // ============================================================
  // OPEN PAYMENT HISTORY
  // ============================================================

  Future<void> openPaymentHistory() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) =>
            PaymentHistoryScreen(
          customer: _customerData,
        ),
      ),
    );

    if (!mounted) return;

    await loadPaymentSummary();
  }

  // ============================================================
  // SEND PAYMENT REMINDER
  // ============================================================

  Future<void> sendPaymentReminder() async {
    if (outstanding <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No pending balance for this customer.')),
      );
      return;
    }

    await PaymentReminderService.showReminderSheet(
      context,
      customer: _customerData,
      pendingAmount: outstanding,
    );
  }

  // ============================================================
  // MONEY
  // ============================================================

  String money(double value) {
    return '₹${value.toStringAsFixed(2)}';
  }

  // ============================================================
  // PAYMENT STATUS
  // ============================================================

  String get paymentStatus {
    if (totalInvoiced <= 0) {
      return 'No Invoice';
    }

    if (outstanding <= 0) {
      return 'Paid';
    }

    if (totalPaid > 0) {
      return 'Partial';
    }

    return 'Pending';
  }

  Color get statusColor {
    switch (paymentStatus) {
      case 'Paid':
        return const Color(0xFF334155);

      case 'Partial':
        return const Color(0xFF475569);

      case 'Pending':
        return const Color(0xFF0F172A);

      default:
        return Colors.grey;
    }
  }

  // ============================================================
  // INFORMATION ROW
  // ============================================================

  Widget _buildDscExpiryTile() {
    final dscStr = _customerData['dsc_expiry_date']?.toString().trim() ?? '';
    final dscDate = dscStr.isNotEmpty ? FinancialYear.parseDate(dscStr) : null;

    final Color badgeColor;
    final String statusText;
    final IconData statusIcon;

    if (dscDate == null) {
      badgeColor = Colors.grey.shade600;
      statusText = 'Not set (Tap to configure)';
      statusIcon = Icons.add_circle_outline;
    } else {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final dscDay = DateTime(dscDate.year, dscDate.month, dscDate.day);
      final diff = dscDay.difference(today).inDays;
      final formatted =
          '${dscDate.day.toString().padLeft(2, '0')}-${dscDate.month.toString().padLeft(2, '0')}-${dscDate.year}';

      if (dscDay.isBefore(today)) {
        badgeColor = const Color(0xFF0F172A);
        statusText = 'Expired on $formatted';
        statusIcon = Icons.error_outline_rounded;
      } else if (diff <= 30) {
        badgeColor = const Color(0xFF334155);
        statusText = 'Expiring in $diff days ($formatted)';
        statusIcon = Icons.warning_amber_rounded;
      } else {
        badgeColor = const Color(0xFF475569);
        statusText = 'Valid until $formatted';
        statusIcon = Icons.check_circle_outline_rounded;
      }
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: InkWell(
        onTap: _updateDscExpiry,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: badgeColor.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: badgeColor.withValues(alpha: 0.3)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  Icons.verified_user_outlined,
                  size: 20,
                  color: badgeColor,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'DSC Expiry Tracker',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Icon(statusIcon, size: 14, color: badgeColor),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            statusText,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: badgeColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Icon(Icons.edit_outlined, size: 18, color: badgeColor),
            ],
          ),
        ),
      ),
    );
  }

  Widget infoRow(
    IconData icon,
    String title,
    String value, {
    bool hideIfEmpty = false,
    Widget? trailing,
  }) {
    final clean = value.trim();
    if (clean.isEmpty && hideIfEmpty) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    final hasValue = clean.isNotEmpty;
    final displayValue = hasValue ? clean : 'Not provided';

    return Padding(
      padding: const EdgeInsets.only(
        bottom: 14,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: onSurface.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              icon,
              color: onSurface,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 11,
                    color: onSurface.withValues(alpha: 0.6),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  displayValue,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: hasValue ? FontWeight.w600 : FontWeight.normal,
                    fontStyle: hasValue ? FontStyle.normal : FontStyle.italic,
                    color: hasValue
                        ? onSurface
                        : onSurface.withValues(alpha: 0.45),
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing,
          ],
        ],
      ),
    );
  }

  // ============================================================
  // SUMMARY CARD
  // ============================================================

  Widget summaryCard({
    required IconData icon,
    required String title,
    required String value,
    required Color iconBackground,
    required Color iconColor,
  }) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Expanded(
      child: Container(
        padding:
            const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius:
              BorderRadius.circular(16),
          border: Border.all(
            color: theme.dividerColor,
          ),
        ),
        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: iconBackground,
                borderRadius:
                    BorderRadius.circular(11),
              ),
              child: Icon(
                icon,
                color: iconColor,
                size: 20,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: TextStyle(
                fontSize: 11,
                color: onSurface.withValues(alpha: 0.65),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              value,
              maxLines: 1,
              overflow:
                  TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight:
                    FontWeight.bold,
                color: onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // PAYMENT ACTION BUTTON
  // ============================================================

  Widget paymentActionButton({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    required bool primary,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final primaryBg =
        isDark ? const Color(0xFF1E3A8A) : const Color(0xFF0F172A);
    return InkWell(
      borderRadius: BorderRadius.circular(15),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 14,
        ),
          decoration: BoxDecoration(
            color: primary
                ? primaryBg
                : theme.scaffoldBackgroundColor,
            borderRadius:
                BorderRadius.circular(15),
            border: primary
                ? null
                : Border.all(
                    color: theme.dividerColor,
                  ),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: primary
                      ? Colors.white
                      : theme.cardColor,
                  borderRadius:
                      BorderRadius.circular(12),
                ),
                child: Icon(
                  icon,
                  color: primary ? primaryBg : onSurface,
                  size: 21,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment:
                      CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow:
                          TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight:
                            FontWeight.bold,
                        color: primary
                            ? Colors.white
                            : onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow:
                          TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: primary
                            ? Colors.white70
                            : onSurface.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
  }

  // ============================================================
  // INVOICES SECTION WIDGET
  // ============================================================

  Widget _buildInvoicesSection() {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor),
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
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: onSurface.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(
                        Icons.receipt_long_rounded,
                        color: onSurface,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Invoices (${_customerInvoices.length})',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Billing history for this client',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: onSurface.withValues(alpha: 0.6),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.brightness == Brightness.dark
                      ? const Color(0xFF1E3A8A)
                      : const Color(0xFF0F172A),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  elevation: 0,
                ),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('New', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => CreateInvoiceScreen(
                        customer: _customerData,
                      ),
                    ),
                  ).then((_) {
                    if (mounted) loadPaymentSummary();
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_customerInvoices.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
              decoration: BoxDecoration(
                color: theme.scaffoldBackgroundColor,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  Icon(Icons.receipt_outlined,
                      size: 36, color: onSurface.withValues(alpha: 0.35)),
                  const SizedBox(height: 8),
                  Text(
                    'No invoices created yet',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Tap "+ New" above to generate a tax invoice.',
                    style: TextStyle(
                      fontSize: 12,
                      color: onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                ],
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _customerInvoices.length,
              separatorBuilder: (context, index) => const Divider(height: 14),
              itemBuilder: (ctx, i) {
                final inv = _customerInvoices[i];
                final invNo = inv['invoice_number']?.toString() ?? '-';
                final dateStr = (inv['invoice_date']?.toString() ?? '').split('T').first;
                final service = inv['service']?.toString() ?? 'Service';
                final totalVal = (inv['total'] as num?)?.toDouble() ?? 0.0;
                final docType = (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
                final isInvoiceDoc = docType.isEmpty || docType == 'INVOICE';
                final rawStatus = (inv['payment_status']?.toString() ?? 'PENDING').toUpperCase();
                final status = isInvoiceDoc
                    ? rawStatus
                    : (docType == 'CREDIT_NOTE' ? 'CREDIT NOTE' : docType);

                Color badgeColor = Colors.red;
                if (!isInvoiceDoc) {
                  badgeColor = docType == 'CREDIT_NOTE'
                      ? Colors.green
                      : Colors.amber.shade800;
                } else if (rawStatus == 'PAID') {
                  badgeColor = Colors.green;
                } else if (rawStatus == 'PARTIAL') {
                  badgeColor = Colors.orange.shade800;
                }

                return InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {
                    final fullInv = Map<String, dynamic>.from(inv);
                    fullInv['customer_name'] = _customerData['name'] ?? _customerData['customer_name'];
                    fullInv['person_name'] = _customerData['name'] ?? _customerData['customer_name'];
                    fullInv['business_name'] = _customerData['business_name'];
                    fullInv['customer_mobile'] = _customerData['mobile'];
                    fullInv['customer_email'] = _customerData['email'];
                    fullInv['customer_address'] = _customerData['address'];
                    fullInv['customer_gstin'] = _customerData['gstin'];
                    fullInv['customer_pan'] = _customerData['pan'];
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => InvoiceDetailsScreen(invoice: fullInv),
                      ),
                    ).then((_) {
                      if (mounted) loadPaymentSummary();
                    });
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    invNo,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: badgeColor.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      status,
                                      style: TextStyle(
                                        color: badgeColor,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '$dateStr • $service',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11, color: Colors.grey),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          money(totalVal),
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.arrow_forward_ios_rounded, size: 12, color: Colors.grey),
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

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    final name = (_customerData['name'] ??
            _customerData['customer_name'] ??
            _customerData['person_name'] ??
            '')
        .toString()
        .trim();

    final business = (_customerData['business_name'] ??
            _customerData['customer_business_name'] ??
            '')
        .toString()
        .trim();

    final mobile = (_customerData['mobile'] ??
            _customerData['customer_mobile'] ??
            _customerData['phone'] ??
            '')
        .toString()
        .trim();

    final email = (_customerData['email'] ??
            _customerData['customer_email'] ??
            '')
        .toString()
        .trim();

    final address = (_customerData['address'] ??
            _customerData['customer_address'] ??
            '')
        .toString()
        .trim();

    final gstin = (_customerData['gstin'] ??
            _customerData['customer_gstin'] ??
            '')
        .toString()
        .trim();

    final pan = (_customerData['pan'] ??
            _customerData['customer_pan'] ??
            '')
        .toString()
        .trim();

    final displayName =
        name.isEmpty
            ? 'Unnamed Customer'
            : name;

    final firstLetter =
        displayName.isNotEmpty
            ? displayName[0].toUpperCase()
            : 'C';

    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    final schemeRaw =
        (_customerData['gst_scheme'] ?? 'REGULAR_MONTHLY').toString().trim();
    final schemeLabel = switch (schemeRaw.toUpperCase()) {
      'QRMP_QUARTERLY' => 'QRMP Quarterly',
      'COMPOSITION_CMP08' => 'Composition CMP-08',
      'UNREGISTERED' => 'Unregistered',
      _ => 'Regular Monthly',
    };
    final govtFeeRec =
        (_dossier?['govtFeeRecoverable'] as num?)?.toDouble() ?? 0.0;
    final docsInCount = (_dossier?['docsInOfficeCount'] as num?)?.toInt() ?? 0;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,

      // ========================================================
      // APP BAR
      // ========================================================

      appBar: AppBar(
        backgroundColor:
            const Color(0xFF0F172A),
        foregroundColor:
            Colors.white,
        elevation: 0,

        title: const Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,
          children: [
            Text(
              'Customer 360° Profile',
              style: TextStyle(
                fontSize: 19,
                fontWeight:
                    FontWeight.bold,
              ),
            ),
            Text(
              'PS Tax Consultancy',
              style: TextStyle(
                fontSize: 10,
                color: Colors.white60,
              ),
            ),
          ],
        ),

        actions: [
          IconButton(
            tooltip: 'Edit Client / GST Scheme',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      AddCustomerScreen(customer: _customerData),
                ),
              ).then((updated) {
                if (updated == true && mounted) {
                  loadPaymentSummary();
                }
              });
            },
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: 'Annual Tax Health Dossier PDF',
            onPressed: _dossier == null
                ? null
                : () async {
                    final bytes = await DossierAndPayslipPdfService
                        .generateClientAnnualDossierPdf(dossier: _dossier!);
                    if (!mounted) return;
                    await AppLockGate.runWithoutLock(
                      () => Printing.layoutPdf(
                        name:
                            'Tax_Health_Dossier_${name.isEmpty ? 'Client' : name}.pdf',
                        onLayout: (_) async => bytes,
                      ),
                    );
                  },
            icon: const Icon(Icons.health_and_safety_outlined),
          ),
          IconButton(
            tooltip: 'Statement / Ledger PDF',
            onPressed: _openLedgerOptions,
            icon: const Icon(
              Icons.picture_as_pdf_rounded,
            ),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed:
                loadPaymentSummary,
            icon: const Icon(
              Icons.refresh_rounded,
            ),
          ),
        ],
      ),

      // ========================================================
      // BODY
      // ========================================================

      body: RefreshIndicator(
        color:
            const Color(0xFF0F172A),
        onRefresh:
            loadPaymentSummary,

        child: SingleChildScrollView(
          physics:
              const AlwaysScrollableScrollPhysics(),

          padding:
              const EdgeInsets.fromLTRB(
            16,
            18,
            16,
            30,
          ),

          child: Column(
            crossAxisAlignment:
                CrossAxisAlignment.start,

            children: [

              // ==================================================
              // CUSTOMER 360 HEADER
              // ==================================================

              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.all(20),

                decoration: BoxDecoration(
                  gradient:
                      const LinearGradient(
                    colors: [
                      Color(0xFF0F172A),
                      Color(0xFF1E293B),
                    ],
                    begin:
                        Alignment.topLeft,
                    end:
                        Alignment.bottomRight,
                  ),
                  borderRadius:
                      BorderRadius.circular(20),
                ),

                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 62,
                          height: 62,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [
                                Color(0xFF1E293B),
                                Color(0xFF334155),
                              ],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Center(
                            child: Text(
                              firstLetter,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 25,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 15),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                displayName,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 19,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              if (business.isNotEmpty) ...[
                                const SizedBox(height: 5),
                                Text(
                                  business,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _headerPill(
                          schemeLabel,
                          AppColors.sapphireBright,
                          Icons.verified_outlined,
                        ),
                        _headerPill(
                          'Govt Fee Due: ₹${govtFeeRec.toStringAsFixed(0)}',
                          govtFeeRec > 0
                              ? AppColors.champagneGold
                              : AppColors.emeraldBright,
                          Icons.account_balance_outlined,
                        ),
                        _headerPill(
                          'Files In Office: $docsInCount',
                          docsInCount > 0
                              ? AppColors.champagneGold
                              : Colors.white70,
                          Icons.folder_copy_outlined,
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              if (_dossier != null) ...[
                const SizedBox(height: 14),
                _buildDossierAndThresholdCard(),
              ],

              const SizedBox(height: 20),

              // ==================================================
              // CUSTOMER INFORMATION
              // ==================================================

              Text(
                'Customer Information',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight:
                      FontWeight.bold,
                  color: onSurface,
                ),
              ),

              const SizedBox(height: 12),

              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.all(18),

                decoration: BoxDecoration(
                  color: theme.cardColor,
                  borderRadius:
                      BorderRadius.circular(18),
                  border: Border.all(
                    color: theme.dividerColor,
                  ),
                ),

                child: Column(
                  children: [
                    infoRow(
                      Icons.person_outline_rounded,
                      'Customer Name',
                      displayName,
                    ),

                    infoRow(
                      Icons.business_outlined,
                      'Business Name',
                      business,
                    ),

                    infoRow(
                      Icons.phone_outlined,
                      'Mobile',
                      mobile,
                      trailing: mobile.trim().isNotEmpty
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.phone_rounded,
                                      color: Color(0xFF10B981), size: 20),
                                  tooltip: 'Call Customer',
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.all(6),
                                  onPressed: () => _launchExternal(
                                    Uri(scheme: 'tel', path: mobile.trim()),
                                    errorText: 'Unable to open phone dialer.',
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.chat_rounded,
                                      color: Color(0xFF25D366), size: 20),
                                  tooltip: 'WhatsApp Customer',
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.all(6),
                                  onPressed: () {
                                    final phoneDigits = PaymentReminderService.formatPhoneForWhatsApp(mobile);
                                    if (phoneDigits.isEmpty) return;
                                    _launchExternal(
                                      Uri.parse('https://wa.me/$phoneDigits'),
                                      mode: LaunchMode.externalApplication,
                                      errorText: 'Unable to open WhatsApp.',
                                    );
                                  },
                                ),
                              ],
                            )
                          : null,
                    ),

                    infoRow(
                      Icons.email_outlined,
                      'Email',
                      email,
                      hideIfEmpty: true,
                      trailing: email.trim().isNotEmpty
                          ? IconButton(
                              icon: Icon(
                                Icons.mail_rounded,
                                color: Theme.of(context).colorScheme.onSurface,
                                size: 20,
                              ),
                              tooltip: 'Send Email',
                              constraints: const BoxConstraints(),
                              padding: const EdgeInsets.all(6),
                              onPressed: () => _launchExternal(
                                Uri(scheme: 'mailto', path: email.trim()),
                                errorText: 'Unable to open email app.',
                              ),
                            )
                          : null,
                    ),

                    infoRow(
                      Icons.location_on_outlined,
                      'Address',
                      address,
                    ),

                    infoRow(
                      Icons.receipt_long_outlined,
                      'GSTIN',
                      gstin,
                    ),

                    infoRow(
                      Icons.badge_outlined,
                      'PAN',
                      pan,
                      hideIfEmpty: true,
                    ),

                    _buildDscExpiryTile(),
                  ],
                ),
              ),

              const SizedBox(height: 22),

              // ==================================================
              // BILLING & PAYMENT
              // ==================================================

              Text(
                'Billing & Payment',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight:
                      FontWeight.bold,
                  color: onSurface,
                ),
              ),

              const SizedBox(height: 12),

              if (isLoading)
                const Center(
                  child: Padding(
                    padding:
                        EdgeInsets.all(20),
                    child:
                        CircularProgressIndicator(),
                  ),
                )
              else ...[
                Row(
                  children: [
                    summaryCard(
                      icon:
                          Icons.receipt_long_rounded,
                      title:
                          'Total Invoice',
                      value:
                          money(totalInvoiced),
                      iconBackground:
                          AppColors.sapphire.withValues(alpha: 0.12),
                      iconColor:
                          AppColors.sapphire,
                    ),

                    const SizedBox(width: 10),

                    summaryCard(
                      icon:
                          Icons.account_balance_wallet_rounded,
                      title:
                          'Total Paid',
                      value:
                          money(totalPaid),
                      iconBackground:
                          AppColors.emerald.withValues(alpha: 0.12),
                      iconColor:
                          AppColors.emerald,
                    ),
                  ],
                ),

                const SizedBox(height: 10),

                // OUTSTANDING
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.all(16),

                  decoration:
                      BoxDecoration(
                    color: theme.cardColor,
                    borderRadius:
                        BorderRadius.circular(16),
                    border: Border.all(
                      color: theme.dividerColor,
                    ),
                  ),

                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration:
                            BoxDecoration(
                          color:
                              statusColor.withValues(
                            alpha: 0.12,
                          ),
                          borderRadius:
                              BorderRadius.circular(
                            13,
                          ),
                        ),
                        child: Icon(
                          Icons
                              .pending_actions_rounded,
                          color:
                              statusColor,
                        ),
                      ),

                      const SizedBox(width: 12),

                      Expanded(
                        child: Column(
                          crossAxisAlignment:
                              CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Outstanding Amount',
                              style: TextStyle(
                                fontSize: 11,
                                color: onSurface.withValues(alpha: 0.6),
                              ),
                            ),

                            const SizedBox(height: 3),

                            Text(
                              money(outstanding),
                              style:
                                  const TextStyle(
                                fontSize: 18,
                                fontWeight:
                                    FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),

                      Container(
                        padding:
                            const EdgeInsets
                                .symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration:
                            BoxDecoration(
                          color:
                              statusColor.withValues(
                            alpha: 0.12,
                          ),
                          borderRadius:
                              BorderRadius.circular(
                            20,
                          ),
                        ),
                        child: Text(
                          paymentStatus,
                          style: TextStyle(
                            color:
                                statusColor,
                            fontSize: 12,
                            fontWeight:
                                FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 22),

              // ==================================================
              // INVOICES SECTION
              // ==================================================

              _buildInvoicesSection(),

              const SizedBox(height: 22),

              // ==================================================
              // 1. BILLING & ACCOUNT STATEMENTS
              // ==================================================

              _actionCategoryCard(
                theme: theme,
                onSurface: onSurface,
                icon: Icons.payments_outlined,
                title: '1. Billing & Account Statements',
                subtitle: 'Payments, statements, balance confirmations & reminders',
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: paymentActionButton(
                          icon: Icons.add_card_rounded,
                          title: 'Add Payment',
                          subtitle: 'Record a customer payment',
                          onTap: openAddPayment,
                          primary: true,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: paymentActionButton(
                          icon: Icons.history_rounded,
                          title: 'Payment History',
                          subtitle: 'View all payment records',
                          onTap: openPaymentHistory,
                          primary: false,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  paymentActionButton(
                    icon: Icons.picture_as_pdf_rounded,
                    title: 'Statement of Account (Ledger PDF)',
                    subtitle: 'Formal client statement, print or share on WhatsApp',
                    onTap: _openLedgerOptions,
                    primary: false,
                  ),
                  const SizedBox(height: 10),
                  paymentActionButton(
                    icon: Icons.verified_outlined,
                    title: 'Balance Confirmation Letter PDF',
                    subtitle: 'Year-end formal account confirmation with seal & signature',
                    onTap: () async {
                      final cid = int.tryParse(
                        '${_customerData['id'] ?? _customerData['customer_id'] ?? ''}',
                      );
                      if (cid == null || cid <= 0) return;
                      final data =
                          await DatabaseHelper.instance.getCustomerLedgerData(cid);
                      final bytes = await BalanceConfirmationPdfService
                          .generateConfirmationPdf(
                        ledgerData: data,
                        fyLabel: FinancialYear.current,
                      );
                      if (!mounted) return;
                      await AppLockGate.runWithoutLock(
                        () => Printing.layoutPdf(onLayout: (_) async => bytes),
                      );
                    },
                    primary: false,
                  ),
                  if (outstanding > 0) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        onPressed: sendPaymentReminder,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF25D366),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          elevation: 0,
                        ),
                        icon: const Icon(
                          Icons.notifications_active_rounded,
                          size: 18,
                        ),
                        label: const Text(
                          'Send Reminder (WhatsApp / SMS)',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),

              const SizedBox(height: 16),

              // ==================================================
              // 2. TAX, FINAL ACCOUNTS & COMPLIANCE
              // ==================================================

              _actionCategoryCard(
                theme: theme,
                onSurface: onSurface,
                icon: Icons.account_balance_wallet_outlined,
                title: '2. Tax, Final Accounts & Compliance',
                subtitle: 'Final A/c, AIS/26AS, checklists, PDC & engagement letter',
                children: [
                  paymentActionButton(
                    icon: Icons.account_balance_wallet_outlined,
                    title: 'Final Accounts (TB / P&L / B/S PDF)',
                    subtitle: 'Generate Trial Balance, Trading P&L & Balance Sheet',
                    onTap: () {
                      final cid = int.tryParse(
                        '${_customerData['id'] ?? _customerData['customer_id'] ?? ''}',
                      );
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => FinalAccountsScreen(
                            initialCustomerId: cid,
                          ),
                        ),
                      );
                    },
                    primary: false,
                  ),
                  const SizedBox(height: 10),
                  paymentActionButton(
                    icon: Icons.compare_arrows_rounded,
                    title: 'AIS / TIS & Form 26AS Reconciliation',
                    subtitle: 'Match IT Portal AIS/26AS receipts vs client billed totals',
                    onTap: () {
                      final cid = int.tryParse(
                        '${_customerData['id'] ?? _customerData['customer_id'] ?? ''}',
                      );
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => AisReconciliationScreen(
                            initialCustomerId: cid,
                          ),
                        ),
                      );
                    },
                    primary: false,
                  ),
                  const SizedBox(height: 10),
                  paymentActionButton(
                    icon: Icons.fact_check_outlined,
                    title: 'Audit & Filing Checklists',
                    subtitle: 'ITR / 44AB / GST / ROC document readiness tracker',
                    onTap: () {
                      final cid = int.tryParse(
                        '${_customerData['id'] ?? _customerData['customer_id'] ?? ''}',
                      );
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => AuditChecklistScreen(
                            initialCustomerId: cid,
                          ),
                        ),
                      );
                    },
                    primary: false,
                  ),
                  const SizedBox(height: 10),
                  paymentActionButton(
                    icon: Icons.payments_outlined,
                    title: 'Cheques (PDC) & Advance Tax',
                    subtitle: 'Track client post-dated cheques & quarterly tax challans',
                    onTap: () {
                      final cid = int.tryParse(
                        '${_customerData['id'] ?? _customerData['customer_id'] ?? ''}',
                      );
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => AdvanceTaxChequesScreen(
                            initialCustomerId: cid,
                            initialCustomerName:
                                (_customerData['business_name']
                                            ?.toString()
                                            .trim()
                                            .isNotEmpty ==
                                        true
                                    ? _customerData['business_name']
                                    : _customerData['name'])
                                ?.toString(),
                          ),
                        ),
                      );
                    },
                    primary: false,
                  ),
                  const SizedBox(height: 10),
                  paymentActionButton(
                    icon: Icons.description_outlined,
                    title: 'Engagement & Authorization Letter PDF',
                    subtitle: 'Client scope, quoted fee & seal/signature authorization',
                    onTap: () async {
                      String engType = 'ITR, GST & Tax Compliance';
                      final scopeCtrl = TextEditingController(
                        text:
                            'Monthly GSTR-1/3B filings, Annual ITR & Tax Consultation',
                      );
                      final feeCtrl = TextEditingController(text: '12000');
                      bool? ok;
                      double fee = 0.0;
                      String scopeText = '';
                      try {
                        ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => StatefulBuilder(
                            builder: (ctx, setDlg) => AlertDialog(
                              title: const Text('Engagement Letter Details'),
                              content: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    DropdownButtonFormField<String>(
                                      initialValue: engType,
                                      decoration: const InputDecoration(
                                        labelText: 'Engagement Type',
                                      ),
                                      items: const [
                                        'ITR, GST & Tax Compliance',
                                        'Tax Audit u/s 44AB',
                                        'GST Registration & Returns',
                                        'ROC & Company Annual Filing',
                                      ]
                                          .map((e) => DropdownMenuItem(
                                                value: e,
                                                child: Text(e),
                                              ))
                                          .toList(),
                                      onChanged: (v) {
                                        if (v != null) {
                                          setDlg(() => engType = v);
                                        }
                                      },
                                    ),
                                    const SizedBox(height: 8),
                                    TextField(
                                      controller: scopeCtrl,
                                      maxLines: 3,
                                      decoration: const InputDecoration(
                                        labelText: 'Scope Summary',
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    TextField(
                                      controller: feeCtrl,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                      decoration: const InputDecoration(
                                        labelText: 'Quoted Professional Fee (₹)',
                                      ),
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
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('Generate PDF'),
                                ),
                              ],
                            ),
                          ),
                        );
                        fee = double.tryParse(feeCtrl.text.trim()) ?? 0.0;
                        scopeText = scopeCtrl.text.trim();
                      } finally {
                        Future.delayed(const Duration(milliseconds: 350), () {
                          scopeCtrl.dispose();
                          feeCtrl.dispose();
                        });
                      }
                      if (ok != true || !mounted) return;
                      await AppLockGate.runWithoutLock(
                        () => Printing.layoutPdf(
                          name: 'Engagement_Letter_${_customerData['name'] ?? 'Client'}.pdf',
                          onLayout: (_) =>
                              EngagementLetterPdfService.generateEngagementLetterPdf(
                            customer: _customerData,
                            engagementType: engType,
                            fyLabel: FinancialYear.current,
                            scopeSummary: scopeText,
                            quotedFee: fee,
                          ),
                        ),
                      );
                    },
                    primary: false,
                  ),
                ],
              ),

              const SizedBox(height: 16),

              // ==================================================
              // 3. PORTAL VAULT, REGISTERS & SERVICE DESK
              // ==================================================

              _actionCategoryCard(
                theme: theme,
                onSurface: onSurface,
                icon: Icons.folder_shared_outlined,
                title: '3. Portal Vault, Registers & Service Desk',
                subtitle: 'Logins, notices, licenses, physical rack, timer & greetings',
                children: [
                  paymentActionButton(
                    icon: Icons.vpn_key_rounded,
                    title: 'Govt Portal Logins & Tax Notices',
                    subtitle: 'IT/GST portal credentials, DSC PIN & scrutiny notice tracker',
                    onTap: () {
                      final cid = int.tryParse(
                        '${_customerData['id'] ?? _customerData['customer_id'] ?? ''}',
                      );
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PortalLockerNoticesScreen(
                            initialCustomerId: cid,
                            initialCustomerName:
                                (_customerData['business_name']
                                            ?.toString()
                                            .trim()
                                            .isNotEmpty ==
                                        true
                                    ? _customerData['business_name']
                                    : _customerData['name'])
                                ?.toString(),
                          ),
                        ),
                      );
                    },
                    primary: false,
                  ),
                  const SizedBox(height: 10),
                  paymentActionButton(
                    icon: Icons.folder_shared_rounded,
                    title: 'Client Document Vault (PAN / ITR / GST)',
                    subtitle: 'Store & share client certificates, ACKs & challans by FY',
                    onTap: () {
                      final cid = int.tryParse(
                        '${_customerData['id'] ?? _customerData['customer_id'] ?? ''}',
                      );
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ClientVaultScreen(
                            initialCustomerId: cid,
                            initialCustomerName:
                                (_customerData['business_name']
                                            ?.toString()
                                            .trim()
                                            .isNotEmpty ==
                                        true
                                    ? _customerData['business_name']
                                    : _customerData['name'])
                                ?.toString(),
                          ),
                        ),
                      );
                    },
                    primary: false,
                  ),
                  const SizedBox(height: 10),
                  paymentActionButton(
                    icon: Icons.assignment_turned_in_outlined,
                    title: 'Service / Registration Jobs',
                    subtitle: 'Track PAN, GST Reg, Udyam, FSSAI & bill directly',
                    onTap: () {
                      final cid = int.tryParse(
                        '${_customerData['id'] ?? _customerData['customer_id'] ?? ''}',
                      );
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ServiceJobsScreen(
                            initialCustomerId: cid,
                          ),
                        ),
                      );
                    },
                    primary: false,
                  ),
                  const SizedBox(height: 10),
                  paymentActionButton(
                    icon: Icons.folder_special_outlined,
                    title: 'Licenses, Govt Fees & Physical Files',
                    subtitle: 'Renewals, Rule 33 Challan passbook & Rack/DSC register',
                    onTap: () {
                      final cid = int.tryParse(
                        '${_customerData['id'] ?? _customerData['customer_id'] ?? ''}',
                      );
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PracticeRegistersScreen(
                            initialCustomerId: cid,
                          ),
                        ),
                      );
                    },
                    primary: false,
                  ),
                  const SizedBox(height: 10),
                  paymentActionButton(
                    icon: Icons.timer_outlined,
                    title: 'Time Tracker & Billable Hours',
                    subtitle: 'Log hours & convert directly into a client invoice',
                    onTap: () {
                      final cid = int.tryParse(
                        '${_customerData['id'] ?? _customerData['customer_id'] ?? ''}',
                      );
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => TimeTrackerScreen(
                            initialCustomerId: cid,
                          ),
                        ),
                      );
                    },
                    primary: false,
                  ),
                  const SizedBox(height: 10),
                  paymentActionButton(
                    icon: Icons.celebration_rounded,
                    title: 'Festival & Birthday Greetings',
                    subtitle: 'Personalized greeting card with logo for WhatsApp',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => GreetingStudioScreen(
                            initialCustomer: _customerData,
                          ),
                        ),
                      );
                    },
                    primary: false,
                  ),
                ],
              ),

              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.cardColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: theme.dividerColor),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 18,
                      color: onSurface.withValues(alpha: 0.55),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Customer payments are tracked separately. Invoice payment details are not changed.',
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.4,
                          color: onSurface.withValues(alpha: 0.65),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _headerPill(String label, Color color, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDossierAndThresholdCard() {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    final dossier = _dossier!;
    final th = (dossier['threshold'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    final level = (th['level'] ?? 'SAFE').toString().toUpperCase();
    final progress = (th['progress'] as num?)?.toDouble() ?? 0.0;
    final fyTurnover =
        (dossier['fyTaxableTurnover'] as num?)?.toDouble() ?? 0.0;
    final pendingFilings =
        (dossier['pendingFilingsCount'] as num?)?.toInt() ?? 0;
    final openNotices = (dossier['notices'] as List?)?.length ?? 0;

    final levelColor = switch (level) {
      'EXCEEDED' => AppColors.crimson,
      'APPROACHING' => AppColors.amber,
      _ => AppColors.emerald,
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: levelColor.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.trending_up_rounded, color: levelColor, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  (th['headline'] ?? 'GST Turnover Threshold Monitor')
                      .toString(),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: onSurface,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: levelColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  level,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: levelColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              minHeight: 7,
              backgroundColor: onSurface.withValues(alpha: 0.08),
              color: levelColor,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'FY Billed Turnover: ₹${fyTurnover.toStringAsFixed(0)} / Limit: ${th['thresholdLabel'] ?? '₹5 Cr'} • Pending Filings: $pendingFilings • Open Notices: $openNotices',
            style: TextStyle(
              fontSize: 11.5,
              color: onSurface.withValues(alpha: 0.72),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            (th['recommendation'] ?? '').toString(),
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: levelColor,
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.obsidian,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                final bytes = await DossierAndPayslipPdfService
                    .generateClientAnnualDossierPdf(dossier: dossier);
                if (!mounted) return;
                final safeName = (_customerData['name'] ?? 'Client').toString();
                await AppLockGate.runWithoutLock(
                  () => Printing.layoutPdf(
                    name: 'Tax_Health_Dossier_$safeName.pdf',
                    onLayout: (_) async => bytes,
                  ),
                );
              },
              icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
              label: const Text('1-Tap Client Annual Tax Health Dossier PDF'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionCategoryCard({
    required ThemeData theme,
    required Color onSurface,
    required IconData icon,
    required String title,
    required String subtitle,
    required List<Widget> children,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: onSurface.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, color: onSurface),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.bold,
                        color: onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11,
                        color: onSurface.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }
}