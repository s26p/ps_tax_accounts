import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show Uint8List, kIsWeb;
import 'package:flutter/material.dart';

import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';

class AgingInvoiceRow {
  final int invoiceId;
  final int customerId;
  final String customerName;
  final String customerMobile;
  final String invoiceNumber;
  final DateTime invoiceDate;
  final DateTime dueDate;
  final int daysPastDue;
  final String bucket; // '0-30', '31-60', '61-90', '90+'
  final double invoiceTotal;
  final double paidAmount;
  final double pendingAmount;
  final double interestAmount;

  const AgingInvoiceRow({
    required this.invoiceId,
    required this.customerId,
    required this.customerName,
    required this.customerMobile,
    required this.invoiceNumber,
    required this.invoiceDate,
    required this.dueDate,
    required this.daysPastDue,
    required this.bucket,
    required this.invoiceTotal,
    required this.paidAmount,
    required this.pendingAmount,
    required this.interestAmount,
  });
}

class AgingReportSummary {
  final double bucket0To30;
  final double bucket31To60;
  final double bucket61To90;
  final double bucket90Plus;
  final double totalPending;
  final double totalInterest;
  final List<AgingInvoiceRow> rows;
  final List<Map<String, dynamic>> topCustomers;

  const AgingReportSummary({
    required this.bucket0To30,
    required this.bucket31To60,
    required this.bucket61To90,
    required this.bucket90Plus,
    required this.totalPending,
    required this.totalInterest,
    required this.rows,
    required this.topCustomers,
  });
}

class GstTallyExportService {
  static double _num(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0.0;
  }

  static double _round2(double v) => double.parse(v.toStringAsFixed(2));

  static String _fmtDdmmyyyy(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}-'
      '${dt.month.toString().padLeft(2, '0')}-'
      '${dt.year}';

  static String _fmtTallyYyyymmdd(DateTime dt) =>
      '${dt.year}${dt.month.toString().padLeft(2, '0')}${dt.day.toString().padLeft(2, '0')}';

  static String xmlEscape(String input) {
    return input
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  static ({double taxable, double govtFee, double roundOff, double cgst, double sgst, double igst, double rate, String pos, bool isInterstate})
      _extractTaxBreakdown(
    Map<String, dynamic> inv, {
    required String customerGstin,
    required String homeStateCode,
  }) {
    final total = _num(inv['total']);
    final gstAmt = _num(inv['gst_amount']);
    final rawSub = _num(inv['subtotal']);
    final disc = _num(inv['discount_amount']);
    final govtFee = _round2(_num(inv['govt_fee_reimbursement']));
    final roundOff = _round2(_num(inv['round_off']));
    final taxable = _round2(
      (rawSub > 0
              ? (rawSub - disc)
              : (total - gstAmt - govtFee - roundOff))
          .clamp(0.0, double.infinity),
    );
    var cgst = _round2(_num(inv['cgst']));
    var sgst = _round2(_num(inv['sgst']));
    var igst = _round2(_num(inv['igst']));
    final gt = (inv['gst_type'] ?? '').toString().trim().toUpperCase();
    final custState = customerGstin.trim().length >= 2
        ? customerGstin.trim().substring(0, 2)
        : homeStateCode;
    final bool isInter;
    if (gt.contains('INTER')) {
      isInter = true;
    } else if (gt.contains('LOCAL') || gt.contains('INTRA')) {
      isInter = false;
    } else if (igst > 0 && cgst == 0 && sgst == 0) {
      isInter = true;
    } else if (cgst > 0 || sgst > 0) {
      isInter = false;
    } else {
      isInter = customerGstin.trim().length >= 2 && custState != homeStateCode;
    }

    if (cgst == 0 && sgst == 0 && igst == 0 && gstAmt > 0) {
      if (isInter) {
        igst = _round2(gstAmt);
      } else {
        cgst = _round2(gstAmt / 2);
        sgst = _round2(gstAmt - cgst);
      }
    }

    var rate = _num(inv['gst_percent']);
    if (rate <= 0 && taxable > 0 && gstAmt > 0) {
      rate = _round2((gstAmt / taxable) * 100);
    }

    return (
      taxable: taxable,
      govtFee: govtFee,
      roundOff: roundOff,
      cgst: cgst,
      sgst: sgst,
      igst: igst,
      rate: rate,
      pos: custState,
      isInterstate: isInter,
    );
  }

  /// Generates an Official GST Portal offline-tool compatible JSON payload
  /// containing B2B (`b2b`), B2C Small (`b2cs`), Credit Notes (`cdnr`), and HSN (`hsn`).
  static String buildGstr1Json({
    required String supplierGstin,
    required String returnPeriodMmYyyy,
    required List<Map<String, dynamic>> invoices,
    required List<Map<String, dynamic>> creditNotes,
    required Map<int, Map<String, dynamic>> customersById,
    required List<Map<String, dynamic>> hsnRows,
    String homeStateCode = '33',
  }) {
    final cleanSupplierGstin = supplierGstin.trim().toUpperCase();
    final effectiveHome = (cleanSupplierGstin.length >= 2)
        ? cleanSupplierGstin.substring(0, 2)
        : homeStateCode;

    final Map<String, List<Map<String, dynamic>>> b2bGrouped = {};
    final Map<String, Map<String, dynamic>> b2csAgg = {};
    final Map<String, List<Map<String, dynamic>>> cdnrGrouped = {};

    for (final inv in invoices) {
      final cid = (inv['customer_id'] as num?)?.toInt() ?? 0;
      final cust = customersById[cid];
      final custGstin = (cust?['gstin'] ?? '').toString().trim().toUpperCase();
      final invDate = FinancialYear.parseDate(inv['invoice_date']) ?? DateTime.now();
      final invNo = (inv['invoice_number'] ?? '').toString().trim();
      final total = _round2(_num(inv['total']));
      final taxInfo = _extractTaxBreakdown(
        inv,
        customerGstin: custGstin,
        homeStateCode: effectiveHome,
      );

      final itmDet = <String, dynamic>{
        'rt': taxInfo.rate,
        'txval': taxInfo.taxable,
        if (taxInfo.isInterstate)
          'iamt': taxInfo.igst
        else ...{
          'camt': taxInfo.cgst,
          'samt': taxInfo.sgst,
        },
        'csamt': 0,
      };

      if (custGstin.length == 15) {
        b2bGrouped.putIfAbsent(custGstin, () => []).add({
          'inum': invNo,
          'idt': _fmtDdmmyyyy(invDate),
          'val': total,
          'pos': taxInfo.pos,
          'rchrg': 'N',
          'inv_typ': 'R',
          'itms': [
            {
              'num': 1,
              'itm_det': itmDet,
            },
          ],
        });
      } else {
        final splyTy = taxInfo.isInterstate ? 'INTER' : 'INTRA';
        final b2csKey = '${splyTy}_${taxInfo.pos}_${taxInfo.rate}';
        final bucket = b2csAgg.putIfAbsent(b2csKey, () {
          return {
            'sply_ty': splyTy,
            'rt': taxInfo.rate,
            'typ': 'OE',
            'pos': taxInfo.pos,
            'txval': 0.0,
            'iamt': 0.0,
            'camt': 0.0,
            'samt': 0.0,
            'csamt': 0.0,
          };
        });
        bucket['txval'] = _round2(_num(bucket['txval']) + taxInfo.taxable);
        bucket['iamt'] = _round2(_num(bucket['iamt']) + taxInfo.igst);
        bucket['camt'] = _round2(_num(bucket['camt']) + taxInfo.cgst);
        bucket['samt'] = _round2(_num(bucket['samt']) + taxInfo.sgst);
      }
    }

    for (final cn in creditNotes) {
      final cid = (cn['customer_id'] as num?)?.toInt() ?? 0;
      final cust = customersById[cid];
      final custGstin = (cust?['gstin'] ?? '').toString().trim().toUpperCase();
      final cnDate = FinancialYear.parseDate(cn['invoice_date']) ?? DateTime.now();
      final cnNo = (cn['invoice_number'] ?? '').toString().trim();
      final total = _round2(_num(cn['total']));
      final taxInfo = _extractTaxBreakdown(
        cn,
        customerGstin: custGstin,
        homeStateCode: effectiveHome,
      );

      if (custGstin.length == 15) {
        cdnrGrouped.putIfAbsent(custGstin, () => []).add({
          'ntty': 'C',
          'nt_num': cnNo,
          'nt_dt': _fmtDdmmyyyy(cnDate),
          'val': total,
          'pos': taxInfo.pos,
          'rchrg': 'N',
          'inv_typ': 'R',
          'itms': [
            {
              'num': 1,
              'itm_det': {
                'rt': taxInfo.rate,
                'txval': taxInfo.taxable,
                if (taxInfo.isInterstate)
                  'iamt': taxInfo.igst
                else ...{
                  'camt': taxInfo.cgst,
                  'samt': taxInfo.sgst,
                },
                'csamt': 0,
              },
            },
          ],
        });
      } else {
        // Net B2C credit notes into B2CS buckets as required by GSTR-1 Table 7
        final splyTy = taxInfo.isInterstate ? 'INTER' : 'INTRA';
        final b2csKey = '${splyTy}_${taxInfo.pos}_${taxInfo.rate}';
        final bucket = b2csAgg.putIfAbsent(b2csKey, () {
          return {
            'sply_ty': splyTy,
            'rt': taxInfo.rate,
            'typ': 'OE',
            'pos': taxInfo.pos,
            'txval': 0.0,
            'iamt': 0.0,
            'camt': 0.0,
            'samt': 0.0,
            'csamt': 0.0,
          };
        });
        bucket['txval'] =
            _round2((_num(bucket['txval']) - taxInfo.taxable).clamp(0.0, double.infinity));
        bucket['iamt'] =
            _round2((_num(bucket['iamt']) - taxInfo.igst).clamp(0.0, double.infinity));
        bucket['camt'] =
            _round2((_num(bucket['camt']) - taxInfo.cgst).clamp(0.0, double.infinity));
        bucket['samt'] =
            _round2((_num(bucket['samt']) - taxInfo.sgst).clamp(0.0, double.infinity));
      }
    }

    final hsnData = <Map<String, dynamic>>[];
    int hsnSeq = 1;
    for (final row in hsnRows) {
      final txVal = _round2(_num(row['taxable_value']));
      final cgst = _round2(_num(row['cgst']));
      final sgst = _round2(_num(row['sgst']));
      final igst = _round2(_num(row['igst']));
      final rawQty = _num(row['total_qty'] ?? row['qty']);
      hsnData.add({
        'num': hsnSeq++,
        'hsn_sc': (row['hsn_sac'] ?? '998233').toString(),
        'desc': (row['description'] ?? 'Tax Consultancy Services').toString(),
        'uqc': 'OTH',
        'qty': _round2(rawQty > 0 ? rawQty : 1.0),
        'rt': _round2(_num(row['gst_rate'])),
        'val': _round2(_num(row['total_value'])),
        'txval': txVal,
        'iamt': igst,
        'camt': cgst,
        'samt': sgst,
        'csamt': 0,
      });
    }

    final root = <String, dynamic>{
      'gstin': cleanSupplierGstin,
      'fp': returnPeriodMmYyyy,
      'version': 'GST3.1.4',
      'hash': 'hash',
      'b2b': b2bGrouped.entries
          .map((e) => {'ctin': e.key, 'inv': e.value})
          .toList(),
      'b2cs': b2csAgg.values.toList(),
      if (cdnrGrouped.isNotEmpty)
        'cdnr': cdnrGrouped.entries
            .map((e) => {'ctin': e.key, 'nt': e.value})
            .toList(),
      if (hsnData.isNotEmpty) 'hsn': {'data': hsnData},
    };

    return const JsonEncoder.withIndent('  ').convert(root);
  }

  /// Generates a TallyPrime / Tally.ERP 9 compatible XML voucher import file
  /// covering Sales, Credit Notes, Receipts, and Payment/Expense vouchers.
  static String buildTallyXml({
    required String companyName,
    required List<Map<String, dynamic>> invoices,
    required List<Map<String, dynamic>> payments,
    required List<Map<String, dynamic>> expenses,
    required Map<int, Map<String, dynamic>> customersById,
    String homeStateCode = '33',
  }) {
    final safeCompany = xmlEscape(
      companyName.trim().isNotEmpty ? companyName.trim() : 'PS Tax Consultancy',
    );
    final buf = StringBuffer();
    buf.writeln('<ENVELOPE>');
    buf.writeln('  <HEADER>');
    buf.writeln('    <TALLYREQUEST>Import Data</TALLYREQUEST>');
    buf.writeln('  </HEADER>');
    buf.writeln('  <BODY>');
    buf.writeln('    <IMPORTDATA>');
    buf.writeln('      <REQUESTDESC>');
    buf.writeln('        <REPORTNAME>Vouchers</REPORTNAME>');
    buf.writeln('        <STATICVARIABLES>');
    buf.writeln('          <SVCURRENTCOMPANY>$safeCompany</SVCURRENTCOMPANY>');
    buf.writeln('        </STATICVARIABLES>');
    buf.writeln('      </REQUESTDESC>');
    buf.writeln('      <REQUESTDATA>');

    for (final inv in invoices) {
      final dtRaw = (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
      if (dtRaw == 'QUOTATION' || dtRaw == 'PROFORMA') continue;
      final isCn = dtRaw == 'CREDIT_NOTE';
      final vchType = isCn ? 'Credit Note' : 'Sales';
      final cid = (inv['customer_id'] as num?)?.toInt() ?? 0;
      final cust = customersById[cid];
      final partyName = xmlEscape(
        (cust?['business_name']?.toString().trim().isNotEmpty == true
                ? cust!['business_name']
                : (cust?['name'] ?? 'Sundry Debtor'))
            .toString(),
      );
      final custGstin = (cust?['gstin'] ?? '').toString().trim().toUpperCase();
      final invNo = xmlEscape((inv['invoice_number'] ?? '').toString());
      final dt = FinancialYear.parseDate(inv['invoice_date']) ?? DateTime.now();
      final tallyDate = _fmtTallyYyyymmdd(dt);
      final total = _round2(_num(inv['total']));
      final taxInfo = _extractTaxBreakdown(
        inv,
        customerGstin: custGstin,
        homeStateCode: homeStateCode,
      );
      final narration = xmlEscape((inv['service'] ?? 'Professional Services').toString());
      final partyDeemedPos = isCn ? 'No' : 'Yes';
      final partySign = isCn ? 1 : -1;
      final creditSign = -partySign;
      final creditDeemedPos = isCn ? 'Yes' : 'No';

      buf.writeln('        <TALLYMESSAGE xmlns:UDF="TallyUDF">');
      buf.writeln('          <VOUCHER VCHTYPE="$vchType" ACTION="Create">');
      buf.writeln('            <DATE>$tallyDate</DATE>');
      buf.writeln('            <VOUCHERTYPENAME>$vchType</VOUCHERTYPENAME>');
      buf.writeln('            <VOUCHERNUMBER>$invNo</VOUCHERNUMBER>');
      buf.writeln('            <PARTYLEDGERNAME>$partyName</PARTYLEDGERNAME>');
      buf.writeln('            <NARRATION>$narration</NARRATION>');
      buf.writeln('            <ALLLEDGERENTRIES.LIST>');
      buf.writeln('              <LEDGERNAME>$partyName</LEDGERNAME>');
      buf.writeln('              <ISDEEMEDPOSITIVE>$partyDeemedPos</ISDEEMEDPOSITIVE>');
      buf.writeln('              <AMOUNT>${(total * partySign).toStringAsFixed(2)}</AMOUNT>');
      buf.writeln('            </ALLLEDGERENTRIES.LIST>');
      buf.writeln('            <ALLLEDGERENTRIES.LIST>');
      buf.writeln('              <LEDGERNAME>Consultancy Fees Income</LEDGERNAME>');
      buf.writeln('              <ISDEEMEDPOSITIVE>$creditDeemedPos</ISDEEMEDPOSITIVE>');
      buf.writeln('              <AMOUNT>${(taxInfo.taxable * creditSign).toStringAsFixed(2)}</AMOUNT>');
      buf.writeln('            </ALLLEDGERENTRIES.LIST>');
      if (taxInfo.cgst > 0) {
        buf.writeln('            <ALLLEDGERENTRIES.LIST>');
        buf.writeln('              <LEDGERNAME>Output CGST</LEDGERNAME>');
        buf.writeln('              <ISDEEMEDPOSITIVE>$creditDeemedPos</ISDEEMEDPOSITIVE>');
        buf.writeln('              <AMOUNT>${(taxInfo.cgst * creditSign).toStringAsFixed(2)}</AMOUNT>');
        buf.writeln('            </ALLLEDGERENTRIES.LIST>');
      }
      if (taxInfo.sgst > 0) {
        buf.writeln('            <ALLLEDGERENTRIES.LIST>');
        buf.writeln('              <LEDGERNAME>Output SGST</LEDGERNAME>');
        buf.writeln('              <ISDEEMEDPOSITIVE>$creditDeemedPos</ISDEEMEDPOSITIVE>');
        buf.writeln('              <AMOUNT>${(taxInfo.sgst * creditSign).toStringAsFixed(2)}</AMOUNT>');
        buf.writeln('            </ALLLEDGERENTRIES.LIST>');
      }
      if (taxInfo.igst > 0) {
        buf.writeln('            <ALLLEDGERENTRIES.LIST>');
        buf.writeln('              <LEDGERNAME>Output IGST</LEDGERNAME>');
        buf.writeln('              <ISDEEMEDPOSITIVE>$creditDeemedPos</ISDEEMEDPOSITIVE>');
        buf.writeln('              <AMOUNT>${(taxInfo.igst * creditSign).toStringAsFixed(2)}</AMOUNT>');
        buf.writeln('            </ALLLEDGERENTRIES.LIST>');
      }
      if (taxInfo.govtFee > 0) {
        buf.writeln('            <ALLLEDGERENTRIES.LIST>');
        buf.writeln('              <LEDGERNAME>Govt Fee Reimbursements (Rule 33)</LEDGERNAME>');
        buf.writeln('              <ISDEEMEDPOSITIVE>$creditDeemedPos</ISDEEMEDPOSITIVE>');
        buf.writeln('              <AMOUNT>${(taxInfo.govtFee * creditSign).toStringAsFixed(2)}</AMOUNT>');
        buf.writeln('            </ALLLEDGERENTRIES.LIST>');
      }
      final expectedBalance = _round2(
        total - (taxInfo.taxable + taxInfo.cgst + taxInfo.sgst + taxInfo.igst + taxInfo.govtFee),
      );
      final effectiveRoundOff = taxInfo.roundOff.abs() > 0.001 ? taxInfo.roundOff : expectedBalance;
      if (effectiveRoundOff.abs() >= 0.01) {
        final roAmt = effectiveRoundOff * creditSign;
        final roPos = roAmt < 0 ? 'Yes' : 'No';
        buf.writeln('            <ALLLEDGERENTRIES.LIST>');
        buf.writeln('              <LEDGERNAME>Round Off</LEDGERNAME>');
        buf.writeln('              <ISDEEMEDPOSITIVE>$roPos</ISDEEMEDPOSITIVE>');
        buf.writeln('              <AMOUNT>${roAmt.toStringAsFixed(2)}</AMOUNT>');
        buf.writeln('            </ALLLEDGERENTRIES.LIST>');
      }
      buf.writeln('          </VOUCHER>');
      buf.writeln('        </TALLYMESSAGE>');
    }

    for (final p in payments) {
      final cid = (p['customer_id'] as num?)?.toInt() ?? 0;
      final cust = customersById[cid];
      final partyName = xmlEscape(
        (cust?['business_name']?.toString().trim().isNotEmpty == true
                ? cust!['business_name']
                : (cust?['name'] ?? 'Sundry Debtor'))
            .toString(),
      );
      final mode = (p['payment_mode'] ?? 'Cash').toString().trim();
      final cashOrBank = mode.toLowerCase().contains('cash') ? 'Cash' : 'Bank Account ($mode)';
      final dt = FinancialYear.parseDate(p['payment_date']) ?? DateTime.now();
      final amt = _round2(_num(p['amount']));
      if (amt <= 0) continue;

      buf.writeln('        <TALLYMESSAGE xmlns:UDF="TallyUDF">');
      buf.writeln('          <VOUCHER VCHTYPE="Receipt" ACTION="Create">');
      buf.writeln('            <DATE>${_fmtTallyYyyymmdd(dt)}</DATE>');
      buf.writeln('            <VOUCHERTYPENAME>Receipt</VOUCHERTYPENAME>');
      buf.writeln('            <PARTYLEDGERNAME>$partyName</PARTYLEDGERNAME>');
      buf.writeln('            <NARRATION>${xmlEscape((p['notes'] ?? 'Fee receipt').toString())}</NARRATION>');
      buf.writeln('            <ALLLEDGERENTRIES.LIST>');
      buf.writeln('              <LEDGERNAME>$partyName</LEDGERNAME>');
      buf.writeln('              <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>');
      buf.writeln('              <AMOUNT>${amt.toStringAsFixed(2)}</AMOUNT>');
      buf.writeln('            </ALLLEDGERENTRIES.LIST>');
      buf.writeln('            <ALLLEDGERENTRIES.LIST>');
      buf.writeln('              <LEDGERNAME>${xmlEscape(cashOrBank)}</LEDGERNAME>');
      buf.writeln('              <ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE>');
      buf.writeln('              <AMOUNT>${(-amt).toStringAsFixed(2)}</AMOUNT>');
      buf.writeln('            </ALLLEDGERENTRIES.LIST>');
      buf.writeln('          </VOUCHER>');
      buf.writeln('        </TALLYMESSAGE>');
    }

    for (final e in expenses) {
      final dt = FinancialYear.parseDate(e['expense_date']) ?? DateTime.now();
      final amt = _round2(_num(e['amount']));
      if (amt <= 0) continue;
      final category = xmlEscape((e['category'] ?? 'Office Expenses').toString());
      final mode = (e['payment_mode'] ?? 'Cash').toString().trim();
      final cashOrBank = mode.toLowerCase().contains('cash') ? 'Cash' : 'Bank Account ($mode)';
      final narration = xmlEscape((e['title'] ?? 'Office Expense').toString());

      buf.writeln('        <TALLYMESSAGE xmlns:UDF="TallyUDF">');
      buf.writeln('          <VOUCHER VCHTYPE="Payment" ACTION="Create">');
      buf.writeln('            <DATE>${_fmtTallyYyyymmdd(dt)}</DATE>');
      buf.writeln('            <VOUCHERTYPENAME>Payment</VOUCHERTYPENAME>');
      buf.writeln('            <NARRATION>$narration</NARRATION>');
      buf.writeln('            <ALLLEDGERENTRIES.LIST>');
      buf.writeln('              <LEDGERNAME>$category</LEDGERNAME>');
      buf.writeln('              <ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE>');
      buf.writeln('              <AMOUNT>${(-amt).toStringAsFixed(2)}</AMOUNT>');
      buf.writeln('            </ALLLEDGERENTRIES.LIST>');
      buf.writeln('            <ALLLEDGERENTRIES.LIST>');
      buf.writeln('              <LEDGERNAME>${xmlEscape(cashOrBank)}</LEDGERNAME>');
      buf.writeln('              <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>');
      buf.writeln('              <AMOUNT>${amt.toStringAsFixed(2)}</AMOUNT>');
      buf.writeln('            </ALLLEDGERENTRIES.LIST>');
      buf.writeln('          </VOUCHER>');
      buf.writeln('        </TALLYMESSAGE>');
    }

    buf.writeln('      </REQUESTDATA>');
    buf.writeln('    </IMPORTDATA>');
    buf.writeln('  </BODY>');
    buf.writeln('</ENVELOPE>');
    return buf.toString();
  }

  /// Computes Receivables Aging buckets (`0-30`, `31-60`, `61-90`, `90+` days)
  /// and estimated simple overdue interest from each unpaid real invoice.
  static AgingReportSummary buildAgingReport({
    required List<Map<String, dynamic>> invoices,
    required Map<int, Map<String, dynamic>> customersById,
    DateTime? asOfDate,
    double annualInterestPercent = 18.0,
  }) {
    final today = asOfDate ?? DateTime.now();
    final refDay = DateTime(today.year, today.month, today.day);

    double b0 = 0.0;
    double b31 = 0.0;
    double b61 = 0.0;
    double b90 = 0.0;
    double totalPending = 0.0;
    double totalInterest = 0.0;

    final rows = <AgingInvoiceRow>[];
    final perCustomer = <int, Map<String, dynamic>>{};

    for (final inv in invoices) {
      final dt = (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
      if (dt.isNotEmpty && dt != 'INVOICE') continue;
      final total = _num(inv['total']);
      final paid = _num(inv['paid_amount']);
      final pending = _round2((total - paid).clamp(0.0, double.infinity));
      if (pending <= 0.01) continue;

      final invDate = FinancialYear.parseDate(inv['invoice_date']) ?? refDay;
      final parsedDue = FinancialYear.parseDate(inv['due_date']);
      final dueDate = parsedDue ?? invDate.add(const Duration(days: 15));
      final dueDay = DateTime(dueDate.year, dueDate.month, dueDate.day);
      final daysPast = refDay.difference(dueDay).inDays;
      final ageDays = daysPast > 0 ? daysPast : refDay.difference(DateTime(invDate.year, invDate.month, invDate.day)).inDays;

      final String bucket;
      if (ageDays <= 30) {
        bucket = '0-30';
        b0 += pending;
      } else if (ageDays <= 60) {
        bucket = '31-60';
        b31 += pending;
      } else if (ageDays <= 90) {
        bucket = '61-90';
        b61 += pending;
      } else {
        bucket = '90+';
        b90 += pending;
      }

      final interest = daysPast > 0 && annualInterestPercent > 0
          ? _round2(pending * (annualInterestPercent / 100.0) * (daysPast / 365.0))
          : 0.0;

      totalPending += pending;
      totalInterest += interest;

      final cid = (inv['customer_id'] as num?)?.toInt() ?? 0;
      final cust = customersById[cid];
      final custName = (cust?['business_name']?.toString().trim().isNotEmpty == true
              ? cust!['business_name']
              : (cust?['name'] ?? 'Client'))
          .toString();
      final custMobile = (cust?['mobile'] ?? '').toString();

      rows.add(
        AgingInvoiceRow(
          invoiceId: (inv['id'] as num?)?.toInt() ?? 0,
          customerId: cid,
          customerName: custName,
          customerMobile: custMobile,
          invoiceNumber: (inv['invoice_number'] ?? 'Invoice').toString(),
          invoiceDate: invDate,
          dueDate: dueDate,
          daysPastDue: daysPast > 0 ? daysPast : 0,
          bucket: bucket,
          invoiceTotal: total,
          paidAmount: paid,
          pendingAmount: pending,
          interestAmount: interest,
        ),
      );

      final agg = perCustomer.putIfAbsent(cid, () {
        return {
          'customer_id': cid,
          'customer_name': custName,
          'mobile': custMobile,
          'pending': 0.0,
          'interest': 0.0,
          'max_overdue_days': 0,
          'bill_count': 0,
        };
      });
      agg['pending'] = _round2(_num(agg['pending']) + pending);
      agg['interest'] = _round2(_num(agg['interest']) + interest);
      agg['bill_count'] = ((agg['bill_count'] as int?) ?? 0) + 1;
      if (daysPast > ((agg['max_overdue_days'] as int?) ?? 0)) {
        agg['max_overdue_days'] = daysPast;
      }
    }

    rows.sort((a, b) => b.daysPastDue.compareTo(a.daysPastDue));
    final topCust = perCustomer.values.toList()
      ..sort((a, b) => _num(b['pending']).compareTo(_num(a['pending'])));

    return AgingReportSummary(
      bucket0To30: _round2(b0),
      bucket31To60: _round2(b31),
      bucket61To90: _round2(b61),
      bucket90Plus: _round2(b90),
      totalPending: _round2(totalPending),
      totalInterest: _round2(totalInterest),
      rows: rows,
      topCustomers: topCust,
    );
  }

  static Future<bool> exportTextFile(
    BuildContext context, {
    required String content,
    required String fileName,
    required String extension,
    required String shareSubject,
  }) async {
    final bytes = Uint8List.fromList(utf8.encode(content));
    final savedUri = await AppLockGate.runWithoutLock(
      () => FilePicker.saveFile(
        dialogTitle: 'Export $fileName',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: [extension],
        bytes: bytes,
      ),
    );
    if (savedUri != null) {
      if (!kIsWeb && (savedUri.scheme == 'file' || savedUri.scheme.isEmpty)) {
        await File(savedUri.toFilePath()).writeAsBytes(bytes, flush: true);
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved: $fileName'),
            backgroundColor: const Color(0xFF065F46),
          ),
        );
      }
      return true;
    }

    return false;
  }
}
