import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ps_tax_accounts/database/database_helper.dart';
import 'package:ps_tax_accounts/models/invoice.dart';
import 'package:ps_tax_accounts/screens/gstr3b_itc_screen.dart';
import 'package:ps_tax_accounts/services/auto_backup_service.dart';
import 'package:ps_tax_accounts/services/csv_export_service.dart';
import 'package:ps_tax_accounts/services/customer_ledger_pdf_service.dart';
import 'package:ps_tax_accounts/services/gst_lookup_service.dart';
import 'package:ps_tax_accounts/services/invoice_pdf_service.dart';
import 'package:ps_tax_accounts/services/payment_receipt_pdf_service.dart';
import 'package:ps_tax_accounts/services/payment_reminder_service.dart';
import 'package:ps_tax_accounts/theme/app_theme.dart';
import 'package:ps_tax_accounts/utils/app_strings.dart';
import 'package:ps_tax_accounts/utils/financial_year.dart';
import 'package:ps_tax_accounts/utils/number_to_words.dart';
import 'package:ps_tax_accounts/utils/validators.dart';
import 'package:ps_tax_accounts/widgets/app_lock_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<void> useIsolatedDb() async {
    await DatabaseHelper.resetForTesting();
    final dir = await Directory.systemTemp.createTemp('pstc_reg_test_');
    DatabaseHelper.testDatabaseDirectory = dir.path;
    addTearDown(() async {
      await DatabaseHelper.resetForTesting();
      DatabaseHelper.testDatabaseDirectory = null;
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });
  }

  group('Validators, Dates, Words, CSV & Model Regressions', () {
    test('AppValidators enforces phone, email and UPI formats strictly', () {
      expect(AppValidators.isValidPhone('0000000000'), isFalse);
      expect(AppValidators.isValidPhone('12345abcde'), isFalse);
      expect(AppValidators.isValidPhone('7339533148'), isTrue);
      expect(AppValidators.isValidPhone('+91 73395 33148'), isTrue);

      expect(AppValidators.isValidEmail('bad..email@domain.com'), isFalse);
      expect(AppValidators.isValidEmail('office@pstax.in'), isTrue);

      expect(AppValidators.isValidUpi('pstax@okaxis'), isTrue);
      expect(AppValidators.isValidUpi('9876543210-1@ybl'), isTrue);
      expect(AppValidators.isValidUpi('not_a_upi'), isFalse);
      expect(AppValidators.isValidUpi('@bank'), isFalse);
    });

    test('FinancialYear.parseDate rejects overflow dates & normalizes UTC Z', () {
      expect(FinancialYear.parseDate('2026-02-31'), isNull);
      expect(FinancialYear.parseDate('31/04/2026'), isNull);
      expect(FinancialYear.parseDate('1800-01-01'), isNull);

      final d = FinancialYear.parseDate('15-05-2026');
      expect(d, DateTime(2026, 5, 15));

      final utcParsed = FinancialYear.parseDate('2026-04-01T00:00:00Z');
      expect(utcParsed, isNotNull);
      expect(utcParsed!.isUtc, isFalse);
    });

    test('NumberToWords handles huge/negative numbers safely via BigInt', () {
      expect(NumberToWords.rupees(0), 'Rupees Zero Only');
      expect(NumberToWords.rupees(99.996), 'Rupees One Hundred Only');
      expect(NumberToWords.rupees(-0.50), 'Minus Rupees Zero and Fifty Paise Only');
      final huge = NumberToWords.rupees(1000000000000000.0);
      expect(huge, startsWith('Rupees '));
      expect(huge, endsWith('Only'));
    });

    test('GstLookupService validates state codes and preserves non-hyphen/space chars', () {
      expect(GstLookupService.cleanGstin(' 33abc-de1234f1z5 '), '33ABCDE1234F1Z5');
      expect(GstLookupService.cleanGstin('33#AB'), '33#AB');
      expect(GstLookupService.isValidGstinFormat('33ABCDE1234F1Z5'), isTrue);
      expect(GstLookupService.isValidGstinFormat('00ABCDE1234F1Z5'), isFalse);
    });

    test('CsvExportService.encodeCsvWithBom normalizes CRLF line endings', () {
      final bytes = CsvExportService.encodeCsvWithBom('A,B\n1,2\n');
      expect(bytes.take(3).toList(), [0xEF, 0xBB, 0xBF]);
      final body = utf8.decode(bytes.sublist(3));
      expect(body, 'A,B\r\n1,2\r\n');
    });

    test('Invoice model preserves GST, discount, round-off and tax_inclusive fields', () {
      final inv = Invoice.fromMap({
        'id': '42',
        'invoice_number': 'PSTC-INV-0042',
        'invoice_date': '2026-04-10',
        'customer_id': '7',
        'service': 'GST Return',
        'quantity': '2',
        'rate': '500',
        'gst_percent': '18',
        'gst_type': 'INTERSTATE',
        'subtotal': 1000,
        'cgst': 0,
        'sgst': 0,
        'igst': 180,
        'gst_amount': 180,
        'discount_amount': 50,
        'discount_percent': 5,
        'round_off': -0.10,
        'tax_inclusive': 1,
        'doc_type': 'INVOICE',
        'payment_status': 'PARTIAL',
        'paid_amount': 500,
        'total': 1129.90,
      });

      final roundTrip = inv.toMap();
      expect(roundTrip['id'], 42);
      expect(roundTrip['customer_id'], 7);
      expect(roundTrip['gst_type'], 'INTERSTATE');
      expect(roundTrip['tax_inclusive'], 1);
      expect(roundTrip['discount_amount'], 50);
      expect(roundTrip['doc_type'], 'INVOICE');
      expect(roundTrip['payment_status'], 'PARTIAL');
    });

    test('AppTheme includes Tamil font family fallback', () {
      final theme = AppTheme.lightTheme();
      expect(
        theme.textTheme.bodyMedium?.fontFamilyFallback,
        containsAll(['Noto Sans Tamil', 'Nirmala UI']),
      );
    });
  });

  group('DatabaseHelper & AppLockGate Regressions', () {
    test('specific-invoice overpayment splits excess into advance & updates getPaymentCount', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      final custId = await db.insertCustomer({
        'name': 'Overpay Client',
        'mobile': '9876543210',
      });
      final invId = await db.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-INV-0001',
          'invoice_date': '2026-04-05',
          'customer_id': custId,
          'service': 'Audit Fee',
          'quantity': 1.0,
          'rate': 1000.0,
          'gst_percent': 0.0,
          'gst_type': 'WITHOUT_GST',
          'subtotal': 1000.0,
          'cgst': 0.0,
          'sgst': 0.0,
          'igst': 0.0,
          'gst_amount': 0.0,
          'total': 1000.0,
        },
        items: const [],
      );

      await db.recordQuickPayment(
        customerId: custId,
        amount: 1400.0,
        paymentMode: 'UPI',
        specificInvoiceId: invId,
      );

      final updatedInv = await db.getInvoiceById(invId);
      expect(updatedInv?['payment_status'], 'PAID');
      expect((updatedInv?['paid_amount'] as num?)?.toDouble(), closeTo(1000.0, 0.01));

      // Receivables clamp to 0.0 while total paid & ledger running balance reflect the ₹400 advance credit
      expect(await db.getCustomerOutstanding(custId), closeTo(0.0, 0.01));
      expect(await db.getCustomerTotalPaid(custId), closeTo(1400.0, 0.01));
      final paymentsAfterFirst = await db.getCustomerPayments(custId);
      expect(paymentsAfterFirst.length, 2);
      final advanceRow = paymentsAfterFirst.firstWhere(
        (p) => p['invoice_id'] == null,
      );
      expect((advanceRow['amount'] as num).toDouble(), closeTo(400.0, 0.01));
      final ledgerAfterFirst = await db.getCustomerLedgerData(custId);
      final txList1 = ledgerAfterFirst['transactions'] as List<Map<String, dynamic>>;
      expect((txList1.last['running_balance'] as num).toDouble(), closeTo(-400.0, 0.01));

      // Direct invoice overpayment also splits excess cleanly
      final inv2 = await db.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-INV-0002',
          'invoice_date': '2026-04-06',
          'customer_id': custId,
          'service': 'Return',
          'quantity': 1.0,
          'rate': 500.0,
          'gst_percent': 0.0,
          'gst_type': 'WITHOUT_GST',
          'subtotal': 500.0,
          'cgst': 0.0,
          'sgst': 0.0,
          'igst': 0.0,
          'gst_amount': 0.0,
          'total': 500.0,
        },
        items: const [],
      );
      await db.recordInvoicePayment(
        invoiceId: inv2,
        amount: 650.0,
        paymentMode: 'Cash',
      );
      final updatedInv2 = await db.getInvoiceById(inv2);
      expect(updatedInv2?['payment_status'], 'PAID');
      expect((updatedInv2?['paid_amount'] as num?)?.toDouble(), closeTo(500.0, 0.01));
      expect(await db.getPaymentCount(), 4);
    });

    test('GSTR-3B applies IGST expense ITC & Rule 88A head-wise utilization', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      final custId = await db.insertCustomer({
        'name': 'ITC Test Co',
        'mobile': '9876501234',
      });
      await db.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-INV-0010',
          'invoice_date': '2026-05-10',
          'customer_id': custId,
          'service': 'Consultancy',
          'quantity': 1.0,
          'rate': 1000.0,
          'gst_percent': 18.0,
          'gst_type': 'LOCAL',
          'subtotal': 1000.0,
          'cgst': 90.0,
          'sgst': 90.0,
          'igst': 0.0,
          'gst_amount': 180.0,
          'total': 1180.0,
        },
        items: const [],
      );

      // Inter-state expense with ₹100 IGST + intra-state expense with ₹40 CGST+SGST
      await db.insertExpense({
        'title': 'Cloud Hosting IGST',
        'category': 'Software',
        'amount': 600.0,
        'gst_amount': 100.0,
        'gst_type': 'INTERSTATE',
        'expense_date': '2026-05-11',
      });
      await db.insertExpense({
        'title': 'Stationery Local',
        'category': 'Printing',
        'amount': 240.0,
        'gst_amount': 40.0,
        'gst_type': 'LOCAL',
        'expense_date': '2026-05-12',
      });

      final summary = await db.getGstr3bItcSummary(fyLabel: 'FY 2026-27');
      expect((summary['inputItcIgst'] as num).toDouble(), closeTo(100.0, 0.01));
      expect((summary['inputItcCgst'] as num).toDouble(), closeTo(20.0, 0.01));
      expect((summary['inputItcSgst'] as num).toDouble(), closeTo(20.0, 0.01));

      // Output CGST=90, SGST=90, IGST=0.
      // Rule 88A: IGST credit (100) offsets CGST (90) + SGST (10 remaining),
      // leaving output SGST=80 -> CGST ITC(20) cannot offset SGST -> SGST ITC(20) offsets SGST to 60 cash payable + 20 CGST carry-forward.
      expect((summary['cashPayableCgst'] as num).toDouble(), closeTo(0.0, 0.01));
      expect((summary['cashPayableSgst'] as num).toDouble(), closeTo(60.0, 0.01));
      expect((summary['cashPayableIgst'] as num).toDouble(), closeTo(0.0, 0.01));
      expect((summary['netGstPayable'] as num).toDouble(), closeTo(60.0, 0.01));
      expect((summary['itcCarryForward'] as num).toDouble(), closeTo(20.0, 0.01));
    });

    test('applyRemoteInvoice preserves local items when omitted & advances invoice sequence', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      await db.applyRemoteCustomer({
        'sync_id': 'cust_remote_seq',
        'name': 'Remote Seq Client',
        'mobile': '9888877777',
        'version': 1,
        'updated_at': '2026-05-01T10:00:00Z',
      });
      await db.applyRemoteInvoice({
        'sync_id': 'inv_remote_seq',
        'customer_sync_id': 'cust_remote_seq',
        'invoice_number': 'PSTC-INV-0025',
        'invoice_date': '2026-05-01',
        'service': 'GST Advisory',
        'quantity': 1,
        'rate': 1000,
        'gst_percent': 18,
        'gst_type': 'LOCAL',
        'subtotal': 1000,
        'cgst': 90,
        'sgst': 90,
        'igst': 0,
        'gst_amount': 180,
        'total': 1180,
        'version': 1,
        'updated_at': '2026-05-01T10:00:00Z',
        'items': [
          {
            'service': 'GST Advisory',
            'sac_code': '998233',
            'quantity': 1,
            'rate': 1000,
            'subtotal': 1000,
            'total': 1180,
          }
        ],
      });

      // Next auto number should advance past PSTC-INV-0025 -> PSTC-INV-0026
      expect(await db.peekNextInvoiceNumber(), 'PSTC-INV-0026');

      // Update invoice remotely WITHOUT 'items' key -> must preserve existing item row
      await db.applyRemoteInvoice({
        'sync_id': 'inv_remote_seq',
        'customer_sync_id': 'cust_remote_seq',
        'invoice_number': 'PSTC-INV-0025',
        'invoice_date': '2026-05-01',
        'service': 'GST Advisory',
        'total': 1180,
        'payment_status': 'PAID',
        'paid_amount': 1180,
        'version': 2,
        'updated_at': '2026-05-02T10:00:00Z',
      });

      final invs = await db.getInvoices();
      final invId = (invs.first['id'] as num).toInt();
      final items = await db.getInvoiceItems(invId);
      expect(items.length, 1);
      expect(items.first['service'], 'GST Advisory');
    });

    test('getTodaySales parses dd-MM-yyyy dates & deducts today Credit Notes', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;
      final now = DateTime.now();
      final todayDdMmYyyy =
          '${now.day.toString().padLeft(2, '0')}-${now.month.toString().padLeft(2, '0')}-${now.year}';

      final cid = await db.insertCustomer({'name': 'Daily Client', 'mobile': '9111122222'});
      await db.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-INV-0001',
          'invoice_date': todayDdMmYyyy,
          'customer_id': cid,
          'service': 'ITR',
          'quantity': 1,
          'rate': 1500,
          'gst_percent': 0,
          'gst_type': 'WITHOUT_GST',
          'subtotal': 1500,
          'cgst': 0,
          'sgst': 0,
          'igst': 0,
          'gst_amount': 0,
          'total': 1500,
        },
        items: const [],
      );
      await db.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-CN-0001',
          'invoice_date': now.toIso8601String(),
          'customer_id': cid,
          'service': 'ITR Reversal',
          'doc_type': 'CREDIT_NOTE',
          'quantity': 1,
          'rate': 300,
          'gst_percent': 0,
          'gst_type': 'WITHOUT_GST',
          'subtotal': 300,
          'cgst': 0,
          'sgst': 0,
          'igst': 0,
          'gst_amount': 0,
          'total': 300,
        },
        items: const [],
      );

      expect(await db.getTodaySales(), closeTo(1200.0, 0.01));
    });

    testWidgets('AppLockGate keeps child mounted inside Stack & respects runWithoutLock', (tester) async {
      SharedPreferences.setMockInitialValues({'security_login_protection': false});
      AppLockGate.setSessionActive(true, skipImmediateLock: true);

      int counter = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: AppLockGate(
            child: StatefulBuilder(
              builder: (context, setState) => ElevatedButton(
                onPressed: () => setState(() => counter++),
                child: Text('Count: $counter'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Count: 0'));
      await tester.pump();
      expect(find.text('Count: 1'), findsOneWidget);

      final res = await AppLockGate.runWithoutLock(() async => 'ok');
      expect(res, 'ok');
    });

    test('Payment 0.01 threshold, advance_credit summary, duplicate tax_inclusive & NULL search guard', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;
      final cid = await db.insertCustomer({'name': 'Surya Enterprises', 'mobile': '9888877777'});
      final invId = await db.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-INV-0100',
          'invoice_date': '2026-04-10',
          'customer_id': cid,
          'service': 'Advisory',
          'quantity': 1,
          'rate': 100.0,
          'gst_percent': 0.0,
          'gst_type': 'WITHOUT_GST',
          'subtotal': 100.0,
          'cgst': 0.0,
          'sgst': 0.0,
          'igst': 0.0,
          'gst_amount': 0.0,
          'tax_inclusive': 1,
          'total': 100.0,
        },
        items: const [],
      );

      // 99.99 settles a 100.00 bill without over-recording 100.00 cash in payments
      await db.recordInvoicePayment(
        invoiceId: invId,
        amount: 99.99,
        paymentMode: 'UPI',
      );
      final updatedInv = await db.getInvoiceById(invId);
      expect(updatedInv?['payment_status'], 'PAID');
      expect(await db.getCustomerTotalPaid(cid), closeTo(99.99, 0.001));

      // Duplicate preserves tax_inclusive = 1
      final dupId = await db.duplicateInvoice(invId);
      final dup = await db.getInvoiceById(dupId);
      expect(dup?['tax_inclusive'], 1);

      // Advance payment shows in net_balance & advance_credit while outstanding stays >= 0
      await db.recordQuickPayment(customerId: cid, amount: 300.0, paymentMode: 'Cash');
      final summaries = await db.getAllCustomerAccountSummaries();
      expect(summaries[cid]?['advance_credit'], closeTo(200.0, 0.01));
      expect(summaries[cid]?['net_balance'], closeTo(-200.0, 0.01));
      expect(summaries[cid]?['outstanding'], closeTo(0.0, 0.01));

      // globalSearch ignores SQLite NULL fields instead of matching "null"
      final nullHits = await db.globalSearch('null');
      expect((nullHits['customers'] as List), isEmpty);

      // getPendingSyncQueue entityTypes filter skips expenses/catalog for REST backend sync
      await db.insertExpense({
        'title': 'Office Stationery',
        'amount': 250.0,
        'expense_date': '2026-04-12',
      });
      final restQueue = await db.getPendingSyncQueue(
        entityTypes: const ['customers', 'invoices', 'payments'],
      );
      expect(
        restQueue.any((q) => q['entity_type'] == 'expenses'),
        isFalse,
      );
    });

    test('PDF non-finite guard, thermal GST fallback, FY opening balance & reminder formatting', () async {
      SharedPreferences.setMockInitialValues({
        'business_name': '',
        'bank_name': '',
        'bank_account_number': '',
        'bank_ifsc': '',
        'bank_upi': '',
      });

      // NaN / Infinity safety
      expect(InvoicePdfService.formatIndianNumber(double.nan), '0.00');
      expect(InvoicePdfService.formatQuantity(double.infinity), '0');
      expect(InvoicePdfService.formatPercent(double.negativeInfinity), '0');

      // Reminder formatting splits numbers, keeps literal +, and hides empty bank block
      expect(
        PaymentReminderService.formatPhoneForWhatsApp('9876543210 / 9123456789'),
        '919876543210',
      );
      expect(PaymentReminderService.formatPhoneForSms('+91 98765 43210'), '+919876543210');
      final msg = await PaymentReminderService.buildReminderMessage(
        customer: {'name': 'Arun'},
        pendingAmount: 500,
      );
      expect(msg, contains('Greetings from PS TAX CONSULTANCY!'));
      expect(msg, isNot(contains('BANK ACCOUNT DETAILS')));

      // Thermal PDF with pre-split taxes = 0 generates cleanly
      final thermalBytes = await InvoicePdfService.createThermalReceiptPdf(
        {
          'invoice_number': 'PSTC-INV-0077',
          'invoice_date': '2026-04-15',
          'service': 'Audit Fee',
          'quantity': 1,
          'rate': 1000,
          'gst_percent': 18,
          'gst_type': 'LOCAL',
          'subtotal': 1000,
          'cgst': 0,
          'sgst': 0,
          'igst': 0,
          'total': 1180,
        },
        {'name': 'Arun'},
      );
      expect(thermalBytes.length, greaterThan(500));

      // Customer ledger FY filter with prior-FY debt generates opening balance PDF
      final ledgerBytes = await CustomerLedgerPdfService.generateLedgerPdf(
        fyFilter: 'FY 2026-27',
        ledgerData: {
          'customer': {'name': 'M/s Arun & Co'},
          'total_invoiced': 5000.0,
          'total_paid': 0.0,
          'outstanding': 5000.0,
          'transactions': [
            {
              'type': 'INVOICE',
              'date': DateTime(2026, 2, 10),
              'date_str': '2026-02-10',
              'ref_no': 'PSTC-INV-0001',
              'particulars': 'Prior FY Invoice',
              'debit': 5000.0,
              'credit': 0.0,
            },
          ],
        },
      );
      expect(ledgerBytes.length, greaterThan(500));
    });

    test('TDS settlement, Money Receipt PDF & 26AS Receivables summary', () async {
      SharedPreferences.setMockInitialValues({});
      await useIsolatedDb();
      final db = DatabaseHelper.instance;
      final cid = await db.insertCustomer({
        'name': 'Ramesh Industries',
        'pan': 'AABCR1234K',
        'mobile': '9876543210',
      });
      final invId = await db.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-INV-0101',
          'invoice_date': '2026-05-01',
          'customer_id': cid,
          'service': 'Audit Fee',
          'quantity': 1.0,
          'rate': 10000.0,
          'gst_percent': 0.0,
          'gst_type': 'WITHOUT_GST',
          'subtotal': 10000.0,
          'cgst': 0.0,
          'sgst': 0.0,
          'igst': 0.0,
          'gst_amount': 0.0,
          'total': 10000.0,
          'payment_status': 'PENDING',
          'paid_amount': 0.0,
          'doc_type': 'INVOICE',
        },
        items: const [],
      );

      final payId = await db.recordInvoicePayment(
        invoiceId: invId,
        amount: 9000.0,
        tdsAmount: 1000.0,
        paymentMode: 'Bank Transfer',
        paymentDate: DateTime(2026, 5, 5),
      );
      expect(payId, greaterThan(0));
      expect(await db.getCustomerTotalPaid(cid), 9000.0);
      expect(await db.getCustomerTotalTds(cid), 1000.0);
      expect(await db.getCustomerNetBalance(cid), 0.0);

      final invRow = await db.getInvoiceById(invId);
      expect(invRow?['payment_status'], 'PAID');
      expect((invRow?['paid_amount'] as num).toDouble(), 10000.0);

      final tdsReport = await db.getTdsSummaryReport();
      expect((tdsReport['total_tds'] as num).toDouble(), 1000.0);
      expect((tdsReport['total_cash'] as num).toDouble(), 9000.0);

      final payRow = await db.getPaymentById(payId);
      expect(payRow, isNotNull);
      final receiptPdf =
          await PaymentReceiptPdfService.generateReceiptBytes(payRow!);
      expect(receiptPdf.length, greaterThan(500));
    });

    test('Advance auto-adjust, FY invoice series, Multi-firm & Staff Audit log', () async {
      SharedPreferences.setMockInitialValues({'invoice_fy_series_enabled': true});
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      final fyTag = DatabaseHelper.currentShortFyTag();
      final n1 = await db.getNextInvoiceNumber();
      final n2 = await db.getNextInvoiceNumber();
      expect(n1, 'PSTC/$fyTag/0001');
      expect(n2, 'PSTC/$fyTag/0002');

      final firmId = await db.saveFirmProfile({
        'firm_name': 'PS Advisory LLP',
        'gstin': '33AABFP1111K1Z5',
        'invoice_prefix': 'PSA',
        'is_default': 1,
      });
      await db.setActiveStaffName('Karthik CA', role: 'ACCOUNTANT');

      final cid = await db.insertCustomer({
        'name': 'Vetri Traders',
        'mobile': '9876543211',
      });
      await db.recordQuickPayment(
        customerId: cid,
        amount: 2500.0,
        paymentMode: 'UPI',
      );
      final invId = await db.insertInvoiceWithItems(
        invoice: {
          'invoice_number': n1,
          'invoice_date': '2026-06-01',
          'customer_id': cid,
          'firm_id': firmId,
          'service': 'Monthly GST Filing',
          'quantity': 1.0,
          'rate': 1000.0,
          'gst_percent': 0.0,
          'gst_type': 'WITHOUT_GST',
          'subtotal': 1000.0,
          'cgst': 0.0,
          'sgst': 0.0,
          'igst': 0.0,
          'gst_amount': 0.0,
          'total': 1000.0,
          'doc_type': 'INVOICE',
        },
        items: const [],
      );
      final adj = await db.applyAvailableAdvanceToInvoice(invId, cid);
      expect(adj, 1000.0);
      expect(await db.getCustomerNetBalance(cid), -1500.0);

      final logs = await db.getAuditLogs();
      expect(
        logs.any((l) => l['action'] == 'ADJUST_ADVANCE' && l['staff_name'] == 'Karthik CA'),
        isTrue,
      );
    });

    test('Table 12 HSN summary, GSTR-2B reconciliation, catalog sync & auto-backup rotation', () async {
      SharedPreferences.setMockInitialValues({
        'consultancy_services': ['GST Advisory|998233'],
        'auto_backup_frequency': 'DAILY',
      });
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      final cid = await db.insertCustomer({
        'name': 'Lakshmi Textiles',
        'mobile': '9876543212',
      });
      await db.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-INV-0201',
          'invoice_date': '2026-06-10',
          'customer_id': cid,
          'service': 'GST Advisory',
          'quantity': 1.0,
          'rate': 1000.0,
          'gst_percent': 18.0,
          'gst_type': 'LOCAL',
          'subtotal': 1000.0,
          'cgst': 90.0,
          'sgst': 90.0,
          'igst': 0.0,
          'gst_amount': 180.0,
          'total': 1180.0,
          'doc_type': 'INVOICE',
        },
        items: [
          {
            'service': 'GST Advisory',
            'sac_code': '998233',
            'quantity': 1.0,
            'rate': 1000.0,
            'gst_percent': 18.0,
            'subtotal': 1000.0,
            'cgst': 90.0,
            'sgst': 90.0,
            'igst': 0.0,
            'gst_amount': 180.0,
            'total': 1180.0,
          },
        ],
      );

      final hsnRows = await db.getHsnSacSummaryReport();
      expect(hsnRows, hasLength(1));
      expect(hsnRows.first['hsn_sac'], '998233');
      expect((hsnRows.first['taxable_value'] as num).toDouble(), 1000.0);

      // GSTR-2B JSON parsing & book expense matching
      final portalJson = jsonEncode({
        'docdata': {
          'b2b': [
            {
              'ctin': '33AAECS1234F1Z2',
              'trdnm': 'SoftTech Cloud',
              'inv': [
                {'inum': 'INV-99', 'txval': 1000, 'cgst': 90, 'sgst': 90, 'igst': 0},
              ],
            },
          ],
        },
      });
      final portalDocs = Gstr2bReconciler.parsePortalFileContent(portalJson);
      expect(portalDocs, hasLength(1));
      final matched = Gstr2bReconciler.reconcile(
        portalDocs: portalDocs,
        bookExpenses: [
          {
            'id': 1,
            'vendor_gstin': '33AAECS1234F1Z2',
            'invoice_no': 'INV-99',
            'vendor_name': 'SoftTech Cloud',
            'gst_amount': 180.0,
          },
        ],
      );
      expect(matched.first['status'], 'MATCHED');

      // Bidirectional Catalog <-> Service Settings sync
      final synced = await db.syncConsultancyServicesWithCatalog();
      expect(synced, greaterThan(0));
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList('consultancy_services') ?? [];
      expect(list.any((s) => s.startsWith('GST Advisory|')), isTrue);
      expect(list.any((s) => s.contains('Income Tax Return')), isTrue);

      // Tamil DSC & Docs WhatsApp messages
      await AppStrings.setLocale('ta');
      final dscTa = PaymentReminderService.buildDscRenewalMessage(
        clientName: 'Suresh',
        expiryDate: '2026-12-30',
        daysRemaining: 5,
        useTamil: true,
      );
      expect(dscTa, contains('Digital Signature Certificate'));
      await AppStrings.setLocale('en');

      // Auto-backup 5-file retention check
      final backupDir = await Directory.systemTemp.createTemp('pstc_autobak_');
      addTearDown(() async {
        if (await backupDir.exists()) {
          await backupDir.delete(recursive: true);
        }
      });
      for (int i = 0; i < 6; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await AutoBackupService.runAutoBackupIfDue(
          force: true,
          overrideDir: backupDir,
        );
      }
      final snaps = await AutoBackupService.listAutoBackups(overrideDir: backupDir);
      expect(snaps.length, lessThanOrEqualTo(5));
    });
  });
}
