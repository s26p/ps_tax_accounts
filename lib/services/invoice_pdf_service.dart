import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../utils/financial_year.dart';
import '../utils/number_to_words.dart';
import 'gst_lookup_service.dart';

enum InvoicePdfTheme {
  classic('classic', 'Classic Corporate', 'Two-tone top bar & traditional corporate layout'),
  modern('modern', 'Modern Executive', 'Bold colored banner header & card-style sections'),
  minimal('minimal', 'Minimal Clean', 'Airy monochrome design with crisp accent lines'),
  gstCompact('gst_compact', 'GST Compact (Vyapar)', 'Dense boxed GST grid ideal for 1-page billing');

  final String id;
  final String label;
  final String subtitle;
  const InvoicePdfTheme(this.id, this.label, this.subtitle);

  static InvoicePdfTheme fromId(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase();
    for (final t in InvoicePdfTheme.values) {
      if (t.id == norm) return t;
    }
    return InvoicePdfTheme.classic;
  }
}

class InvoicePdfAccentPreset {
  final String name;
  final int argb;
  const InvoicePdfAccentPreset(this.name, this.argb);
}

class _PdfPalette {
  final PdfColor accent;
  final PdfColor accentDark;
  final PdfColor accentPale;
  final PdfColor dark;
  final PdfColor muted;
  final PdfColor softBg;
  final PdfColor border;

  const _PdfPalette({
    required this.accent,
    required this.accentDark,
    required this.accentPale,
    required this.dark,
    required this.muted,
    required this.softBg,
    required this.border,
  });

  factory _PdfPalette.fromArgb(int argb) {
    final a = (argb >> 24) & 0xFF;
    final r = (argb >> 16) & 0xFF;
    final g = (argb >> 8) & 0xFF;
    final b = argb & 0xFF;
    final effectiveArgb = a == 0 ? (0xFF000000 | argb) : argb;

    int mix(int c, int target, double t) =>
        (c + (target - c) * t).round().clamp(0, 255);

    final darkInt = (0xFF << 24) |
        (mix(r, 0, 0.22) << 16) |
        (mix(g, 0, 0.22) << 8) |
        mix(b, 0, 0.22);
    final paleInt = (0xFF << 24) |
        (mix(r, 255, 0.92) << 16) |
        (mix(g, 255, 0.92) << 8) |
        mix(b, 255, 0.92);

    return _PdfPalette(
      accent: PdfColor.fromInt(effectiveArgb),
      accentDark: PdfColor.fromInt(darkInt),
      accentPale: PdfColor.fromInt(paleInt),
      dark: const PdfColor.fromInt(0xFF111827),
      muted: const PdfColor.fromInt(0xFF6B7280),
      softBg: const PdfColor.fromInt(0xFFF9FAFB),
      border: const PdfColor.fromInt(0xFFD1D5DB),
    );
  }
}

class InvoicePdfService {
  static const List<InvoicePdfAccentPreset> accentPresets = [
    InvoicePdfAccentPreset('Corporate Crimson', 0xFFB91C1C),
    InvoicePdfAccentPreset('Executive Obsidian', 0xFF0F172A),
    InvoicePdfAccentPreset('Royal Sapphire', 0xFF1D4ED8),
    InvoicePdfAccentPreset('Emerald Green', 0xFF047857),
    InvoicePdfAccentPreset('Modern Indigo', 0xFF4338CA),
    InvoicePdfAccentPreset('Warm Amber', 0xFFB45309),
    InvoicePdfAccentPreset('Deep Teal', 0xFF0F766E),
    InvoicePdfAccentPreset('Royal Plum', 0xFF7E22CE),
  ];

  static const String prefThemeKey = 'invoice_pdf_theme';
  static const String prefAccentKey = 'invoice_pdf_accent_color';
  static const String prefThermal58Key = 'invoice_pdf_thermal_58mm';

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
  static bool _useRsFallback = false;
  static pw.Font? _cachedRegularFont;
  static pw.Font? _cachedBoldFont;
  static List<pw.Font>? _cachedFallbackFonts;

  static Future<({pw.Font regular, pw.Font bold, List<pw.Font> fallback})>
      loadPdfFontBundle() async {
    if (_cachedRegularFont != null &&
        _cachedBoldFont != null &&
        _cachedFallbackFonts != null) {
      return (
        regular: _cachedRegularFont!,
        bold: _cachedBoldFont!,
        fallback: _cachedFallbackFonts!,
      );
    }
    pw.Font reg;
    pw.Font bold;
    try {
      final regularFontData =
          await rootBundle.load('assets/fonts/NotoSans-Regular.ttf');
      final boldFontData =
          await rootBundle.load('assets/fonts/NotoSans-Bold.ttf');
      reg = pw.Font.ttf(regularFontData);
      bold = pw.Font.ttf(boldFontData);
      _useRsFallback = false;
    } catch (_) {
      _useRsFallback = true;
      reg = pw.Font.helvetica();
      bold = pw.Font.helveticaBold();
    }

    final fallback = <pw.Font>[];
    try {
      final tamilReg =
          await rootBundle.load('assets/fonts/NotoSansTamil-Regular.ttf');
      final tamilBold =
          await rootBundle.load('assets/fonts/NotoSansTamil-Bold.ttf');
      fallback.add(pw.Font.ttf(tamilReg));
      fallback.add(pw.Font.ttf(tamilBold));
    } catch (_) {}

    _cachedRegularFont = reg;
    _cachedBoldFont = bold;
    _cachedFallbackFonts = fallback;
    return (regular: reg, bold: bold, fallback: fallback);
  }

  static Future<pw.ThemeData> loadPdfTheme() async {
    final fonts = await loadPdfFontBundle();
    return pw.ThemeData.withFont(
      base: fonts.regular,
      bold: fonts.bold,
      fontFallback: fonts.fallback,
    );
  }

  static Future<Uint8List> createPdf(
    Map<String, dynamic> invoice,
    Map<String, dynamic> customer, {
    InvoicePdfTheme? themeOverride,
    int? accentColorOverride,
    bool? showLogoOverride,
    bool? showBusinessDetailsOverride,
    bool? showGstDetailsOverride,
    bool? showBankDetailsOverride,
    bool? showSignatureOverride,
    bool? showFooterOverride,
    String? customFooterOverride,
  }) async {
    final preferences = await SharedPreferences.getInstance();

    final selectedTheme = themeOverride ??
        InvoicePdfTheme.fromId(preferences.getString(prefThemeKey));
    final accentArgb = accentColorOverride ??
        preferences.getInt(prefAccentKey) ??
        0xFFB91C1C;
    final palette = _PdfPalette.fromArgb(accentArgb);

    // ----------------------------------------------------------
    // DISPLAY PREFERENCES
    // ----------------------------------------------------------
    final showLogo =
        showLogoOverride ?? (preferences.getBool('invoice_pdf_show_logo') ?? true);
    final showBusinessDetails = showBusinessDetailsOverride ??
        (preferences.getBool('invoice_pdf_show_business_details') ?? true);
    final showGstDetails = showGstDetailsOverride ??
        (preferences.getBool('invoice_pdf_show_gst_details') ?? true);
    final showBankDetails = showBankDetailsOverride ??
        (preferences.getBool('invoice_pdf_show_bank_details') ?? true);
    final showSignature = showSignatureOverride ??
        (preferences.getBool('invoice_pdf_show_signature') ?? true);
    final showFooter = showFooterOverride ??
        (preferences.getBool('invoice_pdf_show_footer') ?? true);
    final showSeal = preferences.getBool(prefShowSealKey) ?? true;
    final includeTerms =
        preferences.getBool('invoice_include_terms_conditions') ?? true;
    final rawFooterOverride = customFooterOverride;
    final customFooter = rawFooterOverride != null
        ? rawFooterOverride.trim()
        : safeText(
            preferences.getString('invoice_pdf_footer_text'),
            fallback: 'Thank you for your business.',
          );

    final pw.MemoryImage? logoImage = showLogo
        ? await loadBrandingImage(
            preferences,
            prefB64Key: prefCustomLogoB64Key,
            fallbackAsset: 'assets/images/logo.png',
          )
        : null;

    final pw.MemoryImage? signatureImage = showSignature
        ? await loadBrandingImage(
            preferences,
            prefB64Key: prefCustomSignatureB64Key,
            fallbackAsset: 'assets/images/signature.png',
          )
        : null;

    final pw.MemoryImage? sealImage = showSeal
        ? await loadBrandingImage(
            preferences,
            prefB64Key: prefCustomSealB64Key,
          )
        : null;

    // ----------------------------------------------------------
    // FONTS (WITH SAFE CACHED FALLBACK)
    // ----------------------------------------------------------
    final fontBundle = await loadPdfFontBundle();
    final regularFont = fontBundle.regular;
    final boldFont = fontBundle.bold;

    // ----------------------------------------------------------
    // REAL BUSINESS PROFILE (OPTIONAL PER-INVOICE FIRM OVERRIDE)
    // ----------------------------------------------------------
    final rawFirmId = (invoice['firm_id'] as num?)?.toInt();
    Map<String, dynamic>? firmOverride;
    if (rawFirmId != null && rawFirmId > 0) {
      try {
        firmOverride = await DatabaseHelper.instance.getFirmProfileById(rawFirmId);
      } catch (_) {}
    }

    String pickFirmOrPref(String firmKey, List<String?> prefVals, {String fallback = ''}) {
      final fVal = safeText(firmOverride?[firmKey]);
      if (fVal.isNotEmpty) return fVal;
      return firstNonEmpty(prefVals, fallback: fallback);
    }

    final businessName = pickFirmOrPref(
      'firm_name',
      [preferences.getString('business_name')],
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

    final businessAddress = pickFirmOrPref(
      'address',
      [
        preferences.getString('business_address'),
        preferences.getString('address'),
      ],
      fallback: 'Main Road, Sendurai, Ariyalur District, TN - 621714',
    );

    final corporateOffice = safeText(
      preferences.getString('business_corporate_office'),
    );

    final regionalOffice = safeText(
      preferences.getString('business_regional_office'),
    );

    final businessMobile = pickFirmOrPref('mobile', [
      preferences.getString('business_mobile'),
      preferences.getString('business_phone'),
      preferences.getString('mobile'),
    ]);

    final businessWhatsapp = safeText(
      preferences.getString('business_whatsapp'),
    );

    final businessEmail = pickFirmOrPref(
      'email',
      [
        preferences.getString('business_email'),
        preferences.getString('email'),
      ],
      fallback: 'pstaxconsultancyoffice@gmail.com',
    );

    final businessGstin = pickFirmOrPref('gstin', [
      preferences.getString('business_gstin'),
      preferences.getString('gstin'),
    ]);

    final businessPan = pickFirmOrPref('pan', [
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
    final bankName = pickFirmOrPref('bank_name', [
      preferences.getString('bank_name'),
    ]);

    final bankAccountHolder = firstNonEmpty([
      preferences.getString('bank_account_holder'),
      businessName,
    ], fallback: 'PS TAX CONSULTANCY');

    final accountNumber = pickFirmOrPref('bank_account', [
      preferences.getString('bank_account_number'),
      preferences.getString('account_number'),
    ]);

    final ifscCode = pickFirmOrPref('bank_ifsc', [
      preferences.getString('bank_ifsc'),
      preferences.getString('ifsc_code'),
    ]);

    final bankBranch = firstNonEmpty([
      preferences.getString('bank_branch'),
      preferences.getString('branch'),
    ]);

    final swiftCode = safeText(preferences.getString('swift_code'));

    final upiId = pickFirmOrPref('upi_id', [
      preferences.getString('bank_upi'),
      preferences.getString('upi_id'),
    ]);

    // ----------------------------------------------------------
    // INVOICE METADATA
    // ----------------------------------------------------------
    final docType = safeText(invoice['doc_type'], fallback: 'INVOICE').toUpperCase();
    final isNonPayableDoc = docType == 'QUOTATION' ||
        docType == 'PROFORMA' ||
        docType == 'CREDIT_NOTE';
    final docHeading = docType == 'QUOTATION'
        ? 'QUOTATION / ESTIMATE'
        : docType == 'PROFORMA'
            ? 'PROFORMA INVOICE'
            : docType == 'CREDIT_NOTE'
                ? 'CREDIT NOTE'
                : 'TAX INVOICE';
    final docSubjectLabel = docType == 'QUOTATION'
        ? 'Quotation'
        : docType == 'PROFORMA'
            ? 'Proforma Invoice'
            : docType == 'CREDIT_NOTE'
                ? 'Credit Note'
                : 'Tax Invoice';
    final docTagLabel = docType == 'QUOTATION'
        ? 'QUOTATION NO'
        : docType == 'PROFORMA'
            ? 'PROFORMA NO'
            : docType == 'CREDIT_NOTE'
                ? 'CREDIT NOTE NO'
                : 'INVOICE NO';

    final invoiceNumber = firstNonEmpty([
      invoice['invoice_number'],
      invoice['invoice_no'],
    ], fallback: '-');

    final invoiceDate = formatDate(invoice['invoice_date']);

    final rawDueDate = firstNonEmpty([
      invoice['due_date'],
      invoice['payment_due_date'],
    ]);
    final dueDate = rawDueDate.isNotEmpty ? formatDate(rawDueDate) : '';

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

    final bool hasConfiguredHomeGstin = businessGstin.length >= 2 &&
        RegExp(r'^\d{2}$').hasMatch(businessGstin.substring(0, 2));
    final String homeStateCode =
        hasConfiguredHomeGstin ? businessGstin.substring(0, 2) : '33';

    // Place of Supply
    String placeOfSupply = firstNonEmpty([invoice['place_of_supply']]);
    if (placeOfSupply.isEmpty) {
      if (customerGstin.startsWith(homeStateCode)) {
        placeOfSupply = _getStateNameFromCode(homeStateCode);
      } else if (customerGstin.length >= 2) {
        final code = customerGstin.substring(0, 2);
        placeOfSupply = _getStateNameFromCode(code);
      } else {
        placeOfSupply = _getStateNameFromCode(homeStateCode);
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
        final qty = toDouble(item['quantity']);
        final r = toDouble(item['rate']);
        if (qty > 0 && r > 0) return acc + qty * r;
        final s = toDouble(item['subtotal']);
        if (item.containsKey('subtotal')) return acc + s;
        return acc + toDouble(item['amount']);
      });
    }

    final gstPercent = toDouble(invoice['gst_percent']);
    final discountAmount = toDouble(invoice['discount_amount']);
    final roundOff = toDouble(invoice['round_off']);
    final govtFeeReimbursement = toDouble(invoice['govt_fee_reimbursement']);
    final taxableBase =
        (subtotal - discountAmount).clamp(0.0, double.infinity);

    double cgst = toDouble(invoice['cgst']);
    double sgst = toDouble(invoice['sgst']);
    double igst = toDouble(invoice['igst']);
    final bool hasStoredTax = cgst > 0 || sgst > 0 || igst > 0;

    String gstType = safeText(invoice['gst_type'], fallback: 'LOCAL').toUpperCase();
    if (gstType == 'INTER-STATE' ||
        gstType == 'INTER_STATE' ||
        gstType == 'IGST') {
      gstType = 'INTERSTATE';
    } else if (gstType == 'WITHOUT_GST' ||
        gstType == 'NO_GST' ||
        gstType == 'NO GST' ||
        gstType == 'WITHOUT GST') {
      gstType = 'WITHOUT_GST';
    }
    final isExplicitNoGst = gstType == 'WITHOUT_GST';
    if (hasConfiguredHomeGstin &&
        !isExplicitNoGst &&
        !hasStoredTax &&
        customerGstin.length >= 2 &&
        !customerGstin.startsWith(homeStateCode)) {
      gstType = 'INTERSTATE';
    }

    if (cgst == 0 && sgst == 0 && igst == 0 && gstPercent > 0 && !isExplicitNoGst) {
      if (gstType == 'INTERSTATE') {
        igst = (taxableBase * (gstPercent / 100.0) * 100).roundToDouble() / 100.0;
      } else {
        final rawGst = (taxableBase * (gstPercent / 100.0) * 100).roundToDouble() / 100.0;
        cgst = (rawGst / 2.0 * 100).roundToDouble() / 100.0;
        sgst = ((rawGst - cgst) * 100).roundToDouble() / 100.0;
      }
    }

    double total = toDouble(invoice['total']);
    if (total <= 0) {
      total = taxableBase + cgst + sgst + igst + govtFeeReimbursement + roundOff;
    }

    final paidAmount = toDouble(invoice['paid_amount']);
    final paymentStatus = safeText(invoice['payment_status']).toUpperCase();
    final isPaid = paymentStatus == 'PAID' ||
        total <= 0.005 ||
        paidAmount >= (total - 0.01);
    final payableAmount = (isPaid || isNonPayableDoc)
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
        margin: selectedTheme == InvoicePdfTheme.gstCompact
            ? const pw.EdgeInsets.fromLTRB(22, 18, 22, 18)
            : const pw.EdgeInsets.fromLTRB(26, 22, 26, 22),
        theme: pw.ThemeData.withFont(
          base: regularFont,
          bold: boldFont,
          fontFallback: fontBundle.fallback,
        ),

        // HEADER
        header: (context) {
          switch (selectedTheme) {
            case InvoicePdfTheme.modern:
              return _buildModernHeader(
                palette: palette,
                showLogo: showLogo,
                showBusinessDetails: showBusinessDetails,
                showGstDetails: showGstDetails,
                logoImage: logoImage,
                docType: docType,
                docHeading: docHeading,
                businessName: businessName,
                ownerName: ownerName,
                businessTagline: businessTagline,
                businessLegalEntity: businessLegalEntity,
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
            case InvoicePdfTheme.minimal:
              return _buildMinimalHeader(
                palette: palette,
                showLogo: showLogo,
                showBusinessDetails: showBusinessDetails,
                showGstDetails: showGstDetails,
                logoImage: logoImage,
                docType: docType,
                docHeading: docHeading,
                businessName: businessName,
                ownerName: ownerName,
                businessTagline: businessTagline,
                businessAddress: businessAddress,
                businessMobile: businessMobile,
                gstin: businessGstin,
                pan: businessPan,
                email: businessEmail,
                invoiceNumber: invoiceNumber,
                invoiceDate: invoiceDate,
                paymentTerms: paymentTerms,
                clientPoNumber: clientPoNumber,
                placeOfSupply: placeOfSupply,
                preparedBy: preparedBy,
                boldFont: boldFont,
                regularFont: regularFont,
              );
            case InvoicePdfTheme.gstCompact:
              return _buildGstCompactHeader(
                palette: palette,
                showLogo: showLogo,
                showBusinessDetails: showBusinessDetails,
                showGstDetails: showGstDetails,
                logoImage: logoImage,
                docType: docType,
                docHeading: docHeading,
                businessName: businessName,
                ownerName: ownerName,
                businessTagline: businessTagline,
                businessAddress: businessAddress,
                businessMobile: businessMobile,
                gstin: businessGstin,
                pan: businessPan,
                email: businessEmail,
                invoiceNumber: invoiceNumber,
                invoiceDate: invoiceDate,
                paymentTerms: paymentTerms,
                clientPoNumber: clientPoNumber,
                placeOfSupply: placeOfSupply,
                preparedBy: preparedBy,
                boldFont: boldFont,
                regularFont: regularFont,
              );
            case InvoicePdfTheme.classic:
              return _buildCorporateHeader(
                palette: palette,
                showLogo: showLogo,
                showBusinessDetails: showBusinessDetails,
                showGstDetails: showGstDetails,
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
          }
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
          final isMinimal = selectedTheme == InvoicePdfTheme.minimal;
          final isModern = selectedTheme == InvoicePdfTheme.modern;
          final isCompact = selectedTheme == InvoicePdfTheme.gstCompact;

          return [
            pw.SizedBox(height: isCompact ? 5 : 8),

            // 1. BILLED TO (CLIENT DETAILS)
            _buildBilledToBox(
              palette: palette,
              theme: selectedTheme,
              customerName: customerName,
              customerContactName: customerContactName,
              customerAddress: customerAddress,
              customerGstin: showGstDetails ? customerGstin : '',
              customerPan: showGstDetails ? customerPan : '',
              customerMobile: customerMobile,
              customerEmail: customerEmail,
              billingContact: billingContact,
              boldFont: boldFont,
              regularFont: regularFont,
            ),

            pw.SizedBox(height: isCompact ? 6 : 10),

            // 2. ITEMS & DELIVERABLES TABLE
            _buildServiceTable(
              palette: palette,
              theme: selectedTheme,
              items: items,
              boldFont: boldFont,
              regularFont: regularFont,
            ),

            pw.SizedBox(height: isCompact ? 6 : 8),

            // 3. TOTAL IN WORDS BAR
            pw.Container(
              width: double.infinity,
              padding: pw.EdgeInsets.symmetric(
                vertical: isCompact ? 4.5 : 6,
                horizontal: 8,
              ),
              decoration: isMinimal
                  ? pw.BoxDecoration(
                      border: pw.Border(
                        top: pw.BorderSide(color: palette.border, width: 0.6),
                        bottom: pw.BorderSide(color: palette.border, width: 0.6),
                      ),
                    )
                  : pw.BoxDecoration(
                      color: palette.accentPale,
                      borderRadius: isModern
                          ? const pw.BorderRadius.all(pw.Radius.circular(4))
                          : null,
                      border: isModern
                          ? pw.Border.all(color: palette.accent, width: 0.5)
                          : pw.Border(
                              left: pw.BorderSide(
                                color: palette.accent,
                                width: 3.5,
                              ),
                            ),
                    ),
              child: pw.RichText(
                text: pw.TextSpan(
                  children: [
                    pw.TextSpan(
                      text: 'Total $docSubjectLabel Value (in words): ',
                      style: pw.TextStyle(
                        font: boldFont,
                        fontSize: 7.2,
                        color: palette.accentDark,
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

            pw.SizedBox(height: isCompact ? 7 : 10),

            // 4. REMITTANCE INSTRUCTIONS & TAX SUBTOTALS (Side-by-side)
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                if (showBankDetails) ...[
                  pw.Expanded(
                    flex: 54,
                    child: _buildWireRemittanceBox(
                      palette: palette,
                      theme: selectedTheme,
                      accountTitle: bankAccountHolder,
                      bankName: bankName,
                      accountNumber: accountNumber,
                      ifscCode: ifscCode,
                      bankBranch: bankBranch,
                      swiftCode: swiftCode,
                      upiId: upiId,
                      totalAmount: payableAmount,
                      isPaid: isPaid || isNonPayableDoc,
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
                    palette: palette,
                    theme: selectedTheme,
                    subtotal: subtotal,
                    discountAmount: discountAmount,
                    govtFeeReimbursement: govtFeeReimbursement,
                    roundOff: roundOff,
                    cgst: cgst,
                    sgst: sgst,
                    igst: igst,
                    gstPercent: gstPercent,
                    total: total,
                    gstType: gstType,
                    showTaxBreakdown: showGstDetails,
                    boldFont: boldFont,
                    regularFont: regularFont,
                  ),
                ),
              ],
            ),

            pw.SizedBox(height: isCompact ? 7 : 10),

            // 5. STANDARD TERMS & CONDITIONS + AUTHORIZED SIGNATORY
            if (includeTerms && savedTerms.length > 6) ...[
              _buildTermsBox(
                palette: palette,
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
                    palette: palette,
                    businessName: businessName,
                    ownerName: ownerName,
                    preparedBy: preparedBy,
                    signatureImage: signatureImage,
                    sealImage: sealImage,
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
                        palette: palette,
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
                      palette: palette,
                      businessName: businessName,
                      ownerName: ownerName,
                      preparedBy: preparedBy,
                      signatureImage: signatureImage,
                      sealImage: sealImage,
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
  // CORPORATE HEADER (CLASSIC THEME)
  // ============================================================
  static pw.Widget _buildCorporateHeader({
    required _PdfPalette palette,
    required bool showLogo,
    bool showBusinessDetails = true,
    bool showGstDetails = true,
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
    if (showBusinessDetails && llpin.isNotEmpty) regParts.add('LLPIN: $llpin');
    if (showGstDetails && gstin.isNotEmpty) regParts.add('GSTIN: $gstin');
    if (showGstDetails && pan.isNotEmpty) regParts.add('PAN: $pan');
    final registrationLine = regParts.join('  |  ');

    // Build clean contact line
    final contactParts = <String>[];
    if (showBusinessDetails && businessMobile.isNotEmpty) {
      contactParts.add('Phone: $businessMobile');
    }
    if (showBusinessDetails &&
        businessWhatsapp.isNotEmpty &&
        businessWhatsapp != businessMobile) {
      contactParts.add('WhatsApp: $businessWhatsapp');
    }
    if (showBusinessDetails && email.isNotEmpty) contactParts.add('Email: $email');
    if (showBusinessDetails && website.isNotEmpty) contactParts.add('Web: $website');
    final contactLine = contactParts.join('  |  ');

    return pw.Column(
      children: [
        // Top 2-color accent bar
        pw.Row(
          children: [
            pw.Expanded(child: pw.Container(height: 3.5, color: black)),
            pw.Container(width: 100, height: 3.5, color: palette.accent),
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
                            children: _businessNameSpans(
                              businessName,
                              boldFont,
                              accentColor: palette.accent,
                            ),
                          ),
                        ),
                        if (showBusinessDetails) ...[
                          pw.SizedBox(height: 2),
                          pw.Text(
                            businessTagline,
                            style: pw.TextStyle(
                              font: boldFont,
                              fontSize: 6.2,
                              color: palette.accent,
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
                          if (corporateOffice.isNotEmpty &&
                              corporateOffice != businessAddress) ...[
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
                          if (regionalOffice.isNotEmpty &&
                              regionalOffice != businessAddress) ...[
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
                        color: palette.accent,
                        letterSpacing: 1.0,
                      ),
                    ),
                  ),
                  pw.SizedBox(height: 5),
                  _metaRow(
                    _docNumberLabel(docType),
                    invoiceNumber,
                    boldFont,
                    regularFont,
                  ),
                  _metaRow(
                    _docDateLabel(docType),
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

  static String _docNumberLabel(String docType) {
    switch (docType) {
      case 'QUOTATION':
        return 'Quotation No';
      case 'PROFORMA':
        return 'Proforma No';
      case 'CREDIT_NOTE':
        return 'Credit Note No';
      default:
        return 'Invoice Number';
    }
  }

  static String _docDateLabel(String docType) {
    switch (docType) {
      case 'QUOTATION':
        return 'Quotation Date';
      case 'PROFORMA':
        return 'Proforma Date';
      case 'CREDIT_NOTE':
        return 'Credit Note Date';
      default:
        return 'Invoice Date';
    }
  }

  // ============================================================
  // MODERN EXECUTIVE HEADER
  // ============================================================
  static pw.Widget _buildModernHeader({
    required _PdfPalette palette,
    required bool showLogo,
    required bool showBusinessDetails,
    required bool showGstDetails,
    required pw.MemoryImage? logoImage,
    required String docType,
    required String docHeading,
    required String businessName,
    required String ownerName,
    required String businessTagline,
    required String businessLegalEntity,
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
    final regParts = <String>[];
    if (showGstDetails && gstin.isNotEmpty) regParts.add('GSTIN: $gstin');
    if (showGstDetails && pan.isNotEmpty) regParts.add('PAN: $pan');
    if (showBusinessDetails && llpin.isNotEmpty) regParts.add('LLPIN: $llpin');

    final contactParts = <String>[];
    if (showBusinessDetails && businessMobile.isNotEmpty) {
      contactParts.add('Ph: $businessMobile');
    }
    if (showBusinessDetails &&
        businessWhatsapp.isNotEmpty &&
        businessWhatsapp != businessMobile) {
      contactParts.add('WA: $businessWhatsapp');
    }
    if (showBusinessDetails && email.isNotEmpty) contactParts.add(email);
    if (showBusinessDetails && website.isNotEmpty) contactParts.add(website);

    return pw.Column(
      children: [
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: pw.BoxDecoration(
            color: palette.accent,
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              if (showLogo && logoImage != null)
                pw.Container(
                  width: 44,
                  height: 44,
                  padding: const pw.EdgeInsets.all(3),
                  margin: const pw.EdgeInsets.only(right: 10),
                  decoration: const pw.BoxDecoration(
                    color: white,
                    borderRadius: pw.BorderRadius.all(pw.Radius.circular(6)),
                  ),
                  child: pw.Image(logoImage, fit: pw.BoxFit.contain),
                ),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      businessName.toUpperCase(),
                      style: pw.TextStyle(
                        font: boldFont,
                        fontSize: 14.5,
                        color: white,
                        letterSpacing: 0.3,
                      ),
                    ),
                    if (showBusinessDetails && businessTagline.isNotEmpty) ...[
                      pw.SizedBox(height: 1.5),
                      pw.Text(
                        businessTagline,
                        style: pw.TextStyle(
                          font: boldFont,
                          fontSize: 6.0,
                          color: palette.accentPale,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ],
                    if (showBusinessDetails && businessAddress.isNotEmpty) ...[
                      pw.SizedBox(height: 2.5),
                      pw.Text(
                        businessAddress,
                        style: pw.TextStyle(
                          font: regularFont,
                          fontSize: 5.8,
                          color: white,
                        ),
                      ),
                    ],
                    if (regParts.isNotEmpty || contactParts.isNotEmpty) ...[
                      pw.SizedBox(height: 2),
                      pw.Text(
                        [...regParts, ...contactParts].join('  |  '),
                        style: pw.TextStyle(
                          font: regularFont,
                          fontSize: 5.6,
                          color: palette.accentPale,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              pw.SizedBox(width: 10),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: const pw.BoxDecoration(
                      color: white,
                      borderRadius: pw.BorderRadius.all(pw.Radius.circular(12)),
                    ),
                    child: pw.Text(
                      docHeading,
                      style: pw.TextStyle(
                        font: boldFont,
                        fontSize: 8.5,
                        color: palette.accent,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                  pw.SizedBox(height: 5),
                  pw.Text(
                    '#$invoiceNumber',
                    style: pw.TextStyle(
                      font: boldFont,
                      fontSize: 9.5,
                      color: white,
                    ),
                  ),
                  pw.Text(
                    invoiceDate,
                    style: pw.TextStyle(
                      font: regularFont,
                      fontSize: 6.4,
                      color: palette.accentPale,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 6),
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: pw.BoxDecoration(
            color: palette.accentPale,
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
            border: pw.Border.all(color: palette.border, width: 0.5),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                '${docType == 'QUOTATION' ? 'Validity' : 'Terms'}: $paymentTerms',
                style: pw.TextStyle(font: boldFont, fontSize: 6.0, color: darkGrey),
              ),
              if (placeOfSupply.isNotEmpty)
                pw.Text(
                  'Place of Supply: $placeOfSupply',
                  style: pw.TextStyle(font: regularFont, fontSize: 6.0, color: darkGrey),
                ),
              if (clientPoNumber.isNotEmpty)
                pw.Text(
                  'PO: $clientPoNumber',
                  style: pw.TextStyle(font: boldFont, fontSize: 6.0, color: darkGrey),
                )
              else if (preparedBy.isNotEmpty)
                pw.Text(
                  'Prepared by: $preparedBy',
                  style: pw.TextStyle(font: regularFont, fontSize: 6.0, color: darkGrey),
                ),
            ],
          ),
        ),
      ],
    );
  }

  // ============================================================
  // MINIMAL CLEAN HEADER
  // ============================================================
  static pw.Widget _buildMinimalHeader({
    required _PdfPalette palette,
    required bool showLogo,
    required bool showBusinessDetails,
    required bool showGstDetails,
    required pw.MemoryImage? logoImage,
    required String docType,
    required String docHeading,
    required String businessName,
    required String ownerName,
    required String businessTagline,
    required String businessAddress,
    required String businessMobile,
    required String gstin,
    required String pan,
    required String email,
    required String invoiceNumber,
    required String invoiceDate,
    required String paymentTerms,
    required String clientPoNumber,
    required String placeOfSupply,
    required String preparedBy,
    required pw.Font boldFont,
    required pw.Font regularFont,
  }) {
    return pw.Column(
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            if (showLogo && logoImage != null)
              pw.Container(
                width: 38,
                height: 38,
                margin: const pw.EdgeInsets.only(right: 10),
                child: pw.Image(logoImage, fit: pw.BoxFit.contain),
              ),
            pw.Expanded(
              flex: 60,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    businessName.toUpperCase(),
                    style: pw.TextStyle(
                      font: boldFont,
                      fontSize: 13.5,
                      color: black,
                      letterSpacing: 0.4,
                    ),
                  ),
                  if (showBusinessDetails && businessAddress.isNotEmpty) ...[
                    pw.SizedBox(height: 2),
                    pw.Text(
                      businessAddress,
                      style: pw.TextStyle(font: regularFont, fontSize: 5.9, color: grey),
                    ),
                  ],
                  if (showBusinessDetails &&
                      (businessMobile.isNotEmpty || email.isNotEmpty)) ...[
                    pw.SizedBox(height: 1.5),
                    pw.Text(
                      [
                        if (businessMobile.isNotEmpty) 'Ph: $businessMobile',
                        if (email.isNotEmpty) email,
                      ].join('  •  '),
                      style: pw.TextStyle(font: regularFont, fontSize: 5.8, color: darkGrey),
                    ),
                  ],
                  if (showGstDetails && (gstin.isNotEmpty || pan.isNotEmpty)) ...[
                    pw.SizedBox(height: 1.5),
                    pw.Text(
                      [
                        if (gstin.isNotEmpty) 'GSTIN: $gstin',
                        if (pan.isNotEmpty) 'PAN: $pan',
                      ].join('  •  '),
                      style: pw.TextStyle(font: regularFont, fontSize: 5.8, color: darkGrey),
                    ),
                  ],
                ],
              ),
            ),
            pw.Expanded(
              flex: 40,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    docHeading,
                    style: pw.TextStyle(
                      font: boldFont,
                      fontSize: 13.0,
                      color: palette.accent,
                      letterSpacing: 0.8,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    '${_docNumberLabel(docType)}: $invoiceNumber',
                    style: pw.TextStyle(font: boldFont, fontSize: 6.4, color: black),
                  ),
                  pw.Text(
                    'Date: $invoiceDate  |  $paymentTerms',
                    style: pw.TextStyle(font: regularFont, fontSize: 5.9, color: grey),
                  ),
                  if (placeOfSupply.isNotEmpty)
                    pw.Text(
                      'Supply: $placeOfSupply',
                      style: pw.TextStyle(font: regularFont, fontSize: 5.7, color: grey),
                    ),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 6),
        pw.Container(height: 1.2, color: palette.accent),
      ],
    );
  }

  // ============================================================
  // GST COMPACT HEADER (VYAPAR / MYBILLBOOK GRID STYLE)
  // ============================================================
  static pw.Widget _buildGstCompactHeader({
    required _PdfPalette palette,
    required bool showLogo,
    required bool showBusinessDetails,
    required bool showGstDetails,
    required pw.MemoryImage? logoImage,
    required String docType,
    required String docHeading,
    required String businessName,
    required String ownerName,
    required String businessTagline,
    required String businessAddress,
    required String businessMobile,
    required String gstin,
    required String pan,
    required String email,
    required String invoiceNumber,
    required String invoiceDate,
    required String paymentTerms,
    required String clientPoNumber,
    required String placeOfSupply,
    required String preparedBy,
    required pw.Font boldFont,
    required pw.Font regularFont,
  }) {
    return pw.Container(
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: palette.border, width: 0.8),
      ),
      child: pw.Column(
        children: [
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 8),
            decoration: pw.BoxDecoration(
              color: palette.accentPale,
              border: pw.Border(
                bottom: pw.BorderSide(color: palette.border, width: 0.7),
              ),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  docHeading,
                  style: pw.TextStyle(
                    font: boldFont,
                    fontSize: 9.5,
                    color: palette.accent,
                    letterSpacing: 0.8,
                  ),
                ),
                pw.Text(
                  'ORIGINAL FOR RECIPIENT',
                  style: pw.TextStyle(
                    font: boldFont,
                    fontSize: 5.8,
                    color: darkGrey,
                  ),
                ),
              ],
            ),
          ),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                flex: 58,
                child: pw.Container(
                  padding: const pw.EdgeInsets.all(7),
                  decoration: pw.BoxDecoration(
                    border: pw.Border(
                      right: pw.BorderSide(color: palette.border, width: 0.7),
                    ),
                  ),
                  child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      if (showLogo && logoImage != null)
                        pw.Container(
                          width: 38,
                          height: 38,
                          margin: const pw.EdgeInsets.only(right: 7),
                          child: pw.Image(logoImage, fit: pw.BoxFit.contain),
                        ),
                      pw.Expanded(
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text(
                              businessName.toUpperCase(),
                              style: pw.TextStyle(
                                font: boldFont,
                                fontSize: 10.5,
                                color: black,
                              ),
                            ),
                            if (showBusinessDetails && businessAddress.isNotEmpty) ...[
                              pw.SizedBox(height: 1.5),
                              pw.Text(
                                businessAddress,
                                style: pw.TextStyle(
                                  font: regularFont,
                                  fontSize: 5.7,
                                  color: darkGrey,
                                ),
                              ),
                            ],
                            if (showBusinessDetails &&
                                (businessMobile.isNotEmpty || email.isNotEmpty)) ...[
                              pw.SizedBox(height: 1.5),
                              pw.Text(
                                [
                                  if (businessMobile.isNotEmpty) 'Ph: $businessMobile',
                                  if (email.isNotEmpty) email,
                                ].join(' | '),
                                style: pw.TextStyle(
                                  font: regularFont,
                                  fontSize: 5.7,
                                  color: darkGrey,
                                ),
                              ),
                            ],
                            if (showGstDetails && (gstin.isNotEmpty || pan.isNotEmpty)) ...[
                              pw.SizedBox(height: 1.5),
                              pw.Text(
                                [
                                  if (gstin.isNotEmpty) 'GSTIN: $gstin',
                                  if (pan.isNotEmpty) 'PAN: $pan',
                                ].join('  |  '),
                                style: pw.TextStyle(
                                  font: boldFont,
                                  fontSize: 5.8,
                                  color: palette.accentDark,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              pw.Expanded(
                flex: 42,
                child: pw.Padding(
                  padding: const pw.EdgeInsets.all(7),
                  child: pw.Column(
                    children: [
                      _metaRow(_docNumberLabel(docType), invoiceNumber, boldFont, regularFont),
                      _metaRow(_docDateLabel(docType), invoiceDate, boldFont, regularFont),
                      _metaRow('Terms', paymentTerms, boldFont, regularFont),
                      if (placeOfSupply.isNotEmpty)
                        _metaRow('Place of Supply', placeOfSupply, boldFont, regularFont),
                      if (clientPoNumber.isNotEmpty)
                        _metaRow('PO Number', clientPoNumber, boldFont, regularFont),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ============================================================
  // BILLED TO BOX (USING REAL CUSTOMER DATA)
  // ============================================================
  static pw.Widget _buildBilledToBox({
    required _PdfPalette palette,
    required InvoicePdfTheme theme,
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

    final isMinimal = theme == InvoicePdfTheme.minimal;
    final isModern = theme == InvoicePdfTheme.modern;

    return pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: isMinimal
          ? pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(color: palette.border, width: 0.6),
              ),
            )
          : pw.BoxDecoration(
              color: isModern ? palette.accentPale : veryLightGrey,
              borderRadius: isModern
                  ? const pw.BorderRadius.all(pw.Radius.circular(5))
                  : null,
              border: pw.Border.all(
                color: isModern ? palette.accent : borderGrey,
                width: 0.7,
              ),
            ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            'BILLED TO (CLIENT DETAILS)',
            style: pw.TextStyle(
              font: boldFont,
              fontSize: 7.0,
              color: palette.accent,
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
    required _PdfPalette palette,
    required InvoicePdfTheme theme,
    required List<Map<String, dynamic>> items,
    required pw.Font boldFont,
    required pw.Font regularFont,
  }) {
    final rows = <pw.TableRow>[];
    final isModern = theme == InvoicePdfTheme.modern;
    final isCompact = theme == InvoicePdfTheme.gstCompact;
    final isMinimal = theme == InvoicePdfTheme.minimal;
    final headerBg = (isModern || isCompact) ? palette.accent : black;

    // Table Header
    rows.add(
      pw.TableRow(
        decoration: pw.BoxDecoration(
          color: isMinimal ? palette.accentPale : headerBg,
        ),
        children: [
          _cellHeader('#', boldFont, alignment: pw.Alignment.center, width: 25, textColor: isMinimal ? palette.dark : white),
          _cellHeader('Service Description & Deliverables', boldFont,
              alignment: pw.Alignment.centerLeft, textColor: isMinimal ? palette.dark : white),
          _cellHeader('SAC Code', boldFont,
              alignment: pw.Alignment.center, width: 52, textColor: isMinimal ? palette.dark : white),
          _cellHeader('Qty/Unit', boldFont,
              alignment: pw.Alignment.center, width: 60, textColor: isMinimal ? palette.dark : white),
          _cellHeader('Rate (${_useRsFallback ? 'Rs.' : '\u20B9'})', boldFont,
              alignment: pw.Alignment.centerRight, width: 68, textColor: isMinimal ? palette.dark : white),
          _cellHeader('Taxable Amt (${_useRsFallback ? 'Rs.' : '\u20B9'})', boldFont,
              alignment: pw.Alignment.centerRight, width: 82, textColor: isMinimal ? palette.dark : white),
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
      // Show pre-discount line total (qty * rate) to reconcile with Taxable Subtotal - Discount.
      final amount = (qty > 0 && rate > 0)
          ? qty * rate
          : (it.containsKey('subtotal') ? subVal : toDouble(it['amount']));

      rows.add(
        pw.TableRow(
          decoration: pw.BoxDecoration(
            color: index % 2 == 1
                ? (isModern ? palette.accentPale : veryLightGrey)
                : white,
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
      border: isMinimal
          ? pw.TableBorder(
              horizontalInside: pw.BorderSide(color: lightGrey, width: 0.5),
              bottom: pw.BorderSide(color: palette.accent, width: 0.8),
            )
          : pw.TableBorder.all(color: borderGrey, width: 0.6),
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
    required _PdfPalette palette,
    required InvoicePdfTheme theme,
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

    final upiUri = (!isPaid && upiId.isNotEmpty && totalAmount > 0.01)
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
        borderRadius: theme == InvoicePdfTheme.modern
            ? const pw.BorderRadius.all(pw.Radius.circular(5))
            : null,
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
                pw.Container(height: 1.2, width: 140, color: palette.accent),
                pw.SizedBox(height: 4),
                if (hasBankDetails)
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
    required _PdfPalette palette,
    required InvoicePdfTheme theme,
    required double subtotal,
    double discountAmount = 0.0,
    double govtFeeReimbursement = 0.0,
    double roundOff = 0.0,
    required double cgst,
    required double sgst,
    required double igst,
    required double gstPercent,
    required double total,
    required String gstType,
    bool showTaxBreakdown = true,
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
        if (!showTaxBreakdown) ...[
          if (hasAnyStoredTax || gstPercent > 0)
            _calcRow(
              'Taxes:',
              money(cgst + sgst + igst),
              boldFont,
              regularFont,
            ),
        ] else if (isNoGst) ...[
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
        if (govtFeeReimbursement > 0.001)
          _calcRow(
            'Govt Fee (Non-GST u/r 33):',
            money(govtFeeReimbursement),
            boldFont,
            regularFont,
          ),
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
          decoration: pw.BoxDecoration(
            color: (theme == InvoicePdfTheme.modern ||
                    theme == InvoicePdfTheme.gstCompact)
                ? palette.accent
                : black,
            borderRadius: theme == InvoicePdfTheme.modern
                ? const pw.BorderRadius.all(pw.Radius.circular(5))
                : null,
          ),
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
                  color: (theme == InvoicePdfTheme.modern ||
                          theme == InvoicePdfTheme.gstCompact)
                      ? white
                      : const PdfColor.fromInt(0xFFFCA5A5),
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
    required _PdfPalette palette,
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
            color: palette.accent,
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

  static const String prefShowSealKey = 'invoice_pdf_show_seal';
  static const String prefCustomLogoB64Key = 'pdf_custom_logo_b64';
  static const String prefCustomSignatureB64Key = 'pdf_custom_signature_b64';
  static const String prefCustomSealB64Key = 'pdf_custom_seal_b64';

  static Future<pw.MemoryImage?> loadBrandingImage(
    SharedPreferences prefs, {
    required String prefB64Key,
    String? fallbackAsset,
  }) async {
    final b64 = (prefs.getString(prefB64Key) ?? '').trim();
    if (b64.isNotEmpty) {
      try {
        return pw.MemoryImage(base64Decode(b64));
      } catch (_) {}
    }
    if (fallbackAsset != null && fallbackAsset.isNotEmpty) {
      try {
        final data = await rootBundle.load(fallbackAsset);
        return pw.MemoryImage(data.buffer.asUint8List());
      } catch (_) {}
    }
    return null;
  }

  // ============================================================
  // SIGNATURE BOX
  // ============================================================
  static pw.Widget _buildSignatureBox({
    required _PdfPalette palette,
    required String businessName,
    required String ownerName,
    required String preparedBy,
    required pw.MemoryImage? signatureImage,
    pw.MemoryImage? sealImage,
    required pw.Font boldFont,
    required pw.Font regularFont,
  }) {
    final sigCol = pw.Column(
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

    if (sealImage == null) return sigCol;

    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.end,
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Container(
          width: 48,
          height: 48,
          margin: const pw.EdgeInsets.only(right: 8),
          child: pw.Image(sealImage, fit: pw.BoxFit.contain),
        ),
        pw.Expanded(child: sigCol),
      ],
    );
  }

  // ============================================================
  // BUSINESS NAME SPANS
  // ============================================================
  static List<pw.TextSpan> _businessNameSpans(
    String name,
    pw.Font boldFont, {
    PdfColor accentColor = red,
  }) {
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
            color: accentColor,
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
    PdfColor textColor = white,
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
        style: pw.TextStyle(font: font, fontSize: 6.0, color: textColor),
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
    if (!value.isFinite) return '0.00';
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
    final prefix = _useRsFallback ? 'Rs.' : '\u20B9';
    return '$prefix ${formatIndianNumber(value)}';
  }

  static String formatQuantity(double value) {
    if (!value.isFinite) return '0';
    if (value == value.roundToDouble()) return value.toInt().toString();
    return value.toStringAsFixed(2);
  }

  static String formatPercent(double value) {
    if (!value.isFinite) return '0';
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

    final date = FinancialYear.parseDate(text) ?? DateTime.tryParse(text);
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
    final name = GstLookupService.stateMap[code];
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
    bool? width58mm,
    bool? showGstDetailsOverride,
    bool? showFooterOverride,
    String? customFooterOverride,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final is58mm = width58mm ?? (preferences.getBool(prefThermal58Key) ?? false);
    final showGstDetails = showGstDetailsOverride ??
        (preferences.getBool('invoice_pdf_show_gst_details') ?? true);
    final showFooter = showFooterOverride ??
        (preferences.getBool('invoice_pdf_show_footer') ?? true);
    final rawFooterOverride = customFooterOverride;
    final customFooter = rawFooterOverride != null
        ? rawFooterOverride.trim()
        : safeText(
            preferences.getString('invoice_pdf_footer_text'),
            fallback: 'Thank you for your business!',
          );

    final fontBundle = await loadPdfFontBundle();
    final regularFont = fontBundle.regular;
    final boldFont = fontBundle.bold;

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
            : docType == 'CREDIT_NOTE'
                ? 'CREDIT NOTE'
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
    final gstPercent = toDouble(invoice['gst_percent']);
    final roundOff = toDouble(invoice['round_off']);
    final govtFeeReimbursement = toDouble(invoice['govt_fee_reimbursement']);
    double subtotal = toDouble(invoice['subtotal']);
    if (subtotal <= 0) {
      subtotal = items.fold(0.0, (acc, it) {
        final q = toDouble(it['quantity']);
        final r = toDouble(it['rate']);
        if (q > 0 && r > 0) return acc + q * r;
        final s = toDouble(it['subtotal']);
        if (it.containsKey('subtotal')) return acc + s;
        return acc + toDouble(it['total']);
      });
    }
    final taxableBase =
        (subtotal - discount).clamp(0.0, double.infinity);

    double cgst = toDouble(invoice['cgst']);
    double sgst = toDouble(invoice['sgst']);
    double igst = toDouble(invoice['igst']);
    final String custGstin =
        firstNonEmpty([customer['gstin'], invoice['customer_gstin']]).toUpperCase();
    final String homeStateCode =
        businessGstin.length >= 2 ? businessGstin.substring(0, 2) : '33';
    String gstType = safeText(invoice['gst_type'], fallback: 'LOCAL')
        .toUpperCase()
        .replaceAll('-', '_')
        .replaceAll(' ', '_');
    if (gstType == 'INTER_STATE' || gstType == 'IGST') {
      gstType = 'INTERSTATE';
    } else if (gstType == 'NO_GST' || gstType == 'WITHOUT GST') {
      gstType = 'WITHOUT_GST';
    }
    final isNoGst = gstType == 'WITHOUT_GST';
    if (!isNoGst &&
        cgst == 0 &&
        sgst == 0 &&
        igst == 0 &&
        custGstin.length >= 2 &&
        businessGstin.length >= 2 &&
        !custGstin.startsWith(homeStateCode)) {
      gstType = 'INTERSTATE';
    }
    if (!isNoGst && cgst == 0 && sgst == 0 && igst == 0 && gstPercent > 0) {
      final rawGst = (taxableBase * (gstPercent / 100.0) * 100).roundToDouble() / 100.0;
      if (gstType == 'INTERSTATE') {
        igst = rawGst;
      } else {
        cgst = (rawGst / 2.0 * 100).roundToDouble() / 100.0;
        sgst = ((rawGst - cgst) * 100).roundToDouble() / 100.0;
      }
    }

    double total = toDouble(invoice['total']);
    if (total <= 0) {
      total = taxableBase + cgst + sgst + igst + govtFeeReimbursement + roundOff;
    }
    final paid = toDouble(invoice['paid_amount']);
    final status = safeText(invoice['payment_status']).toUpperCase();
    final isPaid = status == 'PAID' ||
        total <= 0.005 ||
        paid >= (total - 0.01);
    final isNonPayableDoc = docType == 'QUOTATION' ||
        docType == 'PROFORMA' ||
        docType == 'CREDIT_NOTE';
    final due = (isPaid || isNonPayableDoc)
        ? 0.0
        : (total - paid).clamp(0.0, double.infinity);

    final upiUri =
        (!isPaid && !isNonPayableDoc && upiId.isNotEmpty && due > 0.01)
            ? buildUpiUri(
                upiId: upiId,
                businessName: businessName,
                amount: due,
                invoiceNumber: invNo,
              )
            : '';

    final double pageWidth = is58mm
        ? 58 * PdfPageFormat.mm
        : 80 * PdfPageFormat.mm;
    final double baseSize = is58mm ? 6.8 : 7.8;

    final pdf = pw.Document(title: 'POS Receipt $invNo');
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(pageWidth, double.infinity, marginAll: 8),
        theme: pw.ThemeData.withFont(
          base: regularFont,
          bold: boldFont,
          fontFallback: fontBundle.fallback,
        ),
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
            if (showGstDetails && businessGstin.isNotEmpty)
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
                pw.Expanded(
                  child: pw.Text('Bill: $invNo',
                      style: pw.TextStyle(font: boldFont, fontSize: baseSize)),
                ),
                pw.SizedBox(width: 6),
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
              final r = toDouble(it['rate']);
              final sub = toDouble(it['subtotal']);
              final itemAmt = toDouble(it['amount']);
              final amt = (q > 0 && r > 0)
                  ? q * r
                  : (it.containsKey('subtotal')
                      ? sub
                      : (itemAmt > 0 ? itemAmt : toDouble(it['total'])));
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
            if (showGstDetails && cgst > 0)
              _thermalRow('CGST', cgst.toStringAsFixed(2), regularFont, baseSize),
            if (showGstDetails && sgst > 0)
              _thermalRow('SGST', sgst.toStringAsFixed(2), regularFont, baseSize),
            if (showGstDetails && igst > 0)
              _thermalRow('IGST', igst.toStringAsFixed(2), regularFont, baseSize),
            if (govtFeeReimbursement > 0.001)
              _thermalRow('Govt Fee (No GST)', govtFeeReimbursement.toStringAsFixed(2), regularFont, baseSize),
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
                  width: is58mm ? 64 : 80,
                  height: is58mm ? 64 : 80,
                ),
              ),
              pw.Center(
                child: pw.Text(
                  'Scan to Pay via UPI',
                  style: pw.TextStyle(font: regularFont, fontSize: baseSize - 0.8),
                ),
              ),
            ],
            if (showFooter && customFooter.isNotEmpty) ...[
              pw.SizedBox(height: 6),
              pw.Center(
                child: pw.Text(
                  customFooter,
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(font: boldFont, fontSize: baseSize - 0.5),
                ),
              ),
            ],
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
