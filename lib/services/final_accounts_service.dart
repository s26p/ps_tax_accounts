import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

import 'invoice_pdf_service.dart';

class FinalAccountsSummary {
  final String entityName;
  final String fyLabel;
  final List<Map<String, dynamic>> trialBalanceRows;
  final double trialDebitTotal;
  final double trialCreditTotal;
  final List<Map<String, dynamic>> pnlRows;
  final double grossIncome;
  final double totalExpenses;
  final double depreciation;
  final double netProfit;
  final List<Map<String, dynamic>> balanceSheetRows;
  final double totalLiabilities;
  final double totalAssets;

  const FinalAccountsSummary({
    required this.entityName,
    required this.fyLabel,
    required this.trialBalanceRows,
    required this.trialDebitTotal,
    required this.trialCreditTotal,
    required this.pnlRows,
    required this.grossIncome,
    required this.totalExpenses,
    required this.depreciation,
    required this.netProfit,
    required this.balanceSheetRows,
    required this.totalLiabilities,
    required this.totalAssets,
  });
}

class FinalAccountsService {
  static double _r2(double v) => double.parse(v.toStringAsFixed(2));

  /// Generates structured Trial Balance, Trading & P&L, and Vertical Balance Sheet
  /// from SQLite financial figures + optional adjustments (Opening Capital, Cash/Bank Opening, Closing Stock, Drawings).
  static FinalAccountsSummary computeStatements({
    required String entityName,
    required String fyLabel,
    required double totalSalesTaxable,
    required double outputGstCollected,
    required double totalPurchasesTaxable,
    required double inputGstClaimed,
    required Map<String, double> expensesByCategory,
    required double totalCashCollected,
    required double totalBankCollected,
    required double totalExpensesCashPaid,
    required double totalExpensesBankPaid,
    required double sundriesReceivable,
    required double sundriesPayable,
    required double fixedAssetsClosingWdv,
    required double depreciationTotal,
    required double tdsReceivableAsset,
    required double govtFeeNetRecoverable,
    double openingCapital = 0.0,
    double drawings = 0.0,
    double openingStock = 0.0,
    double closingStock = 0.0,
    double openingCash = 0.0,
    double openingBank = 0.0,
  }) {
    final tbRows = <Map<String, dynamic>>[];

    void addTb(String group, String account, double dr, double cr) {
      if (dr.abs() < 0.01 && cr.abs() < 0.01) return;
      tbRows.add({
        'group': group,
        'account': account,
        'debit': _r2(dr),
        'credit': _r2(cr),
      });
    }

    final totalExpNet = expensesByCategory.values.fold<double>(0.0, (a, b) => a + b);
    final closingCash = _r2(openingCash + totalCashCollected - totalExpensesCashPaid);
    final closingBank = _r2(openingBank + totalBankCollected - totalExpensesBankPaid);

    // Capital & Reserves
    final netCap = _r2(openingCapital - drawings);
    if (netCap >= 0) {
      addTb('Capital', 'Proprietor / Partner Capital (Net of Drawings)', 0.0, netCap);
    } else {
      addTb('Capital', 'Proprietor Drawings / Overdrawn Capital', netCap.abs(), 0.0);
    }

    // Direct Income & Purchases
    addTb('Income', 'Sales / Professional Consultancy Revenue', 0.0, totalSalesTaxable);
    addTb('Purchase', 'Direct Purchases / Outsourced Sub-Consultancy', totalPurchasesTaxable, 0.0);
    if (openingStock > 0.01) {
      addTb('Inventory', 'Opening Stock', openingStock, 0.0);
    }

    // Indirect Expenses
    for (final entry in expensesByCategory.entries) {
      addTb('Expense', entry.key, entry.value, 0.0);
    }
    if (depreciationTotal > 0.01) {
      addTb('Expense', 'Depreciation (Sec 32 IT Act WDV)', depreciationTotal, 0.0);
    }

    // Fixed Assets
    if (fixedAssetsClosingWdv > 0.01) {
      addTb('Fixed Asset', 'Fixed Assets Block (Net WDV)', fixedAssetsClosingWdv, 0.0);
    }

    // Current Assets & Liabilities
    if (sundriesReceivable > 0.01) {
      addTb('Current Asset', 'Sundry Debtors (Client Receivables)', sundriesReceivable, 0.0);
    }
    if (sundriesPayable > 0.01) {
      addTb('Current Liability', 'Sundry Creditors (Vendor Payables)', 0.0, sundriesPayable);
    }
    if (tdsReceivableAsset > 0.01) {
      addTb('Current Asset', 'TDS Receivable (26AS Credit)', tdsReceivableAsset, 0.0);
    }
    if (govtFeeNetRecoverable > 0.01) {
      addTb('Current Asset', 'Govt Fee Recoverable (Pure Agent Rule 33)', govtFeeNetRecoverable, 0.0);
    } else if (govtFeeNetRecoverable < -0.01) {
      addTb('Current Liability', 'Govt Fee Advance Payable to Client', 0.0, govtFeeNetRecoverable.abs());
    }

    final netGstLiab = _r2(outputGstCollected - inputGstClaimed);
    if (netGstLiab >= 0.01) {
      addTb('Current Liability', 'Output GST Payable (Net of ITC)', 0.0, netGstLiab);
    } else if (netGstLiab < -0.01) {
      addTb('Current Asset', 'Input Tax Credit (GST ITC Carry Forward)', netGstLiab.abs(), 0.0);
    }

    if (closingCash >= 0) {
      addTb('Current Asset', 'Cash-in-Hand', closingCash, 0.0);
    } else {
      addTb('Current Liability', 'Cash Deficit / Petty Suspense', 0.0, closingCash.abs());
    }
    if (closingBank >= 0) {
      addTb('Current Asset', 'Bank Accounts', closingBank, 0.0);
    } else {
      addTb('Current Liability', 'Bank Overdraft / OD Account', 0.0, closingBank.abs());
    }

    final rawDr = _r2(tbRows.fold<double>(0.0, (s, r) => s + ((r['debit'] as num?)?.toDouble() ?? 0.0)));
    final rawCr = _r2(tbRows.fold<double>(0.0, (s, r) => s + ((r['credit'] as num?)?.toDouble() ?? 0.0)));
    final diff = _r2(rawDr - rawCr);
    if (diff.abs() >= 0.01) {
      if (diff > 0) {
        addTb('Suspense', 'Opening Balance Adjustment / Capital Reserve', 0.0, diff);
      } else {
        addTb('Suspense', 'Opening Balance Difference / Unreconciled', diff.abs(), 0.0);
      }
    }

    final trialDr = _r2(tbRows.fold<double>(0.0, (s, r) => s + ((r['debit'] as num?)?.toDouble() ?? 0.0)));
    final trialCr = _r2(tbRows.fold<double>(0.0, (s, r) => s + ((r['credit'] as num?)?.toDouble() ?? 0.0)));

    // P&L Account
    final grossIncome = _r2(totalSalesTaxable + closingStock);
    final totalCost = _r2(openingStock + totalPurchasesTaxable + totalExpNet + depreciationTotal);
    final netProfit = _r2(grossIncome - totalCost);

    final pnlRows = <Map<String, dynamic>>[
      {'side': 'INCOME', 'label': 'Sales / Consultancy Fees (Excl. GST)', 'amount': _r2(totalSalesTaxable)},
      if (closingStock > 0.01)
        {'side': 'INCOME', 'label': 'Closing Stock / WIP', 'amount': _r2(closingStock)},
      if (openingStock > 0.01)
        {'side': 'EXPENSE', 'label': 'Opening Stock', 'amount': _r2(openingStock)},
      if (totalPurchasesTaxable > 0.01)
        {'side': 'EXPENSE', 'label': 'Direct Purchases / Sub-Consultancy', 'amount': _r2(totalPurchasesTaxable)},
      ...expensesByCategory.entries.map((e) => {
            'side': 'EXPENSE',
            'label': e.key,
            'amount': _r2(e.value),
          }),
      if (depreciationTotal > 0.01)
        {'side': 'EXPENSE', 'label': 'Depreciation u/s 32 IT Act', 'amount': _r2(depreciationTotal)},
      {'side': 'SUMMARY', 'label': netProfit >= 0 ? 'NET PROFIT TRANSFERRED TO CAPITAL' : 'NET LOSS TRANSFERRED TO CAPITAL', 'amount': _r2(netProfit.abs())},
    ];

    // Vertical Balance Sheet
    final closingCapital = _r2(netCap + netProfit);
    final bsRows = <Map<String, dynamic>>[
      {'side': 'LIABILITY', 'label': 'Capital Account (Opening - Drawings + Profit/Loss)', 'amount': closingCapital},
      if (sundriesPayable > 0.01)
        {'side': 'LIABILITY', 'label': 'Sundry Creditors (Payables)', 'amount': _r2(sundriesPayable)},
      if (netGstLiab >= 0.01)
        {'side': 'LIABILITY', 'label': 'GST Liability Payable', 'amount': netGstLiab},
      if (govtFeeNetRecoverable < -0.01)
        {'side': 'LIABILITY', 'label': 'Govt Fee Client Advances', 'amount': _r2(govtFeeNetRecoverable.abs())},
      if (closingBank < 0)
        {'side': 'LIABILITY', 'label': 'Bank Overdraft', 'amount': _r2(closingBank.abs())},
      if (fixedAssetsClosingWdv > 0.01)
        {'side': 'ASSET', 'label': 'Fixed Assets (Net WDV)', 'amount': _r2(fixedAssetsClosingWdv)},
      if (closingStock > 0.01)
        {'side': 'ASSET', 'label': 'Closing Stock / WIP', 'amount': _r2(closingStock)},
      if (sundriesReceivable > 0.01)
        {'side': 'ASSET', 'label': 'Sundry Debtors (Client Receivables)', 'amount': _r2(sundriesReceivable)},
      if (tdsReceivableAsset > 0.01)
        {'side': 'ASSET', 'label': 'TDS Credit Receivable', 'amount': _r2(tdsReceivableAsset)},
      if (govtFeeNetRecoverable > 0.01)
        {'side': 'ASSET', 'label': 'Govt Fee Recoverable (Rule 33)', 'amount': _r2(govtFeeNetRecoverable)},
      if (netGstLiab < -0.01)
        {'side': 'ASSET', 'label': 'GST ITC Excess Credit', 'amount': _r2(netGstLiab.abs())},
      if (closingCash > 0.01)
        {'side': 'ASSET', 'label': 'Cash-in-Hand', 'amount': closingCash},
      if (closingBank > 0.01)
        {'side': 'ASSET', 'label': 'Bank Balances', 'amount': closingBank},
    ];

    final sumLiab = _r2(bsRows
        .where((r) => r['side'] == 'LIABILITY')
        .fold<double>(0.0, (s, r) => s + ((r['amount'] as num?)?.toDouble() ?? 0.0)));
    final sumAssets = _r2(bsRows
        .where((r) => r['side'] == 'ASSET')
        .fold<double>(0.0, (s, r) => s + ((r['amount'] as num?)?.toDouble() ?? 0.0)));
    final bsGap = _r2(sumAssets - sumLiab);
    if (bsGap.abs() >= 0.01) {
      bsRows.add({
        'side': 'LIABILITY',
        'label': 'Historical Opening Net Difference',
        'amount': bsGap,
      });
    }

    return FinalAccountsSummary(
      entityName: entityName,
      fyLabel: fyLabel,
      trialBalanceRows: tbRows,
      trialDebitTotal: trialDr,
      trialCreditTotal: trialCr,
      pnlRows: pnlRows,
      grossIncome: grossIncome,
      totalExpenses: totalCost,
      depreciation: _r2(depreciationTotal),
      netProfit: netProfit,
      balanceSheetRows: bsRows,
      totalLiabilities: _r2(sumLiab + bsGap),
      totalAssets: sumAssets,
    );
  }

  static Future<Uint8List> generateFinalAccountsPdf(FinalAccountsSummary data) async {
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

    String rs(num? v) => 'Rs. ${(v ?? 0).toDouble().toStringAsFixed(2)}';
    final pdf = pw.Document(title: 'Final Accounts - ${data.entityName}');

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
        build: (_) => [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(data.entityName.toUpperCase(),
                      style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
                  pw.Text('FINAL ACCOUNTS (${data.fyLabel})',
                      style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: PdfColors.indigo900)),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text('Prepared by: $firmName', style: const pw.TextStyle(fontSize: 9)),
                  if (firmAddr.isNotEmpty)
                    pw.Text(firmAddr, style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
                ],
              ),
            ],
          ),
          pw.Divider(height: 16),

          pw.Text('1. TRADING & PROFIT AND LOSS ACCOUNT',
              style: pw.TextStyle(fontSize: 11.5, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey900),
            cellStyle: const pw.TextStyle(fontSize: 9.5),
            headers: const ['Type', 'Particulars', 'Amount (INR)'],
            data: data.pnlRows
                .map((r) => [r['side'].toString(), r['label'].toString(), rs(r['amount'] as num?)])
                .toList(),
          ),
          pw.SizedBox(height: 14),

          pw.Text('2. VERTICAL BALANCE SHEET (AS ON YEAR END)',
              style: pw.TextStyle(fontSize: 11.5, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.indigo900),
            cellStyle: const pw.TextStyle(fontSize: 9.5),
            headers: const ['Classification', 'Particulars', 'Amount (INR)'],
            data: [
              ...data.balanceSheetRows.map((r) => [
                    r['side'].toString(),
                    r['label'].toString(),
                    rs(r['amount'] as num?),
                  ]),
              ['TOTAL', 'TOTAL LIABILITIES / EQUITY', rs(data.totalLiabilities)],
              ['TOTAL', 'TOTAL ASSETS', rs(data.totalAssets)],
            ],
          ),
          pw.SizedBox(height: 14),

          pw.Text('3. TRIAL BALANCE SUMMARY',
              style: pw.TextStyle(fontSize: 11.5, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.teal900),
            cellStyle: const pw.TextStyle(fontSize: 9),
            headers: const ['Group', 'Ledger Head', 'Debit (INR)', 'Credit (INR)'],
            data: [
              ...data.trialBalanceRows.map((r) => [
                    r['group'].toString(),
                    r['account'].toString(),
                    ((r['debit'] as num?)?.toDouble() ?? 0.0) > 0.005 ? rs(r['debit'] as num?) : '-',
                    ((r['credit'] as num?)?.toDouble() ?? 0.0) > 0.005 ? rs(r['credit'] as num?) : '-',
                  ]),
              ['TOTAL', 'TRIAL BALANCE TOTALS', rs(data.trialDebitTotal), rs(data.trialCreditTotal)],
            ],
          ),
          pw.SizedBox(height: 22),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text('Compiled as per books & records maintained.',
                  style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700)),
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
                      pw.Text(firmName, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
    return pdf.save();
  }
}
