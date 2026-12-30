import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../services/invoice_pdf_service.dart';
import '../services/payment_receipt_pdf_service.dart';
import '../services/payment_reminder_service.dart';
import '../widgets/app_lock_gate.dart';
import 'bank_details_screen.dart';
import 'create_invoice_screen.dart';
import 'customer_details_screen.dart';
import 'pdf_invoice_design_settings_screen.dart';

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
  List<Map<String, dynamic>> _invoiceItems = [];

  bool isLoadingCustomer = true;
  bool isGeneratingPdf = false;
  bool _isConverting = false;
  bool _isDuplicating = false;

  InvoicePdfTheme _pdfTheme = InvoicePdfTheme.classic;
  int _pdfAccentArgb = 0xFFB91C1C;
  bool _defaultThermal58mm = false;

  String _bizName = 'PS TAX CONSULTANCY';
  String _bizAddress = 'VV COMPLEX, UDAIYARPALAYAM MAIN ROAD, SENDURAI';
  String _bizMobile = '7339533148 / 7010309360';
  String _bizEmail = 'pskumarconsultant@gmail.com';

  @override
  void initState() {
    super.initState();
    _initCustomerFromInvoice();
    _loadPdfDesignPrefs();
    loadCustomer();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onSyncEvent);
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onSyncEvent);
    super.dispose();
  }

  Future<void> _onSyncEvent() async {
    if (!mounted || isGeneratingPdf) return;
    final currentInv = _updatedInvoice ?? widget.invoice;
    final invId = int.tryParse('${currentInv['id'] ?? ''}');
    if (invId != null && invId > 0) {
      try {
        final fresh = await DatabaseHelper.instance.getInvoiceById(invId);
        if (fresh != null && mounted) {
          setState(() => _updatedInvoice = fresh);
        }
      } catch (_) {}
    }
    await loadCustomer();
  }

  Future<void> _loadPdfDesignPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _pdfTheme = InvoicePdfTheme.fromId(
          prefs.getString(InvoicePdfService.prefThemeKey),
        );
        _pdfAccentArgb =
            prefs.getInt(InvoicePdfService.prefAccentKey) ?? 0xFFB91C1C;
        _defaultThermal58mm =
            prefs.getBool(InvoicePdfService.prefThermal58Key) ?? false;
      });
    } catch (_) {}
  }

  Future<void> _saveQuickPdfTheme({
    InvoicePdfTheme? theme,
    int? accentArgb,
  }) async {
    final nextTheme = theme ?? _pdfTheme;
    final nextAccent = accentArgb ?? _pdfAccentArgb;
    setState(() {
      _pdfTheme = nextTheme;
      _pdfAccentArgb = nextAccent;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(InvoicePdfService.prefThemeKey, nextTheme.id);
      await prefs.setInt(InvoicePdfService.prefAccentKey, nextAccent);
    } catch (_) {}
  }

  Widget _buildQuickThemeBar() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = (isDark && _pdfAccentArgb == 0xFF0F172A)
        ? const Color(0xFF60A5FA)
        : Color(_pdfAccentArgb);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.palette_outlined, size: 17, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Bill PDF Theme & Accent',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const PdfInvoiceDesignSettingsScreen(),
                    ),
                  );
                  await _loadPdfDesignPrefs();
                },
                icon: const Icon(Icons.tune_rounded, size: 14),
                label: const Text(
                  'Design Studio',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: InvoicePdfTheme.values.map((t) {
                final isSel = t == _pdfTheme;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(t.label),
                    selected: isSel,
                    selectedColor: accent.withValues(alpha: 0.16),
                    backgroundColor: theme.scaffoldBackgroundColor,
                    side: BorderSide(
                      color: isSel ? accent : theme.dividerColor,
                    ),
                    labelStyle: TextStyle(
                      fontSize: 11.5,
                      fontWeight: isSel ? FontWeight.w800 : FontWeight.w600,
                      color: isSel
                          ? accent
                          : theme.colorScheme.onSurface.withValues(alpha: 0.8),
                    ),
                    onSelected: (_) => _saveQuickPdfTheme(theme: t),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: InvoicePdfService.accentPresets.map((preset) {
              final c = Color(preset.argb);
              final isSel = _pdfAccentArgb == preset.argb;
              return Tooltip(
                message: preset.name,
                child: InkWell(
                  onTap: () => _saveQuickPdfTheme(accentArgb: preset.argb),
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isSel
                            ? theme.colorScheme.onSurface
                            : theme.dividerColor,
                        width: isSel ? 2.2 : 1.2,
                      ),
                    ),
                    child: isSel
                        ? const Icon(Icons.check, color: Colors.white, size: 14)
                        : null,
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  void _initCustomerFromInvoice() {
    final inv = widget.invoice;
    final name = (inv['person_name'] ?? inv['name'] ?? inv['customer_name'] ?? '').toString().trim();
    final bName = (inv['business_name'] ?? inv['customer_business_name'] ?? '').toString().trim();
    final mobile = (inv['customer_mobile'] ?? inv['mobile'] ?? '').toString().trim();
    final email = (inv['customer_email'] ?? inv['email'] ?? '').toString().trim();
    final address = (inv['customer_address'] ?? inv['address'] ?? '').toString().trim();
    final gstin = (inv['customer_gstin'] ?? inv['gstin'] ?? '').toString().trim();
    final pan = (inv['customer_pan'] ?? inv['pan'] ?? '').toString().trim();

    if (name.isNotEmpty || bName.isNotEmpty || mobile.isNotEmpty || gstin.isNotEmpty) {
      customer = {
        'id': inv['customer_id'],
        'name': name.isNotEmpty ? name : (bName.isNotEmpty ? bName : 'Customer'),
        'business_name': bName,
        'mobile': mobile,
        'email': email,
        'address': address,
        'gstin': gstin,
        'pan': pan,
      };
    }
  }

  // =====================================================
  // RECORD DIRECT PAYMENT
  // =====================================================

  Future<void> _openRecordPaymentDialog(double pendingDue) async {
    final inv = _updatedInvoice ?? widget.invoice;
    final invId = (inv['id'] as num?)?.toInt();
    if (invId == null) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => _RecordPaymentSheet(
        invoiceId: invId,
        invoiceNumber: (inv['invoice_number'] ?? '').toString(),
        pendingDue: pendingDue,
        onPaymentRecorded: (refreshed, amt, paymentId) async {
          if (!mounted) return;
          setState(() {
            if (refreshed != null) {
              _updatedInvoice = refreshed;
            }
          });
          await loadCustomer();
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Payment of ₹${amt.toStringAsFixed(2)} recorded successfully',
              ),
              backgroundColor: Colors.green,
              action: paymentId > 0
                  ? SnackBarAction(
                      label: 'Receipt PDF',
                      textColor: Colors.white,
                      onPressed: () {
                        PaymentReceiptPdfService.openOrShareReceipt(
                          context,
                          paymentId,
                          share: false,
                        );
                      },
                    )
                  : null,
            ),
          );
        },
      ),
    );
  }

  // =====================================================
  // LOAD CUSTOMER
  // =====================================================

  Future<void> loadCustomer() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final bn = (prefs.getString('business_name') ?? '').trim();
      final ba = (prefs.getString('business_address') ?? '').trim();
      final bm = (prefs.getString('business_mobile') ??
              prefs.getString('business_phone') ??
              '')
          .trim();
      final be = (prefs.getString('business_email') ?? '').trim();
      if (mounted) {
        if (bn.isNotEmpty) _bizName = bn.toUpperCase();
        if (ba.isNotEmpty) _bizAddress = ba;
        if (bm.isNotEmpty) _bizMobile = bm;
        if (be.isNotEmpty) _bizEmail = be;
      }
    } catch (_) {}

    final currentInv = _updatedInvoice ?? widget.invoice;
    final invId = int.tryParse('${currentInv['id'] ?? ''}');
    if (invId != null && invId > 0) {
      try {
        final loadedItems = await DatabaseHelper.instance.getInvoiceItems(invId);
        if (mounted) {
          setState(() {
            _invoiceItems = loadedItems;
          });
        }
      } catch (_) {}
    }

    final customerId =
        int.tryParse(
              '${currentInv['customer_id'] ?? ''}',
            ) ??
            0;

    if (customerId > 0) {
      try {
        final data =
            await DatabaseHelper.instance.getCustomerById(customerId);
        if (data != null && mounted) {
          setState(() {
            customer = data;
            isLoadingCustomer = false;
          });
          return;
        }
      } catch (e) {
        debugPrint('Error loading customer by id: $e');
      }
    }

    if (customer == null) {
      _initCustomerFromInvoice();
    }

    if (mounted) {
      setState(() {
        isLoadingCustomer = false;
      });
    }
  }

  String _getCustomerValue(
    String key,
    List<String> fallbackKeys, {
    String emptyFallback = '',
  }) {
    if (customer != null && customer![key] != null) {
      final val = customer![key].toString().trim();
      if (val.isNotEmpty && val != '-') return val;
    }
    final inv = _updatedInvoice ?? widget.invoice;
    for (final k in fallbackKeys) {
      if (inv[k] != null) {
        final val = inv[k].toString().trim();
        if (val.isNotEmpty && val != '-') return val;
      }
    }
    return emptyFallback;
  }

  String _getCustomerField(String key, List<String> fallbackKeys) {
    return _getCustomerValue(key, fallbackKeys, emptyFallback: '-');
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
    final cust = _resolvedCustomerMap(inv);

    return await InvoicePdfService.createPdf(
      inv,
      cust,
      themeOverride: _pdfTheme,
      accentColorOverride: _pdfAccentArgb,
    );
  }

  // =====================================================
  // GENERATE PDF
  // =====================================================

  Future<void> generatePdf({bool thermal = false, bool width58mm = false}) async {
    if (isGeneratingPdf) return;

    setState(() {
      isGeneratingPdf = true;
    });

    try {
      final inv = _updatedInvoice ?? widget.invoice;
      final cust = _resolvedCustomerMap(inv);
      final pdf = thermal
          ? await InvoicePdfService.createThermalReceiptPdf(
              inv,
              cust,
              width58mm: width58mm,
            )
          : await createPdf();

      final rawInvNo = (inv['invoice_number'] ?? 'invoice').toString().trim();
      final cleanInvNo = rawInvNo.replaceAll(RegExp(r'[/\\?%*:|"<>]'), '-');
      final cleanInv = cleanInvNo.isNotEmpty ? cleanInvNo : '0001';
      final pdfDocumentName = thermal
          ? 'PS_TAX_POS_${width58mm ? '58mm' : '80mm'} - $cleanInv'
          : 'PS_TAX_CONSULTANCY - INVOICE NO - $cleanInv';

      await AppLockGate.runWithoutLock(
        () => Printing.layoutPdf(
          onLayout: (format) async => pdf,
          name: pdfDocumentName,
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to generate PDF: $e',
          ),
          backgroundColor: Colors.red,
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

  Map<String, dynamic> _resolvedCustomerMap(Map<String, dynamic> inv) {
    return {
      ...?customer,
      'id': customer?['id'] ?? inv['customer_id'],
      'name': _getCustomerValue('name', ['person_name', 'customer_name', 'name']),
      'business_name': _getCustomerValue(
          'business_name', ['business_name', 'customer_business_name']),
      'mobile': _getCustomerValue('mobile', ['customer_mobile', 'mobile']),
      'email': _getCustomerValue('email', ['customer_email', 'email']),
      'address': _getCustomerValue('address', ['customer_address', 'address']),
      'gstin': _getCustomerValue('gstin', ['customer_gstin', 'gstin']),
      'pan': _getCustomerValue('pan', ['customer_pan', 'pan']),
    };
  }

  Future<void> _convertQuotationToTaxInvoice() async {
    if (_isConverting) return;
    final inv = _updatedInvoice ?? widget.invoice;
    final id = (inv['id'] as num?)?.toInt();
    if (id == null) return;
    setState(() => _isConverting = true);
    try {
      final newId = await DatabaseHelper.instance.convertQuotationToInvoice(id);
      FirestoreSyncService.instance.triggerBackgroundSync();
      final newInv = await DatabaseHelper.instance.getInvoiceById(newId);
      if (!mounted || newInv == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Converted cleanly to Tax Invoice ${newInv['invoice_number']}!'),
          backgroundColor: Colors.green,
        ),
      );
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => InvoiceDetailsScreen(invoice: newInv)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Convert failed: $e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _isConverting = false);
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
      final docType =
          (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
      final String docLabel;
      final String docTag;
      switch (docType) {
        case 'QUOTATION':
          docLabel = 'Quotation';
          docTag = 'QUOTATION NO';
          break;
        case 'PROFORMA':
          docLabel = 'Proforma Invoice';
          docTag = 'PROFORMA NO';
          break;
        case 'CREDIT_NOTE':
          docLabel = 'Credit Note';
          docTag = 'CREDIT NOTE NO';
          break;
        default:
          docLabel = 'Invoice';
          docTag = 'INVOICE NO';
      }
      final rawInvNo = (inv['invoice_number'] ?? 'invoice').toString().trim();
      final cleanInvNo = rawInvNo.replaceAll(RegExp(r'[/\\?%*:|"<>]'), '-');
      final cleanInv = cleanInvNo.isNotEmpty ? cleanInvNo : '0001';
      final totalStr = numberValue(inv['total']).toStringAsFixed(2);
      final clientContact = _getCustomerValue(
          'name', ['person_name', 'customer_name', 'name']);
      final resolvedContact =
          clientContact.isNotEmpty ? clientContact : 'Sir/Madam';

      final shareText =
          'Dear $resolvedContact,\n\nPlease find attached $docLabel #$rawInvNo for ₹$totalStr from $_bizName.\nThank you for your business!';

      final fileName = 'PS_TAX_CONSULTANCY - $docTag - $cleanInv.pdf';

      late final XFile xFile;
      if (kIsWeb) {
        xFile = XFile.fromData(
          pdf,
          mimeType: 'application/pdf',
          name: fileName,
        );
      } else {
        // Write physical file to temporary directory so Android and WhatsApp preserve the exact filename.
        final tempDir = await getTemporaryDirectory();
        final file =
            File('${tempDir.path}${Platform.pathSeparator}$fileName');
        await file.writeAsBytes(pdf, flush: true);

        xFile = XFile(
          file.path,
          mimeType: 'application/pdf',
          name: fileName,
        );
      }

      try {
        final result = await AppLockGate.runWithoutLock(
          () => SharePlus.instance.share(
            ShareParams(
              files: [xFile],
              text: shareText,
              subject: 'PS_TAX_CONSULTANCY - $docTag: $rawInvNo',
            ),
          ),
        );
        if (result.status == ShareResultStatus.unavailable &&
            (kIsWeb || !Platform.isWindows) &&
            mounted) {
          await AppLockGate.runWithoutLock(
            () => Printing.sharePdf(bytes: pdf, filename: fileName),
          );
        }
      } on UnimplementedError {
        await AppLockGate.runWithoutLock(
          () => Printing.sharePdf(bytes: pdf, filename: fileName),
        );
      } on MissingPluginException {
        await AppLockGate.runWithoutLock(
          () => Printing.sharePdf(bytes: pdf, filename: fileName),
        );
      } on PlatformException {
        await AppLockGate.runWithoutLock(
          () => Printing.sharePdf(bytes: pdf, filename: fileName),
        );
      }
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to share PDF: $e',
          ),
          backgroundColor: Colors.red,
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

    final discountAmount =
        numberValue(invoice['discount_amount']);

    final discountPercent =
        numberValue(invoice['discount_percent']);

    final roundOff =
        numberValue(invoice['round_off']);

    final govtFeeReimbursement =
        numberValue(invoice['govt_fee_reimbursement']);

    final paidAmount =
        numberValue(invoice['paid_amount']);

    final status =
        (invoice['payment_status'] ?? 'PENDING').toString().trim().toUpperCase();

    final docType =
        (invoice['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
    final bool isRealInvoice = docType.isEmpty || docType == 'INVOICE';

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
        gstType == 'WITHOUT_GST' ||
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
        title: Text(
          docType == 'QUOTATION'
              ? 'Quotation Details'
              : (docType == 'PROFORMA'
                  ? 'Proforma Invoice Details'
                  : (docType == 'CREDIT_NOTE'
                      ? 'Credit Note Details'
                      : 'Invoice Details')),
        ),
        actions: [
          IconButton(
            tooltip: 'Duplicate / Clone Bill',
            icon: const Icon(Icons.copy_all_rounded),
            onPressed: _isDuplicating
                ? null
                : () async {
                    final currentInv = _updatedInvoice ?? widget.invoice;
                    final invId = int.tryParse('${currentInv['id'] ?? ''}');
                    if (invId == null) return;
                    setState(() => _isDuplicating = true);
                    try {
                      final clonedId =
                          await DatabaseHelper.instance.duplicateInvoice(invId);
                      FirestoreSyncService.instance.triggerBackgroundSync();
                      final fresh = await DatabaseHelper.instance
                          .getInvoiceById(clonedId);
                      if (!context.mounted) return;
                      if (fresh != null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                                'Cloned as ${fresh['invoice_number']}! Opening copy...'),
                            backgroundColor: const Color(0xFF0F172A),
                          ),
                        );
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                InvoiceDetailsScreen(invoice: fresh),
                          ),
                        );
                      }
                    } catch (e) {
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Duplicate failed: $e')),
                      );
                    } finally {
                      if (mounted) setState(() => _isDuplicating = false);
                    }
                  },
          ),
          IconButton(
            tooltip: 'Edit Invoice',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              final currentInv = _updatedInvoice ?? widget.invoice;
              final custPayload = _resolvedCustomerMap(currentInv);

              final updated = await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (context) => CreateInvoiceScreen(
                    customer: custPayload,
                    invoice: currentInv,
                  ),
                ),
              );

              if (updated == true && mounted) {
                final invId = int.tryParse('${currentInv['id'] ?? ''}');
                if (invId != null) {
                  final fresh = await DatabaseHelper.instance.getInvoiceById(invId);
                  if (fresh != null && mounted) {
                    setState(() {
                      _updatedInvoice = fresh;
                    });
                    await loadCustomer();
                  }
                }
              }
            },
          ),
          if (isRealInvoice &&
              status != 'PAID' &&
              (total - paidAmount) > 0.01)
            IconButton(
              tooltip: 'Send Payment Reminder',
              icon: const Icon(Icons.notifications_active_outlined),
              onPressed: () {
                final due = (total - paidAmount).clamp(0.0, double.infinity);
                PaymentReminderService.showReminderSheet(
                  context,
                  customer: _resolvedCustomerMap(invoice),
                  pendingAmount: due,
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

                  if (docType == 'QUOTATION' || docType == 'PROFORMA') ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Theme.of(context).brightness == Brightness.dark
                            ? const Color(0xFF78350F).withValues(alpha: 0.24)
                            : const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: Theme.of(context).brightness == Brightness.dark
                              ? const Color(0xFFD97706).withValues(alpha: 0.45)
                              : const Color(0xFFFDE68A),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.request_quote_rounded,
                            color: Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFFFBBF24)
                                : const Color(0xFFB45309),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '$docType VOUCHER',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12.5,
                                    color: Theme.of(context).brightness ==
                                            Brightness.dark
                                        ? const Color(0xFFFDE68A)
                                        : const Color(0xFF92400E),
                                  ),
                                ),
                                Text(
                                  'Convert to official GST Tax Invoice with 1 tap.',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Theme.of(context).brightness ==
                                            Brightness.dark
                                        ? const Color(0xFFFBBF24)
                                        : const Color(0xFFB45309),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? const Color(0xFF1E3A8A)
                                  : const Color(0xFF0F172A),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            ),
                            onPressed: _isConverting
                                ? null
                                : _convertQuotationToTaxInvoice,
                            child: Text(
                              _isConverting ? 'Converting...' : 'Convert',
                              style: const TextStyle(
                                  fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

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
                          Text(
                            _bizName,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 23,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _bizAddress,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 5),
                          Text(
                            'Mobile: $_bizMobile',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 5),
                          Text(
                            'Email: $_bizEmail',
                            textAlign: TextAlign.center,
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
                            _getCustomerField('name', [
                              'person_name',
                              'customer_name',
                              'name',
                            ]),
                          ),

                          detailRow(
                            'Business',
                            _getCustomerField('business_name', [
                              'business_name',
                              'customer_business_name',
                            ]),
                          ),

                          detailRow(
                            'Mobile',
                            _getCustomerField('mobile', [
                              'customer_mobile',
                              'mobile',
                              'phone',
                            ]),
                          ),

                          detailRow(
                            'Email',
                            _getCustomerField('email', [
                              'customer_email',
                              'email',
                            ]),
                          ),

                          detailRow(
                            'Address',
                            _getCustomerField('address', [
                              'customer_address',
                              'address',
                            ]),
                          ),

                          detailRow(
                            'GSTIN',
                            _getCustomerField('gstin', [
                              'customer_gstin',
                              'gstin',
                            ]),
                          ),

                          detailRow(
                            'PAN',
                            _getCustomerField('pan', [
                              'customer_pan',
                              'pan',
                            ]),
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              style: TextButton.styleFrom(
                                foregroundColor:
                                    Theme.of(context).colorScheme.onSurface,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              ),
                              icon: const Icon(Icons.person_search_rounded, size: 16),
                              label: const Text('View Customer Profile', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                              onPressed: () async {
                                final currentInv = _updatedInvoice ?? widget.invoice;
                                final custPayload = customer ?? <String, dynamic>{
                                  'id': currentInv['customer_id'],
                                  'name': _getCustomerField('name', ['person_name', 'customer_name', 'name']),
                                  'business_name': _getCustomerField('business_name', ['business_name', 'customer_business_name']),
                                  'mobile': _getCustomerField('mobile', ['customer_mobile', 'mobile']),
                                  'email': _getCustomerField('email', ['customer_email', 'email']),
                                  'address': _getCustomerField('address', ['customer_address', 'address']),
                                  'gstin': _getCustomerField('gstin', ['customer_gstin', 'gstin']),
                                  'pan': _getCustomerField('pan', ['customer_pan', 'pan']),
                                };
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => CustomerDetailsScreen(customer: custPayload),
                                  ),
                                );
                                if (!mounted) return;
                                final invId = int.tryParse('${currentInv['id'] ?? ''}');
                                if (invId != null) {
                                  final fresh = await DatabaseHelper.instance.getInvoiceById(invId);
                                  if (fresh != null && mounted) {
                                    setState(() => _updatedInvoice = fresh);
                                  }
                                }
                                if (mounted) await loadCustomer();
                              },
                            ),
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

                          if (_invoiceItems.isNotEmpty) ...[
                            detailRow(
                              'Items Count',
                              '${_invoiceItems.length} item${_invoiceItems.length == 1 ? '' : 's'}',
                            ),
                            const Divider(height: 16),
                            for (final item in _invoiceItems)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        () {
                                          final q = numberValue(item['quantity']);
                                          final qLabel = q == q.roundToDouble()
                                              ? q.toStringAsFixed(0)
                                              : q.toStringAsFixed(2);
                                          return '${(item['service'] ?? item['description'] ?? 'Service')} '
                                              '(x$qLabel @ ₹${numberValue(item['rate']).toStringAsFixed(2)})';
                                        }(),
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      () {
                                        final sub = numberValue(item['subtotal']);
                                        final amt = sub > 0
                                            ? sub
                                            : numberValue(item['total']);
                                        return '₹ ${amt.toStringAsFixed(2)}';
                                      }(),
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            const Divider(height: 16),
                          ] else ...[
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
                          ],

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

                          if (discountAmount > 0.001)
                            detailRow(
                              discountPercent > 0
                                  ? 'Discount (${discountPercent.toStringAsFixed(1)}%)'
                                  : 'Discount',
                              '- ₹ ${discountAmount.toStringAsFixed(2)}',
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

                          if (govtFeeReimbursement > 0.001)
                            detailRow(
                              'Govt Fee (Non-GST u/r 33)',
                              '₹ ${govtFeeReimbursement.toStringAsFixed(2)}',
                            ),

                          if (roundOff.abs() > 0.001)
                            detailRow(
                              'Round Off',
                              '${roundOff >= 0 ? '+' : '-'} ₹ ${roundOff.abs().toStringAsFixed(2)}',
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
                    height: 18,
                  ),

                  _buildQuickThemeBar(),

                  const SizedBox(
                    height: 14,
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
                              : () => generatePdf(thermal: false),

                      icon: const Icon(
                        Icons.picture_as_pdf,
                      ),

                      label: Text(
                        isGeneratingPdf
                            ? 'Creating PDF...'
                            : 'Generate A4 Tax Invoice PDF',

                        style:
                            const TextStyle(
                          fontSize: 16,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 10),

                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 46,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: !_defaultThermal58mm
                                  ? ((Theme.of(context).brightness ==
                                              Brightness.dark &&
                                          _pdfAccentArgb == 0xFF0F172A)
                                      ? const Color(0xFF60A5FA)
                                      : Color(_pdfAccentArgb))
                                  : Theme.of(context).colorScheme.onSurface,
                              backgroundColor: !_defaultThermal58mm
                                  ? ((Theme.of(context).brightness ==
                                              Brightness.dark &&
                                          _pdfAccentArgb == 0xFF0F172A)
                                      ? const Color(0xFF60A5FA)
                                      : Color(_pdfAccentArgb))
                                      .withValues(alpha: 0.08)
                                  : null,
                              side: BorderSide(
                                color: !_defaultThermal58mm
                                    ? ((Theme.of(context).brightness ==
                                                Brightness.dark &&
                                            _pdfAccentArgb == 0xFF0F172A)
                                        ? const Color(0xFF60A5FA)
                                        : Color(_pdfAccentArgb))
                                    : Theme.of(context).dividerColor,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: isGeneratingPdf
                                ? null
                                : () => generatePdf(thermal: true, width58mm: false),
                            icon: const Icon(Icons.receipt_long_rounded, size: 17),
                            label: Text(
                              !_defaultThermal58mm ? 'POS 80mm ★' : 'POS 80mm',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: 46,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _defaultThermal58mm
                                  ? ((Theme.of(context).brightness ==
                                              Brightness.dark &&
                                          _pdfAccentArgb == 0xFF0F172A)
                                      ? const Color(0xFF60A5FA)
                                      : Color(_pdfAccentArgb))
                                  : Theme.of(context).colorScheme.onSurface,
                              backgroundColor: _defaultThermal58mm
                                  ? ((Theme.of(context).brightness ==
                                              Brightness.dark &&
                                          _pdfAccentArgb == 0xFF0F172A)
                                      ? const Color(0xFF60A5FA)
                                      : Color(_pdfAccentArgb))
                                      .withValues(alpha: 0.08)
                                  : null,
                              side: BorderSide(
                                color: _defaultThermal58mm
                                    ? ((Theme.of(context).brightness ==
                                                Brightness.dark &&
                                            _pdfAccentArgb == 0xFF0F172A)
                                        ? const Color(0xFF60A5FA)
                                        : Color(_pdfAccentArgb))
                                    : Theme.of(context).dividerColor,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: isGeneratingPdf
                                ? null
                                : () => generatePdf(thermal: true, width58mm: true),
                            icon: const Icon(Icons.print_outlined, size: 17),
                            label: Text(
                              _defaultThermal58mm ? 'POS 58mm ★' : 'POS 58mm',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                            ),
                          ),
                        ),
                      ),
                    ],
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

                  if (isRealInvoice &&
                      status != 'PAID' &&
                      (total - paidAmount) > 0.001) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Theme.of(context).brightness ==
                                  Brightness.dark
                              ? const Color(0xFF1E3A8A)
                              : const Color(0xFF0F172A),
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
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor:
                              Theme.of(context).colorScheme.onSurface,
                          side: BorderSide(
                            color: Theme.of(context).dividerColor,
                            width: 1.3,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: () {
                          PaymentReminderService.showReminderSheet(
                            context,
                            customer: _resolvedCustomerMap(invoice),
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
                        foregroundColor:
                            Theme.of(context).colorScheme.onSurface,
                        side: BorderSide(color: Theme.of(context).dividerColor),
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

class _RecordPaymentSheet extends StatefulWidget {
  final int invoiceId;
  final String invoiceNumber;
  final double pendingDue;
  final Future<void> Function(
    Map<String, dynamic>? refreshedInvoice,
    double amount,
    int paymentId,
  ) onPaymentRecorded;

  const _RecordPaymentSheet({
    required this.invoiceId,
    required this.invoiceNumber,
    required this.pendingDue,
    required this.onPaymentRecorded,
  });

  @override
  State<_RecordPaymentSheet> createState() => _RecordPaymentSheetState();
}

class _RecordPaymentSheetState extends State<_RecordPaymentSheet> {
  late final TextEditingController _amountController;
  final TextEditingController _tdsController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();
  List<String> _modes = ['UPI', 'Cash', 'Bank Transfer', 'Card', 'Cheque', 'Other'];
  String _paymentMode = 'UPI';
  DateTime _paymentDate = DateTime.now();
  bool _isSaving = false;
  String? _modalError;

  @override
  void initState() {
    super.initState();
    _amountController =
        TextEditingController(text: widget.pendingDue.toStringAsFixed(2));
    _loadPaymentModes();
  }

  Future<void> _loadPaymentModes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final defMode = prefs.getString('default_payment_method') ?? 'UPI';
      final upiOn = prefs.getBool('payment_upi_enabled') ?? true;
      final cashOn = prefs.getBool('payment_cash_enabled') ?? true;
      final bankOn = prefs.getBool('payment_bank_enabled') ?? true;
      final cardOn = prefs.getBool('payment_card_enabled') ?? true;
      final enabled = <String>[
        if (upiOn) 'UPI',
        if (cashOn) 'Cash',
        if (bankOn) 'Bank Transfer',
        if (cardOn) 'Card',
        'Cheque',
        'Other',
      ];
      if (enabled.isEmpty) enabled.add('Cash');
      if (!mounted) return;
      setState(() {
        _modes = enabled;
        _paymentMode = enabled.contains(defMode) ? defMode : enabled.first;
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _amountController.dispose();
    _tdsController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final initial = _paymentDate.isAfter(now)
        ? now
        : (_paymentDate.isBefore(DateTime(2000)) ? DateTime(2000) : _paymentDate);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: now,
    );
    if (picked != null && mounted) {
      setState(() => _paymentDate = picked);
    }
  }

  Future<void> _submit() async {
    final amt = _amountController.text.trim().isEmpty
        ? 0.0
        : (double.tryParse(_amountController.text.trim()) ?? -1.0);
    final tds = _tdsController.text.trim().isEmpty
        ? 0.0
        : (double.tryParse(_tdsController.text.trim()) ?? -1.0);
    final totalSettled = amt + tds;
    if (amt < 0 || tds < 0 || totalSettled <= 0) {
      setState(
        () => _modalError = 'Enter a valid payment or TDS amount greater than ₹0.',
      );
      return;
    }
    if (totalSettled > widget.pendingDue + 0.01) {
      setState(
        () => _modalError =
            'Total (Cash + TDS) cannot exceed pending due of ₹${widget.pendingDue.toStringAsFixed(2)}.',
      );
      return;
    }

    setState(() {
      _isSaving = true;
      _modalError = null;
    });
    try {
      final pid = await DatabaseHelper.instance.recordInvoicePayment(
        invoiceId: widget.invoiceId,
        amount: amt,
        tdsAmount: tds,
        paymentMode: _paymentMode,
        notes: _notesController.text.trim(),
        paymentDate: _paymentDate,
      );
      FirestoreSyncService.instance.triggerBackgroundSync();

      final refreshed =
          await DatabaseHelper.instance.getInvoiceById(widget.invoiceId);
      if (!mounted) return;
      Navigator.pop(context);
      await widget.onPaymentRecorded(refreshed, totalSettled, pid);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _modalError = 'Unable to record payment: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _paymentDate;
    final dateLabel =
        '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.payments_rounded,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      'Record Payment',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: _isSaving ? null : () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Invoice #${widget.invoiceNumber} • Due: ₹${widget.pendingDue.toStringAsFixed(2)}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Theme.of(context)
                    .colorScheme
                    .onSurface
                    .withValues(alpha: 0.72),
              ),
            ),
            if (_modalError != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Text(
                  _modalError!,
                  style: const TextStyle(
                    color: Color(0xFFB91C1C),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            TextField(
              controller: _amountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Cash / Bank Amount (₹) *',
                prefixIcon: Icon(Icons.currency_rupee),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _tdsController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'TDS Deducted (₹, Optional - Sec 194J/C)',
                prefixIcon: Icon(Icons.percent_rounded),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionChip(
                  label: Text(
                    'Full Due (₹${widget.pendingDue.toStringAsFixed(0)})',
                  ),
                  backgroundColor: const Color(0xFFF1F5F9),
                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                  onPressed: () => setState(
                    () => _amountController.text =
                        widget.pendingDue.toStringAsFixed(2),
                  ),
                ),
                ActionChip(
                  avatar: const Icon(Icons.calendar_today_rounded, size: 15),
                  label: Text('Date: $dateLabel'),
                  backgroundColor: const Color(0xFFF1F5F9),
                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                  onPressed: _isSaving ? null : _pickDate,
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              'Payment Mode',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Colors.grey,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _modes.map((mode) {
                final isSel = _paymentMode == mode;
                final sheetTheme = Theme.of(context);
                final isDarkSheet = sheetTheme.brightness == Brightness.dark;
                return ChoiceChip(
                  label: Text(mode),
                  selected: isSel,
                  selectedColor: isDarkSheet
                      ? const Color(0xFF1E3A8A)
                      : const Color(0xFF0F172A),
                  backgroundColor: sheetTheme.scaffoldBackgroundColor,
                  labelStyle: TextStyle(
                    color: isSel
                        ? Colors.white
                        : sheetTheme.colorScheme.onSurface,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                  onSelected: (_) => setState(() => _paymentMode = mode),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notesController,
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
                  backgroundColor:
                      Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFF1E3A8A)
                          : const Color(0xFF0F172A),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: _isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : const Icon(Icons.check_circle_rounded),
                label: Text(
                  _isSaving ? 'Saving...' : 'Confirm Payment',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                onPressed: _isSaving ? null : _submit,
              ),
            ),
          ],
        ),
      ),
    );
  }
}