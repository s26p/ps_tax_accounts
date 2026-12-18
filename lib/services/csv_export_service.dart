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
      final isIn = (e['type'] ?? '').toString().toUpperCase() == 'IN';
      final amt = (e['amount'] as num?)?.toDouble() ?? 0.0;
      buf.writeln(_row([
        e['date'] ?? '',
        isIn ? 'CASH IN' : 'CASH OUT',
        e['title'] ?? '',
        e['subtitle'] ?? '',
        e['mode'] ?? '',
        isIn ? amt.toStringAsFixed(2) : '0.00',
        isIn ? '0.00' : amt.toStringAsFixed(2),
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
        if (result.status == ShareResultStatus.unavailable) {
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
