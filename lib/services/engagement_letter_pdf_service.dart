import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

import 'invoice_pdf_service.dart';

class EngagementLetterPdfService {
  static String _fmtDate(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}-'
      '${dt.month.toString().padLeft(2, '0')}-'
      '${dt.year}';

  static Future<Uint8List> generateEngagementLetterPdf({
    required Map<String, dynamic> customer,
    required String engagementType,
    required String fyLabel,
    required String scopeSummary,
    required double quotedFee,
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

    final custName = InvoicePdfService.firstNonEmpty([
      customer['business_name']?.toString(),
      customer['name']?.toString(),
    ], fallback: 'Valued Client');
    final custAddr = (customer['address'] ?? '').toString().trim();
    final custGstin = (customer['gstin'] ?? '').toString().trim();
    final custPan = (customer['pan'] ?? '').toString().trim();

    final pdf = pw.Document(title: 'Engagement Letter - $custName');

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
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        businessName.toUpperCase(),
                        style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold),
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
                    ],
                  ),
                ),
                if (logoImage != null)
                  pw.Image(logoImage, width: 50, height: 50, fit: pw.BoxFit.contain),
              ],
            ),
            pw.Divider(height: 18, color: PdfColors.blueGrey800),
            pw.Center(
              child: pw.Text(
                'CLIENT ENGAGEMENT & AUTHORIZATION LETTER',
                style: pw.TextStyle(fontSize: 13.5, fontWeight: pw.FontWeight.bold),
              ),
            ),
            pw.SizedBox(height: 12),
            pw.Text('Date: ${_fmtDate(DateTime.now())}', style: const pw.TextStyle(fontSize: 10)),
            pw.SizedBox(height: 8),
            pw.Text('To,', style: const pw.TextStyle(fontSize: 10)),
            pw.Text(custName, style: pw.TextStyle(fontSize: 11.5, fontWeight: pw.FontWeight.bold)),
            if (custAddr.isNotEmpty) pw.Text(custAddr, style: const pw.TextStyle(fontSize: 9.5)),
            if (custGstin.isNotEmpty || custPan.isNotEmpty)
              pw.Text(
                [
                  if (custGstin.isNotEmpty) 'GSTIN: $custGstin',
                  if (custPan.isNotEmpty) 'PAN: $custPan',
                ].join('   '),
                style: const pw.TextStyle(fontSize: 9.5),
              ),
            pw.SizedBox(height: 14),
            pw.Text(
              'Subject: Professional Engagement for $engagementType ($fyLabel)',
              style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 10),
            pw.Text(
              'Dear Sir / Madam,\n'
              'We are pleased to confirm our engagement as Tax & Accounting Consultants for $custName for the period $fyLabel. '
              'This letter records the agreed scope of work and client authorization:',
              style: const pw.TextStyle(fontSize: 10, lineSpacing: 3),
            ),
            pw.SizedBox(height: 10),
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
                  pw.Text(
                    '1. SCOPE OF SERVICES & PORTAL AUTHORIZATION',
                    style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(scopeSummary, style: const pw.TextStyle(fontSize: 9.5, lineSpacing: 2)),
                  pw.SizedBox(height: 8),
                  pw.Text(
                    '2. AGREED PROFESSIONAL FEE',
                    style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    quotedFee > 0
                        ? 'Estimated Engagement Fee: Rs. ${quotedFee.toStringAsFixed(2)} (plus applicable GST & Govt challans at actuals).'
                        : 'Fees as per agreed schedule & actual statutory filings.',
                    style: const pw.TextStyle(fontSize: 9.5),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 12),
            pw.Text(
              '3. CLIENT RESPONSIBILITIES\n'
              'All books of accounts, bank statements, vouchers, invoices, OTPs, and DSC confirmations provided shall be true and complete. '
              'We are authorized to prepare and upload statutory returns on GST, Income Tax, TRACES, and MCA portals as instructed.',
              style: const pw.TextStyle(fontSize: 9.5, lineSpacing: 3),
            ),
            pw.Spacer(),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text('ACCEPTED & AUTHORIZED BY CLIENT:', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                    pw.SizedBox(height: 36),
                    pw.Text('Signature / Seal ($custName)', style: const pw.TextStyle(fontSize: 9.5)),
                  ],
                ),
                pw.Row(
                  children: [
                    if (sealImage != null)
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(right: 12),
                        child: pw.Image(sealImage, width: 48, height: 48, fit: pw.BoxFit.contain),
                      ),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Text('For $businessName', style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
                        if (sigImage != null)
                          pw.Image(sigImage, width: 85, height: 32, fit: pw.BoxFit.contain)
                        else
                          pw.SizedBox(height: 28),
                        pw.Text('Authorized Tax Consultant', style: const pw.TextStyle(fontSize: 9.5)),
                      ],
                    ),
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
