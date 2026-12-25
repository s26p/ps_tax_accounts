import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';
import 'invoice_pdf_service.dart';

class CustomerLedgerPdfService {
  static const PdfColor _brandRed = PdfColor.fromInt(0xFFB91C1C);
  static const PdfColor _darkBlack = PdfColor.fromInt(0xFF0F172A);
  static const PdfColor _lightGrey = PdfColor.fromInt(0xFFF8FAFC);
  static const PdfColor _textDark = PdfColor.fromInt(0xFF222222);
  static const PdfColor _textMuted = PdfColor.fromInt(0xFF666666);
  static const PdfColor _borderGrey = PdfColor.fromInt(0xFFE0E0E0);
  static const PdfColor _greenPaid = PdfColor.fromInt(0xFF0F9D58);

  static String _money(num value) => 'Rs. ${value.toStringAsFixed(2)}';

  static String _formatDate(dynamic value) {
    if (value == null) return '-';
    final parsed = FinancialYear.parseDate(value);
    if (parsed == null) return value.toString();
    return '${parsed.day.toString().padLeft(2, '0')}-${parsed.month.toString().padLeft(2, '0')}-${parsed.year}';
  }

  static Future<Uint8List> generateLedgerPdf({
    required Map<String, dynamic> ledgerData,
    String? fyFilter,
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

    final pdf = pw.Document();
    final prefs = await SharedPreferences.getInstance();

    final businessName = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_name'),
    ], fallback: 'PS TAX CONSULTANCY');
    final businessTagline = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_tagline'),
    ], fallback: 'Taxation, GST, Auditing & Accounting Services');
    final businessAddress = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_address'),
      prefs.getString('address'),
    ]);
    final businessMobile = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_mobile'),
      prefs.getString('business_phone'),
      prefs.getString('business_whatsapp'),
    ]);
    final businessEmail = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_email'),
    ]);
    final businessGstin = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_gstin'),
      prefs.getString('gstin'),
    ]);

    // Bank Details
    final bankName = InvoicePdfService.firstNonEmpty([
      prefs.getString('bank_name'),
    ]);
    final bankHolder = InvoicePdfService.firstNonEmpty([
      prefs.getString('bank_account_holder'),
    ], fallback: businessName);
    final bankAcc = InvoicePdfService.firstNonEmpty([
      prefs.getString('bank_account_number'),
      prefs.getString('account_number'),
    ]);
    final bankIfsc = InvoicePdfService.firstNonEmpty([
      prefs.getString('bank_ifsc'),
      prefs.getString('ifsc_code'),
    ]);
    final bankBranch = InvoicePdfService.firstNonEmpty([
      prefs.getString('bank_branch'),
      prefs.getString('branch'),
    ]);
    final upiId = InvoicePdfService.firstNonEmpty([
      prefs.getString('bank_upi'),
      prefs.getString('upi_id'),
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
    final signatureImage = showSig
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
    final hasBankDetails = bankName.isNotEmpty ||
        bankAcc.isNotEmpty ||
        bankIfsc.isNotEmpty ||
        bankBranch.isNotEmpty ||
        upiId.isNotEmpty;

    final customer = ledgerData['customer'] as Map<String, dynamic>? ?? {};
    final rawTransactions =
        (ledgerData['transactions'] as List?)?.whereType<Map<String, dynamic>>().toList() ??
            [];

    // Filter by Financial Year if selected & carry forward prior-FY opening balance
    double openingBalance = 0.0;
    final List<Map<String, dynamic>> filteredTx;
    if (fyFilter != null && fyFilter != FinancialYear.allTime) {
      final fyRange = FinancialYear.getRange(fyFilter);
      final inPeriod = <Map<String, dynamic>>[];
      for (final tx in rawTransactions) {
        final rawDate = tx['date_str'] ?? tx['date'];
        if (FinancialYear.matches(rawDate, fyFilter)) {
          inPeriod.add(tx);
        } else if (fyRange != null) {
          final parsed = FinancialYear.parseDate(rawDate);
          if (parsed != null && parsed.isBefore(fyRange.start)) {
            final d = (tx['debit'] as num?)?.toDouble() ?? 0.0;
            final c = (tx['credit'] as num?)?.toDouble() ?? 0.0;
            openingBalance += (d - c);
          }
        }
      }
      filteredTx = inPeriod;
    } else {
      filteredTx = rawTransactions;
    }

    // Recalculate totals for the filtered set without mutating caller maps
    double totalDebit = 0.0;
    double totalCredit = 0.0;
    double running = openingBalance;
    final transactions = <Map<String, dynamic>>[];

    for (final tx in filteredTx) {
      final debit = (tx['debit'] as num?)?.toDouble() ?? 0.0;
      final credit = (tx['credit'] as num?)?.toDouble() ?? 0.0;
      totalDebit += debit;
      totalCredit += credit;
      running += (debit - credit);
      transactions.add(
        Map<String, dynamic>.from(tx)..['running_balance'] = running,
      );
    }

    final rawClosingBalance = openingBalance + totalDebit - totalCredit;
    final closingBalanceLabel = rawClosingBalance < -0.009
        ? '${_money(rawClosingBalance.abs())} Cr.'
        : _money(rawClosingBalance.abs() < 0.005 ? 0.0 : rawClosingBalance);

    final upiUri = (upiId.isNotEmpty && rawClosingBalance > 0.01)
        ? InvoicePdfService.buildUpiUri(
            upiId: upiId,
            businessName: businessName,
            amount: rawClosingBalance,
          )
        : '';

    final customerName =
        (customer['name'] ?? customer['customer_name'] ?? 'Customer').toString();
    final customerTrade = customer['business_name']?.toString() ?? '';
    final customerMobile = customer['mobile']?.toString() ?? '';
    final customerEmail = customer['email']?.toString() ?? '';
    final customerGstin = customer['gstin']?.toString() ?? '';
    final customerPan = customer['pan']?.toString() ?? '';
    final customerAddress = customer['address']?.toString() ?? '';

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
        build: (pw.Context context) {
          return [
            // ----------------------------------------------------
            // HEADER BAR
            // ----------------------------------------------------
            pw.Container(
              padding: const pw.EdgeInsets.only(bottom: 12),
              decoration: const pw.BoxDecoration(
                border: pw.Border(
                  bottom: pw.BorderSide(color: _brandRed, width: 2.5),
                ),
              ),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  if (logoImage != null) ...[
                    pw.Image(logoImage, width: 42, height: 42),
                    pw.SizedBox(width: 10),
                  ],
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          businessName.toUpperCase(),
                          style: pw.TextStyle(
                            fontSize: 18,
                            fontWeight: pw.FontWeight.bold,
                            color: _darkBlack,
                          ),
                        ),
                        pw.SizedBox(height: 3),
                        pw.Text(
                          businessTagline,
                          style: const pw.TextStyle(
                            fontSize: 9,
                            color: _textMuted,
                          ),
                        ),
                        if (businessAddress.isNotEmpty || businessMobile.isNotEmpty) ...[
                          pw.SizedBox(height: 3),
                          pw.Text(
                            [
                              if (businessAddress.isNotEmpty) businessAddress,
                              if (businessMobile.isNotEmpty) 'Ph: $businessMobile',
                            ].join('  |  '),
                            style: const pw.TextStyle(
                              fontSize: 8.5,
                              color: _textDark,
                            ),
                          ),
                        ],
                        if (businessEmail.isNotEmpty || businessGstin.isNotEmpty)
                          pw.Text(
                            [
                              if (businessEmail.isNotEmpty) 'Email: $businessEmail',
                              if (businessGstin.isNotEmpty) 'GSTIN: $businessGstin',
                            ].join('  |  '),
                            style: const pw.TextStyle(
                              fontSize: 8.5,
                              color: _textDark,
                            ),
                          ),
                      ],
                    ),
                  ),
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: pw.BoxDecoration(
                      color: _brandRed,
                      borderRadius: pw.BorderRadius.circular(6),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Text(
                          'STATEMENT OF ACCOUNT',
                          style: pw.TextStyle(
                            fontSize: 11,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.white,
                          ),
                        ),
                        pw.Text(
                          fyFilter != null && fyFilter != FinancialYear.allTime
                              ? fyFilter
                              : 'All Transactions',
                          style: const pw.TextStyle(
                            fontSize: 9,
                            color: PdfColors.white,
                          ),
                        ),
                        pw.Text(
                          'Date: ${_formatDate(DateTime.now())}',
                          style: const pw.TextStyle(
                            fontSize: 8,
                            color: PdfColors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            pw.SizedBox(height: 12),

            // ----------------------------------------------------
            // CUSTOMER & STATEMENT SUMMARY CARDS
            // ----------------------------------------------------
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                // Client Info Box
                pw.Expanded(
                  flex: 3,
                  child: pw.Container(
                    padding: const pw.EdgeInsets.all(10),
                    decoration: pw.BoxDecoration(
                      color: _lightGrey,
                      border: pw.Border.all(color: _borderGrey),
                      borderRadius: pw.BorderRadius.circular(6),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'CLIENT INFORMATION',
                          style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: _brandRed,
                          ),
                        ),
                        pw.SizedBox(height: 4),
                        pw.Text(
                          customerName,
                          style: pw.TextStyle(
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                            color: _darkBlack,
                          ),
                        ),
                        if (customerTrade.isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          pw.Text(
                            customerTrade,
                            style: pw.TextStyle(
                              fontSize: 10,
                              fontWeight: pw.FontWeight.bold,
                              color: _textDark,
                            ),
                          ),
                        ],
                        if (customerMobile.isNotEmpty)
                          pw.Text(
                            'Mobile: $customerMobile',
                            style: const pw.TextStyle(fontSize: 8.5),
                          ),
                        if (customerEmail.isNotEmpty)
                          pw.Text(
                            'Email: $customerEmail',
                            style: const pw.TextStyle(fontSize: 8.5),
                          ),
                        if (customerGstin.isNotEmpty)
                          pw.Text(
                            'GSTIN: $customerGstin',
                            style: const pw.TextStyle(fontSize: 8.5),
                          ),
                        if (customerPan.isNotEmpty)
                          pw.Text(
                            'PAN: $customerPan',
                            style: const pw.TextStyle(fontSize: 8.5),
                          ),
                        if (customerAddress.isNotEmpty)
                          pw.Text(
                            'Address: $customerAddress',
                            style: const pw.TextStyle(fontSize: 8),
                            maxLines: 2,
                          ),
                      ],
                    ),
                  ),
                ),

                pw.SizedBox(width: 10),

                // Statement Summary Box
                pw.Expanded(
                  flex: 2,
                  child: pw.Container(
                    padding: const pw.EdgeInsets.all(10),
                    decoration: pw.BoxDecoration(
                      color: _lightGrey,
                      border: pw.Border.all(color: _borderGrey),
                      borderRadius: pw.BorderRadius.circular(6),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'LEDGER SUMMARY',
                          style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: _brandRed,
                          ),
                        ),
                        pw.SizedBox(height: 6),
                        if (openingBalance.abs() > 0.005) ...[
                          _summaryRow(
                            'Opening Balance:',
                            openingBalance < -0.009
                                ? '${_money(openingBalance.abs())} Cr.'
                                : _money(openingBalance),
                            openingBalance < -0.009 ? _greenPaid : _darkBlack,
                          ),
                          pw.SizedBox(height: 3),
                        ],
                        _summaryRow('Total Billed:', _money(totalDebit), _darkBlack),
                        pw.SizedBox(height: 3),
                        _summaryRow('Total Paid:', _money(totalCredit), _greenPaid),
                        pw.Divider(color: _borderGrey, thickness: 1),
                        _summaryRow(
                          'Closing Balance:',
                          closingBalanceLabel,
                          rawClosingBalance < -0.009 ? _greenPaid : _brandRed,
                          isBold: true,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),

            pw.SizedBox(height: 14),

            // ----------------------------------------------------
            // TRANSACTIONS TABLE
            // ----------------------------------------------------
            pw.Text(
              'TRANSACTION HISTORY',
              style: pw.TextStyle(
                fontSize: 10,
                fontWeight: pw.FontWeight.bold,
                color: _darkBlack,
              ),
            ),
            pw.SizedBox(height: 6),

            if (transactions.isEmpty && openingBalance.abs() <= 0.005)
              pw.Container(
                padding: const pw.EdgeInsets.all(20),
                alignment: pw.Alignment.center,
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: _borderGrey),
                  borderRadius: pw.BorderRadius.circular(6),
                ),
                child: pw.Text(
                  'No transactions recorded for this customer in this period.',
                  style: const pw.TextStyle(color: _textMuted, fontSize: 10),
                ),
              )
            else
              pw.Table(
                border: pw.TableBorder.all(color: _borderGrey, width: 0.5),
                columnWidths: const {
                  0: pw.FixedColumnWidth(65),  // Date
                  1: pw.FlexColumnWidth(3),    // Particulars
                  2: pw.FixedColumnWidth(80),  // Ref / Voucher
                  3: pw.FixedColumnWidth(70),  // Debit (Invoice)
                  4: pw.FixedColumnWidth(70),  // Credit (Payment)
                  5: pw.FixedColumnWidth(75),  // Balance
                },
                children: [
                  // Table Header
                  pw.TableRow(
                    repeat: true,
                    decoration: const pw.BoxDecoration(color: _darkBlack),
                    children: [
                      _tableHeaderCell('Date'),
                      _tableHeaderCell('Particulars'),
                      _tableHeaderCell('Voucher / Ref'),
                      _tableHeaderCell('Debit (Rs.)', align: pw.TextAlign.right),
                      _tableHeaderCell('Credit (Rs.)', align: pw.TextAlign.right),
                      _tableHeaderCell('Balance (Rs.)', align: pw.TextAlign.right),
                    ],
                  ),
                  // Opening Balance B/F Row (when carried forward across FY)
                  if (openingBalance.abs() > 0.005)
                    pw.TableRow(
                      decoration: const pw.BoxDecoration(color: PdfColors.white),
                      children: [
                        _tableBodyCell('-'),
                        _tableBodyCell('Opening Balance B/F', isBold: true),
                        _tableBodyCell('B/F'),
                        _tableBodyCell(
                          openingBalance > 0
                              ? openingBalance.toStringAsFixed(2)
                              : '-',
                          align: pw.TextAlign.right,
                        ),
                        _tableBodyCell(
                          openingBalance < 0
                              ? openingBalance.abs().toStringAsFixed(2)
                              : '-',
                          align: pw.TextAlign.right,
                          color: openingBalance < 0 ? _greenPaid : null,
                        ),
                        _tableBodyCell(
                          openingBalance < 0
                              ? '${openingBalance.abs().toStringAsFixed(2)} Cr.'
                              : openingBalance.toStringAsFixed(2),
                          align: pw.TextAlign.right,
                          isBold: true,
                          color: openingBalance > 0 ? _brandRed : _darkBlack,
                        ),
                      ],
                    ),
                  // Rows
                  ...transactions.asMap().entries.map((entry) {
                    final index = entry.key;
                    final tx = entry.value;
                    final isEven = index % 2 == 0;
                    final isInvoice = tx['type'] == 'INVOICE';
                    final debit = (tx['debit'] as num?)?.toDouble() ?? 0.0;
                    final credit = (tx['credit'] as num?)?.toDouble() ?? 0.0;
                    final bal = (tx['running_balance'] as num?)?.toDouble() ?? 0.0;

                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: isEven ? PdfColors.white : _lightGrey,
                      ),
                      children: [
                        _tableBodyCell(_formatDate(tx['date_str'] ?? tx['date'])),
                        _tableBodyCell(
                          tx['particulars']?.toString() ?? '',
                          isBold: isInvoice,
                        ),
                        _tableBodyCell(tx['ref_no']?.toString() ?? '-'),
                        _tableBodyCell(
                          debit > 0 ? debit.toStringAsFixed(2) : '-',
                          align: pw.TextAlign.right,
                        ),
                        _tableBodyCell(
                          credit > 0 ? credit.toStringAsFixed(2) : '-',
                          align: pw.TextAlign.right,
                          color: credit > 0 ? _greenPaid : null,
                        ),
                        _tableBodyCell(
                          bal.toStringAsFixed(2),
                          align: pw.TextAlign.right,
                          isBold: true,
                          color: bal > 0 ? _brandRed : _darkBlack,
                        ),
                      ],
                    );
                  }),
                  // Total Row
                  pw.TableRow(
                    decoration: const pw.BoxDecoration(color: _lightGrey),
                    children: [
                      _tableBodyCell('', isBold: true),
                      _tableBodyCell('TOTALS', isBold: true),
                      _tableBodyCell(''),
                      _tableBodyCell(
                        totalDebit.toStringAsFixed(2),
                        align: pw.TextAlign.right,
                        isBold: true,
                      ),
                      _tableBodyCell(
                        totalCredit.toStringAsFixed(2),
                        align: pw.TextAlign.right,
                        isBold: true,
                        color: _greenPaid,
                      ),
                      _tableBodyCell(
                        rawClosingBalance < -0.009
                            ? '${rawClosingBalance.abs().toStringAsFixed(2)} Cr.'
                            : (rawClosingBalance.abs() < 0.005
                                    ? 0.0
                                    : rawClosingBalance)
                                .toStringAsFixed(2),
                        align: pw.TextAlign.right,
                        isBold: true,
                        color: rawClosingBalance < -0.009 ? _greenPaid : _brandRed,
                      ),
                    ],
                  ),
                ],
              ),

            pw.SizedBox(height: 16),

            // ----------------------------------------------------
            // BANK REMITTANCE & SIGNATURE FOOTER
            // ----------------------------------------------------
            if (hasBankDetails) ...[
              pw.Container(
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: _borderGrey),
                  borderRadius: pw.BorderRadius.circular(6),
                  color: _lightGrey,
                ),
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    // Bank Details Box
                    pw.Expanded(
                      flex: 3,
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'BANK REMITTANCE DETAILS (FOR DIRECT DEPOSIT / UPI)',
                            style: pw.TextStyle(
                              fontSize: 8.5,
                              fontWeight: pw.FontWeight.bold,
                              color: _brandRed,
                            ),
                          ),
                          pw.SizedBox(height: 4),
                          if (bankHolder.isNotEmpty)
                            _bankRow('Account Title:', bankHolder),
                          if (bankName.isNotEmpty)
                            _bankRow('Bank Name:', bankName),
                          if (bankAcc.isNotEmpty) _bankRow('Account No:', bankAcc),
                          if (bankIfsc.isNotEmpty) _bankRow('IFSC Code:', bankIfsc),
                          if (bankBranch.isNotEmpty) _bankRow('Branch:', bankBranch),
                          if (upiId.isNotEmpty) _bankRow('UPI ID:', upiId),
                        ],
                      ),
                    ),

                    // UPI QR Code
                    if (upiUri.isNotEmpty && rawClosingBalance > 0.01) ...[
                      pw.SizedBox(width: 10),
                      pw.Column(
                        children: [
                          pw.Container(
                            width: 65,
                            height: 65,
                            padding: const pw.EdgeInsets.all(4),
                            decoration: pw.BoxDecoration(
                              color: PdfColors.white,
                              border: pw.Border.all(color: _borderGrey),
                              borderRadius: pw.BorderRadius.circular(4),
                            ),
                            child: pw.BarcodeWidget(
                              barcode: pw.Barcode.qrCode(),
                              data: upiUri,
                              drawText: false,
                            ),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            'Scan to Pay Dues',
                            style: const pw.TextStyle(
                              fontSize: 7.5,
                              color: _textMuted,
                            ),
                          ),
                        ],
                      ),
                    ],

                    pw.SizedBox(width: 14),

                    // Signature Box
                    pw.Expanded(
                      flex: 2,
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.end,
                        children: [
                          pw.Text(
                            'For $businessName',
                            style: pw.TextStyle(
                              fontSize: 9,
                              fontWeight: pw.FontWeight.bold,
                              color: _darkBlack,
                            ),
                          ),
                          pw.SizedBox(height: 4),
                          pw.Row(
                            mainAxisAlignment: pw.MainAxisAlignment.end,
                            children: [
                              if (sealImage != null) ...[
                                pw.Image(sealImage, width: 38, height: 38),
                                pw.SizedBox(width: 8),
                              ],
                              if (signatureImage != null)
                                pw.Image(signatureImage, width: 80, height: 30)
                              else
                                pw.SizedBox(height: 30),
                            ],
                          ),
                          pw.Container(
                            width: 130,
                            decoration: const pw.BoxDecoration(
                              border: pw.Border(
                                top: pw.BorderSide(color: _borderGrey, width: 1),
                              ),
                            ),
                            padding: const pw.EdgeInsets.only(top: 3),
                            alignment: pw.Alignment.centerRight,
                            child: pw.Text(
                              'Authorized Signatory',
                              style: const pw.TextStyle(
                                fontSize: 8,
                                color: _textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              pw.Align(
                alignment: pw.Alignment.centerRight,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      'For $businessName',
                      style: pw.TextStyle(
                        fontSize: 9,
                        fontWeight: pw.FontWeight.bold,
                        color: _darkBlack,
                      ),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.end,
                      children: [
                        if (sealImage != null) ...[
                          pw.Image(sealImage, width: 38, height: 38),
                          pw.SizedBox(width: 8),
                        ],
                        if (signatureImage != null)
                          pw.Image(signatureImage, width: 80, height: 30)
                        else
                          pw.SizedBox(height: 30),
                      ],
                    ),
                    pw.Container(
                      width: 130,
                      decoration: const pw.BoxDecoration(
                        border: pw.Border(
                          top: pw.BorderSide(color: _borderGrey, width: 1),
                        ),
                      ),
                      padding: const pw.EdgeInsets.only(top: 3),
                      alignment: pw.Alignment.centerRight,
                      child: pw.Text(
                        'Authorized Signatory',
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: _textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            pw.SizedBox(height: 10),

            // Notice / Footer
            pw.Center(
              child: pw.Text(
                'This is a computer-generated Statement of Account. Please report any discrepancy within 7 days.',
                style: const pw.TextStyle(
                  fontSize: 7.5,
                  color: _textMuted,
                ),
              ),
            ),
          ];
        },
      ),
    );

    return pdf.save();
  }

  static pw.Widget _summaryRow(String label, String value, PdfColor color, {bool isBold = false}) {
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          label,
          style: pw.TextStyle(
            fontSize: 9,
            color: _textDark,
            fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
          ),
        ),
        pw.Text(
          value,
          style: pw.TextStyle(
            fontSize: isBold ? 11 : 9.5,
            fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
            color: color,
          ),
        ),
      ],
    );
  }

  static pw.Widget _bankRow(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 2),
      child: pw.Row(
        children: [
          pw.SizedBox(
            width: 75,
            child: pw.Text(
              label,
              style: const pw.TextStyle(fontSize: 8, color: _textMuted),
            ),
          ),
          pw.Expanded(
            child: pw.Text(
              value,
              style: pw.TextStyle(
                fontSize: 8,
                fontWeight: pw.FontWeight.bold,
                color: _darkBlack,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget _tableHeaderCell(String text, {pw.TextAlign align = pw.TextAlign.left}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
      child: pw.Text(
        text,
        textAlign: align,
        style: pw.TextStyle(
          fontSize: 8,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.white,
        ),
      ),
    );
  }

  static pw.Widget _tableBodyCell(
    String text, {
    pw.TextAlign align = pw.TextAlign.left,
    bool isBold = false,
    PdfColor? color,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.5),
      child: pw.Text(
        text,
        textAlign: align,
        style: pw.TextStyle(
          fontSize: 8,
          fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: color ?? _darkBlack,
        ),
      ),
    );
  }

  static Future<void> previewLedger(
    BuildContext context, {
    required Map<String, dynamic> ledgerData,
    String? fyFilter,
  }) async {
    final bytes = await generateLedgerPdf(
      ledgerData: ledgerData,
      fyFilter: fyFilter,
    );

    final customer = ledgerData['customer'] as Map<String, dynamic>? ?? {};
    final safeCustName = InvoicePdfService.firstNonEmpty([
      customer['name'],
      customer['business_name'],
    ], fallback: 'Customer')
        .replaceAll(RegExp(r'[/\\?%*:|"<>]'), '_')
        .replaceAll(RegExp(r'\s+'), '_');
    final safeFy = (fyFilter ?? 'AllTime')
        .replaceAll(RegExp(r'[/\\?%*:|"<>]'), '-')
        .replaceAll(RegExp(r'\s+'), '_');

    await AppLockGate.runWithoutLock(
      () => Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => bytes,
        name: 'Statement_${safeCustName}_$safeFy.pdf',
      ),
    );
  }

  static Future<void> shareLedgerPdf({
    required Map<String, dynamic> ledgerData,
    String? fyFilter,
  }) async {
    final bytes = await generateLedgerPdf(
      ledgerData: ledgerData,
      fyFilter: fyFilter,
    );

    final customer = ledgerData['customer'] as Map<String, dynamic>? ?? {};
    final cleanedName = InvoicePdfService.firstNonEmpty([
      customer['name'],
      customer['business_name'],
    ], fallback: 'Customer')
        .replaceAll(RegExp(r'[/\\?%*:|"<>]'), '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final rawName = cleanedName.isEmpty ? 'Customer' : cleanedName;
    final cleanFy = (fyFilter ?? 'AllTime')
        .replaceAll(RegExp(r'[/\\?%*:|"<>]'), '-')
        .replaceAll(RegExp(r'\s+'), '_');
    final filename = 'PS_TAX_CONSULTANCY - Statement - ${rawName}_$cleanFy.pdf';

    try {
      late final ShareResult result;
      if (kIsWeb) {
        result = await AppLockGate.runWithoutLock(
          () => SharePlus.instance.share(
            ShareParams(
              subject: 'Account Statement - PS Tax Consultancy',
              text:
                  'Account Statement for ${(customer['name'] ?? 'Customer')}\nPS Tax Consultancy',
              files: [
                XFile.fromData(
                  bytes,
                  name: filename,
                  mimeType: 'application/pdf',
                ),
              ],
              fileNameOverrides: [filename],
            ),
          ),
        );
      } else {
        final tempDir = await getTemporaryDirectory();
        final file =
            File('${tempDir.path}${Platform.pathSeparator}$filename');
        await file.writeAsBytes(bytes, flush: true);

        result = await AppLockGate.runWithoutLock(
          () => SharePlus.instance.share(
            ShareParams(
              subject: 'Account Statement - PS Tax Consultancy',
              text:
                  'Account Statement for ${(customer['name'] ?? 'Customer')}\nPS Tax Consultancy',
              files: [
                XFile(file.path, name: filename, mimeType: 'application/pdf'),
              ],
              fileNameOverrides: [filename],
            ),
          ),
        );
      }
      if (result.status == ShareResultStatus.unavailable &&
          (kIsWeb || !Platform.isWindows)) {
        await AppLockGate.runWithoutLock(
          () => Printing.sharePdf(
            bytes: bytes,
            filename: filename,
          ),
        );
      }
    } catch (_) {
      await AppLockGate.runWithoutLock(
        () => Printing.sharePdf(
          bytes: bytes,
          filename: filename,
        ),
      );
    }
  }
}

