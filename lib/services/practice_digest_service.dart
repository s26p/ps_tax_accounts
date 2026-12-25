import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

import 'invoice_pdf_service.dart';
import 'payment_reminder_service.dart';

class PracticeDigestService {
  static String formatHoursMinutes(int totalMinutes) {
    if (totalMinutes <= 0) return '0m';
    final hrs = totalMinutes ~/ 60;
    final mins = totalMinutes % 60;
    if (hrs == 0) return '${mins}m';
    if (mins == 0) return '${hrs}h';
    return '${hrs}h ${mins}m';
  }

  static String _rs(num? value) =>
      'Rs. ${(value ?? 0).toDouble().toStringAsFixed(2)}';

  static String buildWhatsAppDigest(
    Map<String, dynamic> snap, {
    String? businessName,
  }) {
    final firm = (businessName ?? 'PS TAX CONSULTANCY').trim();
    final date = (snap['date'] ?? DateTime.now().toIso8601String().split('T').first).toString();
    final sales = (snap['todaySales'] as num?)?.toDouble() ?? 0.0;
    final collected = (snap['todayCollected'] as num?)?.toDouble() ?? 0.0;
    final expenses = (snap['todayExpenses'] as num?)?.toDouble() ?? 0.0;
    final overdue = (snap['overdueCount'] as num?)?.toInt() ?? 0;
    final tasks = (snap['openTasksCount'] as num?)?.toInt() ?? 0;
    final notices = (snap['openNoticesCount'] as num?)?.toInt() ?? 0;
    final dsc = (snap['expiringDscCount'] as num?)?.toInt() ?? 0;
    final unbilledMins = (snap['unbilledMinutes'] as num?)?.toInt() ?? 0;
    final msmeAlerts = (snap['msme43bAlertCount'] as num?)?.toInt() ?? 0;
    final openJobs = (snap['openServiceJobsCount'] as num?)?.toInt() ?? 0;
    final expLic = (snap['expiringLicensesCount'] as num?)?.toInt() ?? 0;
    final openLeads = (snap['pendingEnquiriesCount'] as num?)?.toInt() ?? 0;
    final docsInOffice = (snap['docsInOfficeCount'] as num?)?.toInt() ?? 0;

    return [
      '*$firm — Daily Practice EOD Digest*',
      'Date: $date',
      '',
      '*Today Cash & Billing*',
      '- Billed Today: Rs. ${sales.toStringAsFixed(2)}',
      '- Collected Today: Rs. ${collected.toStringAsFixed(2)}',
      '- Expenses Today: Rs. ${expenses.toStringAsFixed(2)}',
      '',
      '*Practice Watchlist*',
      '- Overdue Invoices: $overdue',
      '- Open Staff Tasks: $tasks',
      '- Open Tax Notices: $notices',
      '- Expiring DSC (<=30d): $dsc',
      '- Unbilled Staff Time: ${formatHoursMinutes(unbilledMins)}',
      '- MSME 43B(h) Alerts (>=35d): $msmeAlerts',
      '- Service Desk Open Jobs: $openJobs',
      '- Expiring Licenses (<=60d): $expLic',
      '- Active Leads / Enquiries: $openLeads',
      '- Physical Files In Office: $docsInOffice',
    ].join('\n');
  }

  static Future<bool> sendDigestToWhatsApp({
    required String rawPhone,
    required Map<String, dynamic> snap,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final firm = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_name'),
    ], fallback: 'PS TAX CONSULTANCY');
    final msg = buildWhatsAppDigest(snap, businessName: firm);
    return PaymentReminderService.sendWhatsApp(
      rawPhone: rawPhone,
      message: msg,
    );
  }

  static Future<Uint8List> generateEodDigestPdf(
    Map<String, dynamic> snap,
  ) async {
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

    final date = (snap['date'] ?? DateTime.now().toIso8601String().split('T').first).toString();
    final unbilledMins = (snap['unbilledMinutes'] as num?)?.toInt() ?? 0;

    final pdf = pw.Document(title: 'EOD Practice Digest - $date');

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
        build: (_) => pw.Column(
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
            pw.Divider(height: 18, color: PdfColors.blueGrey800),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'DAILY PRACTICE EOD DIGEST',
                  style: pw.TextStyle(fontSize: 13.5, fontWeight: pw.FontWeight.bold),
                ),
                pw.Text(
                  'Date: $date',
                  style: const pw.TextStyle(fontSize: 10),
                ),
              ],
            ),
            pw.SizedBox(height: 14),
            pw.Text(
              'Today Cashflow & Billing Snapshot',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 6),
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey900),
              cellStyle: const pw.TextStyle(fontSize: 10),
              headers: const ['Metric', 'Amount'],
              data: [
                ['Billed Today (Invoices)', _rs(snap['todaySales'] as num?)],
                ['Collected Today (Receipts)', _rs(snap['todayCollected'] as num?)],
                ['Expenses Today', _rs(snap['todayExpenses'] as num?)],
              ],
            ),
            pw.SizedBox(height: 16),
            pw.Text(
              'Compliance & Office Watchlist',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 6),
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.indigo900),
              cellStyle: const pw.TextStyle(fontSize: 10),
              headers: const ['Tracker Item', 'Status / Count'],
              data: [
                ['Overdue Customer Invoices', '${snap['overdueCount'] ?? 0}'],
                ['Open Staff Tasks (Pending Filing)', '${snap['openTasksCount'] ?? 0}'],
                ['Open Tax Notices (Portal)', '${snap['openNoticesCount'] ?? 0}'],
                ['DSC Expiring within 30 Days', '${snap['expiringDscCount'] ?? 0}'],
                ['Unbilled Staff Hours Logged', formatHoursMinutes(unbilledMins)],
                ['MSME Sec 43B(h) Bills (>=35d Unpaid)', '${snap['msme43bAlertCount'] ?? 0}'],
                ['Open Registration / Service Jobs', '${snap['openServiceJobsCount'] ?? 0}'],
                ['Expiring Client Licenses (<=60d)', '${snap['expiringLicensesCount'] ?? 0}'],
                ['Pending Client Enquiries / Leads', '${snap['pendingEnquiriesCount'] ?? 0}'],
                ['Physical Files / DSC In Office', '${snap['docsInOfficeCount'] ?? 0}'],
              ],
            ),
            pw.Spacer(),
            pw.Divider(color: PdfColors.grey400),
            pw.Text(
              'Generated by $businessName Practice Suite',
              style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700),
            ),
          ],
        ),
      ),
    );

    return pdf.save();
  }
}
