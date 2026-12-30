import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show Uint8List, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MissingPluginException, PlatformException;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../widgets/app_lock_gate.dart';

class CsvExportService {
  static String sanitizeCsvCell(dynamic value) {
    final raw = (value ?? '').toString();
    final trimmed = raw.trimLeft();
    String safe = raw;
    if (trimmed.isNotEmpty) {
      final first = trimmed[0];
      if (first == '=' ||
          first == '@' ||
          first == '\t' ||
          first == '\r' ||
          ((first == '+' || first == '-') && num.tryParse(trimmed) == null)) {
        safe = "'$raw";
      }
    }
    return '"${safe.replaceAll('"', '""')}"';
  }

  static String _row(List<dynamic> cells) => cells.map(sanitizeCsvCell).join(',');

  static String buildExpensesCsv(List<Map<String, dynamic>> expenses) {
    final buf = StringBuffer();
    buf.writeln(_row([
      'Date',
      'Title',
      'Category',
      'Vendor',
      'Payment Mode',
      'Amount (INR)',
      'Input GST / ITC (INR)',
      'Notes',
    ]));
    for (final e in expenses) {
      final amt = (e['amount'] as num?)?.toDouble() ?? 0.0;
      final gst = (e['gst_amount'] as num?)?.toDouble() ?? 0.0;
      buf.writeln(_row([
        e['expense_date'] ?? '',
        e['title'] ?? '',
        e['category'] ?? '',
        e['vendor_name'] ?? '',
        e['payment_mode'] ?? '',
        amt.toStringAsFixed(2),
        gst.toStringAsFixed(2),
        e['notes'] ?? '',
      ]));
    }
    return buf.toString();
  }

  static String buildCashbookCsv(List<Map<String, dynamic>> entries) {
    final buf = StringBuffer();
    buf.writeln(_row([
      'Date',
      'Type',
      'Party / Expense',
      'Details',
      'Mode',
      'Inflow (+)',
      'Outflow (-)',
    ]));
    for (final e in entries) {
      final entryType = (e['type'] ?? '').toString().trim().toUpperCase();
      final amt = (e['amount'] as num?)?.toDouble() ?? 0.0;
      final isIn = entryType == 'IN';
      final isContra = entryType == 'CONTRA';
      final typeLabel = isContra
          ? 'CONTRA'
          : (isIn ? 'CASH IN' : 'CASH OUT');
      final inflowStr = isIn ? amt.toStringAsFixed(2) : '0.00';
      final outflowStr = (isIn || isContra) ? '0.00' : amt.toStringAsFixed(2);
      buf.writeln(_row([
        e['date'] ?? '',
        typeLabel,
        e['title'] ?? '',
        e['subtitle'] ?? '',
        e['mode'] ?? '',
        inflowStr,
        outflowStr,
      ]));
    }
    return buf.toString();
  }

  static String buildPartiesCsv(
    List<Map<String, dynamic>> customers,
    Map<int, Map<String, double>> summaries,
  ) {
    final buf = StringBuffer();
    buf.writeln(_row([
      'Client Name',
      'Business / Trade Name',
      'Mobile',
      'GSTIN',
      'PAN',
      'Total Invoiced',
      'Total Paid',
      'Credit Notes',
      'Outstanding Balance',
    ]));
    for (final c in customers) {
      final cid = (c['id'] as num?)?.toInt() ?? 0;
      final s = summaries[cid] ?? const <String, double>{};
      buf.writeln(_row([
        c['name'] ?? '',
        c['business_name'] ?? '',
        c['mobile'] ?? '',
        c['gstin'] ?? '',
        c['pan'] ?? '',
        (s['invoiced'] ?? 0.0).toStringAsFixed(2),
        (s['paid'] ?? 0.0).toStringAsFixed(2),
        (s['credit_notes'] ?? 0.0).toStringAsFixed(2),
        (s['outstanding'] ?? 0.0).toStringAsFixed(2),
      ]));
    }
    return buf.toString();
  }

  static String buildComplianceCsv(List<Map<String, dynamic>> filings) {
    final buf = StringBuffer();
    buf.writeln(_row([
      'Client',
      'GSTIN',
      'Filing Type',
      'Period',
      'Due Date',
      'Status',
      'Filed Date',
      'ARN / Ack No',
      'Fee (INR)',
      'Notes',
    ]));
    for (final f in filings) {
      final fee = (f['fee_amount'] as num?)?.toDouble() ?? 0.0;
      buf.writeln(_row([
        f['client_name'] ?? '',
        f['client_gstin'] ?? '',
        f['filing_type'] ?? '',
        f['period_label'] ?? '',
        f['due_date'] ?? '',
        f['status'] ?? 'PENDING',
        f['filed_date'] ?? '',
        f['arn_ack_no'] ?? '',
        fee.toStringAsFixed(2),
        f['notes'] ?? '',
      ]));
    }
    return buf.toString();
  }

  static String buildAuditLogsCsv(List<Map<String, dynamic>> logs) {
    final buf = StringBuffer();
    buf.writeln(_row([
      'Timestamp (UTC)',
      'Operator / Staff',
      'Action',
      'Entity',
      'Entity ID',
      'Summary',
    ]));
    for (final l in logs) {
      buf.writeln(_row([
        l['created_at'] ?? '',
        l['staff_name'] ?? '',
        l['action'] ?? '',
        l['entity_type'] ?? '',
        l['entity_id']?.toString() ?? '',
        l['summary'] ?? '',
      ]));
    }
    return buf.toString();
  }

  static String buildHsnSacSummaryCsv(List<Map<String, dynamic>> rows) {
    final buf = StringBuffer();
    buf.writeln(_row([
      'HSN / SAC Code',
      'Description',
      'UQC',
      'GST Rate (%)',
      'Total Quantity',
      'Total Value (INR)',
      'Taxable Value (INR)',
      'CGST (INR)',
      'SGST (INR)',
      'IGST (INR)',
    ]));
    for (final r in rows) {
      buf.writeln(_row([
        r['hsn_sac'] ?? '998233',
        r['description'] ?? '',
        r['uqc'] ?? 'OTH-OTHERS',
        ((r['gst_rate'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
        ((r['total_qty'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
        ((r['total_value'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
        ((r['taxable_value'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
        ((r['cgst'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
        ((r['sgst'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
        ((r['igst'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
      ]));
    }
    return buf.toString();
  }

  static String buildTds26asCsv(List<Map<String, dynamic>> rows) {
    final buf = StringBuffer();
    buf.writeln(_row([
      'Payment Date',
      'Client Name',
      'Client PAN',
      'Invoice Number',
      'Mode',
      'Cash Received (INR)',
      'TDS Deducted (INR)',
      'Total Settled (INR)',
      'Notes',
    ]));
    for (final r in rows) {
      final cash = (r['amount'] as num?)?.toDouble() ?? 0.0;
      final tds = (r['tds_amount'] as num?)?.toDouble() ?? 0.0;
      buf.writeln(_row([
        r['payment_date'] ?? '',
        r['customer_name'] ?? '',
        r['customer_pan'] ?? '',
        r['invoice_number'] ?? 'Advance / Unlinked',
        r['payment_mode'] ?? '',
        cash.toStringAsFixed(2),
        tds.toStringAsFixed(2),
        (cash + tds).toStringAsFixed(2),
        r['notes'] ?? '',
      ]));
    }
    return buf.toString();
  }

  static String buildGstr2bReconciliationCsv(
      List<Map<String, dynamic>> entries) {
    final buf = StringBuffer();
    buf.writeln(_row([
      'Match Status',
      'Supplier GSTIN',
      'Supplier Name',
      'Invoice / Ref No',
      '2B Taxable / Tax (INR)',
      'Books GST / ITC (INR)',
      'Difference (INR)',
    ]));
    for (final e in entries) {
      final pTax = (e['portal_tax'] as num?)?.toDouble() ?? 0.0;
      final bTax = (e['books_tax'] as num?)?.toDouble() ?? 0.0;
      buf.writeln(_row([
        e['status'] ?? '',
        e['gstin'] ?? '',
        e['supplier_name'] ?? '',
        e['invoice_no'] ?? '',
        pTax.toStringAsFixed(2),
        bTax.toStringAsFixed(2),
        (pTax - bTax).toStringAsFixed(2),
      ]));
    }
    return buf.toString();
  }

  static String buildFinalAccountsCsv({
    required String entityName,
    required String fyLabel,
    required List<Map<String, dynamic>> trialBalanceRows,
    required List<Map<String, dynamic>> pnlRows,
    required List<Map<String, dynamic>> balanceSheetRows,
  }) {
    final buf = StringBuffer();
    buf.writeln(_row(['FINAL ACCOUNTS EXPORT', entityName, fyLabel]));
    buf.writeln('');
    buf.writeln(_row(['TRIAL BALANCE', 'Head of Account', 'Debit (INR)', 'Credit (INR)']));
    for (final r in trialBalanceRows) {
      buf.writeln(_row([
        r['group'] ?? '',
        r['account'] ?? '',
        ((r['debit'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
        ((r['credit'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
      ]));
    }
    buf.writeln('');
    buf.writeln(_row(['TRADING & PROFIT AND LOSS ACCOUNT', 'Particulars', 'Amount (INR)']));
    for (final r in pnlRows) {
      buf.writeln(_row([
        r['side'] ?? '',
        r['label'] ?? '',
        ((r['amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
      ]));
    }
    buf.writeln('');
    buf.writeln(_row(['BALANCE SHEET', 'Particulars', 'Amount (INR)']));
    for (final r in balanceSheetRows) {
      buf.writeln(_row([
        r['side'] ?? '',
        r['label'] ?? '',
        ((r['amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
      ]));
    }
    return buf.toString();
  }

  static String buildAisReconciliationCsv(List<Map<String, dynamic>> rows) {
    final buf = StringBuffer();
    buf.writeln(_row([
      'Status',
      'Category / Source',
      'Deductor / Payer',
      'TAN / PAN',
      'AIS / 26AS Amount (INR)',
      'Books Amount (INR)',
      'TDS in 26AS (INR)',
      'Books TDS (INR)',
      'Difference (INR)',
    ]));
    for (final r in rows) {
      final aisAmt = (r['ais_amount'] as num?)?.toDouble() ?? 0.0;
      final bookAmt = (r['books_amount'] as num?)?.toDouble() ?? 0.0;
      final aisTds = (r['ais_tds'] as num?)?.toDouble() ?? 0.0;
      final bookTds = (r['books_tds'] as num?)?.toDouble() ?? 0.0;
      buf.writeln(_row([
        r['status'] ?? '',
        r['category'] ?? '',
        r['deductor_name'] ?? '',
        r['tan_pan'] ?? '',
        aisAmt.toStringAsFixed(2),
        bookAmt.toStringAsFixed(2),
        aisTds.toStringAsFixed(2),
        bookTds.toStringAsFixed(2),
        (aisAmt - bookAmt).toStringAsFixed(2),
      ]));
    }
    return buf.toString();
  }

  static String buildStaffPayrollCsv(List<Map<String, dynamic>> rows) {
    final buf = StringBuffer();
    buf.writeln(_row([
      'Salary Month',
      'Staff Name',
      'Role',
      'Working Days',
      'Present Days',
      'Leave Days',
      'Basic Salary',
      'Filing Commission',
      'Bonus',
      'Deductions',
      'Net Payable (INR)',
      'Status',
      'Payment Mode',
      'Paid Date',
    ]));
    for (final r in rows) {
      buf.writeln(_row([
        r['salary_month'] ?? '',
        r['staff_name'] ?? '',
        r['role'] ?? '',
        r['working_days'] ?? 0,
        r['present_days'] ?? 0,
        r['leave_days'] ?? 0,
        ((r['basic_salary'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
        ((r['filing_commission'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
        ((r['bonus'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
        ((r['deductions'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
        ((r['net_payable'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
        r['payment_status'] ?? 'UNPAID',
        r['payment_mode'] ?? '',
        r['paid_date'] ?? '',
      ]));
    }
    return buf.toString();
  }

  static Uint8List encodeCsvWithBom(String csvContent) {
    const bom = [0xEF, 0xBB, 0xBF];
    final normalized =
        csvContent.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n');
    final body = utf8.encode(normalized);
    return Uint8List.fromList([...bom, ...body]);
  }

  static Future<void> saveOrShareCsv({
    required BuildContext context,
    required String fileName,
    required String csvContent,
    bool share = false,
  }) async {
    final safeName = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final bytes = encodeCsvWithBom(csvContent);

    Future<void> saveViaPicker() async {
      final savedUri = await AppLockGate.runWithoutLock(
        () => FilePicker.saveFile(
          dialogTitle: 'Save CSV Export',
          fileName: safeName,
          bytes: bytes,
          type: FileType.custom,
          allowedExtensions: ['csv'],
        ),
      );
      final hasNativeUri =
          savedUri != null && savedUri.toString().trim().isNotEmpty;
      if (hasNativeUri &&
          !kIsWeb &&
          (savedUri.scheme == 'file' || savedUri.scheme.isEmpty)) {
        final file = File(savedUri.toFilePath());
        await file.writeAsBytes(bytes, flush: true);
      }
      if (!hasNativeUri && !kIsWeb) return;
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Exported $safeName successfully!'),
          backgroundColor: const Color(0xFF0F172A),
        ),
      );
    }

    if (share) {
      try {
        late final ShareResult result;
        if (kIsWeb) {
          result = await AppLockGate.runWithoutLock(
            () => SharePlus.instance.share(
              ShareParams(
                subject: safeName,
                files: [
                  XFile.fromData(bytes, name: safeName, mimeType: 'text/csv'),
                ],
                fileNameOverrides: [safeName],
              ),
            ),
          );
        } else {
          final dir = await getTemporaryDirectory();
          final file = File('${dir.path}${Platform.pathSeparator}$safeName');
          await file.writeAsBytes(bytes, flush: true);
          result = await AppLockGate.runWithoutLock(
            () => SharePlus.instance.share(
              ShareParams(
                subject: safeName,
                files: [XFile(file.path, name: safeName, mimeType: 'text/csv')],
                fileNameOverrides: [safeName],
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
      return;
    }

    await saveViaPicker();
  }
}
