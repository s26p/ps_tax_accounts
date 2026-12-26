import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

import 'invoice_pdf_service.dart';

class DossierAndPayslipPdfService {
  static String _rs(num? v) => 'Rs. ${(v ?? 0).toDouble().toStringAsFixed(2)}';

  /// Generates 1-Tap Client Annual Tax Health & Compliance Dossier PDF.
  static Future<Uint8List> generateClientAnnualDossierPdf({
    required Map<String, dynamic> dossier,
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
    final firmName = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_name'),
    ], fallback: 'PS TAX CONSULTANCY');
    final firmAddr = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_address'),
      prefs.getString('address'),
    ]);
    final firmMobile = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_mobile'),
      prefs.getString('business_phone'),
    ]);
    final sigImage = await InvoicePdfService.loadBrandingImage(
      prefs,
      prefB64Key: InvoicePdfService.prefCustomSignatureB64Key,
      fallbackAsset: 'assets/images/signature.png',
    );
    final sealImage = await InvoicePdfService.loadBrandingImage(
      prefs,
      prefB64Key: InvoicePdfService.prefCustomSealB64Key,
    );

    final cust = Map<String, dynamic>.from(dossier['customer'] as Map? ?? {});
    final displayName = InvoicePdfService.firstNonEmpty([
      cust['business_name']?.toString(),
      cust['name']?.toString(),
    ], fallback: 'Client');
    final fyLabel = (dossier['fyLabel'] ?? 'All Time').toString();
    final threshold = Map<String, dynamic>.from(dossier['threshold'] as Map? ?? {});
    final filings = List<Map<String, dynamic>>.from(dossier['filings'] as List? ?? const []);
    final notices = List<Map<String, dynamic>>.from(dossier['notices'] as List? ?? const []);
    final licenses = List<Map<String, dynamic>>.from(dossier['licenses'] as List? ?? const []);

    final pdf = pw.Document(title: 'Tax Health Dossier - $displayName');
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
        build: (_) => [
          pw.Text(firmName.toUpperCase(),
              style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
          if (firmAddr.isNotEmpty || firmMobile.isNotEmpty)
            pw.Text([firmAddr, if (firmMobile.isNotEmpty) 'Ph: $firmMobile'].where((s) => s.isNotEmpty).join(' | '),
                style: const pw.TextStyle(fontSize: 9)),
          pw.Divider(height: 16, color: PdfColors.blueGrey800),
          pw.Text('CLIENT ANNUAL TAX HEALTH & COMPLIANCE DOSSIER ($fyLabel)',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: PdfColors.indigo900)),
          pw.SizedBox(height: 8),
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              border: pw.Border.all(color: PdfColors.grey300),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text('Client: $displayName', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
                pw.Text(
                  'GSTIN: ${cust['gstin'] ?? 'N/A'}  |  PAN: ${cust['pan'] ?? 'N/A'}  |  GST Scheme: ${cust['gst_scheme'] ?? 'REGULAR_MONTHLY'}',
                  style: const pw.TextStyle(fontSize: 9.5),
                ),
                pw.Text(
                  'DSC Expiry: ${cust['dsc_expiry_date'] ?? 'Not Recorded'}  |  Mobile: ${cust['mobile'] ?? ''}',
                  style: const pw.TextStyle(fontSize: 9.5),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),
          pw.Text('1. FINANCIAL & GST THRESHOLD SNAPSHOT',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey900),
            cellStyle: const pw.TextStyle(fontSize: 9.5),
            headers: const ['Parameter', 'Value / Status'],
            data: [
              ['Total Billed ($fyLabel)', _rs(dossier['totalInvoiced'] as num?)],
              ['Total Paid', _rs(dossier['totalPaid'] as num?)],
              ['Outstanding Balance Due', _rs(dossier['outstanding'] as num?)],
              ['Govt Fee Recoverable (Rule 33)', _rs(dossier['govtFeeRecoverable'] as num?)],
              ['Physical Files Held In Office', '${dossier['docsInOfficeCount'] ?? 0} File(s)'],
              ['GST Threshold Status (${threshold['thresholdLabel'] ?? ''})', '${threshold['headline'] ?? 'Normal'}'],
              ['Advisory Action', '${threshold['recommendation'] ?? '-'}'],
            ],
          ),
          pw.SizedBox(height: 12),
          pw.Text('2. STATUTORY FILINGS SUMMARY (${filings.length} Record(s))',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 6),
          if (filings.isEmpty)
            pw.Text('No statutory filings recorded yet.', style: const pw.TextStyle(fontSize: 9.5))
          else
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.teal900),
              cellStyle: const pw.TextStyle(fontSize: 9),
              headers: const ['Return', 'Period', 'Due Date', 'Status', 'ARN / Ack No'],
              data: filings
                  .take(30)
                  .map((f) => [
                        (f['filing_type'] ?? '').toString(),
                        (f['period_label'] ?? '').toString(),
                        (f['due_date'] ?? '').toString(),
                        (f['status'] ?? '').toString(),
                        (f['arn_ack_no'] ?? '-').toString(),
                      ])
                  .toList(),
            ),
          pw.SizedBox(height: 12),
          pw.Text('3. OPEN NOTICES (${notices.length}) & REGISTERED LICENSES (${licenses.length})',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 6),
          if (notices.isEmpty && licenses.isEmpty)
            pw.Text('No pending tax notices or expiring licenses.', style: const pw.TextStyle(fontSize: 9.5))
          else ...[
            for (final n in notices.take(15))
              pw.Text(
                '• Notice [${n['authority']} u/s ${n['section_code']}] DIN: ${n['din_number'] ?? '-'} | Due: ${n['due_date']} | Status: ${n['status']}',
                style: const pw.TextStyle(fontSize: 9),
              ),
            for (final l in licenses.take(15))
              pw.Text(
                '• License [${l['license_type']}] No: ${l['license_number'] ?? '-'} | Expiry: ${l['expiry_date']} | Status: ${l['status']}',
                style: const pw.TextStyle(fontSize: 9),
              ),
          ],
          pw.SizedBox(height: 20),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.end,
            children: [
              if (sealImage != null)
                pw.Padding(
                  padding: const pw.EdgeInsets.only(right: 10),
                  child: pw.Image(sealImage, width: 44, height: 44),
                ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  if (sigImage != null) pw.Image(sigImage, width: 80, height: 28),
                  pw.Text('For $firmName', style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
                ],
              ),
            ],
          ),
        ],
      ),
    );
    return pdf.save();
  }

  /// Generates Monthly Staff Payslip PDF.
  static Future<Uint8List> generateSalarySlipPdf({
    required Map<String, dynamic> payroll,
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
    final firmName = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_name'),
    ], fallback: 'PS TAX CONSULTANCY');
    final firmAddr = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_address'),
      prefs.getString('address'),
    ]);
    final sigImage = await InvoicePdfService.loadBrandingImage(
      prefs,
      prefB64Key: InvoicePdfService.prefCustomSignatureB64Key,
      fallbackAsset: 'assets/images/signature.png',
    );
    final sealImage = await InvoicePdfService.loadBrandingImage(
      prefs,
      prefB64Key: InvoicePdfService.prefCustomSealB64Key,
    );

    final workDays = (payroll['working_days'] as num?)?.toDouble() ?? 26.0;
    final presDays = (payroll['present_days'] as num?)?.toDouble() ?? 26.0;
    final basicFull = (payroll['basic_salary'] as num?)?.toDouble() ?? 0.0;
    final proRatedBasic = workDays > 0
        ? double.parse((basicFull * (presDays / workDays)).toStringAsFixed(2))
        : basicFull;
    final commission = (payroll['filing_commission'] as num?)?.toDouble() ?? 0.0;
    final bonus = (payroll['bonus'] as num?)?.toDouble() ?? 0.0;
    final deductions = (payroll['deductions'] as num?)?.toDouble() ?? 0.0;
    final grossEarnings = proRatedBasic + commission + bonus;
    final netPay = (payroll['net_payable'] as num?)?.toDouble() ??
        (grossEarnings - deductions).clamp(0.0, double.infinity);

    final pdf = pw.Document(title: 'Payslip - ${payroll['staff_name'] ?? 'Staff'}');
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(firmName.toUpperCase(),
                style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold)),
            if (firmAddr.isNotEmpty)
              pw.Text(firmAddr, style: const pw.TextStyle(fontSize: 9.5)),
            pw.Divider(height: 18, color: PdfColors.blueGrey800),
            pw.Center(
              child: pw.Text(
                'SALARY SLIP / PAYSLIP — ${payroll['salary_month'] ?? ''}',
                style: pw.TextStyle(fontSize: 13.5, fontWeight: pw.FontWeight.bold),
              ),
            ),
            pw.SizedBox(height: 14),
            pw.TableHelper.fromTextArray(
              cellStyle: const pw.TextStyle(fontSize: 10),
              data: [
                ['Employee Name', '${payroll['staff_name'] ?? ''}', 'Role', '${payroll['role'] ?? 'STAFF'}'],
                ['Working Days', workDays.toStringAsFixed(1), 'Present / Leave', '${presDays.toStringAsFixed(1)} / ${((payroll['leave_days'] as num?)?.toDouble() ?? 0).toStringAsFixed(1)}'],
                ['Payment Status', '${payroll['payment_status'] ?? 'UNPAID'}', 'Mode / Date', '${payroll['payment_mode'] ?? 'Bank'} | ${payroll['paid_date'] ?? '-'}'],
              ],
            ),
            pw.SizedBox(height: 16),
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey900),
              cellStyle: const pw.TextStyle(fontSize: 10),
              headers: const ['Earnings / Deductions', 'Amount (INR)'],
              data: [
                ['Basic Salary (Earned on ${presDays.toStringAsFixed(1)}/${workDays.toStringAsFixed(1)} days)', _rs(proRatedBasic)],
                ['Return Filing Commission & Incentives', _rs(commission)],
                ['Performance Bonus / Allowance', _rs(bonus)],
                ['GROSS EARNINGS', _rs(grossEarnings)],
                ['Less: Advance / Leave / PF Deductions', '- ${_rs(deductions)}'],
                ['NET SALARY PAYABLE', _rs(netPay)],
              ],
            ),
            if ((payroll['notes'] ?? '').toString().trim().isNotEmpty) ...[
              pw.SizedBox(height: 12),
              pw.Text('Remarks: ${payroll['notes']}', style: const pw.TextStyle(fontSize: 9.5)),
            ],
            pw.Spacer(),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text('Employee Signature', style: const pw.TextStyle(fontSize: 9.5)),
                pw.Row(
                  children: [
                    if (sealImage != null)
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(right: 10),
                        child: pw.Image(sealImage, width: 44, height: 44),
                      ),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        if (sigImage != null) pw.Image(sigImage, width: 80, height: 28),
                        pw.Text('Authorized Signatory ($firmName)', style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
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
