import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

import 'invoice_pdf_service.dart';

class BalanceConfirmationPdfService {
  static String _rs(num v) => 'Rs. ${v.toStringAsFixed(2)}';

  static String _fmtDate(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}-'
      '${dt.month.toString().padLeft(2, '0')}-'
      '${dt.year}';

  static Future<Uint8List> generateConfirmationPdf({
    required Map<String, dynamic> ledgerData,
    required String fyLabel,
    DateTime? asOfDate,
  }) async {
    pw.Font regularFont;
    pw.Font boldFont;
    try {
      final regData = await rootBundle.load('assets/fonts/NotoSans-Regular.ttf');
      final boldData = await rootBundle.load('assets/fonts/NotoSans-Bold.ttf');
      regularFont = pw.Font.ttf(regData);
      boldFont = pw.Font.ttf(boldData);
    } catch (_) {
      regularFont = pw.Font.helvetica();
      boldFont = pw.Font.helveticaBold();
    }

    final prefs = await SharedPreferences.getInstance();
    final businessName = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_name'),
    ], fallback: 'PS TAX CONSULTANCY');
    final businessAddress = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_address'),
      prefs.getString('address'),
    ]);
    final businessMobile = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_mobile'),
      prefs.getString('business_phone'),
    ]);
    final businessEmail = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_email'),
    ]);
    final businessGstin = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_gstin'),
    ]);

    final showLogo = prefs.getBool('invoice_pdf_show_logo') ?? true;
    final showSig = prefs.getBool('invoice_pdf_show_signature') ?? true;
    final showSeal = prefs.getBool(InvoicePdfService.prefShowSealKey) ?? true;

    final logoImage = showLogo
        ? await InvoicePdfService.loadBrandingImage(
            prefs,
            prefB64Key: InvoicePdfService.prefCustomLogoB64Key,
            fallbackAsset: 'assets/images/logo.png',
          )
        : null;
    final sigImage = showSig
        ? await InvoicePdfService.loadBrandingImage(
            prefs,
            prefB64Key: InvoicePdfService.prefCustomSignatureB64Key,
            fallbackAsset: 'assets/images/signature.png',
          )
        : null;
    final sealImage = showSeal
        ? await InvoicePdfService.loadBrandingImage(
            prefs,
            prefB64Key: InvoicePdfService.prefCustomSealB64Key,
          )
        : null;

    final customer = ledgerData['customer'] as Map<String, dynamic>? ?? {};
    final custName = InvoicePdfService.firstNonEmpty([
      customer['business_name']?.toString(),
      customer['name']?.toString(),
    ], fallback: 'Client');
    final custAddr = (customer['address'] ?? '').toString().trim();
    final custGstin = (customer['gstin'] ?? '').toString().trim();
    final custPan = (customer['pan'] ?? '').toString().trim();

    final billed = (ledgerData['totalInvoiced'] as num?)?.toDouble() ?? 0.0;
    final creditNotes =
        (ledgerData['totalCreditNotes'] as num?)?.toDouble() ?? 0.0;
    final paid = (ledgerData['totalPaid'] as num?)?.toDouble() ?? 0.0;
    final tds = (ledgerData['totalTds'] as num?)?.toDouble() ?? 0.0;
    final netBalance = (ledgerData['netBalance'] as num?)?.toDouble() ?? 0.0;
    final refDate = asOfDate ?? DateTime.now();

    final pdf = pw.Document(title: 'Balance Confirmation - $custName');

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        businessName.toUpperCase(),
                        style: pw.TextStyle(
                          fontSize: 17,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      if (businessAddress.isNotEmpty)
                        pw.Text(businessAddress, style: const pw.TextStyle(fontSize: 9.5)),
                      if (businessMobile.isNotEmpty || businessEmail.isNotEmpty)
                        pw.Text(
                          [
                            if (businessMobile.isNotEmpty) 'Ph: $businessMobile',
                            if (businessEmail.isNotEmpty) businessEmail,
                          ].join(' | '),
                          style: const pw.TextStyle(fontSize: 9.5),
                        ),
                      if (businessGstin.isNotEmpty)
                        pw.Text('GSTIN: $businessGstin', style: const pw.TextStyle(fontSize: 9.5)),
                    ],
                  ),
                ),
                if (logoImage != null)
                  pw.Image(logoImage, width: 52, height: 52, fit: pw.BoxFit.contain),
              ],
            ),
            pw.Divider(height: 18, color: PdfColors.blueGrey800),
            pw.Center(
              child: pw.Text(
                'CONFIRMATION OF ACCOUNTS / BALANCE STATEMENT',
                style: pw.TextStyle(
                  fontSize: 13.5,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            pw.SizedBox(height: 14),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('Assessment Period: $fyLabel', style: const pw.TextStyle(fontSize: 10.5)),
                pw.Text('Statement As On: ${_fmtDate(refDate)}', style: const pw.TextStyle(fontSize: 10.5)),
              ],
            ),
            pw.SizedBox(height: 12),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                color: PdfColors.grey100,
                border: pw.Border.all(color: PdfColors.grey300),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('To,', style: const pw.TextStyle(fontSize: 10)),
                  pw.Text(
                    custName,
                    style: pw.TextStyle(fontSize: 11.5, fontWeight: pw.FontWeight.bold),
                  ),
                  if (custAddr.isNotEmpty)
                    pw.Text(custAddr, style: const pw.TextStyle(fontSize: 9.5)),
                  if (custGstin.isNotEmpty || custPan.isNotEmpty)
                    pw.Text(
                      [
                        if (custGstin.isNotEmpty) 'GSTIN: $custGstin',
                        if (custPan.isNotEmpty) 'PAN: $custPan',
                      ].join('   '),
                      style: const pw.TextStyle(fontSize: 9.5),
                    ),
                ],
              ),
            ),
            pw.SizedBox(height: 14),
            pw.Text(
              'Dear Sir / Madam,\nGiven below is the summary of your account as appearing in our books of accounts as on ${_fmtDate(refDate)}:',
              style: const pw.TextStyle(fontSize: 10.5, lineSpacing: 3),
            ),
            pw.SizedBox(height: 12),
            pw.TableHelper.fromTextArray(
              headers: ['Account Summary Particulars', 'Amount (INR)'],
              data: [
                ['Total Consultancy / Tax Invoices Billed', _rs(billed)],
                ['Less: Credit Notes Issued', '- ${_rs(creditNotes)}'],
                ['Less: Payments Received (Cash / Bank / UPI)', '- ${_rs(paid)}'],
                ['Less: TDS Deducted u/s 194J / 194C (26AS)', '- ${_rs(tds)}'],
                [
                  netBalance >= 0
                      ? 'Closing Balance Receivable from You'
                      : 'Closing Advance Credit Balance with Us',
                  _rs(netBalance.abs()),
                ],
              ],
              headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey900),
              cellPadding: const pw.EdgeInsets.all(7),
              cellAlignments: {1: pw.Alignment.centerRight},
            ),
            pw.SizedBox(height: 18),
            pw.Container(
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.grey400),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'CLIENT CONFIRMATION RECEIPT',
                    style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
                  ),
                  pw.SizedBox(height: 6),
                  pw.Text(
                    'I / We hereby confirm that the above closing balance of ${_rs(netBalance.abs())} (${netBalance >= 0 ? 'Payable' : 'Advance'}) as on ${_fmtDate(refDate)} is true and agrees with our books of accounts.',
                    style: const pw.TextStyle(fontSize: 9.5, lineSpacing: 2),
                  ),
                  pw.SizedBox(height: 28),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('Date: _______________', style: const pw.TextStyle(fontSize: 9.5)),
                      pw.Text('Authorized Signatory & Stamp (Client)', style: const pw.TextStyle(fontSize: 9.5)),
                    ],
                  ),
                ],
              ),
            ),
            pw.Spacer(),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.end,
              children: [
                if (sealImage != null)
                  pw.Padding(
                    padding: const pw.EdgeInsets.only(right: 16),
                    child: pw.Image(sealImage, width: 52, height: 52, fit: pw.BoxFit.contain),
                  ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('For $businessName', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                    if (sigImage != null)
                      pw.Image(sigImage, width: 90, height: 34, fit: pw.BoxFit.contain)
                    else
                      pw.SizedBox(height: 28),
                    pw.Text('Authorized Signatory', style: const pw.TextStyle(fontSize: 9.5)),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
    return pdf.save();
  }
}
