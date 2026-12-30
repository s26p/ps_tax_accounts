import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../services/payment_receipt_pdf_service.dart';

class AddPaymentScreen extends StatefulWidget {
  final Map<String, dynamic> customer;

  const AddPaymentScreen({
    super.key,
    required this.customer,
  });

  @override
  State<AddPaymentScreen> createState() => _AddPaymentScreenState();
}

class _AddPaymentScreenState extends State<AddPaymentScreen> {
  static const Color primaryRed = Color(0xFF0F172A);
  static const Color darkBlack = Color(0xFF0F172A);

  final TextEditingController amountController =
      TextEditingController();

  final TextEditingController tdsController =
      TextEditingController();

  final TextEditingController notesController =
      TextEditingController();

  bool openReceiptAfterSave = false;

  DateTime selectedDate = DateTime.now();

  String selectedPaymentMode = 'UPI';
  List<String> availablePaymentModes = [
    'UPI',
    'Cash',
    'Bank Transfer',
    'Card',
    'Cheque',
    'Other',
  ];

  bool isSaving = false;
  bool isLoading = true;
  bool _hasLoadedInitialMode = false;

  double totalInvoiced = 0.0;
  double totalPaid = 0.0;
  double totalTds = 0.0;
  double outstanding = 0.0;
  double advanceCredit = 0.0;
  double creditNotesTotal = 0.0;
  List<Map<String, dynamic>> unpaidInvoices = [];
  int? selectedInvoiceId;

  @override
  void initState() {
    super.initState();
    _loadCustomerSummary();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted && !isSaving) {
      _loadCustomerSummary();
    }
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    amountController.dispose();
    tdsController.dispose();
    notesController.dispose();
    super.dispose();
  }

  // ============================================================
  // LOAD CUSTOMER SUMMARY
  // ============================================================

  Future<void> _loadCustomerSummary() async {
    try {
      final database = DatabaseHelper.instance;

      final customerId = (widget.customer['id'] as num?)?.toInt() ??
          int.tryParse(widget.customer['id']?.toString() ?? '') ??
          0;

      final invoiced =
          await database.getCustomerTotalInvoiced(customerId);

      final paid =
          await database.getCustomerTotalPaid(customerId);

      final tdsTotal =
          await database.getCustomerTotalTds(customerId);

      final netOutstanding =
          await database.getCustomerNetBalance(customerId);

      final crTotal =
          await database.getCustomerTotalCreditNotes(customerId);

      final allInvoices = await database.getCustomerInvoices(customerId);
      final openInvoices = allInvoices.where((inv) {
        final dType =
            (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
        if (dType != 'INVOICE' && dType.isNotEmpty) return false;
        final totalAmt = (inv['total'] as num?)?.toDouble() ?? 0.0;
        final paidAmt = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
        return (totalAmt - paidAmt) > 0.01;
      }).toList();

      final prefs = await SharedPreferences.getInstance();
      final defaultMode = prefs.getString('default_payment_method') ?? 'UPI';
      final upiOn = prefs.getBool('payment_upi_enabled') ?? true;
      final cashOn = prefs.getBool('payment_cash_enabled') ?? true;
      final bankOn = prefs.getBool('payment_bank_enabled') ?? true;
      final cardOn = prefs.getBool('payment_card_enabled') ?? true;

      final enabledModes = <String>[
        if (upiOn) 'UPI',
        if (cashOn) 'Cash',
        if (bankOn) 'Bank Transfer',
        if (cardOn) 'Card',
        'Cheque',
        'Other',
      ];
      if (enabledModes.isEmpty) enabledModes.add('Cash');

      if (!mounted) return;

      setState(() {
        availablePaymentModes = enabledModes;
        if (!_hasLoadedInitialMode ||
            !enabledModes.contains(selectedPaymentMode)) {
          selectedPaymentMode = enabledModes.contains(defaultMode)
              ? defaultMode
              : enabledModes.first;
        }
        _hasLoadedInitialMode = true;
        totalInvoiced = invoiced;
        totalPaid = paid;
        totalTds = tdsTotal;
        outstanding = netOutstanding < 0 ? 0 : netOutstanding;
        advanceCredit = netOutstanding < -0.005 ? -netOutstanding : 0.0;
        creditNotesTotal = crTotal;
        unpaidInvoices = openInvoices;
        if (selectedInvoiceId != null &&
            !openInvoices.any((inv) =>
                ((inv['id'] as num?)?.toInt()) == selectedInvoiceId)) {
          selectedInvoiceId = null;
        }
        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      _showMessage(
        'Unable to load customer payment details.',
        isError: true,
      );
    }
  }

  // ============================================================
  // DATE PICKER
  // ============================================================

  Future<void> _selectDate() async {
    final now = DateTime.now();
    final safeInitial = selectedDate.isAfter(now)
        ? now
        : (selectedDate.isBefore(DateTime(2000))
            ? DateTime(2000)
            : selectedDate);
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: safeInitial,
      firstDate: DateTime(2000),
      lastDate: now,
    );

    if (picked != null && mounted) {
      setState(() {
        selectedDate = picked;
      });
    }
  }

  // ============================================================
  // FORMAT DATE
  // ============================================================

  String _formatDate(DateTime date) {
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    final year = date.year.toString();

    return '$day-$month-$year';
  }

  // ============================================================
  // MONEY FORMAT
  // ============================================================

  String _money(double value) {
    return '₹${value.toStringAsFixed(2)}';
  }

  // ============================================================
  // SAVE PAYMENT
  // ============================================================

  Future<void> _savePayment() async {
    if (isSaving) return;

    final amountText = amountController.text.trim();
    final tdsText = tdsController.text.trim();
    final amount = amountText.isEmpty ? 0.0 : (double.tryParse(amountText) ?? -1.0);
    final tdsAmount = tdsText.isEmpty ? 0.0 : (double.tryParse(tdsText) ?? -1.0);

    if (amount < 0 || tdsAmount < 0 || (amount + tdsAmount) <= 0) {
      _showMessage(
        'Please enter a valid payment or TDS amount greater than zero.',
        isError: true,
      );
      return;
    }
    final totalSettled = amount + tdsAmount;

    final customerId = (widget.customer['id'] as num?)?.toInt() ??
        int.tryParse(widget.customer['id']?.toString() ?? '') ??
        0;
    if (customerId <= 0) {
      _showMessage(
        'Customer record ID is missing.',
        isError: true,
      );
      return;
    }

    double selectedDue = outstanding;
    String? selectedInvoiceNo;
    if (selectedInvoiceId != null) {
      for (final inv in unpaidInvoices) {
        if (((inv['id'] as num?)?.toInt()) == selectedInvoiceId) {
          final t = (inv['total'] as num?)?.toDouble() ?? 0.0;
          final p = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
          selectedDue = (t - p).clamp(0.0, double.infinity);
          selectedInvoiceNo = (inv['invoice_number'] ?? '').toString();
          break;
        }
      }
    }

    final bool isOverpaymentOrAdvance = outstanding <= 0.005 ||
        totalSettled > outstanding + 0.01 ||
        (selectedInvoiceId != null && totalSettled > selectedDue + 0.01);

    if (isOverpaymentOrAdvance) {
      final double excess = selectedInvoiceId != null
          ? (totalSettled - selectedDue).clamp(0.0, double.infinity)
          : (totalSettled - outstanding).clamp(0.0, double.infinity);
      final String detailMsg = outstanding <= 0.005
          ? 'This customer currently has ₹0.00 pending balance.\n\nRecord ${_money(totalSettled)} as Advance Payment / On-Account credit?'
          : (selectedInvoiceId != null && totalSettled > selectedDue + 0.01
              ? 'Total credit ${_money(totalSettled)} exceeds Invoice #$selectedInvoiceNo due (${_money(selectedDue)}) by ${_money(excess)}.\n\nThe excess ${_money(excess)} will be saved as customer Advance Credit.'
              : 'Total credit ${_money(totalSettled)} exceeds total outstanding (${_money(outstanding)}) by ${_money(excess)}.\n\nThe excess ${_money(excess)} will be recorded as customer Advance Credit.');
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Record Advance Payment?'),
          content: Text(detailMsg),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0F172A),
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirm & Save'),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }

    setState(() {
      isSaving = true;
    });

    try {
      final database = DatabaseHelper.instance;

      // ========================================================
      // RECORD PAYMENT & AUTO-SETTLE INVOICES / ADVANCE
      // ========================================================

      final paymentId = await database.recordQuickPayment(
        customerId: customerId,
        amount: amount,
        tdsAmount: tdsAmount,
        paymentMode: selectedPaymentMode,
        notes: notesController.text.trim(),
        paymentDate: selectedDate,
        specificInvoiceId: selectedInvoiceId,
      );

      FirestoreSyncService.instance.triggerBackgroundSync();

      // ========================================================
      // GET UPDATED PAYMENT TOTAL
      // ========================================================

      final updatedPaid =
          await database.getCustomerTotalPaid(customerId);

      final updatedTds =
          await database.getCustomerTotalTds(customerId);

      final updatedOutstanding =
          await database.getCustomerNetBalance(customerId);

      if (!mounted) return;

      setState(() {
        totalPaid = updatedPaid;
        totalTds = updatedTds;
        outstanding =
            updatedOutstanding < 0 ? 0 : updatedOutstanding;
        advanceCredit =
            updatedOutstanding < -0.005 ? -updatedOutstanding : 0.0;
      });

      // ========================================================
      // SUCCESS MESSAGE
      // ========================================================

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Payment saved successfully.',
          ),
          backgroundColor: Colors.green,
          duration: Duration(seconds: 2),
        ),
      );

      if (openReceiptAfterSave && paymentId > 0) {
        await PaymentReceiptPdfService.openOrShareReceipt(
          context,
          paymentId,
          share: false,
        );
      } else {
        // Give SnackBar a moment before returning.
        await Future.delayed(
          const Duration(milliseconds: 500),
        );
      }

      if (!mounted) return;

      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isSaving = false;
      });

      _showMessage(
        'Unable to save payment.',
        isError: true,
      );
    }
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
            isError ? primaryRed : Colors.green,
      ),
    );
  }

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final customerName =
        (widget.customer['business_name'] ??
                widget.customer['name'] ??
                'Customer')
            .toString();

    final mobile =
        (widget.customer['mobile'] ?? '').toString();

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,

      // ========================================================
      // APP BAR
      // ========================================================

      appBar: AppBar(
        backgroundColor: darkBlack,
        foregroundColor: Colors.white,
        elevation: 0,

        title: const Text(
          'Add Payment',
          style: TextStyle(
            fontWeight: FontWeight.bold,
          ),
        ),
      ),

      // ========================================================
      // BODY
      // ========================================================

      body: isLoading
          ? const Center(
              child: CircularProgressIndicator(
                color: primaryRed,
              ),
            )
          : SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  16,
                  18,
                  16,
                  30,
                ),
                child: Column(
                  crossAxisAlignment:
                      CrossAxisAlignment.start,
                  children: [
                    // ==========================================
                    // CUSTOMER CARD
                    // ==========================================

                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF090D16), Color(0xFF0F172A), Color(0xFF1E293B)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: const Color(0xFF334155),
                          width: 1.2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF0F172A).withValues(alpha: 0.2),
                            blurRadius: 14,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 50,
                            height: 50,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.18),
                              ),
                            ),
                            child: const Center(
                              child: Icon(
                                Icons.corporate_fare_rounded,
                                color: Colors.white,
                                size: 25,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Text(
                                      'CLIENT ENTITY',
                                      style: TextStyle(
                                        color: Color(0xFFCBD5E1),
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.0,
                                      ),
                                    ),
                                    const Spacer(),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
                                      ),
                                      child: const Text(
                                        'ACTIVE',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  customerName,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 17,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                if (mobile.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Row(
                                    children: [
                                      const Icon(Icons.phone_rounded, size: 12, color: Colors.white60),
                                      const SizedBox(width: 4),
                                      Text(
                                        mobile,
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 18),

                    // ==========================================
                    // PAYMENT SUMMARY
                    // ==========================================

                    Row(
                      children: [
                        Expanded(
                          child: _summaryCard(
                            title: 'Invoiced',
                            value: _money(totalInvoiced),
                            icon:
                                Icons.receipt_long_rounded,
                            iconColor: Colors.blue,
                          ),
                        ),

                        const SizedBox(width: 10),

                        Expanded(
                          child: _summaryCard(
                            title: 'Paid',
                            value: _money(totalPaid),
                            icon:
                                Icons.check_circle_rounded,
                            iconColor: Colors.green,
                          ),
                        ),

                        const SizedBox(width: 10),

                        Expanded(
                          child: _summaryCard(
                            title: 'Balance',
                            value: _money(outstanding),
                            icon:
                                Icons.pending_actions_rounded,
                            iconColor: primaryRed,
                          ),
                        ),
                      ],
                    ),

                    if (totalTds > 0.005 ||
                        creditNotesTotal > 0.005 ||
                        advanceCredit > 0.005) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (totalTds > 0.005)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0F766E)
                                    .withValues(alpha: isDark ? 0.22 : 0.10),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: const Color(0xFF0F766E)
                                      .withValues(alpha: 0.35),
                                ),
                              ),
                              child: Text(
                                'TDS Credited (26AS): ${_money(totalTds)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? const Color(0xFF5EEAD4)
                                      : const Color(0xFF0F766E),
                                ),
                              ),
                            ),
                          if (creditNotesTotal > 0.005)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF065F46)
                                        .withValues(alpha: 0.28)
                                    : const Color(0xFFECFDF5),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: isDark
                                      ? const Color(0xFF34D399)
                                          .withValues(alpha: 0.4)
                                      : const Color(0xFFA7F3D0),
                                ),
                              ),
                              child: Text(
                                'Credit Notes Applied: ${_money(creditNotesTotal)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? const Color(0xFF6EE7B7)
                                      : const Color(0xFF065F46),
                                ),
                              ),
                            ),
                          if (advanceCredit > 0.005)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF1E40AF)
                                        .withValues(alpha: 0.28)
                                    : const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: isDark
                                      ? const Color(0xFF60A5FA)
                                          .withValues(alpha: 0.4)
                                      : const Color(0xFFBFDBFE),
                                ),
                              ),
                              child: Text(
                                'Advance Credit: ${_money(advanceCredit)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? const Color(0xFF93C5FD)
                                      : const Color(0xFF1E40AF),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],

                    const SizedBox(height: 22),

                    if (unpaidInvoices.isNotEmpty) ...[
                      _sectionLabel('Apply Payment To'),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<int?>(
                        initialValue: selectedInvoiceId,
                        isExpanded: true,
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: theme.cardColor,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 14),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: theme.dividerColor),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: theme.dividerColor),
                          ),
                        ),
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text(
                              'Auto-Settle Oldest Invoices (FIFO)',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ...unpaidInvoices.map((inv) {
                            final invId = (inv['id'] as num).toInt();
                            final invNo =
                                (inv['invoice_number'] ?? '#$invId').toString();
                            final dueAmt =
                                ((inv['total'] as num?)?.toDouble() ?? 0.0) -
                                    ((inv['paid_amount'] as num?)?.toDouble() ??
                                        0.0);
                            return DropdownMenuItem<int?>(
                              value: invId,
                              child: Text(
                                '$invNo • Due ${_money(dueAmt.clamp(0.0, double.infinity))}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }),
                        ],
                        onChanged: isSaving
                            ? null
                            : (val) => setState(() => selectedInvoiceId = val),
                      ),
                      const SizedBox(height: 18),
                    ],

                    // ==========================================
                    // PAYMENT DETAILS TITLE
                    // ==========================================

                    Text(
                      'Payment Details',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),

                    const SizedBox(height: 14),

                    // ==========================================
                    // AMOUNT
                    // ==========================================

                    _sectionLabel('Payment Amount'),

                    const SizedBox(height: 8),

                    TextField(
                      controller: amountController,
                      keyboardType:
                          const TextInputType.numberWithOptions(
                        decimal: true,
                      ),

                      decoration: InputDecoration(
                        prefixIcon: Icon(
                          Icons.currency_rupee_rounded,
                          color: theme.colorScheme.onSurface,
                        ),

                        hintText: 'Enter payment amount',

                        filled: true,
                        fillColor: theme.cardColor,

                        border: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: theme.dividerColor,
                          ),
                        ),

                        enabledBorder:
                            OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: theme.dividerColor,
                          ),
                        ),

                        focusedBorder:
                            OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: theme.colorScheme.primary,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 14),

                    // ==========================================
                    // TDS DEDUCTED (SECTION 194J / 194C)
                    // ==========================================

                    _sectionLabel('TDS Deducted (Optional - Sec 194J/194C)'),

                    const SizedBox(height: 8),

                    TextField(
                      controller: tdsController,
                      keyboardType:
                          const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(
                          Icons.percent_rounded,
                          color: Color(0xFF0F766E),
                        ),
                        hintText: '0.00 (Credited to invoice & 26AS tracker)',
                        filled: true,
                        fillColor: theme.cardColor,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: theme.dividerColor),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: theme.dividerColor),
                        ),
                      ),
                    ),

                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: openReceiptAfterSave,
                      title: const Text(
                        'Open Money Receipt PDF after saving',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      onChanged: (v) =>
                          setState(() => openReceiptAfterSave = v ?? false),
                    ),

                    const SizedBox(height: 18),

                    // ==========================================
                    // DATE
                    // ==========================================

                    _sectionLabel('Payment Date'),

                    const SizedBox(height: 8),

                    InkWell(
                      onTap: _selectDate,

                      borderRadius:
                          BorderRadius.circular(14),

                      child: Container(
                        width: double.infinity,
                        padding:
                            const EdgeInsets.symmetric(
                          horizontal: 15,
                          vertical: 17,
                        ),

                        decoration: BoxDecoration(
                          color: theme.cardColor,
                          borderRadius:
                              BorderRadius.circular(14),
                          border: Border.all(
                            color: theme.dividerColor,
                          ),
                        ),

                        child: Row(
                          children: [
                            Icon(
                              Icons.calendar_month_rounded,
                              color: theme.colorScheme.onSurface,
                              size: 23,
                            ),

                            const SizedBox(width: 12),

                            Expanded(
                              child: Text(
                                _formatDate(
                                  selectedDate,
                                ),
                                style: TextStyle(
                                  fontSize: 15,
                                  color: theme.colorScheme.onSurface,
                                  fontWeight:
                                      FontWeight.w500,
                                ),
                              ),
                            ),

                            const Icon(
                              Icons
                                  .keyboard_arrow_down_rounded,
                              color: Colors.grey,
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 18),

                    // ==========================================
                    // PAYMENT MODE
                    // ==========================================

                    _sectionLabel('Payment Mode'),

                    const SizedBox(height: 8),

                    Container(
                      width: double.infinity,

                      padding:
                          const EdgeInsets.symmetric(
                        horizontal: 15,
                      ),

                      decoration: BoxDecoration(
                        color: theme.cardColor,
                        borderRadius:
                            BorderRadius.circular(14),
                        border: Border.all(
                          color: theme.dividerColor,
                        ),
                      ),

                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: availablePaymentModes.contains(selectedPaymentMode)
                              ? selectedPaymentMode
                              : availablePaymentModes.first,

                          isExpanded: true,

                          icon: const Icon(
                            Icons
                                .keyboard_arrow_down_rounded,
                            color: Colors.grey,
                          ),

                          items: availablePaymentModes
                              .map(
                                (mode) => DropdownMenuItem<String>(
                                  value: mode,
                                  child: Text(mode),
                                ),
                              )
                              .toList(),

                          onChanged: (value) {
                            if (value == null) return;

                            setState(() {
                              selectedPaymentMode =
                                  value;
                            });
                          },
                        ),
                      ),
                    ),

                    const SizedBox(height: 18),

                    // ==========================================
                    // NOTES
                    // ==========================================

                    _sectionLabel(
                      'Notes (Optional)',
                    ),

                    const SizedBox(height: 8),

                    TextField(
                      controller: notesController,

                      maxLines: 4,

                      decoration: InputDecoration(
                        hintText:
                            'Enter payment notes if needed...',

                        filled: true,
                        fillColor: theme.cardColor,

                        alignLabelWithHint: true,

                        prefixIcon: Padding(
                          padding:
                              const EdgeInsets.only(bottom: 60),
                          child: Icon(
                            Icons.notes_rounded,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),

                        border: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: theme.dividerColor,
                          ),
                        ),

                        enabledBorder:
                            OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: theme.dividerColor,
                          ),
                        ),

                        focusedBorder:
                            OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: theme.colorScheme.primary,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 26),

                    // ==========================================
                    // SAVE BUTTON
                    // ==========================================

                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: ElevatedButton.icon(
                        onPressed:
                            isSaving ? null : _savePayment,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0F172A),
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: Colors.grey.shade400,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: const BorderSide(
                              color: Color(0xFF334155),
                              width: 1,
                            ),
                          ),
                          elevation: 4,
                        ),
                        icon: isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(
                                Icons.check_circle_rounded,
                                color: Colors.white,
                              ),
                        label: Text(
                          isSaving
                              ? 'Reconciling Ledger...'
                              : 'Confirm & Save Payment',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 12),

                    // ==========================================
                    // INFORMATION
                    // ==========================================

                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),

                      decoration: BoxDecoration(
                        color: isDark
                            ? theme.cardColor
                            : const Color(0xFFF1F5F9),
                        borderRadius:
                            BorderRadius.circular(13),
                        border: Border.all(
                          color: theme.dividerColor,
                        ),
                      ),

                      child: Row(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,

                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            color: theme.colorScheme.onSurface,
                            size: 20,
                          ),

                          const SizedBox(width: 10),

                          Expanded(
                            child: Text(
                              'Payments automatically settle unpaid invoices oldest-first (FIFO), or apply directly to a chosen invoice. Any excess stays as customer advance credit.',
                              style: TextStyle(
                                fontSize: 12,
                                color: theme.colorScheme.onSurface
                                    .withValues(alpha: 0.72),
                                height: 1.4,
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

  // ============================================================
  // SECTION LABEL
  // ============================================================

  Widget _sectionLabel(String title) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.bold,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );
  }

  // ============================================================
  // SUMMARY CARD
  // ============================================================

  Widget _summaryCard({
    required String title,
    required String value,
    required IconData icon,
    required Color iconColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF090D16), Color(0xFF0F172A), Color(0xFF1E293B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFF334155),
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.18),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              icon,
              color: Colors.white,
              size: 18,
            ),
          ),
          const SizedBox(height: 9),
          Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: Colors.white.withValues(alpha: 0.68),
              letterSpacing: 0.7,
            ),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w900,
                color: Colors.white,
                letterSpacing: -0.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}