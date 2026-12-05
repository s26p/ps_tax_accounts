import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../utils/number_to_words.dart';

class InvoicePdfService {
  // ============================================================
  // PALETTE & COLORS
  // ============================================================
  static const PdfColor black = PdfColor.fromInt(0xFF111827);
  static const PdfColor red = PdfColor.fromInt(0xFFB91C1C); // Dense Dark Corporate Red (Docx B91C1C)
  static const PdfColor darkRed = PdfColor.fromInt(0xFF991B1B);
  static const PdfColor paleRed = PdfColor.fromInt(0xFFFEF2F2);
  static const PdfColor darkGrey = PdfColor.fromInt(0xFF374151);
  static const PdfColor grey = PdfColor.fromInt(0xFF6B7280);
  static const PdfColor lightGrey = PdfColor.fromInt(0xFFE5E7EB);
  static const PdfColor veryLightGrey = PdfColor.fromInt(0xFFF9FAFB);
  static const PdfColor borderGrey = PdfColor.fromInt(0xFFD1D5DB);
  static const PdfColor white = PdfColors.white;

  // ============================================================
  // CREATE PDF
  // ============================================================
  static Future<Uint8List> createPdf(
    Map<String, dynamic> invoice,
    Map<String, dynamic> customer,
  ) async {
    final preferences = await SharedPreferences.getInstance();

    // ----------------------------------------------------------
    // DISPLAY PREFERENCES
    // ----------------------------------------------------------
    final showLogo = preferences.getBool('invoice_pdf_show_logo') ?? true;
    final showGstDetails =
        preferences.getBool('invoice_pdf_show_gst_details') ?? true;
    final showBankDetails =
        preferences.getBool('invoice_pdf_show_bank_details') ?? true;
    final showSignature =
        preferences.getBool('invoice_pdf_show_signature') ?? true;
    final showFooter = preferences.getBool('invoice_pdf_show_footer') ?? true;
    final includeTerms =
        preferences.getBool('invoice_include_terms_conditions') ?? true;
    final customFooter = safeText(
      preferences.getString('invoice_pdf_footer_text'),
      fallback: 'Thank you for your business.',
    );

    pw.MemoryImage? logoImage;
    if (showLogo) {
      try {
        final logoData = await rootBundle.load('assets/images/logo.png');
        logoImage = pw.MemoryImage(logoData.buffer.asUint8List());
      } catch (_) {
        logoImage = null;
      }
    }

    pw.MemoryImage? signatureImage;
    if (showSignature) {
      try {
        final sigData = await rootBundle.load('assets/images/signature.png');
        signatureImage = pw.MemoryImage(sigData.buffer.asUint8List());
      } catch (_) {
        signatureImage = null;
      }
    }

    // ----------------------------------------------------------
    // FONTS (WITH SAFE FALLBACK)
    // ----------------------------------------------------------
    pw.Font regularFont;
    pw.Font boldFont;
    try {
      final regularFontData =
          await rootBundle.load('assets/fonts/NotoSans-Regular.ttf');
      final boldFontData =
          await rootBundle.load('assets/fonts/NotoSans-Bold.ttf');
      regularFont = pw.Font.ttf(regularFontData);
      boldFont = pw.Font.ttf(boldFontData);
    } catch (_) {
      regularFont = pw.Font.helvetica();
      boldFont = pw.Font.helveticaBold();
    }

    // ----------------------------------------------------------
    // REAL BUSINESS PROFILE (ORIGINAL STORED DATA)
    // ----------------------------------------------------------
    final businessName = safeText(
      preferences.getString('business_name'),
      fallback: 'PS TAX CONSULTANCY',
    );

    final ownerName = safeText(preferences.getString('owner_name'));

    final businessTagline = safeText(
      preferences.getString('business_tagline'),
      fallback: 'GST • INCOME TAX • ACCOUNTS',
    );

    final businessLegalEntity = safeText(
      preferences.getString('business_legal_entity'),
    );

    final businessAddress = firstNonEmpty([
      preferences.getString('business_address'),
      preferences.getString('address'),
    ], fallback: 'Main Road, Sendurai, Ariyalur District, TN - 621714');

    final corporateOffice = safeText(
      preferences.getString('business_corporate_office'),
    );

    final regionalOffice = safeText(
      preferences.getString('business_regional_office'),
    );

    final businessMobile = firstNonEmpty([
      preferences.getString('business_mobile'),
      preferences.getString('business_phone'),
      preferences.getString('mobile'),
    ]);

    final businessWhatsapp = safeText(
      preferences.getString('business_whatsapp'),
    );

    final businessEmail = firstNonEmpty([
      preferences.getString('business_email'),
      preferences.getString('email'),
    ], fallback: 'pstaxconsultancyoffice@gmail.com');

    final businessGstin = firstNonEmpty([
      preferences.getString('business_gstin'),
      preferences.getString('gstin'),
    ]);

    final businessPan = firstNonEmpty([
      preferences.getString('business_pan'),
      preferences.getString('pan'),
    ]);

    final businessLlpin = safeText(
      preferences.getString('business_llpin'),
    );

    final businessWebsite = safeText(
      preferences.getString('business_website'),
    );

    // ----------------------------------------------------------
    // REAL BANK DETAILS (ORIGINAL STORED DATA)
    // ----------------------------------------------------------
    final bankName = firstNonEmpty([
      preferences.getString('bank_name'),
    ]);

    final bankAccountHolder = firstNonEmpty([
      preferences.getString('bank_account_holder'),
      businessName,
    ], fallback: 'PS TAX CONSULTANCY');

    final accountNumber = firstNonEmpty([
      preferences.getString('bank_account_number'),
      preferences.getString('account_number'),
    ]);

    final ifscCode = firstNonEmpty([
      preferences.getString('bank_ifsc'),
      preferences.getString('ifsc_code'),
    ]);

    final bankBranch = firstNonEmpty([
      preferences.getString('bank_branch'),
      preferences.getString('branch'),
    ]);

    final swiftCode = safeText(preferences.getString('swift_code'));

    final upiId = firstNonEmpty([
      preferences.getString('bank_upi'),
      preferences.getString('upi_id'),
    ]);

    // ----------------------------------------------------------
    // INVOICE METADATA
    // ----------------------------------------------------------
    final docType = safeText(invoice['doc_type'], fallback: 'INVOICE').toUpperCase();
    final isQuoteOrProforma =
        docType == 'QUOTATION' || docType == 'PROFORMA';
    final docHeading = docType == 'QUOTATION'
        ? 'QUOTATION / ESTIMATE'
        : docType == 'PROFORMA'
            ? 'PROFORMA INVOICE'
            : 'TAX INVOICE';
    final docSubjectLabel = docType == 'QUOTATION'
        ? 'Quotation'
        : docType == 'PROFORMA'
            ? 'Proforma Invoice'
            : 'Tax Invoice';
    final docTagLabel = docType == 'QUOTATION'
        ? 'QUOTATION NO'
        : docType == 'PROFORMA'
            ? 'PROFORMA NO'
            : 'INVOICE NO';

    final invoiceNumber = firstNonEmpty([
      invoice['invoice_number'],
      invoice['invoice_no'],
    ], fallback: '-');

    final invoiceDate = formatDate(invoice['invoice_date']);

    final dueDate = firstNonEmpty([
      invoice['due_date'],
      invoice['payment_due_date'],
    ]);

    final paymentTerms = firstNonEmpty([
      invoice['payment_terms'],
      invoice['terms'],
    ], fallback: dueDate.isNotEmpty ? 'Net 30 Days ($dueDate)' : 'Net 30 Days');

    final clientPoNumber = firstNonEmpty([
      invoice['client_po_number'],
      invoice['po_number'],
      invoice['purchase_order_number'],
    ]);

    final preparedBy = firstNonEmpty([
      invoice['prepared_by'],
      invoice['created_by'],
      invoice['staff_name'],
      invoice['preparedBy'],
    ], fallback: 'Office Staff');

    // ----------------------------------------------------------
    // REAL CUSTOMER DETAILS (FROM DATABASE / RECORD)
    // ----------------------------------------------------------
    final customerName = firstNonEmpty([
      customer['business_name'],
      invoice['customer_business_name'],
      customer['name'],
      invoice['customer_name'],
    ], fallback: 'Customer');

    final customerContactName = firstNonEmpty([
      customer['name'],
      invoice['customer_name'],
    ]);

    final customerAddress = firstNonEmpty([
      customer['address'],
      invoice['customer_address'],
    ]);

    final customerMobile = firstNonEmpty([
      customer['mobile'],
      invoice['customer_mobile'],
    ]);

    final customerEmail = firstNonEmpty([
      customer['email'],
      invoice['customer_email'],
    ]);

    final customerGstin = firstNonEmpty([
      customer['gstin'],
      invoice['customer_gstin'],
    ]);

    final customerPan = firstNonEmpty([
      customer['pan'],
      invoice['customer_pan'],
    ], fallback: customerGstin.length >= 12
        ? customerGstin.substring(2, 12)
        : '');

    final billingContact = firstNonEmpty([
      invoice['billing_contact'],
      invoice['kind_attention'],
      invoice['kind_attn'],
      customer['contact_person'],
    ]);

    final String homeStateCode = businessGstin.length >= 2 &&
            RegExp(r'^\d{2}$').hasMatch(businessGstin.substring(0, 2))
        ? businessGstin.substring(0, 2)
        : '33';

    // Place of Supply
    String placeOfSupply = firstNonEmpty([invoice['place_of_supply']]);
    if (placeOfSupply.isEmpty) {
      if (customerGstin.startsWith(homeStateCode)) {
        placeOfSupply = '${_getStateNameFromCode(homeStateCode)} (State Code: $homeStateCode)';
      } else if (customerGstin.length >= 2) {
        final code = customerGstin.substring(0, 2);
        placeOfSupply = _getStateNameFromCode(code);
      } else {
        placeOfSupply = '${_getStateNameFromCode(homeStateCode)} (State Code: $homeStateCode)';
      }
    }

    // ----------------------------------------------------------
    // ITEMS / SERVICES (READ REAL DATA FROM DATABASE)
    // ----------------------------------------------------------
    final List<Map<String, dynamic>> items = [];
    final invoiceId = _invoiceId(invoice);

    if (invoiceId != null && invoiceId > 0) {
      try {
        final databaseItems =
            await DatabaseHelper.instance.getInvoiceItems(invoiceId);
        for (final item in databaseItems) {
          items.add(Map<String, dynamic>.from(item));
        }
      } catch (_) {}
    }

    if (items.isEmpty) {
      final rawItems = invoice['items'];
      if (rawItems is List) {
        for (final it in rawItems) {
          if (it is Map) items.add(Map<String, dynamic>.from(it));
        }
      }
    }

    if (items.isEmpty) {
      final serviceName = firstNonEmpty([
        invoice['service'],
      ], fallback: 'Professional Tax Services');

      final desc = firstNonEmpty([
        invoice['service_description'],
        invoice['description'],
      ]);

      final qty = toDouble(invoice['quantity']);
      final rateVal = toDouble(invoice['rate']);
      final sub = toDouble(invoice['subtotal']);

      items.add({
        'service': serviceName,
        'description': desc,
        'sac_code': firstNonEmpty([invoice['sac_code'], invoice['sac']], fallback: '998231'),
        'quantity': qty > 0 ? qty : 1.0,
        'unit': firstNonEmpty([invoice['unit']], fallback: '${formatQuantity(qty > 0 ? qty : 1.0)} Nos'),
        'rate': rateVal,
        'amount': sub > 0 ? sub : (qty > 0 ? qty * rateVal : rateVal),
      });
    }

    // ----------------------------------------------------------
    // FINANCIAL AMOUNTS (REAL NUMBERS)
    // ----------------------------------------------------------
    double subtotal = toDouble(invoice['subtotal']);
    if (subtotal <= 0) {
      subtotal = items.fold(0.0, (acc, item) {
        final s = toDouble(item['subtotal']);
        if (s > 0) return acc + s;
        final qty = toDouble(item['quantity']);
        final r = toDouble(item['rate']);
        return acc + (qty > 0 && r > 0 ? qty * r : toDouble(item['amount']));
      });
    }

    final gstPercent = toDouble(invoice['gst_percent']);
    final discountAmount = toDouble(invoice['discount_amount']);
    final roundOff = toDouble(invoice['round_off']);
    final taxableBase =
        (subtotal - discountAmount).clamp(0.0, double.infinity);

    double cgst = toDouble(invoice['cgst']);
    double sgst = toDouble(invoice['sgst']);
    double igst = toDouble(invoice['igst']);
    final bool hasStoredTax = cgst > 0 || sgst > 0 || igst > 0;

    String gstType = safeText(invoice['gst_type'], fallback: 'LOCAL').toUpperCase();
    final isExplicitNoGst = gstType == 'WITHOUT_GST' ||
        gstType == 'NO_GST' ||
        gstType == 'NO GST' ||
        gstType == 'WITHOUT GST';
    if (!isExplicitNoGst &&
        !hasStoredTax &&
        customerGstin.length >= 2 &&
        !customerGstin.startsWith(homeStateCode)) {
      gstType = 'INTERSTATE';
    }

    if (cgst == 0 && sgst == 0 && igst == 0 && gstPercent > 0 && !isExplicitNoGst) {
      if (gstType == 'INTERSTATE') {
        igst = taxableBase * (gstPercent / 100.0);
      } else {
        cgst = taxableBase * ((gstPercent / 2.0) / 100.0);
        sgst = taxableBase * ((gstPercent / 2.0) / 100.0);
      }
    }

    double total = toDouble(invoice['total']);
    if (total <= 0) {
      total = taxableBase + cgst + sgst + igst + roundOff;
    }

    final paidAmount = toDouble(invoice['paid_amount']);
    final paymentStatus = safeText(invoice['payment_status']).toUpperCase();
    final isPaid = paymentStatus == 'PAID';
    final payableAmount = (isPaid || isQuoteOrProforma)
        ? 0.0
        : ((total - paidAmount) > 0 ? (total - paidAmount) : 0.0);

    final amountInWords = NumberToWords.rupees(total);

    // ----------------------------------------------------------
    // SAVED TERMS & CONDITIONS
    // ----------------------------------------------------------
    final savedTerms =
        preferences.getStringList('invoice_terms_conditions') ?? <String>[];

    // ----------------------------------------------------------
    // BUILD MULTIPAGE A4 DOCUMENT WITH PROPER METADATA
    // ----------------------------------------------------------
    final cleanInvoiceNo =
        invoiceNumber.replaceAll(RegExp(r'[/\\?%*:|"<>]'), '-');
    final cleanCustomerName =
        customerName.replaceAll(RegExp(r'[/\\?%*:|"<>]'), ' ').trim();
    final documentTitle =
        'PS_TAX_CONSULTANCY - $docTagLabel: $cleanInvoiceNo';

    final pdf = pw.Document(
      title: documentTitle,
      author: businessName,
      creator: 'PS Tax Consultancy',
      subject: '$docSubjectLabel $invoiceNumber for $customerName',
      keywords: '$docSubjectLabel, GST, $cleanInvoiceNo, $cleanCustomerName',
    );

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(26, 22, 26, 22),
        theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),

        // HEADER
        header: (context) {
          return _buildCorporateHeader(
            showLogo: showLogo,
            logoImage: logoImage,
            docType: docType,
            docHeading: docHeading,
            businessName: businessName,
            ownerName: ownerName,
            businessTagline: businessTagline,
            businessLegalEntity: businessLegalEntity,
            corporateOffice: corporateOffice,
            regionalOffice: regionalOffice,
            businessAddress: businessAddress,
            businessMobile: businessMobile,
            businessWhatsapp: businessWhatsapp,
            llpin: businessLlpin,
            gstin: businessGstin,
            pan: businessPan,
            email: businessEmail,
            website: businessWebsite,
            invoiceNumber: invoiceNumber,
            invoiceDate: invoiceDate,
            paymentTerms: paymentTerms,
            clientPoNumber: clientPoNumber,
            placeOfSupply: placeOfSupply,
            preparedBy: preparedBy,
            boldFont: boldFont,
            regularFont: regularFont,
          );
        },

        // FOOTER (PAGE NUMBER CENTERED)
        footer: (context) {
          if (!showFooter) return pw.SizedBox(height: 1);
          return pw.Container(
            padding: const pw.EdgeInsets.only(top: 6),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                top: pw.BorderSide(color: lightGrey, width: 0.5),
              ),
            ),
            child: pw.Column(
              mainAxisSize: pw.MainAxisSize.min,
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                if (customFooter.isNotEmpty) ...[
                  pw.Center(
                    child: pw.Text(
                      customFooter,
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(
                        font: regularFont,
                        fontSize: 6.0,
                        color: grey,
                      ),
                    ),
                  ),
                  pw.SizedBox(height: 2),
                ],
                pw.Center(
                  child: pw.Text(
                    'Page ${context.pageNumber} of ${context.pagesCount}',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      font: boldFont,
                      fontSize: 6.5,
                      color: darkGrey,
                    ),
                  ),
                ),
              ],
            ),
          );
        },

        // BODY
        build: (context) {
          return [
            pw.SizedBox(height: 8),

            // 1. BILLED TO (CLIENT DETAILS)
            _buildBilledToBox(
              customerName: customerName,
              customerContactName: customerContactName,
              customerAddress: customerAddress,
              customerGstin: customerGstin,
              customerPan: customerPan,
              customerMobile: customerMobile,
              customerEmail: customerEmail,
              billingContact: billingContact,
              boldFont: boldFont,
              regularFont: regularFont,
            ),

            pw.SizedBox(height: 10),

            // 2. ITEMS & DELIVERABLES TABLE
            _buildServiceTable(
              items: items,
              boldFont: boldFont,
              regularFont: regularFont,
            ),

            pw.SizedBox(height: 8),

            // 3. TOTAL IN WORDS BAR
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(
                vertical: 6,
                horizontal: 8,
              ),
              decoration: const pw.BoxDecoration(
                color: paleRed,
                border: pw.Border(left: pw.BorderSide(color: red, width: 3.5)),
              ),
              child: pw.RichText(
                text: pw.TextSpan(
                  children: [
                    pw.TextSpan(
                      text: 'Total $docSubjectLabel Value (in words): ',
                      style: pw.TextStyle(
                        font: boldFont,
                        fontSize: 7.2,
                        color: darkRed,
                      ),
                    ),
                    pw.TextSpan(
                      text: 'Indian $amountInWords.',
                      style: pw.TextStyle(
                        font: regularFont,
                        fontSize: 7.2,
                        color: darkGrey,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            pw.SizedBox(height: 10),

            // 4. REMITTANCE INSTRUCTIONS & TAX SUBTOTALS (Side-by-side)
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                if (showBankDetails) ...[
                  pw.Expanded(
                    flex: 54,
                    child: _buildWireRemittanceBox(
                      accountTitle: bankAccountHolder,
                      bankName: bankName,
                      accountNumber: accountNumber,
                      ifscCode: ifscCode,
                      bankBranch: bankBranch,
                      swiftCode: swiftCode,
                      upiId: upiId,
                      totalAmount: payableAmount,
                      isPaid: isPaid || isQuoteOrProforma,
                      invoiceNumber: invoiceNumber,
                      businessName: businessName,
                      boldFont: boldFont,
                      regularFont: regularFont,
                    ),
                  ),
                  pw.SizedBox(width: 14),
                ] else
                  pw.Spacer(flex: 54),
                pw.Expanded(
                  flex: 46,
                  child: _buildTaxCalculations(
                    subtotal: subtotal,
                    discountAmount: discountAmount,
                    roundOff: roundOff,
                    cgst: showGstDetails ? cgst : 0.0,
                    sgst: showGstDetails ? sgst : 0.0,
                    igst: showGstDetails ? igst : 0.0,
                    gstPercent: showGstDetails ? gstPercent : 0.0,
                    total: total,
                    gstType: showGstDetails ? gstType : 'WITHOUT_GST',
                    boldFont: boldFont,
                    regularFont: regularFont,
                  ),
                ),
              ],
            ),

            pw.SizedBox(height: 10),

            // 5. STANDARD TERMS & CONDITIONS + AUTHORIZED SIGNATORY
            if (includeTerms && savedTerms.length > 6) ...[
              _buildTermsBox(
                savedTerms: savedTerms,
                invoiceNumber: invoiceNumber,
                businessEmail: businessEmail,
                paymentTerms: paymentTerms,
                boldFont: boldFont,
                regularFont: regularFont,
              ),
              pw.SizedBox(height: 10),
              pw.Align(
                alignment: pw.Alignment.centerRight,
                child: pw.SizedBox(
                  width: 215,
                  child: _buildSignatureBox(
                    businessName: businessName,
                    ownerName: ownerName,
                    preparedBy: preparedBy,
                    signatureImage: signatureImage,
                    boldFont: boldFont,
                    regularFont: regularFont,
                  ),
                ),
              ),
            ] else
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  if (includeTerms) ...[
                    pw.Expanded(
                      flex: 60,
                      child: _buildTermsBox(
                        savedTerms: savedTerms,
                        invoiceNumber: invoiceNumber,
                        businessEmail: businessEmail,
                        paymentTerms: paymentTerms,
                        boldFont: boldFont,
                        regularFont: regularFont,
                      ),
                    ),
                    pw.SizedBox(width: 14),
                  ] else
                    pw.Spacer(flex: 60),
                  pw.Expanded(
                    flex: 40,
                    child: _buildSignatureBox(
                      businessName: businessName,
                      ownerName: ownerName,
                      preparedBy: preparedBy,
                      signatureImage: signatureImage,
                      boldFont: boldFont,
                      regularFont: regularFont,
                    ),
                  ),
                ],
              ),
          ];
        },
      ),
    );

    return pdf.save();
  }

  // ============================================================
  // CORPORATE HEADER (USING REAL STORED DETAILS)
  // ============================================================
  static pw.Widget _buildCorporateHeader({
    required bool showLogo,
    required pw.MemoryImage? logoImage,
    String docType = 'INVOICE',
    String docHeading = 'TAX INVOICE',
    required String businessName,
    required String ownerName,
    required String businessTagline,
    required String businessLegalEntity,
    required String corporateOffice,
    required String regionalOffice,
    required String businessAddress,
    required String businessMobile,
    required String businessWhatsapp,
    required String llpin,
    required String gstin,
    required String pan,
    required String email,
    required String website,
    required String invoiceNumber,
    required String invoiceDate,
    required String paymentTerms,
    required String clientPoNumber,
    required String placeOfSupply,
    required String preparedBy,
    required pw.Font boldFont,
    required pw.Font regularFont,
  }) {
    // Build clean registration line from non-empty fields
    final regParts = <String>[];
    if (llpin.isNotEmpty) regParts.add('LLPIN: $llpin');
    if (gstin.isNotEmpty) regParts.add('GSTIN: $gstin');
    if (pan.isNotEmpty) regParts.add('PAN: $pan');
    final registrationLine = regParts.join('  |  ');

    // Build clean contact line
    final contactParts = <String>[];
    if (businessMobile.isNotEmpty) contactParts.add('Phone: $businessMobile');
    if (businessWhatsapp.isNotEmpty && businessWhatsapp != businessMobile) {
      contactParts.add('WhatsApp: $businessWhatsapp');
    }
    if (email.isNotEmpty) contactParts.add('Email: $email');
    if (website.isNotEmpty) contactParts.add('Web: $website');
    final contactLine = contactParts.join('  |  ');

    return pw.Column(
      children: [
        // Top 2-color accent bar
        pw.Row(
          children: [
            pw.Expanded(child: pw.Container(height: 3.5, color: black)),
            pw.Container(width: 100, height: 3.5, color: red),
          ],
        ),
        pw.SizedBox(height: 7),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            // Left Column: Business, Address & Identifiers
            pw.Expanded(
              flex: 68,
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  if (showLogo && logoImage != null)
                    pw.Container(
                      width: 50,
                      height: 50,
                      margin: const pw.EdgeInsets.only(right: 8),
                      child: pw.Image(logoImage, fit: pw.BoxFit.contain),
                    ),
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.RichText(
                          text: pw.TextSpan(
                            children: _businessNameSpans(businessName, boldFont),
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          businessTagline,
                          style: pw.TextStyle(
                            font: boldFont,
                            fontSize: 6.2,
                            color: red,
                            letterSpacing: 0.35,
                          ),
                        ),
                        if (businessLegalEntity.isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          pw.Text(
                            businessLegalEntity,
                            style: pw.TextStyle(
                              font: boldFont,
                              fontSize: 6.2,
                              color: darkGrey,
                            ),
                          ),
                        ],
                        if (ownerName.isNotEmpty) ...[
                          pw.SizedBox(height: 1.5),
                          pw.Text(
                            ownerName,
                            style: pw.TextStyle(
                              font: regularFont,
                              fontSize: 5.9,
                              color: darkGrey,
                            ),
                          ),
                        ],
                        if (businessAddress.isNotEmpty) ...[
                          pw.SizedBox(height: 1.5),
                          pw.Text(
                            businessAddress,
                            style: pw.TextStyle(
                              font: regularFont,
                              fontSize: 5.8,
                              color: darkGrey,
                            ),
                          ),
                        ],
                        if (corporateOffice.isNotEmpty && corporateOffice != businessAddress) ...[
                          pw.SizedBox(height: 1),
                          pw.Text(
                            corporateOffice,
                            style: pw.TextStyle(
                              font: regularFont,
                              fontSize: 5.7,
                              color: darkGrey,
                            ),
                          ),
                        ],
                        if (regionalOffice.isNotEmpty && regionalOffice != businessAddress) ...[
                          pw.SizedBox(height: 1),
                          pw.Text(
                            regionalOffice,
                            style: pw.TextStyle(
                              font: regularFont,
                              fontSize: 5.7,
                              color: darkGrey,
                            ),
                          ),
                        ],
                        if (registrationLine.isNotEmpty) ...[
                          pw.SizedBox(height: 2.5),
                          pw.Text(
                            registrationLine,
                            style: pw.TextStyle(
                              font: boldFont,
                              fontSize: 5.8,
                              color: darkGrey,
                            ),
                          ),
                        ],
                        if (contactLine.isNotEmpty) ...[
                          pw.SizedBox(height: 1.5),
                          pw.Text(
                            contactLine,
                            style: pw.TextStyle(
                              font: regularFont,
                              fontSize: 5.8,
                              color: darkGrey,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(width: 12),

            // Right Column: TAX INVOICE Meta Box
            pw.Expanded(
              flex: 42,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  pw.Container(
                    alignment: pw.Alignment.center,
                    padding: const pw.EdgeInsets.only(bottom: 4, top: 1),
                    child: pw.Text(
                      docHeading,
                      style: pw.TextStyle(
                        font: boldFont,
                        fontSize: docHeading.length > 14 ? 10.5 : 12.5,
                        color: red,
                        letterSpacing: 1.0,
                      ),
                    ),
                  ),
                  pw.SizedBox(height: 5),
                  _metaRow(
                    docType == 'QUOTATION'
                        ? 'Quotation No'
                        : docType == 'PROFORMA'
                            ? 'Proforma No'
                            : 'Invoice Number',
                    invoiceNumber,
                    boldFont,
                    regularFont,
                  ),
                  _metaRow(
                    docType == 'QUOTATION'
                        ? 'Quotation Date'
                        : docType == 'PROFORMA'
                            ? 'Proforma Date'
                            : 'Invoice Date',
                    invoiceDate,
                    boldFont,
                    regularFont,
                  ),
                  _metaRow(
                    docType == 'QUOTATION' ? 'Validity' : 'Payment Terms',
                    paymentTerms,
                    boldFont,
                    regularFont,
                  ),
                  if (clientPoNumber.isNotEmpty)
                    _metaRow('Client PO Number', clientPoNumber, boldFont, regularFont),
                  if (placeOfSupply.isNotEmpty)
                    _metaRow('Place of Supply', placeOfSupply, boldFont, regularFont),
                  if (preparedBy.isNotEmpty)
                    _metaRow('Prepared by', preparedBy, boldFont, regularFont),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 6),
        pw.Container(height: 1.2, color: black),
      ],
    );
  }

  // ============================================================
  // BILLED TO BOX (USING REAL CUSTOMER DATA)
  // ============================================================
  static pw.Widget _buildBilledToBox({
    required String customerName,
    required String customerContactName,
    required String customerAddress,
    required String customerGstin,
    required String customerPan,
    required String customerMobile,
    required String customerEmail,
    required String billingContact,
    required pw.Font boldFont,
    required pw.Font regularFont,
  }) {
    final regParts = <String>[];
    if (customerGstin.isNotEmpty) regParts.add('GSTIN: $customerGstin');
    if (customerPan.isNotEmpty) regParts.add('PAN: $customerPan');
    final customerReg = regParts.join('  |  ');

    final contactParts = <String>[];
    if (customerMobile.isNotEmpty) contactParts.add('Mobile: $customerMobile');
    if (customerEmail.isNotEmpty) contactParts.add('Email: $customerEmail');
    final customerContact = contactParts.join('  |  ');

    return pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: pw.BoxDecoration(
        color: veryLightGrey,
        border: pw.Border.all(color: borderGrey, width: 0.7),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            'BILLED TO (CLIENT DETAILS)',
            style: pw.TextStyle(
              font: boldFont,
              fontSize: 7.0,
              color: red,
              letterSpacing: 0.35,
            ),
          ),
          pw.SizedBox(height: 5),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Expanded(
                flex: 6,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      customerName,
                      style: pw.TextStyle(
                        font: boldFont,
                        fontSize: 9.0,
                        color: black,
                      ),
                    ),
                    if (customerContactName.isNotEmpty &&
                        customerContactName != customerName) ...[
                      pw.SizedBox(height: 1.5),
                      pw.Text(
                        customerContactName,
                        style: pw.TextStyle(
                          font: regularFont,
                          fontSize: 6.3,
                          color: darkGrey,
                        ),
                      ),
                    ],
                    if (customerAddress.isNotEmpty) ...[
                      pw.SizedBox(height: 2.5),
                      pw.Text(
                        customerAddress,
                        style: pw.TextStyle(
                          font: regularFont,
                          fontSize: 6.3,
                          color: darkGrey,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (customerReg.isNotEmpty || billingContact.isNotEmpty || customerContact.isNotEmpty) ...[
                pw.SizedBox(width: 14),
                pw.Expanded(
                  flex: 4,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      if (customerReg.isNotEmpty)
                        pw.Text(
                          customerReg,
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                            font: boldFont,
                            fontSize: 6.2,
                            color: darkGrey,
                          ),
                        ),
                      if (billingContact.isNotEmpty) ...[
                        pw.SizedBox(height: 2),
                        pw.Text(
                          'Attn: $billingContact',
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                            font: regularFont,
                            fontSize: 6.2,
                            color: darkGrey,
                          ),
                        ),
                      ],
                      if (customerContact.isNotEmpty) ...[
                        pw.SizedBox(height: 2),
                        pw.Text(
                          customerContact,
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                            font: regularFont,
                            fontSize: 6.0,
                            color: grey,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  // ============================================================
  // SERVICE TABLE (WITH REAL INVOICE ITEMS)
  // ============================================================
  static pw.Widget _buildServiceTable({
    required List<Map<String, dynamic>> items,
    required pw.Font boldFont,
    required pw.Font regularFont,
  }) {
    final rows = <pw.TableRow>[];

    // Table Header
    rows.add(
      pw.TableRow(
        decoration: const pw.BoxDecoration(color: black),
        children: [
          _cellHeader('#', boldFont, alignment: pw.Alignment.center, width: 25),
          _cellHeader('Service Description & Deliverables', boldFont,
              alignment: pw.Alignment.centerLeft),
          _cellHeader('SAC Code', boldFont,
              alignment: pw.Alignment.center, width: 52),
          _cellHeader('Qty/Unit', boldFont,
              alignment: pw.Alignment.center, width: 60),
          _cellHeader('Rate (\u20B9)', boldFont,
              alignment: pw.Alignment.centerRight, width: 68),
          _cellHeader('Taxable Amt (\u20B9)', boldFont,
              alignment: pw.Alignment.centerRight, width: 82),
        ],
      ),
    );

    // Table Rows
    for (int index = 0; index < items.length; index++) {
      final it = items[index];

      final service = firstNonEmpty([
        it['service'],
        it['name'],
        it['description'],
      ], fallback: 'Professional Tax Services');

      final deliverables = firstNonEmpty([
        it['description'],
        it['deliverables'],
        it['details'],
      ]);

      var sacCode = firstNonEmpty([
        it['sac_code'],
        it['sac'],
        it['sacCode'],
      ], fallback: '998231');

      final qty = toDouble(it['quantity']);
      final unitStr = safeText(it['unit']);
      final qtyDisplay = unitStr.isNotEmpty
          ? unitStr
          : (qty > 0 ? '${formatQuantity(qty)} Nos' : '1 Nos');

      final rate = toDouble(it['rate']);
      final subVal = toDouble(it['subtotal']);
      final amount = subVal > 0
          ? subVal
          : (qty > 0 && rate > 0 ? qty * rate : toDouble(it['amount']));

      rows.add(
        pw.TableRow(
          decoration: pw.BoxDecoration(
            color: index % 2 == 1 ? veryLightGrey : white,
          ),
          children: [
            _cellText(
              (index + 1).toString().padLeft(2, '0'),
              regularFont,
              alignment: pw.Alignment.center,
            ),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6.5),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    service,
                    style: pw.TextStyle(
                      font: boldFont,
                      fontSize: 6.8,
                      color: black,
                    ),
                  ),
                  if (deliverables.isNotEmpty && deliverables != service) ...[
                    pw.SizedBox(height: 1.5),
                    pw.Text(
                      deliverables,
                      style: pw.TextStyle(
                        font: regularFont,
                        fontSize: 5.8,
                        color: grey,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            _cellText(sacCode, regularFont, alignment: pw.Alignment.center),
            _cellText(qtyDisplay, regularFont, alignment: pw.Alignment.center),
            _cellText(
              formatIndianNumber(rate),
              regularFont,
              alignment: pw.Alignment.centerRight,
            ),
            _cellText(
              formatIndianNumber(amount),
              boldFont,
              alignment: pw.Alignment.centerRight,
            ),
          ],
        ),
      );
    }

    return pw.Table(
      border: pw.TableBorder.all(color: borderGrey, width: 0.6),
      columnWidths: const {
        0: pw.FixedColumnWidth(25),
        1: pw.FlexColumnWidth(4.5),
        2: pw.FixedColumnWidth(52),
        3: pw.FixedColumnWidth(60),
        4: pw.FixedColumnWidth(68),
        5: pw.FixedColumnWidth(82),
      },
      children: rows,
    );
  }

  // ============================================================
  // WIRE REMITTANCE BOX (REAL USER BANK DETAILS)
  // ============================================================
  /// Builds a valid UPI deep-link URI, omitting empty `am=` when amount <= 0.
  static String buildUpiUri({
    required String upiId,
    required String businessName,
    required double amount,
    String? invoiceNumber,
  }) {
    final cleanUpi = upiId.trim();
    if (cleanUpi.isEmpty) return '';

    final payeeName =
        businessName.trim().isNotEmpty ? businessName.trim() : 'PS Tax Consultancy';
    final params = <String>[
      'pa=${Uri.encodeComponent(cleanUpi)}',
      'pn=${Uri.encodeComponent(payeeName)}',
      if (amount > 0) 'am=${amount.toStringAsFixed(2)}',
      'cu=INR',
      if (invoiceNumber != null &&
          invoiceNumber.trim().isNotEmpty &&
          invoiceNumber.trim() != '-')
        'tn=${Uri.encodeComponent('Invoice ${invoiceNumber.trim()}')}',
    ];
    return 'upi://pay?${params.join('&')}';
  }

  static pw.Widget _buildWireRemittanceBox({
    required String accountTitle,
    required String bankName,
    required String accountNumber,
    required String ifscCode,
    required String bankBranch,
    required String swiftCode,
    required String upiId,
    required double totalAmount,
    bool isPaid = false,
    String invoiceNumber = '',
    required String businessName,
    required pw.Font boldFont,
    required pw.Font regularFont,
  }) {
    final hasBankDetails =
        bankName.isNotEmpty ||
        accountNumber.isNotEmpty ||
        ifscCode.isNotEmpty ||
        bankBranch.isNotEmpty ||
        upiId.isNotEmpty;

    final upiUri = (!isPaid && upiId.isNotEmpty)
        ? buildUpiUri(
            upiId: upiId,
            businessName: businessName,
            amount: totalAmount,
            invoiceNumber: invoiceNumber,
          )
        : '';

    return pw.Container(
      padding: const pw.EdgeInsets.fromLTRB(9, 7, 9, 7),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: borderGrey, width: 0.7),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'CORPORATE WIRE REMITTANCE INSTRUCTIONS',
                  style: pw.TextStyle(
                    font: boldFont,
                    fontSize: 6.9,
                    color: black,
                    letterSpacing: 0.2,
                  ),
                ),
                pw.SizedBox(height: 2.5),
                pw.Container(height: 1.2, width: 140, color: red),
                pw.SizedBox(height: 4),
                _bankLine('Account Title', accountTitle, boldFont, regularFont),
                if (bankName.isNotEmpty)
                  _bankLine('Bank', bankName, boldFont, regularFont),
                if (accountNumber.isNotEmpty)
                  _bankLine('Account Number', accountNumber, boldFont, regularFont),
                if (ifscCode.isNotEmpty || bankBranch.isNotEmpty)
                  _bankLine(
                    'IFSC Code',
                    bankBranch.isNotEmpty ? '$ifscCode | Branch: $bankBranch' : ifscCode,
                    boldFont,
                    regularFont,
                  ),
                if (swiftCode.isNotEmpty || upiId.isNotEmpty)
                  _bankLine(
                    swiftCode.isNotEmpty ? 'SWIFT / UPI' : 'UPI',
                    swiftCode.isNotEmpty && upiId.isNotEmpty
                        ? '$swiftCode | UPI: $upiId'
                        : (upiId.isNotEmpty ? upiId : swiftCode),
                    boldFont,
                    regularFont,
                  ),
                if (!hasBankDetails)
                  pw.Padding(
                    padding: const pw.EdgeInsets.only(top: 2),
                    child: pw.Text(
                      'Please contact our office for wire remittance advice.',
                      style: pw.TextStyle(
                        font: regularFont,
                        fontSize: 5.8,
                        color: grey,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (upiUri.isNotEmpty) ...[
            pw.SizedBox(width: 8),
            pw.Column(
              children: [
                pw.Container(
                  width: 52,
                  height: 52,
                  child: pw.BarcodeWidget(
                    barcode: pw.Barcode.qrCode(),
                    data: upiUri,
                    drawText: false,
                  ),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  'Scan to Pay',
                  style: pw.TextStyle(
                    font: boldFont,
                    fontSize: 5.6,
                    color: darkGrey,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ============================================================
  // TAX CALCULATIONS & GRAND TOTAL BOX
  // ============================================================
  static pw.Widget _buildTaxCalculations({
    required double subtotal,
    double discountAmount = 0.0,
    double roundOff = 0.0,
    required double cgst,
    required double sgst,
    required double igst,
    required double gstPercent,
    required double total,
    required String gstType,
    required pw.Font boldFont,
    required pw.Font regularFont,
  }) {
    final halfPercent = gstPercent > 0 ? gstPercent / 2.0 : 0.0;
    final hasAnyStoredTax = cgst > 0 || sgst > 0 || igst > 0;
    final taxableBase = (subtotal - discountAmount).clamp(0.0, double.infinity);
    final isNoGst = gstType == 'WITHOUT_GST' ||
        gstType == 'NO_GST' ||
        gstType == 'NO GST' ||
        gstType == 'WITHOUT GST' ||
        (gstPercent <= 0 && !hasAnyStoredTax);

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        _calcRow('Taxable Subtotal:', money(subtotal), boldFont, regularFont),
        if (discountAmount > 0.001)
          _calcRow('Discount (-):', '- ${money(discountAmount)}', boldFont, regularFont),
        if (isNoGst) ...[
          _calcRow('CGST (0.0%):', money(0.0), boldFont, regularFont),
          _calcRow('SGST (0.0%):', money(0.0), boldFont, regularFont),
          _calcRow('IGST (0.0%):', money(0.0), boldFont, regularFont),
        ] else if (gstType == 'INTERSTATE' || (igst > 0 && cgst == 0 && sgst == 0)) ...[
          _calcRow('CGST (0.0%):', money(0.0), boldFont, regularFont),
          _calcRow('SGST (0.0%):', money(0.0), boldFont, regularFont),
          _calcRow(
            'IGST (${formatPercent(gstPercent)}%):',
            money(igst > 0 ? igst : taxableBase * (gstPercent / 100)),
            boldFont,
            regularFont,
          ),
        ] else ...[
          _calcRow(
            'CGST (${formatPercent(halfPercent)}%):',
            money(cgst > 0 ? cgst : taxableBase * (halfPercent / 100)),
            boldFont,
            regularFont,
          ),
          _calcRow(
            'SGST (${formatPercent(halfPercent)}%):',
            money(sgst > 0 ? sgst : taxableBase * (halfPercent / 100)),
            boldFont,
            regularFont,
          ),
          _calcRow('IGST (0.0%):', money(0.0), boldFont, regularFont),
        ],
        if (roundOff.abs() > 0.001)
          _calcRow(
            'Round Off:',
            '${roundOff >= 0 ? '+' : ''}${roundOff.toStringAsFixed(2)}',
            boldFont,
            regularFont,
          ),
        pw.SizedBox(height: 3),
        // Grand Total Box
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 8),
          decoration: const pw.BoxDecoration(color: black),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'Grand Total (INR):',
                style: pw.TextStyle(
                  font: boldFont,
                  fontSize: 7.4,
                  color: white,
                ),
              ),
              pw.Text(
                money(total),
                style: pw.TextStyle(
                  font: boldFont,
                  fontSize: 9.2,
                  color: const PdfColor.fromInt(0xFFFCA5A5),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ============================================================
  // TERMS & CONDITIONS BOX
  // ============================================================
  static pw.Widget _buildTermsBox({
    required List<String> savedTerms,
    required String invoiceNumber,
    required String businessEmail,
    required String paymentTerms,
    required pw.Font boldFont,
    required pw.Font regularFont,
  }) {
    final terms = <String>[];

    if (savedTerms.isNotEmpty) {
      terms.addAll(savedTerms);
    } else {
      terms.add('Payment terms are strictly $paymentTerms from date of invoice generation.');
      if (invoiceNumber != '-') {
        terms.add('Mandatory wire instruction: Cite invoice number $invoiceNumber in transaction advice.');
      } else {
        terms.add('Please mention the invoice number in your remittance transaction advice.');
      }
      terms.add('Corporate TDS deduction under Section 194J to be furnished via Form 16A quarterly.');
      if (businessEmail.isNotEmpty) {
        terms.add('For billing clarification or remittance advice, contact $businessEmail.');
      }
    }

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'STANDARD TERMS & PAYMENT CONDITIONS:',
          style: pw.TextStyle(
            font: boldFont,
            fontSize: 6.8,
            color: red,
            letterSpacing: 0.25,
          ),
        ),
        pw.SizedBox(height: 3.5),
        for (int i = 0; i < terms.length; i++)
          _termItem('${i + 1}', terms[i], regularFont),
      ],
    );
  }

  static pw.Widget _termItem(String num, String text, pw.Font font) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 2),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text('$num. ', style: pw.TextStyle(font: font, fontSize: 5.9, color: darkGrey)),
          pw.Expanded(
            child: pw.Text(
              text,
              style: pw.TextStyle(font: font, fontSize: 5.9, color: darkGrey),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // SIGNATURE BOX
  // ============================================================
  static pw.Widget _buildSignatureBox({
    required String businessName,
    required String ownerName,
    required String preparedBy,
    required pw.MemoryImage? signatureImage,
    required pw.Font boldFont,
    required pw.Font regularFont,
  }) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Text(
          'For $businessName',
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
            font: boldFont,
            fontSize: 7.0,
            color: black,
          ),
        ),
        pw.SizedBox(height: 2),
        if (signatureImage != null)
          pw.Container(
            height: 30,
            child: pw.Image(signatureImage, fit: pw.BoxFit.contain),
          )
        else
          pw.SizedBox(height: 30),
        pw.Container(width: 140, height: 0.8, color: black),
        pw.SizedBox(height: 3.5),
        pw.Text(
          'Authorized Signatory',
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
            font: boldFont,
            fontSize: 7.0,
            color: black,
          ),
        ),
        pw.SizedBox(height: 1.5),
        pw.Text(
          ownerName.isNotEmpty ? ownerName : 'Tax & Corporate Advisory Practice',
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
            font: regularFont,
            fontSize: 6.0,
            color: darkGrey,
          ),
        ),
        if (preparedBy.isNotEmpty) ...[
          pw.SizedBox(height: 3),
          pw.Text(
            'Prepared by : $preparedBy',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              font: regularFont,
              fontSize: 5.8,
              color: darkGrey,
            ),
          ),
        ],
      ],
    );
  }

  // ============================================================
  // BUSINESS NAME SPANS
  // ============================================================
  static List<pw.TextSpan> _businessNameSpans(String name, pw.Font boldFont) {
    final upper = name.toUpperCase();
    final index = upper.indexOf('CONSULTANCY');

    if (index > 0) {
      final first = upper.substring(0, index);
      final second = upper.substring(index);
      return [
        pw.TextSpan(
          text: first,
          style: pw.TextStyle(
            font: boldFont,
            fontSize: 16,
            color: black,
            letterSpacing: 0.2,
          ),
        ),
        pw.TextSpan(
          text: second,
          style: pw.TextStyle(
            font: boldFont,
            fontSize: 16,
            color: red,
            letterSpacing: 0.2,
          ),
        ),
      ];
    }

    return [
      pw.TextSpan(
        text: upper,
        style: pw.TextStyle(font: boldFont, fontSize: 16, color: black),
      ),
    ];
  }

  // ============================================================
  // CELL & ROW HELPERS
  // ============================================================
  static pw.Widget _metaRow(String label, String value, pw.Font bold, pw.Font regular) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 2.2),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            '$label:',
            style: pw.TextStyle(font: regular, fontSize: 5.8, color: grey),
          ),
          pw.SizedBox(width: 6),
          pw.Expanded(
            child: pw.Text(
              value,
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(font: bold, fontSize: 5.9, color: darkGrey),
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget _bankLine(String label, String value, pw.Font bold, pw.Font regular) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 2),
      child: pw.RichText(
        text: pw.TextSpan(
          children: [
            pw.TextSpan(
              text: '$label: ',
              style: pw.TextStyle(font: bold, fontSize: 5.9, color: darkGrey),
            ),
            pw.TextSpan(
              text: value,
              style: pw.TextStyle(font: regular, fontSize: 5.9, color: darkGrey),
            ),
          ],
        ),
      ),
    );
  }

  static pw.Widget _calcRow(String label, String value, pw.Font bold, pw.Font regular) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 2.5),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            label,
            style: pw.TextStyle(font: regular, fontSize: 6.5, color: grey),
          ),
          pw.Text(
            value,
            style: pw.TextStyle(font: bold, fontSize: 6.5, color: darkGrey),
          ),
        ],
      ),
    );
  }

  static pw.Widget _cellHeader(
    String text,
    pw.Font font, {
    required pw.Alignment alignment,
    double? width,
  }) {
    return pw.Container(
      width: width,
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 6),
      alignment: alignment,
      child: pw.Text(
        text,
        textAlign: alignment == pw.Alignment.centerRight
            ? pw.TextAlign.right
            : alignment == pw.Alignment.center
                ? pw.TextAlign.center
                : pw.TextAlign.left,
        style: pw.TextStyle(font: font, fontSize: 6.0, color: white),
      ),
    );
  }

  static pw.Widget _cellText(
    String text,
    pw.Font font, {
    required pw.Alignment alignment,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 6.5),
      alignment: alignment,
      child: pw.Text(
        text,
        textAlign: alignment == pw.Alignment.centerRight
            ? pw.TextAlign.right
            : alignment == pw.Alignment.center
                ? pw.TextAlign.center
                : pw.TextAlign.left,
        style: pw.TextStyle(font: font, fontSize: 6.3, color: darkGrey),
      ),
    );
  }

  // ============================================================
  // FORMATTERS & CONVERTERS
  // ============================================================
  static int? _invoiceId(Map<String, dynamic> invoice) {
    final value = invoice['id'];
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(safeText(value));
  }

  static String formatIndianNumber(double value) {
    final isNegative = value < 0;
    final absVal = value.abs();
    final parts = absVal.toStringAsFixed(2).split('.');
    String intPart = parts[0];
    final decPart = parts[1];

    if (intPart.length > 3) {
      final lastThree = intPart.substring(intPart.length - 3);
      final rest = intPart.substring(0, intPart.length - 3);
      final buffer = StringBuffer();
      int count = 0;
      for (int i = rest.length - 1; i >= 0; i--) {
        buffer.write(rest[i]);
        count++;
        if (count % 2 == 0 && i > 0) {
          buffer.write(',');
        }
      }
      final reversedRest = buffer.toString().split('').reversed.join('');
      intPart = '$reversedRest,$lastThree';
    }

    return '${isNegative ? '-' : ''}$intPart.$decPart';
  }

  static String money(double value) {
    return '\u20B9 ${formatIndianNumber(value)}';
  }

  static String formatQuantity(double value) {
    if (value == value.roundToDouble()) return value.toInt().toString();
    return value.toStringAsFixed(2);
  }

  static String formatPercent(double value) {
    if (value == value.roundToDouble()) return value.toInt().toString();
    return value.toStringAsFixed(2);
  }

  static String safeText(dynamic value, {String fallback = ''}) {
    if (value == null) return fallback;
    final text = value.toString().trim();
    if (text.isEmpty || text.toLowerCase() == 'null') return fallback;
    return text;
  }

  static String firstNonEmpty(List<dynamic> values, {String fallback = ''}) {
    for (final v in values) {
      final t = safeText(v);
      if (t.isNotEmpty) return t;
    }
    return fallback;
  }

  static double toDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString().replaceAll(',', '').trim()) ?? 0.0;
  }

  static String formatDate(dynamic value) {
    if (value == null) return '-';
    final text = value.toString().trim();
    if (text.isEmpty) return '-';

    DateTime? date;
    try {
      date = DateTime.tryParse(text);
    } catch (_) {}

    if (date == null) return text;
    final day = date.day.toString().padLeft(2, '0');
    final month = _monthName(date.month);
    final year = date.year.toString();
    return '$day-$month-$year';
  }

  static String _monthName(int month) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    if (month < 1 || month > 12) return '';
    return months[month - 1];
  }

  static String _getStateNameFromCode(String code) {
    const stateMap = {
      '01': 'Jammu & Kashmir',
      '02': 'Himachal Pradesh',
      '03': 'Punjab',
      '04': 'Chandigarh',
      '05': 'Uttarakhand',
      '06': 'Haryana',
      '07': 'Delhi',
      '08': 'Rajasthan',
      '09': 'Uttar Pradesh',
      '10': 'Bihar',
      '19': 'West Bengal',
      '24': 'Gujarat',
      '27': 'Maharashtra',
      '29': 'Karnataka',
      '32': 'Kerala',
      '33': 'Tamil Nadu',
      '36': 'Telangana',
      '37': 'Andhra Pradesh',
    };
    final name = stateMap[code];
    if (name != null) {
      return '$name (State Code: $code)';
    }
    return 'State Code: $code';
  }

  // ============================================================
  // NUMBER TO WORDS (INDIAN NUMBERING SYSTEM)
  // ============================================================
  static String amountToWords(int number) {
    if (number == 0) return 'Zero';
    if (number < 0) return 'Minus ${amountToWords(number.abs())}';

    final parts = <String>[];
    final crore = number ~/ 10000000;
    final afterCrore = number % 10000000;
    final lakh = afterCrore ~/ 100000;
    final afterLakh = afterCrore % 100000;
    final thousand = afterLakh ~/ 1000;
    final remainder = afterLakh % 1000;

    if (crore > 0) parts.add('${_numberBelowThousand(crore)} Crore');
    if (lakh > 0) parts.add('${_numberBelowThousand(lakh)} Lakh');
    if (thousand > 0) parts.add('${_numberBelowThousand(thousand)} Thousand');
    if (remainder > 0) parts.add(_numberBelowThousand(remainder));

    return parts.join(' ');
  }

  static String _numberBelowThousand(int number) {
    const ones = [
      '', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine',
      'Ten', 'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen',
      'Seventeen', 'Eighteen', 'Nineteen'
    ];
    const tens = [
      '', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'
    ];

    if (number == 0) return '';
    if (number < 20) return ones[number];
    if (number < 100) {
      final ten = number ~/ 10;
      final one = number % 10;
      if (one == 0) return tens[ten];
      return '${tens[ten]}-${ones[one]}';
    }

    final hundred = number ~/ 100;
    final remainder = number % 100;
    if (remainder == 0) return '${ones[hundred]} Hundred';
    return '${ones[hundred]} Hundred ${_numberBelowThousand(remainder)}';
  }

  // ============================================================
  // THERMAL POS RECEIPT GENERATOR (80MM / 58MM)
  // ============================================================
  static Future<Uint8List> createThermalReceiptPdf(
    Map<String, dynamic> invoice,
    Map<String, dynamic> customer, {
    bool width58mm = false,
  }) async {
    final preferences = await SharedPreferences.getInstance();

    pw.Font regularFont;
    pw.Font boldFont;
    try {
      regularFont =
          pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'));
      boldFont =
          pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
    } catch (_) {
      regularFont = pw.Font.helvetica();
      boldFont = pw.Font.helveticaBold();
    }

    final businessName = safeText(
      preferences.getString('business_name'),
      fallback: 'PS TAX CONSULTANCY',
    );
    final businessAddress = firstNonEmpty([
      preferences.getString('business_address'),
      preferences.getString('address'),
    ], fallback: 'Sendurai, TN');
    final businessMobile = firstNonEmpty([
      preferences.getString('business_mobile'),
      preferences.getString('business_phone'),
    ]);
    final businessGstin = firstNonEmpty([
      preferences.getString('business_gstin'),
    ]);
    final upiId = firstNonEmpty([
      preferences.getString('bank_upi'),
      preferences.getString('upi_id'),
    ]);

    final docType = safeText(invoice['doc_type'], fallback: 'INVOICE').toUpperCase();
    final heading = docType == 'QUOTATION'
        ? 'ESTIMATE / QUOTATION'
        : docType == 'PROFORMA'
            ? 'PROFORMA BILL'
            : 'TAX INVOICE';

    final invNo = firstNonEmpty([invoice['invoice_number']], fallback: '-');
    final invDate = formatDate(invoice['invoice_date']);
    final custName = firstNonEmpty([
      customer['business_name'],
      customer['name'],
      invoice['customer_name'],
    ], fallback: 'Customer');
    final custMobile = firstNonEmpty([customer['mobile'], invoice['customer_mobile']]);

    final invoiceId = _invoiceId(invoice);
    final items = <Map<String, dynamic>>[];
    if (invoiceId != null && invoiceId > 0) {
      try {
        items.addAll(await DatabaseHelper.instance.getInvoiceItems(invoiceId));
      } catch (_) {}
    }
    if (items.isEmpty) {
      items.add({
        'service': firstNonEmpty([invoice['service']], fallback: 'Service'),
        'quantity': toDouble(invoice['quantity']) > 0 ? toDouble(invoice['quantity']) : 1.0,
        'rate': toDouble(invoice['rate']),
        'total': toDouble(invoice['subtotal']) > 0
            ? toDouble(invoice['subtotal'])
            : toDouble(invoice['total']),
      });
    }

    final discount = toDouble(invoice['discount_amount']);
    final cgst = toDouble(invoice['cgst']);
    final sgst = toDouble(invoice['sgst']);
    final igst = toDouble(invoice['igst']);
    final roundOff = toDouble(invoice['round_off']);
    double subtotal = toDouble(invoice['subtotal']);
    if (subtotal <= 0) {
      subtotal = items.fold(0.0, (acc, it) {
        final s = toDouble(it['subtotal']);
        if (s > 0) return acc + s;
        final q = toDouble(it['quantity']);
        final r = toDouble(it['rate']);
        return acc + (q > 0 && r > 0 ? q * r : toDouble(it['total']));
      });
    }
    double total = toDouble(invoice['total']);
    if (total <= 0) {
      total = (subtotal - discount).clamp(0.0, double.infinity) +
          cgst +
          sgst +
          igst +
          roundOff;
    }
    final paid = toDouble(invoice['paid_amount']);
    final status = safeText(invoice['payment_status']).toUpperCase();
    final isPaid = status == 'PAID';
    final isQuoteOrProforma = docType == 'QUOTATION' || docType == 'PROFORMA';
    final due = (isPaid || isQuoteOrProforma)
        ? 0.0
        : (total - paid).clamp(0.0, double.infinity);

    final upiUri = (!isPaid && !isQuoteOrProforma && upiId.isNotEmpty)
        ? buildUpiUri(
            upiId: upiId,
            businessName: businessName,
            amount: due > 0 ? due : total,
            invoiceNumber: invNo,
          )
        : '';

    final double pageWidth = width58mm
        ? 58 * PdfPageFormat.mm
        : 80 * PdfPageFormat.mm;
    final double baseSize = width58mm ? 6.8 : 7.8;

    final pdf = pw.Document(title: 'POS Receipt $invNo');
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(pageWidth, double.infinity, marginAll: 8),
        theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Center(
              child: pw.Text(
                businessName,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(font: boldFont, fontSize: baseSize + 2.2),
              ),
            ),
            if (businessAddress.isNotEmpty)
              pw.Center(
                child: pw.Text(
                  businessAddress,
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(font: regularFont, fontSize: baseSize - 0.8),
                ),
              ),
            if (businessMobile.isNotEmpty)
              pw.Center(
                child: pw.Text(
                  'Ph: $businessMobile',
                  style: pw.TextStyle(font: regularFont, fontSize: baseSize - 0.5),
                ),
              ),
            if (businessGstin.isNotEmpty)
              pw.Center(
                child: pw.Text(
                  'GSTIN: $businessGstin',
                  style: pw.TextStyle(font: boldFont, fontSize: baseSize - 0.5),
                ),
              ),
            pw.Divider(thickness: 0.6),
            pw.Center(
              child: pw.Text(
                heading,
                style: pw.TextStyle(font: boldFont, fontSize: baseSize + 0.6),
              ),
            ),
            pw.SizedBox(height: 3),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('Bill: $invNo',
                    style: pw.TextStyle(font: boldFont, fontSize: baseSize)),
                pw.Text(invDate,
                    style: pw.TextStyle(font: regularFont, fontSize: baseSize)),
              ],
            ),
            pw.Text(
              'Party: $custName${custMobile.isNotEmpty ? ' ($custMobile)' : ''}',
              style: pw.TextStyle(font: regularFont, fontSize: baseSize),
            ),
            pw.Divider(thickness: 0.5),
            pw.Row(
              children: [
                pw.Expanded(
                  flex: 5,
                  child: pw.Text('Item',
                      style: pw.TextStyle(font: boldFont, fontSize: baseSize)),
                ),
                pw.Expanded(
                  flex: 2,
                  child: pw.Text('Qty',
                      textAlign: pw.TextAlign.right,
                      style: pw.TextStyle(font: boldFont, fontSize: baseSize)),
                ),
                pw.Expanded(
                  flex: 3,
                  child: pw.Text('Amt',
                      textAlign: pw.TextAlign.right,
                      style: pw.TextStyle(font: boldFont, fontSize: baseSize)),
                ),
              ],
            ),
            pw.Divider(thickness: 0.4),
            ...items.map((it) {
              final s = (it['service'] ?? it['description'] ?? 'Item').toString();
              final q = toDouble(it['quantity']);
              final amt = toDouble(it['subtotal']) > 0
                  ? toDouble(it['subtotal'])
                  : toDouble(it['total']);
              return pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      flex: 5,
                      child: pw.Text(s,
                          style: pw.TextStyle(
                              font: regularFont, fontSize: baseSize)),
                    ),
                    pw.Expanded(
                      flex: 2,
                      child: pw.Text(formatQuantity(q),
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                              font: regularFont, fontSize: baseSize)),
                    ),
                    pw.Expanded(
                      flex: 3,
                      child: pw.Text(amt.toStringAsFixed(2),
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                              font: regularFont, fontSize: baseSize)),
                    ),
                  ],
                ),
              );
            }),
            pw.Divider(thickness: 0.5),
            _thermalRow('Subtotal', subtotal.toStringAsFixed(2), regularFont, baseSize),
            if (discount > 0.001)
              _thermalRow('Discount (-)', discount.toStringAsFixed(2), regularFont, baseSize),
            if (cgst > 0)
              _thermalRow('CGST', cgst.toStringAsFixed(2), regularFont, baseSize),
            if (sgst > 0)
              _thermalRow('SGST', sgst.toStringAsFixed(2), regularFont, baseSize),
            if (igst > 0)
              _thermalRow('IGST', igst.toStringAsFixed(2), regularFont, baseSize),
            if (roundOff.abs() > 0.001)
              _thermalRow(
                'Round Off',
                '${roundOff >= 0 ? '+' : ''}${roundOff.toStringAsFixed(2)}',
                regularFont,
                baseSize,
              ),
            pw.Divider(thickness: 0.6),
            _thermalRow('GRAND TOTAL', 'Rs. ${total.toStringAsFixed(2)}', boldFont, baseSize + 1),
            if (paid > 0)
              _thermalRow('Received', 'Rs. ${paid.toStringAsFixed(2)}', regularFont, baseSize),
            if (due > 0.01)
              _thermalRow('Balance Due', 'Rs. ${due.toStringAsFixed(2)}', boldFont, baseSize),
            if (upiUri.isNotEmpty) ...[
              pw.SizedBox(height: 6),
              pw.Center(
                child: pw.BarcodeWidget(
                  barcode: pw.Barcode.qrCode(),
                  data: upiUri,
                  width: width58mm ? 64 : 80,
                  height: width58mm ? 64 : 80,
                ),
              ),
              pw.Center(
                child: pw.Text(
                  'Scan to Pay via UPI',
                  style: pw.TextStyle(font: regularFont, fontSize: baseSize - 0.8),
                ),
              ),
            ],
            pw.SizedBox(height: 6),
            pw.Center(
              child: pw.Text(
                'Thank you for your business!',
                style: pw.TextStyle(font: boldFont, fontSize: baseSize - 0.5),
              ),
            ),
          ],
        ),
      ),
    );
    return pdf.save();
  }

  static pw.Widget _thermalRow(
    String label,
    String val,
    pw.Font font,
    double fontSize,
  ) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(label, style: pw.TextStyle(font: font, fontSize: fontSize)),
          pw.Text(val, style: pw.TextStyle(font: font, fontSize: fontSize)),
        ],
      ),
    );
  }
}
