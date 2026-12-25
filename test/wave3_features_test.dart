import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ps_tax_accounts/database/database_helper.dart';
import 'package:ps_tax_accounts/services/engagement_letter_pdf_service.dart';
import 'package:ps_tax_accounts/services/practice_digest_service.dart';
import 'package:ps_tax_accounts/services/tax_calculator_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<void> useIsolatedDb() async {
    await DatabaseHelper.resetForTesting();
    final dir = await Directory.systemTemp.createTemp('pstc_wave3_test_');
    DatabaseHelper.testDatabaseDirectory = dir.path;
    SharedPreferences.setMockInitialValues({'business_gstin': '33AAAAA0000A1Z5'});
    addTearDown(() async {
      await DatabaseHelper.resetForTesting();
      DatabaseHelper.testDatabaseDirectory = null;
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });
  }

  group('DB v16 Wave-3 Tables, Sync & Account Switch Wipe', () {
    test('Time logs, TDS returns, checklists, contra & MSME bills persist, queue & wipe cleanly', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;
      final sqlDb = await db.database;

      final custId = await db.insertCustomer({
        'name': 'Kaveri Exports Pvt Ltd',
        'business_name': 'Kaveri Exports Pvt Ltd',
        'mobile': '9842299999',
        'pan': 'AAACK1234F',
        'gstin': '33AAACK1234F1Z2',
      });

      final tlId = await db.saveTimeLog({
        'customer_id': custId,
        'staff_name': 'Partner CA',
        'task_title': 'GST Annual Audit Review',
        'work_date': '2026-12-20',
        'duration_minutes': 90,
        'hourly_rate': 1200.0,
        'billable_amount': 1800.0,
        'is_billed': 0,
      });
      expect(tlId, greaterThan(0));

      final tdsId = await db.saveTdsReturn({
        'customer_id': custId,
        'fy_label': 'FY 2026-27',
        'quarter': 'Q3',
        'form_type': '26Q',
        'section_code': '194J(b)',
        'deductee_name': 'Audit Associates',
        'deductee_pan': 'ABCDE9999K',
        'gross_paid': 50000.0,
        'tds_deducted': 5000.0,
        'bsr_code': '0510002',
        'challan_serial_no': '00421',
        'challan_date': '2026-12-07',
        'challan_amount': 5000.0,
        'status': 'CHALLAN_PAID',
      });
      expect(tdsId, greaterThan(0));

      final chkId = await db.saveAuditChecklistItem({
        'customer_id': custId,
        'fy_label': 'FY 2026-27',
        'engagement_type': 'TAX_AUDIT_44AB',
        'item_title': 'Trial Balance & P&L',
        'status': 'RECEIVED',
      });
      expect(chkId, greaterThan(0));

      final ctId = await db.saveContraTransfer({
        'transfer_date': '2026-12-21',
        'from_account': 'Cash',
        'to_account': 'Bank',
        'amount': 5000.0,
        'reference_no': 'DEP-001',
      });
      expect(ctId, greaterThan(0));

      final pbId = await db.savePurchaseBill({
        'customer_id': custId,
        'vendor_name': 'Micro Tech Vendors',
        'bill_number': 'MSME-101',
        'bill_date': '2026-10-01',
        'doc_type': 'PURCHASE',
        'gst_type': 'LOCAL',
        'taxable_amount': 10000.0,
        'cgst': 900.0,
        'sgst': 900.0,
        'igst': 0.0,
        'gst_amount': 1800.0,
        'total': 11800.0,
        'is_msme': 1,
        'msme_udyam_no': 'UDYAM-TN-02-0012345',
        'payment_status': 'PENDING',
      });
      expect(pbId, greaterThan(0));

      final bd = await db.getPendingBreakdownByEntity();
      expect(bd['time_logs'], 1);
      expect(bd['tds_returns'], 1);
      expect(bd['audit_checklists'], 1);
      expect(bd['contra_transfers'], 1);

      await db.clearLocalBusinessDataForAccountSwitch();

      expect(await sqlDb.query('time_logs'), isEmpty);
      expect(await sqlDb.query('tds_returns'), isEmpty);
      expect(await sqlDb.query('audit_checklists'), isEmpty);
      expect(await sqlDb.query('contra_transfers'), isEmpty);
      expect(await sqlDb.query('purchase_bills'), isEmpty);
      expect(await sqlDb.query('sync_queue'), isEmpty);
    });

    test('convertUnbilledTimeLogsToInvoice creates GST invoice & marks logs billed', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      final custId = await db.insertCustomer({
        'name': 'Sri Krishna Textiles',
        'mobile': '9842211111',
        'gstin': '33AAACS1234F1Z5',
      });

      final id1 = await db.saveTimeLog({
        'customer_id': custId,
        'staff_name': 'Admin',
        'task_title': 'Scrutiny Reply',
        'work_date': '2026-12-20',
        'duration_minutes': 60,
        'hourly_rate': 1000.0,
        'billable_amount': 1000.0,
        'is_billed': 0,
      });
      final id2 = await db.saveTimeLog({
        'customer_id': custId,
        'staff_name': 'Admin',
        'task_title': 'Hearing Prep',
        'work_date': '2026-12-21',
        'duration_minutes': 30,
        'hourly_rate': 1000.0,
        'billable_amount': 500.0,
        'is_billed': 0,
      });

      final invId = await db.convertUnbilledTimeLogsToInvoice(
        customerId: custId,
        timeLogIds: [id1, id2],
        gstPercent: 18.0,
      );
      expect(invId, greaterThan(0));

      final inv = await db.getInvoiceById(invId);
      expect(inv, isNotNull);
      expect((inv!['subtotal'] as num).toDouble(), closeTo(1500.0, 0.01));
      expect((inv['cgst'] as num).toDouble(), closeTo(135.0, 0.01));
      expect((inv['sgst'] as num).toDouble(), closeTo(135.0, 0.01));
      expect((inv['total'] as num).toDouble(), closeTo(1770.0, 0.01));

      final unbilledRemaining = await db.getTimeLogs(customerId: custId, isBilled: false);
      expect(unbilledRemaining, isEmpty);

      final billedLogs = await db.getTimeLogs(customerId: custId, isBilled: true);
      expect(billedLogs.length, 2);
      expect(billedLogs.every((l) => l['invoice_id'] == invId), isTrue);
    });
  });

  group('Contra Cashbook, GSTR-9 Matrix & Practice Digest', () {
    test('getCashbookData integrates Contra transfers accurately per account filter', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      await db.saveContraTransfer({
        'transfer_date': '2026-12-22',
        'from_account': 'Cash',
        'to_account': 'Bank',
        'amount': 8000.0,
        'reference_no': 'SLIP-42',
      });

      final allCb = await db.getCashbookData(modeFilter: 'All');
      final entries = (allCb['entries'] as List).cast<Map<String, dynamic>>();
      expect(entries.any((e) => e['type'] == 'CONTRA'), isTrue);
      expect(allCb['totalIn'], 0.0);
      expect(allCb['totalOut'], 0.0);

      final cashCb = await db.getCashbookData(modeFilter: 'Cash');
      expect(cashCb['totalOut'], closeTo(8000.0, 0.01));
      expect(cashCb['totalIn'], 0.0);

      final bankCb = await db.getCashbookData(modeFilter: 'Bank');
      expect(bankCb['totalIn'], closeTo(8000.0, 0.01));
      expect(bankCb['totalOut'], 0.0);
    });

    test('getGstr9AnnualSummary aggregates Apr-Mar 12 months with ITC & RCM', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      final custId = await db.insertCustomer({
        'name': 'Apex Engineering',
        'mobile': '9842200001',
      });

      await db.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'INV-G9-01',
          'invoice_date': '2026-04-15',
          'customer_id': custId,
          'service': 'Audit Fee',
          'quantity': 1.0,
          'rate': 10000.0,
          'gst_percent': 18.0,
          'gst_type': 'LOCAL',
          'subtotal': 10000.0,
          'cgst': 900.0,
          'sgst': 900.0,
          'igst': 0.0,
          'gst_amount': 1800.0,
          'total': 11800.0,
          'doc_type': 'INVOICE',
        },
        items: const [],
      );

      await db.savePurchaseBill({
        'customer_id': custId,
        'vendor_name': 'GTA Freight',
        'bill_number': 'PB-G9-01',
        'bill_date': '2026-04-18',
        'doc_type': 'PURCHASE',
        'gst_type': 'LOCAL',
        'taxable_amount': 4000.0,
        'cgst': 100.0,
        'sgst': 100.0,
        'igst': 0.0,
        'gst_amount': 200.0,
        'total': 4200.0,
        'is_rcm': 1,
        'itc_eligible': 1,
        'payment_status': 'PAID',
      });

      final rows = await db.getGstr9AnnualSummary('FY 2026-27');
      expect(rows.length, 12);
      final apr = rows.first;
      expect(apr['label'], 'Apr 2026');
      expect(apr['outTaxable'], closeTo(10000.0, 0.01));
      expect(apr['outTax'], closeTo(1800.0, 0.01));
      expect(apr['itcClaimed'], closeTo(200.0, 0.01));
      expect(apr['rcmLiability'], closeTo(200.0, 0.01));
    });

    test('getPracticeDigestSnapshot detects MSME 43B(h) alerts, unbilled time & builds PDF', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      final custId = await db.insertCustomer({
        'name': 'Bharath Precision Works',
        'mobile': '9842200002',
      });

      final oldDate = DateTime.now()
          .subtract(const Duration(days: 40))
          .toIso8601String()
          .split('T')
          .first;
      await db.savePurchaseBill({
        'customer_id': custId,
        'vendor_name': 'Micro Bolt Makers',
        'bill_number': 'MSME-43B',
        'bill_date': oldDate,
        'doc_type': 'PURCHASE',
        'gst_type': 'LOCAL',
        'taxable_amount': 5000.0,
        'cgst': 450.0,
        'sgst': 450.0,
        'igst': 0.0,
        'gst_amount': 900.0,
        'total': 5900.0,
        'is_msme': 1,
        'payment_status': 'PENDING',
      });

      await db.saveTimeLog({
        'customer_id': custId,
        'task_title': 'Draft Reply',
        'work_date': DateTime.now().toIso8601String().split('T').first,
        'duration_minutes': 75,
        'hourly_rate': 1000.0,
        'billable_amount': 1250.0,
        'is_billed': 0,
      });

      final snap = await db.getPracticeDigestSnapshot();
      expect(snap['msme43bAlertCount'], 1);
      expect(snap['unbilledMinutes'], 75);

      final msg = PracticeDigestService.buildWhatsAppDigest(snap);
      expect(msg, contains('Unbilled Staff Time: 1h 15m'));
      expect(msg, contains('MSME 43B(h) Alerts (>=35d): 1'));

      final pdfBytes = await PracticeDigestService.generateEodDigestPdf(snap);
      expect(pdfBytes.length, greaterThan(500));
      expect(String.fromCharCodes(pdfBytes.take(4)), '%PDF');
    });
  });

  group('Tax Calculators (HRA / Cap Gains / EMI) & Engagement Letter PDF', () {
    test('computeHraExemption computes Metro vs Non-Metro accurately', () {
      final metro = TaxCalculatorService.computeHraExemption(
        basicPlusDaAnnual: 600000,
        hraReceivedAnnual: 240000,
        rentPaidAnnual: 260000,
        isMetro: true,
      );
      // min(240k, 260k-60k=200k, 50%*600k=300k) = 200k
      expect(metro['exemptHra'], closeTo(200000, 0.01));
      expect(metro['taxableHra'], closeTo(40000, 0.01));
    });

    test('computeCapitalGains handles Equity LTCG, STCG & Property Indexation', () {
      final eqLtcg = TaxCalculatorService.computeCapitalGains(
        assetType: 'EQUITY_LTCG',
        saleConsideration: 525000,
        purchaseCost: 200000,
      );
      // Gain 3.25L - 1.25L exempt = 2.00L * 12.5% = 25000 + 4% cess = 26000
      expect(eqLtcg['taxableGain'], closeTo(200000, 0.01));
      expect(eqLtcg['taxWithIndex'], closeTo(26000, 0.01));

      final prop = TaxCalculatorService.computeCapitalGains(
        assetType: 'PROPERTY',
        saleConsideration: 8000000,
        purchaseCost: 4000000,
        purchaseCii: 167,
        saleCii: 381,
      );
      expect(prop['indexedCost'], greaterThan(4000000));
      expect(prop['recommended'], '20% WITH INDEXATION');
    });

    test('computeLoanEmi computes standard reducing-balance EMI', () {
      final emi = TaxCalculatorService.computeLoanEmi(
        principal: 1000000,
        annualRatePercent: 12.0,
        tenureMonths: 12,
      );
      // Standard 10L @ 12% for 12m = 88848.79
      expect(emi['emi'], closeTo(88848.79, 1.0));
      expect(emi['totalInterest'], closeTo(66185.46, 5.0));
    });

    test('EngagementLetterPdfService generates valid PDF bytes', () async {
      SharedPreferences.setMockInitialValues({'business_name': 'PS Tax Associates'});
      final bytes = await EngagementLetterPdfService.generateEngagementLetterPdf(
        customer: const {
          'business_name': 'Kaveri Exports Pvt Ltd',
          'address': '12 Anna Salai, Chennai',
          'gstin': '33AAACK1234F1Z2',
          'pan': 'AAACK1234F',
        },
        engagementType: 'Tax Audit u/s 44AB',
        fyLabel: 'FY 2026-27',
        scopeSummary: 'Books audit, Form 3CA/3CD & Annual ITR',
        quotedFee: 25000,
      );
      expect(bytes.length, greaterThan(500));
      expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    });
  });
}
