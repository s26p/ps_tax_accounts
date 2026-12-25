import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show Uint8List, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException, rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../utils/financial_year.dart';
import '../utils/number_to_words.dart';
import '../widgets/app_lock_gate.dart';
import 'invoice_pdf_service.dart';

class PaymentReceiptPdfService {
  static Future<(pw.Font, pw.Font)> _loadFonts() async {
    try {
      final reg = await rootBundle.load('assets/fonts/NotoSans-Regular.ttf');
      final bold = await rootBundle.load('assets/fonts/NotoSans-Bold.ttf');
      return (pw.Font.ttf(reg), pw.Font.ttf(bold));
    } catch (_) {
      return (pw.Font.helvetica(), pw.Font.helveticaBold());
    }
  }

  static Future<Uint8List> generateReceiptBytes(
    Map<String, dynamic> payment,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final (regularFont, boldFont) = await _loadFonts();

    final firmId = (payment['firm_id'] as num?)?.toInt();
    Map<String, dynamic>? firmOverride;
    if (firmId != null && firmId > 0) {
      try {
        firmOverride = await DatabaseHelper.instance.getFirmProfileById(firmId);
      } catch (_) {}
    }

    String pick(String firmKey, List<String> prefKeys, [String fallback = '']) {
      final fv = (firmOverride?[firmKey] ?? '').toString().trim();
      if (fv.isNotEmpty) return fv;
      for (final k in prefKeys) {
        final pv = (prefs.getString(k) ?? '').trim();
        if (pv.isNotEmpty) return pv;
      }
      return fallback;
    }

    final bizName =
        pick('firm_name', ['business_name'], 'PS TAX CONSULTANCY').toUpperCase();
    final bizAddress = pick(
      'address',
      ['business_address', 'address'],
      'Sendurai, Ariyalur District, TN',
    );
    final bizMobile =
        pick('mobile', ['business_mobile', 'business_phone', 'mobile']);
    final bizEmail = pick('email', ['business_email', 'email']);
    final bizGstin = pick('gstin', ['business_gstin', 'gstin']);
    final bizPan = pick('pan', ['business_pan', 'pan']);

    final showLogo = prefs.getBool('invoice_pdf_show_logo') ?? true;
    final showSig = prefs.getBool('invoice_pdf_show_signature') ?? true;
    final showSeal = prefs.getBool(InvoicePdfService.prefShowSealKey) ?? true;

    final logoImg = showLogo
        ? await InvoicePdfService.loadBrandingImage(
            prefs,
            prefB64Key: InvoicePdfService.prefCustomLogoB64Key,
            fallbackAsset: 'assets/images/logo.png',
          )
        : null;
    final sigImg = showSig
        ? await InvoicePdfService.loadBrandingImage(
            prefs,
            prefB64Key: InvoicePdfService.prefCustomSignatureB64Key,
            fallbackAsset: 'assets/images/signature.png',
          )
        : null;
    final sealImg = showSeal
        ? await InvoicePdfService.loadBrandingImage(
            prefs,
            prefB64Key: InvoicePdfService.prefCustomSealB64Key,
          )
        : null;

    final pid = (payment['id'] as num?)?.toInt() ?? 0;
    final receiptNo = 'REC-${pid.toString().padLeft(4, '0')}';
    final parsedDate =
        FinancialYear.parseDate(payment['payment_date']) ?? DateTime.now();
    final dateLabel =
        '${parsedDate.day.toString().padLeft(2, '0')}-${parsedDate.month.toString().padLeft(2, '0')}-${parsedDate.year}';

    final clientName =
        (payment['customer_name'] ?? payment['name'] ?? 'Valued Client')
            .toString()
            .trim();
    final clientMobile = (payment['customer_mobile'] ?? '').toString().trim();
    final clientGstin = (payment['customer_gstin'] ?? '').toString().trim();
    final clientPan = (payment['customer_pan'] ?? '').toString().trim();
    final clientAddr = (payment['customer_address'] ?? '').toString().trim();
    final invoiceNo = (payment['invoice_number'] ?? '').toString().trim();
    final mode = (payment['payment_mode'] ?? 'UPI').toString().trim();
    final notes = (payment['notes'] ?? '').toString().trim();

    final cash = (payment['amount'] as num?)?.toDouble() ?? 0.0;
    final tds = (payment['tds_amount'] as num?)?.toDouble() ?? 0.0;
    final settled = cash + tds;
    final rupeesPart = settled.floor();
    final paisePart = ((settled - rupeesPart) * 100).round();
    final words = paisePart > 0
        ? 'Rupees ${NumberToWords.convert(rupeesPart)} and ${NumberToWords.convert(paisePart)} Paise Only'
        : 'Rupees ${NumberToWords.convert(rupeesPart)} Only';

    final accentArgb = prefs.getInt('invoice_pdf_accent_color') ??
        prefs.getInt('invoice_pdf_accent_argb') ??
        0xFF0F172A;
    final accentColor = PdfColor.fromInt(accentArgb);

    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
        build: (context) => pw.Container(
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: PdfColors.grey400, width: 1.2),
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
          ),
          padding: const pw.EdgeInsets.all(20),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              // Header
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Expanded(
                    child: pw.Row(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        if (logoImg != null) ...[
                          pw.Image(logoImg, width: 48, height: 48),
                          pw.SizedBox(width: 12),
                        ],
                        pw.Expanded(
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Text(
                                bizName,
                                style: pw.TextStyle(
                                  fontSize: 16,
                                  fontWeight: pw.FontWeight.bold,
                                  color: accentColor,
                                ),
                              ),
                              if (bizAddress.isNotEmpty)
                                pw.Text(bizAddress,
                                    style: const pw.TextStyle(
                                        fontSize: 9, color: PdfColors.grey700)),
                              if (bizMobile.isNotEmpty || bizEmail.isNotEmpty)
                                pw.Text(
                                  [
                                    if (bizMobile.isNotEmpty) 'Ph: $bizMobile',
                                    if (bizEmail.isNotEmpty) bizEmail,
                                  ].join(' • '),
                                  style: const pw.TextStyle(
                                      fontSize: 9, color: PdfColors.grey700),
                                ),
                              if (bizGstin.isNotEmpty || bizPan.isNotEmpty)
                                pw.Text(
                                  [
                                    if (bizGstin.isNotEmpty) 'GSTIN: $bizGstin',
                                    if (bizPan.isNotEmpty) 'PAN: $bizPan',
                                  ].join('  |  '),
                                  style: pw.TextStyle(
                                      fontSize: 9,
                                      fontWeight: pw.FontWeight.bold),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: pw.BoxDecoration(
                      color: accentColor,
                      borderRadius:
                          const pw.BorderRadius.all(pw.Radius.circular(4)),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Text(
                          'MONEY RECEIPT',
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          receiptNo,
                          style: const pw.TextStyle(
                              color: PdfColors.white, fontSize: 10),
                        ),
                        pw.Text(
                          'Date: $dateLabel',
                          style: const pw.TextStyle(
                              color: PdfColors.white, fontSize: 9),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 16),
              pw.Divider(color: PdfColors.grey300),
              pw.SizedBox(height: 12),

              // Client Box
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.all(12),
                decoration: const pw.BoxDecoration(
                  color: PdfColors.grey100,
                  borderRadius: pw.BorderRadius.all(pw.Radius.circular(4)),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'RECEIVED WITH THANKS FROM:',
                      style: pw.TextStyle(
                        fontSize: 8.5,
                        color: PdfColors.grey700,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      clientName,
                      style: pw.TextStyle(
                        fontSize: 13,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    if (clientAddr.isNotEmpty)
                      pw.Text(clientAddr,
                          style: const pw.TextStyle(fontSize: 9.5)),
                    if (clientMobile.isNotEmpty ||
                        clientGstin.isNotEmpty ||
                        clientPan.isNotEmpty)
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(top: 3),
                        child: pw.Text(
                          [
                            if (clientMobile.isNotEmpty) 'Ph: $clientMobile',
                            if (clientGstin.isNotEmpty) 'GSTIN: $clientGstin',
                            if (clientPan.isNotEmpty) 'PAN: $clientPan',
                          ].join('  |  '),
                          style: const pw.TextStyle(
                              fontSize: 9, color: PdfColors.grey800),
                        ),
                      ),
                  ],
                ),
              ),
              pw.SizedBox(height: 16),

              // Receipt Particulars Table
              pw.TableHelper.fromTextArray(
                border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.7),
                headerStyle: pw.TextStyle(
                  fontWeight: pw.FontWeight.bold,
                  fontSize: 9.5,
                  color: PdfColors.white,
                ),
                headerDecoration: pw.BoxDecoration(color: accentColor),
                cellStyle: const pw.TextStyle(fontSize: 9.5),
                cellPadding: const pw.EdgeInsets.symmetric(
                    horizontal: 10, vertical: 7),
                cellAlignments: {
                  0: pw.Alignment.centerLeft,
                  1: pw.Alignment.centerLeft,
                  2: pw.Alignment.centerRight,
                },
                headers: ['Particulars', 'Reference / Mode', 'Amount (INR)'],
                data: [
                  [
                    invoiceNo.isNotEmpty
                        ? 'Payment towards Invoice #$invoiceNo'
                        : 'On-Account / Advance Receipt',
                    'Mode: $mode',
                    cash.toStringAsFixed(2),
                  ],
                  if (tds > 0.005)
                    [
                      'TDS Deducted at Source (Sec 194J / 194C)',
                      clientPan.isNotEmpty ? 'Deductor PAN: $clientPan' : 'Form 26AS Credit',
                      tds.toStringAsFixed(2),
                    ],
                  [
                    'TOTAL SETTLED AMOUNT',
                    '',
                    settled.toStringAsFixed(2),
                  ],
                ],
              ),
              pw.SizedBox(height: 12),

              pw.Text(
                'Amount in Words: $words',
                style: pw.TextStyle(
                  fontSize: 9.5,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              if (notes.isNotEmpty) ...[
                pw.SizedBox(height: 6),
                pw.Text(
                  'Remarks / Narration: $notes',
                  style: const pw.TextStyle(
                      fontSize: 9, color: PdfColors.grey800),
                ),
              ],
              pw.SizedBox(height: 28),

              // Signatory & Office Seal
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Expanded(
                    child: pw.Text(
                      'This is a computer-generated receipt.\nCheques are subject to realization.',
                      style: const pw.TextStyle(
                          fontSize: 8.5, color: PdfColors.grey600),
                    ),
                  ),
                  pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      if (sealImg != null) ...[
                        pw.Image(sealImg, width: 58, height: 58),
                        pw.SizedBox(width: 14),
                      ],
                      pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.center,
                        children: [
                          if (sigImg != null)
                            pw.Image(sigImg, width: 90, height: 34)
                          else
                            pw.SizedBox(height: 28),
                          pw.Text(
                            'For $bizName',
                            style: pw.TextStyle(
                              fontSize: 9.5,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.Text(
                            'Authorized Signatory',
                            style: const pw.TextStyle(
                                fontSize: 8.5, color: PdfColors.grey700),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    return Uint8List.fromList(await doc.save());
  }

  static Future<void> openOrShareReceipt(
    BuildContext context,
    int paymentId, {
    bool share = false,
  }) async {
    final payment = await DatabaseHelper.instance.getPaymentById(paymentId);
    if (payment == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Payment record not found.')),
        );
      }
      return;
    }

    final bytes = await generateReceiptBytes(payment);
    final fileName = 'Money_Receipt_${paymentId.toString().padLeft(4, '0')}.pdf';

    if (!context.mounted) return;
    if (!share) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          insetPadding: const EdgeInsets.all(14),
          child: SizedBox(
            width: 560,
            height: 680,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Receipt #REC-${paymentId.toString().padLeft(4, '0')}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Share Receipt PDF',
                        icon: const Icon(Icons.share_rounded),
                        onPressed: () {
                          Navigator.pop(ctx);
                          openOrShareReceipt(context, paymentId, share: true);
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: PdfPreview(
                    build: (_) async => bytes,
                    canChangePageFormat: false,
                    canChangeOrientation: false,
                    pdfFileName: fileName,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return;
    }

    Future<void> saveViaPicker() async {
      final savedUri = await AppLockGate.runWithoutLock(
        () => FilePicker.saveFile(
          dialogTitle: 'Save Money Receipt PDF',
          fileName: fileName,
          bytes: bytes,
          type: FileType.custom,
          allowedExtensions: ['pdf'],
        ),
      );
      if (savedUri != null &&
          !kIsWeb &&
          (savedUri.scheme == 'file' || savedUri.scheme.isEmpty)) {
        await File(savedUri.toFilePath()).writeAsBytes(bytes, flush: true);
      }
    }

    try {
      late final ShareResult result;
      if (kIsWeb) {
        result = await AppLockGate.runWithoutLock(
          () => SharePlus.instance.share(
            ShareParams(
              subject: fileName,
              files: [
                XFile.fromData(bytes, name: fileName, mimeType: 'application/pdf'),
              ],
              fileNameOverrides: [fileName],
            ),
          ),
        );
      } else {
        final dir = await getTemporaryDirectory();
        final file = File('${dir.path}${Platform.pathSeparator}$fileName');
        await file.writeAsBytes(bytes, flush: true);
        result = await AppLockGate.runWithoutLock(
          () => SharePlus.instance.share(
            ShareParams(
              subject: fileName,
              files: [XFile(file.path, name: fileName, mimeType: 'application/pdf')],
              fileNameOverrides: [fileName],
            ),
          ),
        );
      }
      if (result.status == ShareResultStatus.unavailable &&
          (kIsWeb || !Platform.isWindows)) {
        await saveViaPicker();
      }
    } on UnimplementedError {
      await saveViaPicker();
    } on MissingPluginException {
      await saveViaPicker();
    } on PlatformException {
      await saveViaPicker();
    }
  }
}
