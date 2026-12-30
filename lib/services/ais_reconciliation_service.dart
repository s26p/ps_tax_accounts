import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

import 'invoice_pdf_service.dart';

class AisReconciliationService {
  static double _r2(double v) => double.parse(v.toStringAsFixed(2));

  static double _asDouble(dynamic v) {
    if (v is num) return v.toDouble();
    if (v == null) return 0.0;
    final cleaned = v.toString().replaceAll(',', '').trim();
    return double.tryParse(cleaned) ?? 0.0;
  }

  static List<String> _splitCsvRow(String line, String sep) {
    if (sep == '\t') {
      return line.split('\t').map((c) => c.trim()).toList();
    }
    final out = <String>[];
    final buf = StringBuffer();
    bool inQuotes = false;
    for (int i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == ',' && !inQuotes) {
        out.add(buf.toString().trim());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    out.add(buf.toString().trim());
    return out;
  }

  /// Parses Income Tax Portal AIS / TIS / Form 26AS CSV, TSV, or JSON into normalized rows:
  /// {'category', 'deductor_name', 'tan_pan', 'amount', 'tds_amount'}
  static List<Map<String, dynamic>> parseAisOr26AsText(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return [];
    final out = <Map<String, dynamic>>[];

    if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        final list = decoded is List
            ? decoded
            : (decoded is Map
                ? (decoded['records'] ??
                    decoded['ais'] ??
                    decoded['tis'] ??
                    decoded['entries'] ??
                    [])
                : []);
        if (list is List) {
          for (final item in list) {
            if (item is! Map) continue;
            out.add({
              'category': (item['category'] ?? item['infoCode'] ?? item['section'] ?? 'INCOME').toString().trim(),
              'deductor_name': (item['deductor_name'] ?? item['sourceName'] ?? item['name'] ?? 'Deductor').toString().trim(),
              'tan_pan': (item['tan_pan'] ?? item['tan'] ?? item['pan'] ?? '').toString().trim().toUpperCase(),
              'amount': _asDouble(item['amount'] ?? item['grossAmount'] ?? item['reportedValue']),
              'tds_amount': _asDouble(item['tds_amount'] ?? item['tds'] ?? item['taxDeducted']),
            });
          }
        }
        if (out.isNotEmpty) return out;
      } catch (_) {}
    }

    // CSV / TSV: Category, Deductor Name, TAN/PAN, Amount, TDS
    final lines = trimmed
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    for (int i = 0; i < lines.length; i++) {
      final sep = lines[i].contains('\t') && !lines[i].contains(',') ? '\t' : ',';
      final cols = _splitCsvRow(lines[i], sep);
      if (cols.length < 3) continue;
      final firstLower = cols[0].toLowerCase();
      if (i == 0 &&
          (firstLower.contains('category') ||
              firstLower.contains('deductor') ||
              firstLower.contains('source') ||
              firstLower.contains('section'))) {
        continue;
      }
      if (cols.length >= 4 && double.tryParse(cols[3].replaceAll(',', '')) != null) {
        out.add({
          'category': cols[0],
          'deductor_name': cols[1],
          'tan_pan': cols[2].toUpperCase(),
          'amount': double.tryParse(cols[3].replaceAll(',', '')) ?? 0.0,
          'tds_amount': cols.length > 4
              ? (double.tryParse(cols[4].replaceAll(',', '')) ?? 0.0)
              : 0.0,
        });
      } else {
        // Fallback 3+ cols: Deductor, Amount, TDS
        out.add({
          'category': '26AS/AIS',
          'deductor_name': cols[0],
          'tan_pan': cols.length > 3 ? cols[1].toUpperCase() : '',
          'amount': double.tryParse(cols[1].replaceAll(',', '')) ?? 0.0,
          'tds_amount': cols.length > 2
              ? (double.tryParse(cols[2].replaceAll(',', '')) ?? 0.0)
              : 0.0,
        });
      }
    }
    return out;
  }

  /// Compares Portal AIS / 26AS rows against Book records (Invoices + TDS Receipts)
  /// producing status: MATCHED | AMOUNT_MISMATCH | ONLY_IN_AIS | ONLY_IN_BOOKS
  static List<Map<String, dynamic>> reconcile({
    required List<Map<String, dynamic>> aisEntries,
    required List<Map<String, dynamic>> bookEntries,
  }) {
    final unmatchedBooks = bookEntries.map((e) => Map<String, dynamic>.from(e)).toList();
    final matchedIdx = <int>{};
    final out = <Map<String, dynamic>>[];

    for (final a in aisEntries) {
      final aName = (a['deductor_name'] ?? '').toString().trim().toLowerCase();
      final aTan = (a['tan_pan'] ?? '').toString().trim().toUpperCase();
      final aAmt = _r2((a['amount'] as num?)?.toDouble() ?? 0.0);
      final aTds = _r2((a['tds_amount'] as num?)?.toDouble() ?? 0.0);

      int bestIdx = -1;
      for (int i = 0; i < unmatchedBooks.length; i++) {
        if (matchedIdx.contains(i)) continue;
        final b = unmatchedBooks[i];
        final bTan = (b['tan_pan'] ?? '').toString().trim().toUpperCase();
        final bName = (b['deductor_name'] ?? b['customer_name'] ?? '').toString().trim().toLowerCase();
        if (aTan.isNotEmpty && bTan.isNotEmpty && aTan == bTan) {
          bestIdx = i;
          break;
        }
        if (aName.isNotEmpty &&
            bName.isNotEmpty &&
            (bName.contains(aName) || aName.contains(bName))) {
          bestIdx = i;
          break;
        }
      }

      if (bestIdx < 0) {
        out.add({
          'status': 'ONLY_IN_AIS',
          'category': a['category'] ?? 'AIS',
          'deductor_name': a['deductor_name'] ?? 'Unknown',
          'tan_pan': aTan,
          'ais_amount': aAmt,
          'books_amount': 0.0,
          'ais_tds': aTds,
          'books_tds': 0.0,
        });
      } else {
        matchedIdx.add(bestIdx);
        final b = unmatchedBooks[bestIdx];
        final bAmt = _r2((b['amount'] as num?)?.toDouble() ?? 0.0);
        final bTds = _r2((b['tds_amount'] as num?)?.toDouble() ?? 0.0);
        final amtMatch = (aAmt - bAmt).abs() <= 10.0 && (aTds - bTds).abs() <= 5.0;
        out.add({
          'status': amtMatch ? 'MATCHED' : 'AMOUNT_MISMATCH',
          'category': a['category'] ?? b['category'] ?? 'INCOME',
          'deductor_name': a['deductor_name'] ?? b['deductor_name'] ?? '',
          'tan_pan': aTan.isNotEmpty ? aTan : (b['tan_pan'] ?? ''),
          'ais_amount': aAmt,
          'books_amount': bAmt,
          'ais_tds': aTds,
          'books_tds': bTds,
        });
      }
    }

    for (int i = 0; i < unmatchedBooks.length; i++) {
      if (matchedIdx.contains(i)) continue;
      final b = unmatchedBooks[i];
      out.add({
        'status': 'ONLY_IN_BOOKS',
        'category': b['category'] ?? 'BOOKS',
        'deductor_name': b['deductor_name'] ?? b['customer_name'] ?? 'Client',
        'tan_pan': (b['tan_pan'] ?? '').toString().toUpperCase(),
        'ais_amount': 0.0,
        'books_amount': _r2((b['amount'] as num?)?.toDouble() ?? 0.0),
        'ais_tds': 0.0,
        'books_tds': _r2((b['tds_amount'] as num?)?.toDouble() ?? 0.0),
      });
    }

    return out;
  }

  static Future<Uint8List> generateReconciliationPdf({
    required String clientName,
    required String fyLabel,
    required List<Map<String, dynamic>> rows,
  }) async {
    final pdfTheme = await InvoicePdfService.loadPdfTheme();

    final prefs = await SharedPreferences.getInstance();
    final firmName = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_name'),
    ], fallback: 'PS TAX CONSULTANCY');

    String rs(num? v) => 'Rs. ${(v ?? 0).toDouble().toStringAsFixed(0)}';
    final totalAis = rows.fold<double>(0.0, (s, r) => s + ((r['ais_amount'] as num?)?.toDouble() ?? 0.0));
    final totalBooks = rows.fold<double>(0.0, (s, r) => s + ((r['books_amount'] as num?)?.toDouble() ?? 0.0));
    final totalAisTds = rows.fold<double>(0.0, (s, r) => s + ((r['ais_tds'] as num?)?.toDouble() ?? 0.0));
    final totalBookTds = rows.fold<double>(0.0, (s, r) => s + ((r['books_tds'] as num?)?.toDouble() ?? 0.0));

    final pdf = pw.Document(title: 'AIS / 26AS Reconciliation - $clientName');
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        theme: pdfTheme,
        build: (_) => [
          pw.Text('$firmName — AIS / TIS & FORM 26AS RECONCILIATION',
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 3),
          pw.Text('Assessee: $clientName   |   Financial Year: $fyLabel',
              style: const pw.TextStyle(fontSize: 10)),
          pw.Divider(height: 14),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey900),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
            headers: const [
              'Status',
              'Category',
              'Deductor / Payer',
              'TAN/PAN',
              'AIS Income',
              'Books Income',
              'AIS TDS',
              'Books TDS',
              'Variance',
            ],
            data: rows.map((r) {
              final ais = (r['ais_amount'] as num?)?.toDouble() ?? 0.0;
              final bk = (r['books_amount'] as num?)?.toDouble() ?? 0.0;
              return [
                (r['status'] ?? '').toString().replaceAll('_', ' '),
                (r['category'] ?? '').toString(),
                (r['deductor_name'] ?? '').toString(),
                (r['tan_pan'] ?? '').toString(),
                rs(ais),
                rs(bk),
                rs(r['ais_tds'] as num?),
                rs(r['books_tds'] as num?),
                rs(ais - bk),
              ];
            }).toList(),
          ),
          pw.SizedBox(height: 12),
          pw.Text(
            'Totals — AIS Income: ${rs(totalAis)} vs Books Income: ${rs(totalBooks)} | AIS TDS: ${rs(totalAisTds)} vs Books TDS: ${rs(totalBookTds)}',
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
    );
    return pdf.save();
  }
}
