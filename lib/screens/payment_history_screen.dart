import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../services/payment_receipt_pdf_service.dart';
import '../utils/financial_year.dart';

class PaymentHistoryScreen extends StatefulWidget {
  final Map<String, dynamic> customer;

  const PaymentHistoryScreen({
    super.key,
    required this.customer,
  });

  @override
  State<PaymentHistoryScreen> createState() =>
      _PaymentHistoryScreenState();
}

class _PaymentHistoryScreenState
    extends State<PaymentHistoryScreen> {
  final DatabaseHelper db = DatabaseHelper.instance;

  bool isLoading = true;

  List<Map<String, dynamic>> payments = [];

  double totalInvoiced = 0;
  double totalPaid = 0;
  double totalTds = 0;
  double outstanding = 0;

  int get customerId {
    return int.tryParse(
          '${widget.customer['id'] ?? widget.customer['customer_id'] ?? ''}',
        ) ??
        0;
  }

  String get customerName {
    return (widget.customer['name'] ?? '').toString();
  }

  String get businessName {
    return (widget.customer['business_name'] ?? '').toString();
  }

  String get mobile {
    return (widget.customer['mobile'] ?? '').toString();
  }

  @override
  void initState() {
    super.initState();
    loadPaymentHistory();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted) loadPaymentHistory();
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    super.dispose();
  }

  Future<void> loadPaymentHistory() async {
    if (mounted) {
      setState(() {
        isLoading = true;
      });
    }

    try {
      final results = await Future.wait([
        db.getCustomerPayments(customerId),
        db.getCustomerTotalInvoiced(customerId),
        db.getCustomerTotalPaid(customerId),
        db.getCustomerTotalTds(customerId),
        db.getCustomerNetBalance(customerId),
      ]);

      if (!mounted) return;

      setState(() {
        payments =
            List<Map<String, dynamic>>.from(
          results[0] as List,
        );

        totalInvoiced =
            (results[1] as num).toDouble();

        totalPaid =
            (results[2] as num).toDouble();

        totalTds =
            (results[3] as num).toDouble();

        outstanding =
            (results[4] as num).toDouble();

        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Payment history load failed: $e',
          ),
        ),
      );
    }
  }

  String money(double amount) {
    return '₹ ${amount.toStringAsFixed(2)}';
  }

  String formatDate(dynamic value) {
    if (value == null) {
      return '-';
    }

    final text = value.toString().trim();

    if (text.isEmpty) {
      return '-';
    }

    final date = FinancialYear.parseDate(text);
    if (date == null) return text;
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    final year = date.year.toString();
    return '$day-$month-$year';
  }

  IconData paymentModeIcon(String mode) {
    switch (mode.toUpperCase()) {
      case 'UPI':
        return Icons.phone_android;

      case 'CASH':
        return Icons.payments;

      case 'BANK TRANSFER':
        return Icons.account_balance;

      case 'CHEQUE':
        return Icons.receipt_long;

      default:
        return Icons.currency_rupee;
    }
  }

  Color paymentModeColor(String mode) {
    switch (mode.toUpperCase()) {
      case 'UPI':
        return Colors.deepPurple;

      case 'CASH':
        return Colors.green;

      case 'BANK TRANSFER':
        return Colors.blue;

      case 'CHEQUE':
        return Colors.orange;

      default:
        return Colors.grey;
    }
  }

  Future<void> deletePayment(
    Map<String, dynamic> payment,
  ) async {
    final paymentId =
        (payment['id'] as num?)?.toInt() ??
        int.tryParse('${payment['id'] ?? ''}') ??
        0;
    if (paymentId <= 0) return;

    final canDelete = await db.canActiveStaffDelete();
    if (!canDelete) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Only Administrator / Partner can delete payment records.',
          ),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final amount =
        (payment['amount'] as num?)?.toDouble() ??
        double.tryParse('${payment['amount'] ?? ''}') ??
        0.0;
    final tdsAmt =
        (payment['tds_amount'] as num?)?.toDouble() ??
        double.tryParse('${payment['tds_amount'] ?? ''}') ??
        0.0;
    final amountLine = tdsAmt > 0.005
        ? 'Cash: ${money(amount)} • TDS: ${money(tdsAmt)}'
        : money(amount);

    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text(
            'Delete Payment?',
          ),
          content: Text(
            'Are you sure you want to delete this payment record?\n\n'
            '$amountLine',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(
                  dialogContext,
                  false,
                );
              },
              child: const Text(
                'Cancel',
              ),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(
                  dialogContext,
                  true,
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
                foregroundColor: Colors.white,
              ),
              child: const Text(
                'Delete',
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
      await db.deletePayment(paymentId);
      FirestoreSyncService.instance.triggerBackgroundSync();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Payment deleted successfully.',
          ),
        ),
      );

      await loadPaymentHistory();
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Delete failed: $e',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,

      appBar: AppBar(
        backgroundColor:
            const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        elevation: 0,

        title: const Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,
          children: [
            Text(
              'Payment History',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              'Customer-wise payment records',
              style: TextStyle(
                fontSize: 11,
                color: Colors.white70,
              ),
            ),
          ],
        ),

        actions: [
          IconButton(
            onPressed: loadPaymentHistory,
            icon: const Icon(
              Icons.refresh,
            ),
            tooltip: 'Refresh',
          ),
        ],
      ),

      body: isLoading
          ? const Center(
              child:
                  CircularProgressIndicator(),
            )
          : RefreshIndicator(
              onRefresh: loadPaymentHistory,
              child: ListView(
                physics:
                    const AlwaysScrollableScrollPhysics(),
                padding:
                    const EdgeInsets.all(16),
                children: [
                  _buildCustomerHeader(),

                  const SizedBox(height: 14),

                  _buildSummary(),

                  const SizedBox(height: 20),

                  Row(
                    children: [
                      Icon(
                        Icons.history,
                        size: 21,
                        color: theme.colorScheme.onSurface,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Payment Records',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight:
                                FontWeight.bold,
                          ),
                        ),
                      ),
                      Text(
                        '${payments.length} entries',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.grey,
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 12),

                  if (payments.isEmpty)
                    _buildNoPayments()
                  else
                    ...payments.map(
                      _buildPaymentCard,
                    ),
                ],
              ),
            ),
    );
  }

  Widget _buildCustomerHeader() {
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius:
            BorderRadius.circular(16),
      ),
      child: Padding(
        padding:
            const EdgeInsets.all(18),
        child: Row(
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                color:
                    const Color(0xFF0F172A),
                borderRadius:
                    BorderRadius.circular(14),
              ),
              child: const Icon(
                Icons.person,
                color: Colors.white,
                size: 28,
              ),
            ),

            const SizedBox(width: 14),

            Expanded(
              child: Column(
                crossAxisAlignment:
                    CrossAxisAlignment.start,
                children: [
                  Text(
                    customerName.isEmpty
                        ? 'Customer'
                        : customerName,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight:
                          FontWeight.bold,
                    ),
                  ),

                  if (businessName.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      businessName,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Colors.grey,
                      ),
                    ),
                  ],

                  if (mobile.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      mobile,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.grey,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummary() {
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius:
            BorderRadius.circular(16),
      ),
      child: Padding(
        padding:
            const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,
          children: [
            const Text(
              'Payment Summary',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),

            const SizedBox(height: 14),

            Row(
              children: [
                Expanded(
                  child: _summaryBox(
                    title: 'Invoiced',
                    amount: totalInvoiced,
                    icon:
                        Icons.receipt_long,
                    iconColor:
                        Colors.blue,
                  ),
                ),

                const SizedBox(width: 8),

                Expanded(
                  child: _summaryBox(
                    title: 'Paid',
                    amount: totalPaid,
                    icon:
                        Icons.check_circle,
                    iconColor:
                        Colors.green,
                  ),
                ),

                const SizedBox(width: 8),

                Expanded(
                  child: _summaryBox(
                    title: outstanding < -0.005 ? 'Advance' : 'Balance',
                    amount: outstanding < -0.005
                        ? outstanding.abs()
                        : outstanding,
                    icon:
                        Icons.pending,
                    iconColor:
                        outstanding > 0.005
                            ? Colors.red
                            : Colors.green,
                  ),
                ),
              ],
            ),
            if (totalTds > 0.005) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F766E).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFF0F766E).withValues(alpha: 0.28),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Total TDS Deducted (26AS)',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      money(totalTds),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF0F766E),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _summaryBox({
    required String title,
    required double amount,
    required IconData icon,
    required Color iconColor,
  }) {
    final theme = Theme.of(context);
    return Container(
      padding:
          const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        borderRadius:
            BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Column(
        crossAxisAlignment:
            CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 20,
            color: iconColor,
          ),

          const SizedBox(height: 7),

          Text(
            title,
            style: const TextStyle(
              fontSize: 10,
              color: Colors.grey,
            ),
          ),

          const SizedBox(height: 4),

          FittedBox(
            fit: BoxFit.scaleDown,
            alignment:
                Alignment.centerLeft,
            child: Text(
              money(amount),
              style: const TextStyle(
                fontSize: 13,
                fontWeight:
                    FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPaymentCard(
    Map<String, dynamic> payment,
  ) {
    final amount =
        (payment['amount'] as num?)?.toDouble() ??
        double.tryParse('${payment['amount'] ?? ''}') ??
        0.0;
    final tdsAmt =
        (payment['tds_amount'] as num?)?.toDouble() ??
        double.tryParse('${payment['tds_amount'] ?? ''}') ??
        0.0;
    final paymentId = (payment['id'] as num?)?.toInt() ?? 0;

    final mode =
        (payment['payment_mode'] ??
                'Other')
            .toString();

    final date =
        payment['payment_date'];

    final notes =
        (payment['notes'] ?? '')
            .toString()
            .trim();

    final modeColor =
        paymentModeColor(mode);

    return Card(
      margin:
          const EdgeInsets.only(bottom: 12),
      elevation: 1.5,
      shape: RoundedRectangleBorder(
        borderRadius:
            BorderRadius.circular(15),
      ),
      child: Padding(
        padding:
            const EdgeInsets.all(15),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color:
                        modeColor.withValues(
                      alpha: 0.10,
                    ),
                    borderRadius:
                        BorderRadius.circular(
                      12,
                    ),
                  ),
                  child: Icon(
                    paymentModeIcon(mode),
                    color: modeColor,
                    size: 23,
                  ),
                ),

                const SizedBox(width: 12),

                Expanded(
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      Text(
                        tdsAmt > 0.005
                            ? '${money(amount)} + TDS ${money(tdsAmt)}'
                            : money(amount),
                        style:
                            const TextStyle(
                          fontSize: 17,
                          fontWeight:
                              FontWeight.bold,
                        ),
                      ),

                      const SizedBox(height: 4),

                      Text(
                        formatDate(date),
                        style:
                            const TextStyle(
                          fontSize: 12,
                          color: Colors.grey,
                        ),
                      ),
                    ],
                  ),
                ),

                Container(
                  padding:
                      const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color:
                        modeColor.withValues(
                      alpha: 0.10,
                    ),
                    borderRadius:
                        BorderRadius.circular(
                      20,
                    ),
                  ),
                  child: Text(
                    mode,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight:
                          FontWeight.bold,
                      color: modeColor,
                    ),
                  ),
                ),

                const SizedBox(width: 2),

                PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'receipt' && paymentId > 0) {
                      PaymentReceiptPdfService.openOrShareReceipt(
                        context,
                        paymentId,
                        share: false,
                      );
                    } else if (value == 'share_receipt' && paymentId > 0) {
                      PaymentReceiptPdfService.openOrShareReceipt(
                        context,
                        paymentId,
                        share: true,
                      );
                    } else if (value == 'delete') {
                      deletePayment(
                        payment,
                      );
                    }
                  },
                  itemBuilder: (ctx) {
                    final onSurface = Theme.of(ctx).colorScheme.onSurface;
                    return [
                      PopupMenuItem<String>(
                        value: 'receipt',
                        child: Row(
                          children: [
                            Icon(
                              Icons.receipt_long_rounded,
                              color: onSurface,
                            ),
                            const SizedBox(width: 8),
                            const Text('Money Receipt PDF'),
                          ],
                        ),
                      ),
                      const PopupMenuItem<String>(
                        value: 'share_receipt',
                        child: Row(
                          children: [
                            Icon(
                              Icons.share_rounded,
                              color: Color(0xFF0F766E),
                            ),
                            SizedBox(width: 8),
                            Text('Share Receipt PDF'),
                          ],
                        ),
                      ),
                      const PopupMenuItem<String>(
                        value: 'delete',
                        child: Row(
                          children: [
                            Icon(
                              Icons.delete_outline,
                              color: Colors.red,
                            ),
                            SizedBox(width: 8),
                            Text('Delete'),
                          ],
                        ),
                      ),
                    ];
                  },
                ),
              ],
            ),

            if (notes.isNotEmpty) ...[
              const SizedBox(height: 12),

              Builder(
                builder: (noteCtx) {
                  final noteTheme = Theme.of(noteCtx);
                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: noteTheme.scaffoldBackgroundColor,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: noteTheme.dividerColor),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.notes,
                          size: 17,
                          color: noteTheme.colorScheme.onSurface
                              .withValues(alpha: 0.6),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            notes,
                            style: TextStyle(
                              fontSize: 12,
                              color: noteTheme.colorScheme.onSurface
                                  .withValues(alpha: 0.85),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildNoPayments() {
    return Card(
      child: Padding(
        padding:
            const EdgeInsets.all(35),
        child: Column(
          children: [
            Icon(
              Icons
                  .account_balance_wallet_outlined,
              size: 60,
              color:
                  Colors.grey.shade400,
            ),

            const SizedBox(height: 14),

            const Text(
              'No Payment Records',
              style: TextStyle(
                fontSize: 17,
                fontWeight:
                    FontWeight.bold,
              ),
            ),

            const SizedBox(height: 7),

            const Text(
              'No payment records found for this customer.',
              textAlign:
                  TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey,
              ),
            ),
          ],
        ),
      ),
    );
  }
}