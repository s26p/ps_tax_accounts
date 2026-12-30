import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

import 'invoice_pdf_service.dart';

class TaxRegimeComparisonResult {
  final double grossIncome;
  final double newTaxableIncome;
  final double newBaseTax;
  final double newCess;
  final double newTotalTax;
  final double oldDeductionsTotal;
  final double oldTaxableIncome;
  final double oldBaseTax;
  final double oldCess;
  final double oldTotalTax;
  final String recommendedRegime; // 'NEW' or 'OLD'
  final double taxSavings;

  const TaxRegimeComparisonResult({
    required this.grossIncome,
    required this.newTaxableIncome,
    required this.newBaseTax,
    required this.newCess,
    required this.newTotalTax,
    required this.oldDeductionsTotal,
    required this.oldTaxableIncome,
    required this.oldBaseTax,
    required this.oldCess,
    required this.oldTotalTax,
    required this.recommendedRegime,
    required this.taxSavings,
  });
}

class TdsSectionSpec {
  final String section;
  final String nature;
  final String threshold;
  final String rate;
  final double numericRate;

  const TdsSectionSpec({
    required this.section,
    required this.nature,
    required this.threshold,
    required this.rate,
    required this.numericRate,
  });
}

class TaxCalculatorService {
  static double _round0(double v) => v.roundToDouble();
  static double _round2(double v) => double.parse(v.toStringAsFixed(2));

  static const List<TdsSectionSpec> tdsSections = [
    TdsSectionSpec(
      section: '194C',
      nature: 'Contractors / Sub-Contractors (Ind/HUF)',
      threshold: 'Rs 30,000 single / Rs 1,00,000 agg.',
      rate: '1%',
      numericRate: 1.0,
    ),
    TdsSectionSpec(
      section: '194C',
      nature: 'Contractors / Sub-Contractors (Company/Firm)',
      threshold: 'Rs 30,000 single / Rs 1,00,000 agg.',
      rate: '2%',
      numericRate: 2.0,
    ),
    TdsSectionSpec(
      section: '194J(b)',
      nature: 'Professional Fees (CA / Tax Consultant / Legal / Audit)',
      threshold: 'Rs 30,000 / Rs 50,000 FY',
      rate: '10%',
      numericRate: 10.0,
    ),
    TdsSectionSpec(
      section: '194J(a)',
      nature: 'Fees for Technical Services / Call Centre',
      threshold: 'Rs 30,000 / Rs 50,000 FY',
      rate: '2%',
      numericRate: 2.0,
    ),
    TdsSectionSpec(
      section: '194H',
      nature: 'Commission or Brokerage',
      threshold: 'Rs 15,000 / Rs 20,000 FY',
      rate: '2%',
      numericRate: 2.0,
    ),
    TdsSectionSpec(
      section: '194I(a)',
      nature: 'Rent of Plant, Machinery or Equipment',
      threshold: 'Rs 2,40,000 FY (Rs 50,000/mo)',
      rate: '2%',
      numericRate: 2.0,
    ),
    TdsSectionSpec(
      section: '194I(b)',
      nature: 'Rent of Land, Building or Furniture',
      threshold: 'Rs 2,40,000 FY (Rs 50,000/mo)',
      rate: '10%',
      numericRate: 10.0,
    ),
    TdsSectionSpec(
      section: '194A',
      nature: 'Interest other than Securities (Non-Bank)',
      threshold: 'Rs 5,000 / Rs 10,000 FY',
      rate: '10%',
      numericRate: 10.0,
    ),
    TdsSectionSpec(
      section: '194IA',
      nature: 'Transfer of Immovable Property (Non-Agri)',
      threshold: 'Rs 50,00,000',
      rate: '1%',
      numericRate: 1.0,
    ),
    TdsSectionSpec(
      section: '194Q',
      nature: 'Purchase of Goods (> Rs 50 Lakhs)',
      threshold: 'Rs 50,00,000 FY (Turnover > 10Cr)',
      rate: '0.1%',
      numericRate: 0.1,
    ),
  ];

  static double _computeSurcharge(
    double baseTax,
    double taxableIncome, {
    required bool isNewRegime,
    required double Function(double) baseTaxFn,
  }) {
    if (taxableIncome <= 5000000.0 || baseTax <= 0.0) return 0.0;
    final cappedTotal = _taxPlusSurcharge(
      taxableIncome,
      baseTaxFn,
      isNewRegime: isNewRegime,
    );
    return (cappedTotal - baseTax).clamp(0.0, double.infinity);
  }

  static double _surchargeRate(double taxableIncome, {required bool isNewRegime}) {
    if (taxableIncome <= 5000000.0) return 0.0;
    if (taxableIncome <= 10000000.0) return 0.10;
    if (taxableIncome <= 20000000.0) return 0.15;
    if (isNewRegime) return 0.25;
    if (taxableIncome <= 50000000.0) return 0.25;
    return 0.37;
  }

  static double _taxPlusSurcharge(
    double taxableIncome,
    double Function(double) baseTaxFn, {
    required bool isNewRegime,
  }) {
    final baseTax = baseTaxFn(taxableIncome);
    if (taxableIncome <= 5000000.0) return baseTax;
    final rate = _surchargeRate(taxableIncome, isNewRegime: isNewRegime);
    final double threshold;
    if (taxableIncome <= 10000000.0) {
      threshold = 5000000.0;
    } else if (taxableIncome <= 20000000.0) {
      threshold = 10000000.0;
    } else if (isNewRegime || taxableIncome <= 50000000.0) {
      threshold = 20000000.0;
    } else {
      threshold = 50000000.0;
    }
    final uncapped = baseTax * (1.0 + rate);
    final taxAtThreshold = _taxPlusSurcharge(
      threshold,
      baseTaxFn,
      isNewRegime: isNewRegime,
    );
    final maxAllowed = taxAtThreshold + (taxableIncome - threshold);
    return uncapped < maxAllowed ? uncapped : maxAllowed;
  }

  static double _computeNewRegimeBaseTax(double newTaxable) {
    if (newTaxable <= 1200000.0) return 0.0;
    const slabsNew = <(double limit, double rate)>[
      (400000.0, 0.0),
      (800000.0, 0.05),
      (1200000.0, 0.10),
      (1600000.0, 0.15),
      (2000000.0, 0.20),
      (2400000.0, 0.25),
      (double.infinity, 0.30),
    ];
    double newSlabTax = 0.0;
    double prev = 0.0;
    for (final s in slabsNew) {
      if (newTaxable > prev) {
        final slice = (newTaxable < s.$1 ? newTaxable : s.$1) - prev;
        newSlabTax += slice * s.$2;
      }
      prev = s.$1;
    }
    final excessOver12L = newTaxable - 1200000.0;
    return _round0(newSlabTax > excessOver12L ? excessOver12L : newSlabTax);
  }

  static double _computeOldRegimeBaseTax(
    double oldTaxable,
    double basicExempt,
  ) {
    if (oldTaxable <= 500000.0) return 0.0;
    double oldSlabTax = 0.0;
    if (oldTaxable > basicExempt && basicExempt < 500000.0) {
      final upTo5L = (oldTaxable < 500000.0 ? oldTaxable : 500000.0) - basicExempt;
      oldSlabTax += upTo5L * 0.05;
    }
    if (oldTaxable > 500000.0) {
      final upTo10L = (oldTaxable < 1000000.0 ? oldTaxable : 1000000.0) - 500000.0;
      oldSlabTax += upTo10L * 0.20;
    }
    if (oldTaxable > 1000000.0) {
      oldSlabTax += (oldTaxable - 1000000.0) * 0.30;
    }
    return _round0(oldSlabTax);
  }

  /// Compares Indian New Tax Regime (Budget 2025 slabs: 0-4L-8L-12L-16L-20L-24L,
  /// Std Deduction 75k for salaried, Sec 87A zero tax up to 12L + marginal relief)
  /// vs Old Tax Regime (2.5L/3L/5L basic exemption + 80C/80D/NPS/24b).
  static TaxRegimeComparisonResult compareIncomeTax({
    required double grossIncome,
    bool isSalaried = true,
    double deduction80C = 0.0,
    double deduction80D = 0.0,
    double deductionNps80Ccd1b = 0.0,
    double homeLoanInterest24b = 0.0,
    double otherDeductions = 0.0,
    String ageCategory = 'BELOW_60', // BELOW_60 | SENIOR_60_80 | SUPER_80_PLUS
  }) {
    final gross = grossIncome < 0 ? 0.0 : grossIncome;

    // 1. NEW TAX REGIME (FY 2025-26 / 2026-27)
    final newStdDed = isSalaried ? 75000.0 : 0.0;
    final newTaxable = (gross - newStdDed).clamp(0.0, double.infinity);

    final newBaseTax = _computeNewRegimeBaseTax(newTaxable);
    final newSurcharge = _round0(
      _computeSurcharge(
        newBaseTax,
        newTaxable,
        isNewRegime: true,
        baseTaxFn: _computeNewRegimeBaseTax,
      ),
    );
    final newCess = _round0((newBaseTax + newSurcharge) * 0.04);
    final newTotalTax = _round0(newBaseTax + newSurcharge + newCess);

    // 2. OLD TAX REGIME
    final oldStdDed = isSalaried ? 50000.0 : 0.0;
    final cap80C = deduction80C.clamp(0.0, 150000.0);
    final capNps = deductionNps80Ccd1b.clamp(0.0, 50000.0);
    final capHome = homeLoanInterest24b.clamp(0.0, 200000.0);
    final safe80D = deduction80D.clamp(0.0, double.infinity);
    final safeOther = otherDeductions.clamp(0.0, double.infinity);
    final totalOldDed =
        oldStdDed + cap80C + capNps + capHome + safe80D + safeOther;
    final oldTaxable = (gross - totalOldDed).clamp(0.0, double.infinity);

    final double basicExempt = switch (ageCategory) {
      'SUPER_80_PLUS' => 500000.0,
      'SENIOR_60_80' => 300000.0,
      _ => 250000.0,
    };

    final oldBaseTax = _computeOldRegimeBaseTax(oldTaxable, basicExempt);
    final oldSurcharge = _round0(
      _computeSurcharge(
        oldBaseTax,
        oldTaxable,
        isNewRegime: false,
        baseTaxFn: (t) => _computeOldRegimeBaseTax(t, basicExempt),
      ),
    );
    final oldCess = _round0((oldBaseTax + oldSurcharge) * 0.04);
    final oldTotalTax = _round0(oldBaseTax + oldSurcharge + oldCess);

    final recommended = newTotalTax <= oldTotalTax ? 'NEW' : 'OLD';
    final savings = _round0((newTotalTax - oldTotalTax).abs());

    return TaxRegimeComparisonResult(
      grossIncome: _round2(gross),
      newTaxableIncome: _round2(newTaxable),
      newBaseTax: _round2(newBaseTax + newSurcharge),
      newCess: _round2(newCess),
      newTotalTax: _round2(newTotalTax),
      oldDeductionsTotal: _round2(totalOldDed),
      oldTaxableIncome: _round2(oldTaxable),
      oldBaseTax: _round2(oldBaseTax + oldSurcharge),
      oldCess: _round2(oldCess),
      oldTotalTax: _round2(oldTotalTax),
      recommendedRegime: recommended,
      taxSavings: _round2(savings),
    );
  }

  /// Calculates GST Late Fee (Rs 20/day Nil or Rs 50/day Regular) and Sec 50
  /// 18% p.a. interest on net cash tax liability.
  static Map<String, double> computeGstLateFee({
    required int daysLate,
    required double netCashTaxPayable,
    bool isNilReturn = false,
    double maxRegularCap = 5000.0,
  }) {
    final safeDays = daysLate < 0 ? 0 : daysLate;
    final safeTax = netCashTaxPayable < 0 ? 0.0 : netCashTaxPayable;
    if (safeDays == 0) {
      return const {
        'cgstLateFee': 0.0,
        'sgstLateFee': 0.0,
        'totalLateFee': 0.0,
        'interest': 0.0,
        'totalPayableExtra': 0.0,
      };
    }
    final perDayTotal = isNilReturn ? 20.0 : 50.0;
    final maxCap = isNilReturn ? 500.0 : maxRegularCap;
    final totalFee = (safeDays * perDayTotal).clamp(0.0, maxCap);
    final halfFee = _round2(totalFee / 2.0);
    final interest = _round2(safeTax * 0.18 * (safeDays / 365.0));

    return {
      'cgstLateFee': halfFee,
      'sgstLateFee': _round2(totalFee - halfFee),
      'totalLateFee': _round2(totalFee),
      'interest': interest,
      'totalPayableExtra': _round2(totalFee + interest),
    };
  }

  /// Computes ITR Section 234A (1%/mo delay filing), 234B (1%/mo adv tax
  /// shortfall < 90% if assessed-TDS >= 10k) and Sec 234F Late Fee.
  static Map<String, double> computeItrInterestAndFee({
    required double assessedTax,
    required double tdsTcsCredit,
    required double advanceTaxPaid,
    required int monthsDelay234A,
    required int monthsDelay234B,
    required double grossTotalIncome,
  }) {
    final safeTax = assessedTax < 0 ? 0.0 : assessedTax;
    final safeTds = tdsTcsCredit < 0 ? 0.0 : tdsTcsCredit;
    final safeAdv = advanceTaxPaid < 0 ? 0.0 : advanceTaxPaid;
    final taxPayableBeforeAdv = (safeTax - safeTds).clamp(0.0, double.infinity);
    final shortfall =
        (taxPayableBeforeAdv - safeAdv).clamp(0.0, double.infinity);
    // Rule 119A of IT Rules: round shortfall down to multiple of Rs 100
    final roundedShortfall = (shortfall ~/ 100) * 100.0;

    final int mA = monthsDelay234A < 0 ? 0 : monthsDelay234A;
    final int mB = monthsDelay234B < 0 ? 0 : monthsDelay234B;

    final int234A = _round0(roundedShortfall * 0.01 * mA);
    double int234B = 0.0;
    if (taxPayableBeforeAdv >= 10000.0 && safeAdv < 0.90 * taxPayableBeforeAdv) {
      int234B = _round0(roundedShortfall * 0.01 * mB);
    }
    double fee234F = 0.0;
    if (mA > 0) {
      fee234F = grossTotalIncome <= 500000.0 ? 1000.0 : 5000.0;
    }

    return {
      'shortfallTax': _round2(shortfall),
      'interest234A': _round2(int234A),
      'interest234B': _round2(int234B),
      'lateFee234F': _round2(fee234F),
      'totalInterestAndFee': _round2(int234A + int234B + fee234F),
    };
  }

  /// Splits GST-inclusive gross amount into taxable base and CGST/SGST/IGST.
  static Map<String, double> reverseGst({
    required double inclusiveTotal,
    required double gstPercent,
    bool isInterstate = false,
  }) {
    final safeTot = inclusiveTotal < 0 ? 0.0 : inclusiveTotal;
    final safeRate = gstPercent < 0 ? 0.0 : gstPercent;
    final base = safeRate == 0
        ? safeTot
        : _round2(safeTot / (1.0 + (safeRate / 100.0)));
    final totalGst = _round2(safeTot - base);
    final cgst = isInterstate ? 0.0 : _round2(totalGst / 2.0);
    final sgst = isInterstate ? 0.0 : _round2(totalGst - cgst);
    final igst = isInterstate ? totalGst : 0.0;

    return {
      'base': base,
      'gstTotal': totalGst,
      'cgst': cgst,
      'sgst': sgst,
      'igst': igst,
    };
  }

  /// Computes HRA Exemption u/s 10(13A): min of Actual HRA, Rent - 10% Salary,
  /// and 50% (Metro) / 40% (Non-Metro) of Basic+DA.
  static Map<String, double> computeHraExemption({
    required double basicPlusDaAnnual,
    required double hraReceivedAnnual,
    required double rentPaidAnnual,
    bool isMetro = false,
  }) {
    final sal = basicPlusDaAnnual < 0 ? 0.0 : basicPlusDaAnnual;
    final hra = hraReceivedAnnual < 0 ? 0.0 : hraReceivedAnnual;
    final rent = rentPaidAnnual < 0 ? 0.0 : rentPaidAnnual;

    final excessRent = (rent - (0.10 * sal)).clamp(0.0, double.infinity);
    final salaryCap = (isMetro ? 0.50 : 0.40) * sal;
    final exempt = math.min(hra, math.min(excessRent, salaryCap));
    final taxable = (hra - exempt).clamp(0.0, double.infinity);

    return {
      'actualHra': _round2(hra),
      'excessRentRule': _round2(excessRent),
      'salaryPercentCap': _round2(salaryCap),
      'exemptHra': _round2(exempt),
      'taxableHra': _round2(taxable),
    };
  }

  static const Map<String, int> ciiIndexTable = {
    '2001-02': 100,
    '2005-06': 117,
    '2010-11': 167,
    '2015-16': 254,
    '2018-19': 280,
    '2019-20': 289,
    '2020-21': 301,
    '2021-22': 317,
    '2022-23': 331,
    '2023-24': 348,
    '2024-25': 363,
    '2025-26': 372,
    '2026-27': 381,
  };

  /// Computes Capital Gains Tax across Equity LTCG (12.5% > Rs 1.25L),
  /// Equity STCG (20%), and Property (20% with CII Indexation vs 12.5% flat).
  static Map<String, dynamic> computeCapitalGains({
    required String assetType, // 'EQUITY_LTCG' | 'EQUITY_STCG' | 'PROPERTY'
    required double saleConsideration,
    required double purchaseCost,
    double transferExpenses = 0.0,
    int purchaseCii = 280,
    int saleCii = 381,
  }) {
    final sale = saleConsideration < 0 ? 0.0 : saleConsideration;
    final buy = purchaseCost < 0 ? 0.0 : purchaseCost;
    final exp = transferExpenses < 0 ? 0.0 : transferExpenses;
    final netSale = (sale - exp).clamp(0.0, double.infinity);

    if (assetType == 'EQUITY_STCG') {
      final gain = (netSale - buy).clamp(0.0, double.infinity);
      final baseTax = _round0(gain * 0.20);
      final cess = _round0(baseTax * 0.04);
      return {
        'rawGain': _round2(gain),
        'taxableGain': _round2(gain),
        'taxWithoutIndex': _round2(baseTax + cess),
        'taxWithIndex': _round2(baseTax + cess),
        'recommended': 'EQUITY_STCG (20%)',
        'savings': 0.0,
      };
    }

    if (assetType == 'EQUITY_LTCG') {
      final rawGain = (netSale - buy).clamp(0.0, double.infinity);
      final taxable = (rawGain - 125000.0).clamp(0.0, double.infinity);
      final baseTax = _round0(taxable * 0.125);
      final cess = _round0(baseTax * 0.04);
      return {
        'rawGain': _round2(rawGain),
        'taxableGain': _round2(taxable),
        'taxWithoutIndex': _round2(baseTax + cess),
        'taxWithIndex': _round2(baseTax + cess),
        'recommended': 'EQUITY_LTCG (12.5% after Rs 1.25L)',
        'savings': 0.0,
      };
    }

    // PROPERTY: compare 12.5% without indexation vs 20% with CII indexation
    final safePurchaseCii = purchaseCii <= 0 ? 100 : purchaseCii;
    final safeSaleCii = saleCii < safePurchaseCii ? safePurchaseCii : saleCii;
    final gainNoIndex = (netSale - buy).clamp(0.0, double.infinity);
    final taxNoIdxBase = _round0(gainNoIndex * 0.125);
    final taxNoIdxTotal = _round0(taxNoIdxBase * 1.04);

    final indexedCost = _round2(buy * (safeSaleCii / safePurchaseCii));
    final gainIndexed = (netSale - indexedCost).clamp(0.0, double.infinity);
    final taxIdxBase = _round0(gainIndexed * 0.20);
    final taxIdxTotal = _round0(taxIdxBase * 1.04);

    final useIndexed = taxIdxTotal < taxNoIdxTotal;
    return {
      'rawGain': _round2(gainNoIndex),
      'indexedCost': indexedCost,
      'gainWithIndex': _round2(gainIndexed),
      'taxWithoutIndex': _round2(taxNoIdxTotal),
      'taxWithIndex': _round2(taxIdxTotal),
      'recommended':
          useIndexed ? '20% WITH INDEXATION' : '12.5% WITHOUT INDEXATION',
      'savings': _round2((taxNoIdxTotal - taxIdxTotal).abs()),
    };
  }

  static Map<String, double> computeLoanEmi({
    required double principal,
    required double annualRatePercent,
    required int tenureMonths,
  }) {
    final p = principal < 0 ? 0.0 : principal;
    final n = tenureMonths <= 0 ? 1 : tenureMonths;
    final r = (annualRatePercent < 0 ? 0.0 : annualRatePercent) / 12.0 / 100.0;
    final double emi;
    if (r == 0) {
      emi = p / n;
    } else {
      final factor = math.pow(1.0 + r, n).toDouble();
      emi = (p * r * factor) / (factor - 1.0);
    }
    final totalPay = emi * n;
    final totalInt = (totalPay - p).clamp(0.0, double.infinity);
    return {
      'emi': _round2(emi),
      'totalInterest': _round2(totalInt),
      'totalPayment': _round2(totalPay),
    };
  }

  /// Computes Composition Scheme quarterly tax liability (CMP-08 / GSTR-4):
  /// - TRADER_MANUFACTURER: 1% (0.5% CGST + 0.5% SGST)
  /// - RESTAURANT: 5% (2.5% CGST + 2.5% SGST)
  /// - SERVICE_SEC10_2A: 6% (3.0% CGST + 3.0% SGST)
  static Map<String, dynamic> computeCompositionTax({
    required double quarterlyTurnover,
    required String businessType,
  }) {
    final turnover = quarterlyTurnover < 0 ? 0.0 : quarterlyTurnover;
    final ratePercent = switch (businessType.trim().toUpperCase()) {
      'RESTAURANT' => 5.0,
      'SERVICE_SEC10_2A' || 'SERVICE' => 6.0,
      _ => 1.0,
    };
    final totalTax = _round2(turnover * (ratePercent / 100.0));
    final cgst = _round2(totalTax / 2.0);
    final sgst = _round2(totalTax - cgst);
    return {
      'businessType': businessType,
      'turnover': _round2(turnover),
      'ratePercent': ratePercent,
      'cgst': cgst,
      'sgst': sgst,
      'totalTax': totalTax,
    };
  }

  /// Computes QRMP Monthly Challan PMT-06 comparison between:
  /// 1. Fixed Sum Method (FSM): 35% of preceding quarter net cash tax (or 100% if monthly prior)
  /// 2. Self-Assessment Method (SAM): current month outward tax - ITC - credit/cash ledger
  static Map<String, dynamic> computeQrmpPmt06({
    required double previousPeriodNetCashTax,
    required double currentMonthOutwardTax,
    required double currentMonthItc,
    double existingCashLedgerBalance = 0.0,
    double existingCreditLedgerBalance = 0.0,
    bool isPreviousQuarterly = true,
  }) {
    final prevCash = previousPeriodNetCashTax < 0 ? 0.0 : previousPeriodNetCashTax;
    final outTax = currentMonthOutwardTax < 0 ? 0.0 : currentMonthOutwardTax;
    final curItc = currentMonthItc < 0 ? 0.0 : currentMonthItc;
    final cashLedg = existingCashLedgerBalance < 0 ? 0.0 : existingCashLedgerBalance;
    final crLedg = existingCreditLedgerBalance < 0 ? 0.0 : existingCreditLedgerBalance;

    final fixedSumGross = _round2(isPreviousQuarterly ? prevCash * 0.35 : prevCash);
    final fixedSumPayable =
        _round2((fixedSumGross - cashLedg).clamp(0.0, double.infinity));

    final netAfterItc =
        (outTax - curItc - crLedg).clamp(0.0, double.infinity);
    final selfAssessmentPayable =
        _round2((netAfterItc - cashLedg).clamp(0.0, double.infinity));

    final useFixed = fixedSumPayable <= selfAssessmentPayable;
    final recommended = useFixed ? 'FIXED_SUM_35' : 'SELF_ASSESSMENT';
    final potentialSaved = _round2((fixedSumPayable - selfAssessmentPayable).abs());

    return {
      'fixedSumGross': fixedSumGross,
      'fixedSumPayable': fixedSumPayable,
      'selfAssessmentPayable': selfAssessmentPayable,
      'recommendedMethod': recommended,
      'recommendedPayable':
          useFixed ? fixedSumPayable : selfAssessmentPayable,
      'potentialCashSaved': potentialSaved,
    };
  }

  /// Evaluates client turnover against Indian GST statutory thresholds:
  /// - Rs 20L: Services registration mandatory
  /// - Rs 40L: Goods registration mandatory
  /// - Rs 50L / Rs 1.5Cr: Composition eligibility ceiling
  /// - Rs 5Cr: e-Invoicing / QRMP eligibility / GSTR-9C turnover ceiling
  static Map<String, dynamic> evaluateGstThreshold({
    required double annualTurnover,
    String supplyType = 'GOODS_AND_SERVICES', // SERVICES | GOODS | GOODS_AND_SERVICES
    String currentScheme = 'REGULAR_MONTHLY',
  }) {
    final t = annualTurnover < 0 ? 0.0 : annualTurnover;
    final scheme = currentScheme.trim().toUpperCase();
    final isServiceOnly = supplyType.trim().toUpperCase() == 'SERVICES';

    if (scheme == 'UNREGISTERED' || scheme == 'EXEMPT') {
      final limit = isServiceOnly ? 2000000.0 : 4000000.0;
      final limitLabel = isServiceOnly ? '₹20 Lakhs' : '₹40 Lakhs';
      if (t >= limit) {
        return {
          'level': 'EXCEEDED',
          'thresholdAmount': limit,
          'thresholdLabel': limitLabel,
          'progress': 1.0,
          'headline': 'Mandatory GST Registration Required (> $limitLabel)',
          'recommendation':
              'Turnover exceeds $limitLabel. Apply for GSTIN immediately (Sec 22) to avoid penalties.',
        };
      }
      if (t >= limit * 0.80) {
        return {
          'level': 'APPROACHING',
          'thresholdAmount': limit,
          'thresholdLabel': limitLabel,
          'progress': (t / limit).clamp(0.0, 1.0),
          'headline': 'Approaching $limitLabel GST Registration Limit',
          'recommendation':
              'At ${((t / limit) * 100).toStringAsFixed(0)}% of $limitLabel threshold. Prepare KYC & place of business proofs.',
        };
      }
      return {
        'level': 'SAFE',
        'thresholdAmount': limit,
        'thresholdLabel': limitLabel,
        'progress': (t / limit).clamp(0.0, 1.0),
        'headline': 'Within Unregistered Exemption ($limitLabel)',
        'recommendation': 'No immediate GST registration trigger.',
      };
    }

    if (scheme == 'COMPOSITION_CMP08') {
      final limit = isServiceOnly ? 5000000.0 : 15000000.0;
      final limitLabel = isServiceOnly ? '₹50 Lakhs' : '₹1.5 Crore';
      if (t > limit) {
        return {
          'level': 'EXCEEDED',
          'thresholdAmount': limit,
          'thresholdLabel': limitLabel,
          'progress': 1.0,
          'headline': 'Composition Limit Exceeded (> $limitLabel)',
          'recommendation':
              'File Form GST CMP-04 within 7 days and switch to Regular Taxpayer.',
        };
      }
      if (t >= limit * 0.80) {
        return {
          'level': 'APPROACHING',
          'thresholdAmount': limit,
          'thresholdLabel': limitLabel,
          'progress': (t / limit).clamp(0.0, 1.0),
          'headline': 'Approaching $limitLabel Composition Ceiling',
          'recommendation':
              'At ${((t / limit) * 100).toStringAsFixed(0)}% of $limitLabel ceiling. Plan ITC stock credit transition.',
        };
      }
      return {
        'level': 'SAFE',
        'thresholdAmount': limit,
        'thresholdLabel': limitLabel,
        'progress': (t / limit).clamp(0.0, 1.0),
        'headline': 'Within Composition Ceiling ($limitLabel)',
        'recommendation': 'Continue quarterly CMP-08 & annual GSTR-4.',
      };
    }

    // REGULAR / QRMP: check 5 Crore e-Invoicing / QRMP / Audit threshold
    const limit5Cr = 50000000.0;
    if (t > limit5Cr) {
      return {
        'level': 'EXCEEDED',
        'thresholdAmount': limit5Cr,
        'thresholdLabel': '₹5 Crore',
        'progress': 1.0,
        'headline': 'Exceeds ₹5 Cr — Mandatory e-Invoice & Monthly GSTR-1/3B',
        'recommendation':
            'Ensure IRP e-Invoicing, 6-digit HSN, GSTR-9 + 9C reconciliation & monthly filing (not eligible for QRMP).',
      };
    }
    if (t >= limit5Cr * 0.80) {
      return {
        'level': 'APPROACHING',
        'thresholdAmount': limit5Cr,
        'thresholdLabel': '₹5 Crore',
        'progress': (t / limit5Cr).clamp(0.0, 1.0),
        'headline': 'Approaching ₹5 Crore e-Invoice / 9C Threshold',
        'recommendation':
            'Enable e-Invoice readiness & review 6-digit HSN compliance.',
      };
    }
    return {
      'level': 'SAFE',
      'thresholdAmount': limit5Cr,
      'thresholdLabel': '₹5 Crore',
      'progress': (t / limit5Cr).clamp(0.0, 1.0),
      'headline':
          scheme == 'QRMP_QUARTERLY' ? 'Eligible for QRMP (< ₹5 Cr)' : 'Regular GST (< ₹5 Cr)',
      'recommendation': 'Monitor monthly turnover against ₹5 Cr threshold.',
    };
  }

  static Future<Uint8List> buildTaxComparisonPdf({
    required String clientName,
    required String financialYear,
    required TaxRegimeComparisonResult result,
    bool isSalaried = true,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final officeName =
        (prefs.getString('business_name') ?? 'PS TAX CONSULTANCY').trim();
    final officePhone =
        (prefs.getString('business_mobile') ?? '').trim();

    final pdfTheme = await InvoicePdfService.loadPdfTheme();
    final pdf = pw.Document(title: 'Income Tax Estimate - $clientName');
    String rs(double v) => 'Rs. ${v.toStringAsFixed(0)}';

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        theme: pdfTheme,
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              officeName.isEmpty ? 'PS TAX CONSULTANCY' : officeName,
              style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
            ),
            if (officePhone.isNotEmpty)
              pw.Text('Contact: $officePhone', style: const pw.TextStyle(fontSize: 10)),
            pw.Divider(height: 18),
            pw.Text(
              'INCOME TAX REGIME COMPARISON ($financialYear)',
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 6),
            pw.Text('Client: ${clientName.isEmpty ? 'Taxpayer' : clientName}'),
            pw.SizedBox(height: 14),
            pw.TableHelper.fromTextArray(
              headers: ['Particulars', 'New Regime', 'Old Regime'],
              data: [
                ['Gross Total Income', rs(result.grossIncome), rs(result.grossIncome)],
                ['Deductions & Std Ded.', isSalaried ? 'Std Ded (Rs. 75k)' : 'No Std Ded.', rs(result.oldDeductionsTotal)],
                ['Net Taxable Income', rs(result.newTaxableIncome), rs(result.oldTaxableIncome)],
                ['Income Tax + Surcharge', rs(result.newBaseTax), rs(result.oldBaseTax)],
                ['Health & Ed. Cess (4%)', rs(result.newCess), rs(result.oldCess)],
                ['TOTAL TAX LIABILITY', rs(result.newTotalTax), rs(result.oldTotalTax)],
              ],
              headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey900),
              cellPadding: const pw.EdgeInsets.all(7),
            ),
            pw.SizedBox(height: 18),
            pw.Container(
              padding: const pw.EdgeInsets.all(12),
              decoration: pw.BoxDecoration(
                color: PdfColors.green50,
                border: pw.Border.all(color: PdfColors.green700),
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Text(
                'Recommended Option: ${result.recommendedRegime} TAX REGIME '
                '(Estimated Savings: ${rs(result.taxSavings)})',
                style: pw.TextStyle(
                  fontSize: 12,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.green900,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return pdf.save();
  }
}
