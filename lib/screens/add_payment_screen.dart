import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';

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
  static const Color background = Color(0xFFF8FAFC);

  final TextEditingController amountController =
      TextEditingController();

  final TextEditingController notesController =
      TextEditingController();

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

  double totalInvoiced = 0.0;
  double totalPaid = 0.0;
  double outstanding = 0.0;

  @override
  void initState() {
    super.initState();
    _loadCustomerSummary();
  }

  @override
  void dispose() {
    amountController.dispose();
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

      final netOutstanding =
          await database.getCustomerOutstanding(customerId);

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
        selectedPaymentMode = enabledModes.contains(defaultMode)
            ? defaultMode
            : enabledModes.first;
        totalInvoiced = invoiced;
        totalPaid = paid;
        outstanding = netOutstanding < 0 ? 0 : netOutstanding;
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
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: selectedDate,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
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

    if (amountText.isEmpty) {
      _showMessage(
        'Please enter payment amount.',
        isError: true,
      );
      return;
    }

    final amount = double.tryParse(amountText);

    if (amount == null || amount <= 0) {
      _showMessage(
        'Please enter a valid payment amount.',
        isError: true,
      );
      return;
    }

    if (outstanding <= 0) {
      _showMessage(
        'This customer has no outstanding amount.',
        isError: true,
      );
      return;
    }

    if (amount > outstanding + 0.01) {
      _showMessage(
        'Payment cannot be greater than outstanding amount.',
        isError: true,
      );
      return;
    }

    setState(() {
      isSaving = true;
    });

    try {
      final database = DatabaseHelper.instance;

      final customerId = (widget.customer['id'] as num?)?.toInt() ??
          int.tryParse(widget.customer['id']?.toString() ?? '') ??
          0;

      // ========================================================
      // RECORD PAYMENT & AUTO-SETTLE INVOICES
      // ========================================================

      await database.recordQuickPayment(
        customerId: customerId,
        amount: amount,
        paymentMode: selectedPaymentMode,
        notes: notesController.text.trim(),
        paymentDate: selectedDate,
      );

      FirestoreSyncService.instance.triggerBackgroundSync();

      // ========================================================
      // GET UPDATED PAYMENT TOTAL
      // ========================================================

      final updatedPaid =
          await database.getCustomerTotalPaid(customerId);

      final updatedOutstanding =
          await database.getCustomerOutstanding(customerId);

      if (!mounted) return;

      setState(() {
        totalPaid = updatedPaid;
        outstanding =
            updatedOutstanding < 0 ? 0 : updatedOutstanding;
        isSaving = false;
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

      // Give SnackBar a moment before returning.
      await Future.delayed(
        const Duration(milliseconds: 700),
      );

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
    final customerName =
        (widget.customer['business_name'] ??
                widget.customer['name'] ??
                'Customer')
            .toString();

    final mobile =
        (widget.customer['mobile'] ?? '').toString();

    return Scaffold(
      backgroundColor: background,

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

                    const SizedBox(height: 26),

                    // ==========================================
                    // PAYMENT DETAILS TITLE
                    // ==========================================

                    const Text(
                      'Payment Details',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.bold,
                        color: darkBlack,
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
                        prefixIcon: const Icon(
                          Icons.currency_rupee_rounded,
                          color: Color(0xFF0F172A),
                        ),

                        hintText: 'Enter payment amount',

                        filled: true,
                        fillColor: Colors.white,

                        border: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: Colors.grey.shade300,
                          ),
                        ),

                        enabledBorder:
                            OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: Colors.grey.shade300,
                          ),
                        ),

                        focusedBorder:
                            OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(14),
                          borderSide:
                              const BorderSide(
                            color: Color(0xFF0F172A),
                            width: 1.5,
                          ),
                        ),
                      ),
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
                          color: Colors.white,
                          borderRadius:
                              BorderRadius.circular(14),
                          border: Border.all(
                            color: Colors.grey.shade300,
                          ),
                        ),

                        child: Row(
                          children: [
                            const Icon(
                              Icons.calendar_month_rounded,
                              color: Color(0xFF0F172A),
                              size: 23,
                            ),

                            const SizedBox(width: 12),

                            Expanded(
                              child: Text(
                                _formatDate(
                                  selectedDate,
                                ),
                                style: const TextStyle(
                                  fontSize: 15,
                                  color: darkBlack,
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
                        color: Colors.white,
                        borderRadius:
                            BorderRadius.circular(14),
                        border: Border.all(
                          color: Colors.grey.shade300,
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
                        fillColor: Colors.white,

                        alignLabelWithHint: true,

                        prefixIcon: const Padding(
                          padding:
                              EdgeInsets.only(bottom: 60),
                          child: Icon(
                            Icons.notes_rounded,
                            color: Color(0xFF0F172A),
                          ),
                        ),

                        border: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: Colors.grey.shade300,
                          ),
                        ),

                        enabledBorder:
                            OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: Colors.grey.shade300,
                          ),
                        ),

                        focusedBorder:
                            OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(14),
                          borderSide:
                              const BorderSide(
                            color: Color(0xFF0F172A),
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
                        color: const Color(0xFFF1F5F9),
                        borderRadius:
                            BorderRadius.circular(13),
                        border: Border.all(
                          color: const Color(0xFFE2E8F0),
                        ),
                      ),

                      child: Row(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,

                        children: [
                          const Icon(
                            Icons.info_outline_rounded,
                            color: Color(0xFF0F172A),
                            size: 20,
                          ),

                          const SizedBox(width: 10),

                          Expanded(
                            child: Text(
                              'Payment will be recorded separately for this customer.',
                              style: TextStyle(
                                fontSize: 12,
                                color:
                                    Colors.grey.shade700,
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
      style: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.bold,
        color: darkBlack,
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