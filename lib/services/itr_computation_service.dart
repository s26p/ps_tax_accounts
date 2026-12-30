import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

import 'invoice_pdf_service.dart';
import 'tax_calculator_service.dart';

class ItrComputationSummary {
  final String clientName;
  final String pan;
  final String fyLabel;
  final String ayLabel;
  final double salaryGross;
  final double salaryTaxableNew;
  final double salaryTaxableOld;
  final double houseProperty;
  final String presumptiveScheme;
  final double presumptiveTurnover;
  final double businessProfit;
  final double capitalGains;
  final double otherSources;
  final double grossTotalNew;
  final double grossTotalOld;
  final double oldDeductionsTotal;
  final double netTaxableNew;
  final double netTaxableOld;
  final double newTaxWithCess;
  final double oldTaxWithCess;
  final String chosenRegime; // 'NEW' or 'OLD'
  final String recommendedRegime;
  final double finalTaxLiability;
  final double tdsPaid;
  final double advanceTaxPaid;
  final double selfAssessmentPaid;
  final double netPayableOrRefund; // >0 payable, <0 refund
  final List<Map<String, dynamic>> advanceTaxSchedule;

  const ItrComputationSummary({
    required this.clientName,
    required this.pan,
    required this.fyLabel,
    required this.ayLabel,
    required this.salaryGross,
    required this.salaryTaxableNew,
    required this.salaryTaxableOld,
    required this.houseProperty,
    required this.presumptiveScheme,
    required this.presumptiveTurnover,
    required this.businessProfit,
    required this.capitalGains,
    required this.otherSources,
    required this.grossTotalNew,
    required this.grossTotalOld,
    required this.oldDeductionsTotal,
    required this.netTaxableNew,
    required this.netTaxableOld,
    required this.newTaxWithCess,
    required this.oldTaxWithCess,
    required this.chosenRegime,
    required this.recommendedRegime,
    required this.finalTaxLiability,
    required this.tdsPaid,
    required this.advanceTaxPaid,
    required this.selfAssessmentPaid,
    required this.netPayableOrRefund,
    required this.advanceTaxSchedule,
  });
}

class ItrComputationService {
  static double _r2(double v) => double.parse(v.toStringAsFixed(2));
  static double _r0(double v) => v.roundToDouble();

  static double computePresumptiveProfit({
    required String scheme, // 'NONE' | '44AD_8' | '44AD_6' | '44ADA_50'
    required double turnover,
    double manualProfit = 0.0,
  }) {
    final safeTurn = turnover < 0 ? 0.0 : turnover;
    switch (scheme) {
      case '44AD_8':
        return _r2(safeTurn * 0.08);
      case '44AD_6':
        return _r2(safeTurn * 0.06);
      case '44ADA_50':
        return _r2(safeTurn * 0.50);
      default:
        return manualProfit < 0 ? 0.0 : _r2(manualProfit);
    }
  }

  static List<Map<String, dynamic>> buildAdvanceTaxSchedule(
    double estimatedTaxAfterTds,
  ) {
    if (estimatedTaxAfterTds < 10000.0) return const [];
    final q1Cum = _r0(estimatedTaxAfterTds * 0.15);
    final q2Cum = _r0(estimatedTaxAfterTds * 0.45);
    final q3Cum = _r0(estimatedTaxAfterTds * 0.75);
    final q4Cum = _r0(estimatedTaxAfterTds);
    return [
      {'quarter': 'Q1 (Up to 15 Jun)', 'pct': '15%', 'cumulative': q1Cum, 'installment': q1Cum},
      {'quarter': 'Q2 (Up to 15 Sep)', 'pct': '45%', 'cumulative': q2Cum, 'installment': q2Cum - q1Cum},
      {'quarter': 'Q3 (Up to 15 Dec)', 'pct': '75%', 'cumulative': q3Cum, 'installment': q3Cum - q2Cum},
      {'quarter': 'Q4 (Up to 15 Mar)', 'pct': '100%', 'cumulative': q4Cum, 'installment': q4Cum - q3Cum},
    ];
  }

  static String deriveAyFromFy(String fyLabel) {
    final m = RegExp(r'20(\d{2})').firstMatch(fyLabel);
    if (m != null) {
      final startYy = int.tryParse(m.group(1)!) ?? 26;
      final a = (startYy + 1).toString().padLeft(2, '0');
      final b = (startYy + 2).toString().padLeft(2, '0');
      return 'AY 20$a-$b';
    }
    return 'AY 2027-28';
  }

  static ItrComputationSummary computeItrSummary({
    required String clientName,
    String pan = '',
    String fyLabel = 'FY 2026-27',
    String? ayLabel,
    String ageCategory = 'BELOW_60',
    String preferredRegime = 'AUTO', // 'AUTO' | 'NEW' | 'OLD'
    double salaryGross = 0.0,
    double housePropertyIncome = 0.0,
    String presumptiveScheme = 'NONE',
    double presumptiveTurnover = 0.0,
    double manualBusinessProfit = 0.0,
    double capitalGains = 0.0,
    double stcg111a = 0.0,
    double ltcg112a = 0.0,
    double otherSources = 0.0,
    double deduction80C = 0.0,
    double deduction80D = 0.0,
    double deduction80Ccd1b = 0.0,
    double otherChapterVia = 0.0,
    double tdsPaid = 0.0,
    double advanceTaxPaid = 0.0,
    double selfAssessmentPaid = 0.0,
  }) {
    final resolvedAy = (ayLabel == null || ayLabel.trim().isEmpty)
        ? deriveAyFromFy(fyLabel)
        : ayLabel.trim();
    final safeSalary = salaryGross < 0 ? 0.0 : salaryGross;
    final newStdDed = safeSalary > 0 ? (safeSalary < 75000.0 ? safeSalary : 75000.0) : 0.0;
    final oldStdDed = safeSalary > 0 ? (safeSalary < 50000.0 ? safeSalary : 50000.0) : 0.0;
    final salaryNew = _r2((safeSalary - newStdDed).clamp(0.0, double.infinity));
    final salaryOld = _r2((safeSalary - oldStdDed).clamp(0.0, double.infinity));

    final hpNew = housePropertyIncome < 0 ? 0.0 : _r2(housePropertyIncome);
    final hpOld = housePropertyIncome < -200000.0 ? -200000.0 : _r2(housePropertyIncome);

    final bizProfit = computePresumptiveProfit(
      scheme: presumptiveScheme,
      turnover: presumptiveTurnover,
      manualProfit: manualBusinessProfit,
    );
    final safeStcg = stcg111a < 0 ? 0.0 : _r2(stcg111a);
    final safeLtcg = ltcg112a < 0
        ? 0.0
        : _r2(ltcg112a > 0 ? ltcg112a : (capitalGains < 0 ? 0.0 : capitalGains));
    final safeCg = _r2(safeStcg + safeLtcg);
    final safeOther = otherSources < 0 ? 0.0 : _r2(otherSources);

    // Separate normal slab income from special-rate Capital Gains (u/s 111A / 112A):
    // Special-rate CG cannot use Sec 87A rebate or Old Regime Chapter VI-A deductions.
    final gtiNormalNew = _r2((salaryNew + hpNew + bizProfit + safeOther).clamp(0.0, double.infinity));
    final gtiNormalOld = _r2((salaryOld + hpOld + bizProfit + safeOther).clamp(0.0, double.infinity));
    final gtiNew = _r2(gtiNormalNew + safeCg);
    final gtiOld = _r2(gtiNormalOld + safeCg);

    final newSlabComp = TaxCalculatorService.compareIncomeTax(
      grossIncome: gtiNormalNew,
      isSalaried: false,
      ageCategory: ageCategory,
    );

    final cap80C = deduction80C.clamp(0.0, 150000.0);
    final capNps = deduction80Ccd1b.clamp(0.0, 50000.0);
    final safe80D = deduction80D.clamp(0.0, double.infinity);
    final safeOtherDed = otherChapterVia.clamp(0.0, double.infinity);
    final totalOldVia = _r2(cap80C + capNps + safe80D + safeOtherDed);

    final oldSlabComp = TaxCalculatorService.compareIncomeTax(
      grossIncome: gtiNormalOld,
      isSalaried: false,
      deduction80C: cap80C,
      deductionNps80Ccd1b: capNps,
      deduction80D: safe80D,
      otherDeductions: safeOtherDed,
      ageCategory: ageCategory,
    );

    final ltcgTaxable = (safeLtcg - 125000.0).clamp(0.0, double.infinity);
    final cgBaseTax = _r0(safeStcg * 0.20 + ltcgTaxable * 0.125);
    final newTaxWithCess =
        _r0((newSlabComp.newBaseTax + cgBaseTax) * 1.04);
    final oldTaxWithCess =
        _r0((oldSlabComp.oldBaseTax + cgBaseTax) * 1.04);

    final recRegime = newTaxWithCess <= oldTaxWithCess ? 'NEW' : 'OLD';
    final chosen = (preferredRegime == 'NEW' || preferredRegime == 'OLD')
        ? preferredRegime
        : recRegime;
    final finalTax = chosen == 'NEW' ? newTaxWithCess : oldTaxWithCess;

    final safeTds = tdsPaid < 0 ? 0.0 : _r2(tdsPaid);
    final safeAdv = advanceTaxPaid < 0 ? 0.0 : _r2(advanceTaxPaid);
    final safeSa = selfAssessmentPaid < 0 ? 0.0 : _r2(selfAssessmentPaid);
    final netPayOrRef = _r2(finalTax - (safeTds + safeAdv + safeSa));
    final advSchedule = buildAdvanceTaxSchedule(
      (finalTax - safeTds).clamp(0.0, double.infinity),
    );

    return ItrComputationSummary(
      clientName: clientName.trim().isEmpty ? 'Taxpayer' : clientName.trim(),
      pan: pan.trim().toUpperCase(),
      fyLabel: fyLabel,
      ayLabel: resolvedAy,
      salaryGross: _r2(safeSalary),
      salaryTaxableNew: salaryNew,
      salaryTaxableOld: salaryOld,
      houseProperty: _r2(housePropertyIncome),
      presumptiveScheme: presumptiveScheme,
      presumptiveTurnover: _r2(presumptiveTurnover < 0 ? 0.0 : presumptiveTurnover),
      businessProfit: bizProfit,
      capitalGains: safeCg,
      otherSources: safeOther,
      grossTotalNew: gtiNew,
      grossTotalOld: gtiOld,
      oldDeductionsTotal: totalOldVia,
      netTaxableNew: _r2(newSlabComp.newTaxableIncome + safeCg),
      netTaxableOld: _r2(oldSlabComp.oldTaxableIncome + safeCg),
      newTaxWithCess: newTaxWithCess,
      oldTaxWithCess: oldTaxWithCess,
      chosenRegime: chosen,
      recommendedRegime: recRegime,
      finalTaxLiability: finalTax,
      tdsPaid: safeTds,
      advanceTaxPaid: safeAdv,
      selfAssessmentPaid: safeSa,
      netPayableOrRefund: netPayOrRef,
      advanceTaxSchedule: advSchedule,
    );
  }

  static String _rs(double v) => 'Rs. ${v.toStringAsFixed(0)}';

  static Future<Uint8List> generateComputationPdf(
    ItrComputationSummary s,
  ) async {
    final pdfTheme = await InvoicePdfService.loadPdfTheme();

    final prefs = await SharedPreferences.getInstance();
    final firmName = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_name'),
    ], fallback: 'PS TAX CONSULTANCY');
    final firmPhone = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_mobile'),
      prefs.getString('business_phone'),
    ]);
    final firmEmail = InvoicePdfService.firstNonEmpty([
      prefs.getString('business_email'),
    ]);

    final pdf = pw.Document(title: 'ITR Computation - ${s.clientName}');
    final bool isRefund = s.netPayableOrRefund < -0.5;
    final double absNet = s.netPayableOrRefund.abs();

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        theme: pdfTheme,
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              firmName.toUpperCase(),
              style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
            ),
            if (firmPhone.isNotEmpty || firmEmail.isNotEmpty)
              pw.Text(
                [
                  if (firmPhone.isNotEmpty) 'Ph: $firmPhone',
                  if (firmEmail.isNotEmpty) firmEmail,
                ].join(' | '),
                style: const pw.TextStyle(fontSize: 9),
              ),
            pw.Divider(height: 16, color: PdfColors.blueGrey800),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'STATEMENT OF INCOME & TAX COMPUTATION',
                  style: pw.TextStyle(fontSize: 12.5, fontWeight: pw.FontWeight.bold),
                ),
                pw.Text(
                  '${s.fyLabel} (${s.ayLabel})',
                  style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
                ),
              ],
            ),
            pw.SizedBox(height: 6),
            pw.Text(
              'Assessee: ${s.clientName}${s.pan.isNotEmpty ? '   |   PAN: ${s.pan}' : ''}   |   Chosen Regime: ${s.chosenRegime}',
              style: const pw.TextStyle(fontSize: 10),
            ),
            pw.SizedBox(height: 10),
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey900),
              cellStyle: const pw.TextStyle(fontSize: 9.5),
              headers: const ['Income Head / Particulars', 'New Regime', 'Old Regime'],
              data: [
                ['Salaries (After Std Deduction)', _rs(s.salaryTaxableNew), _rs(s.salaryTaxableOld)],
                ['Income from House Property', _rs(s.houseProperty < 0 ? 0 : s.houseProperty), _rs(s.houseProperty)],
                [
                  s.presumptiveScheme == 'NONE'
                      ? 'Business / Profession Profit'
                      : 'Presumptive Biz (${s.presumptiveScheme}, TO ${_rs(s.presumptiveTurnover)})',
                  _rs(s.businessProfit),
                  _rs(s.businessProfit),
                ],
                ['Capital Gains (Taxable)', _rs(s.capitalGains), _rs(s.capitalGains)],
                ['Income from Other Sources', _rs(s.otherSources), _rs(s.otherSources)],
                ['Gross Total Income (GTI)', _rs(s.grossTotalNew), _rs(s.grossTotalOld)],
                ['Less: Chapter VI-A Deductions', _rs(0), _rs(s.oldDeductionsTotal)],
                ['Net Taxable Income', _rs(s.netTaxableNew), _rs(s.netTaxableOld)],
                ['Total Tax + Surcharge + 4% Cess', _rs(s.newTaxWithCess), _rs(s.oldTaxWithCess)],
              ],
            ),
            pw.SizedBox(height: 12),
            pw.Container(
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                color: PdfColors.grey100,
                border: pw.Border.all(color: PdfColors.grey400),
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'Tax Settlement Summary (${s.chosenRegime} Regime Selected • Recommended: ${s.recommendedRegime})',
                    style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('Total Tax Liability: ${_rs(s.finalTaxLiability)}', style: const pw.TextStyle(fontSize: 9.5)),
                      pw.Text('Less TDS / TCS: ${_rs(s.tdsPaid)}', style: const pw.TextStyle(fontSize: 9.5)),
                      pw.Text('Advance + SA Tax: ${_rs(s.advanceTaxPaid + s.selfAssessmentPaid)}', style: const pw.TextStyle(fontSize: 9.5)),
                    ],
                  ),
                  pw.SizedBox(height: 6),
                  pw.Text(
                    isRefund
                        ? 'ESTIMATED REFUND DUE: ${_rs(absNet)}'
                        : 'NET SELF-ASSESSMENT TAX PAYABLE: ${_rs(absNet)}',
                    style: pw.TextStyle(
                      fontSize: 11.5,
                      fontWeight: pw.FontWeight.bold,
                      color: isRefund ? PdfColors.green800 : PdfColors.red800,
                    ),
                  ),
                ],
              ),
            ),
            if (s.advanceTaxSchedule.isNotEmpty) ...[
              pw.SizedBox(height: 12),
              pw.Text(
                'Quarterly Advance Tax Installment Plan (Since Tax after TDS >= Rs. 10,000)',
                style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: 4),
              pw.TableHelper.fromTextArray(
                headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
                headerDecoration: const pw.BoxDecoration(color: PdfColors.indigo900),
                cellStyle: const pw.TextStyle(fontSize: 8.5),
                headers: const ['Due Quarter', 'Cumulative %', 'Cumulative Tax', 'Quarterly Pay'],
                data: s.advanceTaxSchedule.map((row) => [
                  row['quarter'].toString(),
                  row['pct'].toString(),
                  _rs((row['cumulative'] as num).toDouble()),
                  _rs((row['installment'] as num).toDouble()),
                ]).toList(),
              ),
            ],
            pw.Spacer(),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('Client Approval Signature: ____________________', style: const pw.TextStyle(fontSize: 9)),
                pw.Text('Prepared by: $firmName', style: const pw.TextStyle(fontSize: 9)),
              ],
            ),
          ],
        ),
      ),
    );
    return pdf.save();
  }
}
