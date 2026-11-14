import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../database/database_helper.dart';
import '../services/invoice_pdf_service.dart';
import '../services/payment_reminder_service.dart';
import 'bank_details_screen.dart';

class InvoiceDetailsScreen extends StatefulWidget {
  final Map<String, dynamic> invoice;

  const InvoiceDetailsScreen({
    super.key,
    required this.invoice,
  });

  @override
  State<InvoiceDetailsScreen> createState() =>
      _InvoiceDetailsScreenState();
}

class _InvoiceDetailsScreenState
    extends State<InvoiceDetailsScreen> {
  Map<String, dynamic>? customer;
  Map<String, dynamic>? _updatedInvoice;

  bool isLoadingCustomer = true;
  bool isGeneratingPdf = false;

  @override
  void initState() {
    super.initState();
    loadCustomer();
  }

  // =====================================================
  // RECORD DIRECT PAYMENT
  // =====================================================

  Future<void> _openRecordPaymentDialog(double pendingDue) async {
    final inv = _updatedInvoice ?? widget.invoice;
    final invId = (inv['id'] as num?)?.toInt();
    if (invId == null) return;

    final amountController =
        TextEditingController(text: pendingDue.toStringAsFixed(2));
    final notesController = TextEditingController();
    String paymentMode = 'UPI';
    DateTime paymentDate = DateTime.now();
    bool isSaving = false;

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
                            Icon(Icons.payments_rounded,
                                color: Color(0xFF16A34A)),
                            SizedBox(width: 8),
                            Text(
                              'Record Payment',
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
                    const SizedBox(height: 12),
                    Text(
                      'Invoice #${inv['invoice_number']} • Due: ₹${pendingDue.toStringAsFixed(2)}',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.grey.shade700),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: amountController,
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Payment Amount (₹) *',
                        prefixIcon: Icon(Icons.currency_rupee),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Quick Chips
                    Wrap(
                      spacing: 8,
                      children: [
                        ActionChip(
                          label: Text(
                              'Full Due (₹${pendingDue.toStringAsFixed(0)})'),
                          backgroundColor: Colors.green.shade50,
                          side: BorderSide(color: Colors.green.shade200),
                          onPressed: () => setModalState(() =>
                              amountController.text =
                                  pendingDue.toStringAsFixed(2)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Payment Mode
                    const Text('Payment Mode',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children:
                          ['UPI', 'Cash', 'Bank Transfer', 'Cheque'].map((mode) {
                        final isSel = paymentMode == mode;
                        return ChoiceChip(
                          label: Text(mode),
                          selected: isSel,
                          selectedColor: const Color(0xFF16A34A),
                          labelStyle: TextStyle(
                            color: isSel ? Colors.white : Colors.black87,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                          onSelected: (_) =>
                              setModalState(() => paymentMode = mode),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),

                    TextField(
                      controller: notesController,
                      decoration: const InputDecoration(
                        labelText: 'Notes / Reference (Optional)',
                        hintText: 'e.g. UPI Ref #, Cheque #',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.notes_rounded),
                      ),
                    ),
                    const SizedBox(height: 20),

                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF16A34A),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                        icon: isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    color: Colors.white, strokeWidth: 2))
                            : const Icon(Icons.check_circle_rounded),
                        label: Text(
                          isSaving ? 'Saving...' : 'Confirm Payment',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                        onPressed: isSaving
                            ? null
                            : () async {
                                final amt = double.tryParse(
                                        amountController.text.trim()) ??
                                    0.0;
                                if (amt <= 0) return;

                                setModalState(() => isSaving = true);
                                await DatabaseHelper.instance.recordInvoicePayment(
                                  invoiceId: invId,
                                  amount: amt,
                                  paymentMode: paymentMode,
                                  notes: notesController.text.trim(),
                                  paymentDate: paymentDate,
                                );

                                final refreshed = await DatabaseHelper.instance
                                    .getInvoiceById(invId);
                                if (ctx.mounted) Navigator.pop(ctx);
                                if (!mounted) return;

                                setState(() {
                                  _updatedInvoice = refreshed;
                                });

                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                        'Payment of ₹${amt.toStringAsFixed(2)} recorded successfully'),
                                    backgroundColor: Colors.green,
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

  // =====================================================
  // LOAD CUSTOMER
  // =====================================================

  Future<void> loadCustomer() async {
    final customerId =
        int.tryParse(
              '${widget.invoice['customer_id'] ?? ''}',
            ) ??
            0;

    if (customerId == 0) {
      if (!mounted) return;

      setState(() {
        isLoadingCustomer = false;
      });

      return;
    }

    final data =
        await DatabaseHelper.instance.getCustomerById(
      customerId,
    );

    if (!mounted) return;

    setState(() {
      customer = data;
      isLoadingCustomer = false;
    });
  }

  // =====================================================
  // NUMBER VALUE
  // =====================================================

  double numberValue(dynamic value) {
    if (value == null) {
      return 0;
    }

    if (value is num) {
      return value.toDouble();
    }

    return double.tryParse('$value') ?? 0;
  }

  // =====================================================
  // CREATE PDF
  // =====================================================

  Future<Uint8List> createPdf() async {
    final inv = _updatedInvoice ?? widget.invoice;
    Map<String, dynamic> cust = customer ?? {};
    if (cust.isEmpty) {
      cust = {
        'id': inv['customer_id'],
        'name': inv['customer_name'] ?? inv['name'] ?? '',
        'business_name':
            inv['business_name'] ?? inv['customer_business_name'] ?? '',
        'mobile': inv['customer_mobile'] ?? inv['mobile'] ?? '',
        'email': inv['customer_email'] ?? inv['email'] ?? '',
        'address': inv['customer_address'] ?? inv['address'] ?? '',
        'gstin': inv['gstin'] ?? inv['customer_gstin'] ?? '',
        'pan': inv['pan'] ?? inv['customer_pan'] ?? '',
      };
    }

    return await InvoicePdfService.createPdf(
      inv,
      cust,
    );
  }

  // =====================================================
  // GENERATE PDF
  // =====================================================

  Future<void> generatePdf() async {
    if (isGeneratingPdf) return;

    setState(() {
      isGeneratingPdf = true;
    });

    try {
      final pdf = await createPdf();

      final inv = _updatedInvoice ?? widget.invoice;
      final rawInvNo = (inv['invoice_number'] ?? 'invoice').toString();
      final cleanInvNo = rawInvNo.replaceAll(RegExp(r'[/\\?%*:|"<>]'), '-');
      final custName = (customer?['business_name'] ??
              customer?['name'] ??
              inv['customer_name'] ??
              inv['business_name'] ??
              'Client')
          .toString()
          .trim()
          .replaceAll(RegExp(r'[/\\?%*:|"<>]'), ' ');
      final pdfDocumentName = 'Invoice_${cleanInvNo}_$custName';

      await Printing.layoutPdf(
        onLayout: (format) async => pdf,
        name: pdfDocumentName,
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to generate PDF: $e',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          isGeneratingPdf = false;
        });
      }
    }
  }

  // =====================================================
  // SHARE PDF & WHATSAPP
  // =====================================================

  Future<void> sharePdf() async {
    if (isGeneratingPdf) return;

    setState(() {
      isGeneratingPdf = true;
    });

    try {
      final pdf = await createPdf();

      final inv = _updatedInvoice ?? widget.invoice;
      final rawInvNo = (inv['invoice_number'] ?? 'invoice').toString();
      final cleanInvNo = rawInvNo.replaceAll(RegExp(r'[/\\?%*:|"<>]'), '-');
      final custName = (customer?['business_name'] ??
              customer?['name'] ??
              inv['customer_name'] ??
              inv['business_name'] ??
              'Client')
          .toString()
          .trim()
          .replaceAll(RegExp(r'[/\\?%*:|"<>]'), ' ');
      final total = inv['total']?.toString() ?? '0';
      final clientContact =
          customer?['name'] ?? inv['customer_name'] ?? 'Sir/Madam';

      final shareText =
          'Dear $clientContact,\n\nPlease find attached Invoice #$rawInvNo for ₹$total from PS Tax Consultancy.\nThank you for your business!';

      final fileName = 'Invoice_${cleanInvNo}_$custName.pdf';

      final xFile = XFile.fromData(
        pdf,
        mimeType: 'application/pdf',
        name: fileName,
      );

      await SharePlus.instance.share(
        ShareParams(
          files: [xFile],
          text: shareText,
          subject: 'Invoice #$rawInvNo from PS Tax Consultancy',
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to share PDF: $e',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          isGeneratingPdf = false;
        });
      }
    }
  }

  // =====================================================
  // DETAIL ROW
  // =====================================================

  Widget detailRow(
    String title,
    String value, {
    bool highlight = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        vertical: 6,
      ),
      child: Row(
        crossAxisAlignment:
            CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 125,
            child: Text(
              title,
              style: TextStyle(
                fontWeight:
                    highlight
                        ? FontWeight.bold
                        : FontWeight.w600,
                fontSize:
                    highlight ? 16 : 14,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontWeight:
                    highlight
                        ? FontWeight.bold
                        : FontWeight.normal,
                fontSize:
                    highlight ? 16 : 14,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // =====================================================
  // BUILD
  // =====================================================

  @override
  Widget build(BuildContext context) {
    final invoice = _updatedInvoice ?? widget.invoice;

    // =====================================================
    // BASIC VALUES
    // =====================================================

    final quantity =
        numberValue(invoice['quantity']);

    final rate =
        numberValue(invoice['rate']);

    final gstPercent =
        numberValue(invoice['gst_percent']);

    final subtotal =
        numberValue(invoice['subtotal']);

    // =====================================================
    // GST VALUES
    // =====================================================

    final cgst =
        numberValue(invoice['cgst']);

    final sgst =
        numberValue(invoice['sgst']);

    final igst =
        numberValue(invoice['igst']);

    final gstAmount =
        numberValue(invoice['gst_amount']);

    final total =
        numberValue(invoice['total']);

    final paidAmount =
        numberValue(invoice['paid_amount']);

    // =====================================================
    // GST TYPE
    // =====================================================

    final gstType =
        '${invoice['gst_type'] ?? 'LOCAL'}'
            .toUpperCase();

    // =====================================================
    // GST TYPE CHECK
    // =====================================================

    final isNoGst =
        gstType == 'NO_GST' ||
        gstType == 'NO GST' ||
        gstType == 'WITHOUT GST';

    final isInterState =
        gstType == 'INTER-STATE' ||
        gstType == 'INTERSTATE' ||
        gstType == 'IGST';

    // =====================================================
    // TAX LABEL
    // =====================================================

    final halfGst =
        gstPercent / 2;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Invoice Details',
        ),
        actions: [
          IconButton(
            tooltip: 'Send Payment Reminder',
            icon: const Icon(Icons.notifications_active_outlined),
            onPressed: () {
              final due = (total - paidAmount).clamp(0.0, double.infinity);
              PaymentReminderService.showReminderSheet(
                context,
                customer: customer ?? <String, dynamic>{},
                pendingAmount: due > 0 ? due : total,
                invoiceNumber: (invoice['invoice_number'] ?? '').toString(),
                invoiceDate: (invoice['invoice_date'] ?? '').toString(),
              );
            },
          ),
          IconButton(
            tooltip: 'Office Bank Details & QR',
            icon: const Icon(Icons.account_balance_outlined),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const BankDetailsScreen(),
                ),
              );
            },
          ),
        ],
      ),

      body: isLoadingCustomer
          ? const Center(
              child:
                  CircularProgressIndicator(),
            )
          : SingleChildScrollView(
              padding:
                  const EdgeInsets.all(16),

              child: Column(
                crossAxisAlignment:
                    CrossAxisAlignment.start,

                children: [

                  // =================================================
                  // BUSINESS HEADER
                  // =================================================

                  Card(
                    elevation: 3,

                    child: Padding(
                      padding:
                          const EdgeInsets.all(16),

                      child: Column(
                        children: [

                          const Text(
                            'PS TAX CONSULTANCY',
                            textAlign:
                                TextAlign.center,

                            style: TextStyle(
                              fontSize: 23,
                              fontWeight:
                                  FontWeight.bold,
                            ),
                          ),

                          const SizedBox(
                            height: 8,
                          ),

                          const Text(
                            'VV COMPLEX, UDAIYARPALAYAM MAIN ROAD, SENDURAI',
                            textAlign:
                                TextAlign.center,
                          ),

                          const SizedBox(
                            height: 5,
                          ),

                          const Text(
                            'Mobile: 7339533148 / 7010309360',
                            textAlign:
                                TextAlign.center,
                          ),

                          const SizedBox(
                            height: 5,
                          ),

                          const Text(
                            'Email: pskumarconsultant@gmail.com',
                            textAlign:
                                TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(
                    height: 18,
                  ),

                  // =================================================
                  // CUSTOMER DETAILS
                  // =================================================

                  const Text(
                    'CUSTOMER DETAILS',

                    style: TextStyle(
                      fontSize: 18,
                      fontWeight:
                          FontWeight.bold,
                    ),
                  ),

                  const SizedBox(
                    height: 8,
                  ),

                  Card(
                    child: Padding(
                      padding:
                          const EdgeInsets.all(16),

                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,

                        children: [

                          detailRow(
                            'Name',
                            '${customer?['name'] ?? '-'}',
                          ),

                          detailRow(
                            'Business',
                            '${customer?['business_name'] ?? '-'}',
                          ),

                          detailRow(
                            'Mobile',
                            '${customer?['mobile'] ?? '-'}',
                          ),

                          detailRow(
                            'Email',
                            '${customer?['email'] ?? '-'}',
                          ),

                          detailRow(
                            'Address',
                            '${customer?['address'] ?? '-'}',
                          ),

                          detailRow(
                            'GSTIN',
                            '${customer?['gstin'] ?? '-'}',
                          ),

                          detailRow(
                            'PAN',
                            '${customer?['pan'] ?? '-'}',
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(
                    height: 18,
                  ),

                  // =================================================
                  // INVOICE DETAILS
                  // =================================================

                  const Text(
                    'INVOICE DETAILS',

                    style: TextStyle(
                      fontSize: 18,
                      fontWeight:
                          FontWeight.bold,
                    ),
                  ),

                  const SizedBox(
                    height: 8,
                  ),

                  Card(
                    child: Padding(
                      padding:
                          const EdgeInsets.all(16),

                      child: Column(
                        children: [

                          detailRow(
                            'Invoice No',
                            '${invoice['invoice_number'] ?? '-'}',
                          ),

                          detailRow(
                            'Invoice Date',
                            '${invoice['invoice_date'] ?? '-'}',
                          ),

                          if ((invoice['prepared_by'] ?? '')
                              .toString()
                              .trim()
                              .isNotEmpty)
                            detailRow(
                              'Prepared By',
                              '${invoice['prepared_by']}',
                            ),

                          detailRow(
                            'Service',
                            '${invoice['service'] ?? '-'}',
                          ),

                          detailRow(
                            'Quantity',
                            quantity.toString(),
                          ),

                          detailRow(
                            'Rate',
                            '₹ ${rate.toStringAsFixed(2)}',
                          ),

                          detailRow(
                            'GST Type',
                            isNoGst
                                ? 'WITHOUT GST'
                                : gstType,
                          ),

                          detailRow(
                            'GST Rate',
                            isNoGst
                                ? '0.00%'
                                : '${gstPercent.toStringAsFixed(2)}%',
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(
                    height: 18,
                  ),

                  // =================================================
                  // AMOUNT DETAILS
                  // =================================================

                  const Text(
                    'AMOUNT DETAILS',

                    style: TextStyle(
                      fontSize: 18,
                      fontWeight:
                          FontWeight.bold,
                    ),
                  ),

                  const SizedBox(
                    height: 8,
                  ),

                  Card(
                    elevation: 2,

                    child: Padding(
                      padding:
                          const EdgeInsets.all(16),

                      child: Column(
                        children: [

                          // -----------------------------
                          // SUBTOTAL
                          // -----------------------------

                          detailRow(
                            'Subtotal',
                            '₹ ${subtotal.toStringAsFixed(2)}',
                          ),

                          const SizedBox(
                            height: 4,
                          ),

                          // =================================================
                          // WITHOUT GST
                          // =================================================

                          if (isNoGst) ...[
                            detailRow(
                              'GST',
                              'No GST',
                            ),
                          ]

                          // =================================================
                          // INTER-STATE GST
                          // =================================================

                          else if (isInterState) ...[
                            detailRow(
                              'IGST @ ${gstPercent.toStringAsFixed(2)}%',
                              '₹ ${igst.toStringAsFixed(2)}',
                            ),
                          ]

                          // =================================================
                          // LOCAL GST
                          // =================================================

                          else ...[
                            detailRow(
                              'CGST @ ${halfGst.toStringAsFixed(2)}%',
                              '₹ ${cgst.toStringAsFixed(2)}',
                            ),

                            detailRow(
                              'SGST @ ${halfGst.toStringAsFixed(2)}%',
                              '₹ ${sgst.toStringAsFixed(2)}',
                            ),
                          ],

                          const Divider(
                            height: 25,
                          ),

                          // -----------------------------
                          // TOTAL GST
                          // -----------------------------

                          detailRow(
                            'Total GST',
                            '₹ ${gstAmount.toStringAsFixed(2)}',
                          ),

                          const Divider(
                            height: 25,
                          ),

                          // -----------------------------
                          // GRAND TOTAL
                          // -----------------------------

                          detailRow(
                            'TOTAL',
                            '₹ ${total.toStringAsFixed(2)}',
                            highlight: true,
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(
                    height: 25,
                  ),

                  // =================================================
                  // GENERATE PDF
                  // =================================================

                  SizedBox(
                    width:
                        double.infinity,
                    height: 52,

                    child:
                        ElevatedButton.icon(
                      onPressed:
                          isGeneratingPdf
                              ? null
                              : generatePdf,

                      icon: const Icon(
                        Icons.picture_as_pdf,
                      ),

                      label: Text(
                        isGeneratingPdf
                            ? 'Creating PDF...'
                            : 'Generate PDF',

                        style:
                            const TextStyle(
                          fontSize: 17,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(
                    height: 12,
                  ),

                  // =================================================
                  // SHARE PDF
                  // =================================================

                  SizedBox(
                    width:
                        double.infinity,
                    height: 52,

                    child:
                        ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF25D366),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed:
                          isGeneratingPdf
                              ? null
                              : sharePdf,

                      icon: const Icon(
                        Icons.share_rounded,
                      ),

                      label: Text(
                        isGeneratingPdf
                            ? 'Please wait...'
                            : 'Share Invoice (WhatsApp / Apps)',

                        style:
                            const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),

                  if (paidAmount < total) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF16A34A),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: () => _openRecordPaymentDialog(
                          (total - paidAmount).clamp(0.0, double.infinity),
                        ),
                        icon: const Icon(Icons.payments_rounded),
                        label: const Text(
                          'Record Payment / Mark as Paid',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0288D1),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: () {
                          PaymentReminderService.showReminderSheet(
                            context,
                            customer: customer ?? <String, dynamic>{},
                            pendingAmount: (total - paidAmount)
                                .clamp(0.0, double.infinity),
                            invoiceNumber:
                                (invoice['invoice_number'] ?? '').toString(),
                            invoiceDate:
                                (invoice['invoice_date'] ?? '').toString(),
                          );
                        },
                        icon:
                            const Icon(Icons.notifications_active_rounded),
                        label: const Text(
                          'Send Payment Reminder (WhatsApp / SMS)',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(
                    height: 12,
                  ),

                  // =================================================
                  // BANK DETAILS QUICK ACTION
                  // =================================================

                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF0F172A),
                        side: BorderSide(color: Colors.grey.shade400),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => const BankDetailsScreen(),
                          ),
                        );
                      },
                      icon: const Icon(Icons.account_balance_outlined, size: 20),
                      label: const Text(
                        'Office Bank Details & QR Settings',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),

                  const SizedBox(
                    height: 25,
                  ),

                  // =================================================
                  // FOOTER
                  // =================================================

                  const Center(
                    child: Text(
                       'Thank you for your business',

                      style: TextStyle(
                        fontStyle:
                            FontStyle.italic,
                      ),
                    ),
                  ),

                  const SizedBox(
                    height: 20,
                  ),
                ],
              ),
            ),
    );
  }
}