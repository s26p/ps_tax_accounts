import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ps_tax_accounts/database/database_helper.dart';
import 'package:ps_tax_accounts/services/invoice_pdf_service.dart';
import 'package:ps_tax_accounts/services/payment_reminder_service.dart';
import 'package:ps_tax_accounts/utils/financial_year.dart';
import 'package:ps_tax_accounts/utils/validators.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  group('AppValidators', () {
    test('validates PAN format', () {
      expect(AppValidators.isValidPan('ABCDE1234F'), isTrue);
      expect(AppValidators.isValidPan('abcde1234f'), isTrue);
      expect(AppValidators.isValidPan('12345ABCDE'), isFalse);
      expect(AppValidators.isValidPan('ABCDE123'), isFalse);
    });

    test('validates IFSC format', () {
      expect(AppValidators.isValidIfsc('SBIN0001234'), isTrue);
      expect(AppValidators.isValidIfsc('hdfc0000123'), isTrue);
      expect(AppValidators.isValidIfsc('SBIN1001234'), isFalse);
      expect(AppValidators.isValidIfsc('SBIN001'), isFalse);
    });

    test('validates GSTIN format', () {
      expect(AppValidators.isValidGstin('33ABCDE1234F1Z5'), isTrue);
      expect(AppValidators.isValidGstin('INVALIDGSTIN'), isFalse);
    });

    test('validates Email and Phone', () {
      expect(AppValidators.isValidEmail('office@example.com'), isTrue);
      expect(AppValidators.isValidEmail('invalid-email'), isFalse);
      expect(AppValidators.isValidPhone('7339533148'), isTrue);
      expect(AppValidators.isValidPhone('+91 73395 33148'), isTrue);
      expect(AppValidators.isValidPhone('12345'), isFalse);
    });
  });

  group('InvoicePdfService.buildUpiUri', () {
    test('builds valid UPI URI with amount and invoice note', () {
      final uri = InvoicePdfService.buildUpiUri(
        upiId: 'pstax@sbi',
        businessName: 'PS Tax Consultancy',
        amount: 1500.5,
        invoiceNumber: 'INV-001',
      );
      expect(uri, contains('upi://pay?pa=pstax%40sbi'));
      expect(uri, contains('pn=PS%20Tax%20Consultancy'));
      expect(uri, contains('am=1500.50'));
      expect(uri, contains('cu=INR'));
      expect(uri, contains('tn=Invoice%20INV-001'));
    });

    test('omits am parameter when payable amount is zero', () {
      final uri = InvoicePdfService.buildUpiUri(
        upiId: 'pstax@sbi',
        businessName: 'PS Tax Consultancy',
        amount: 0,
      );
      expect(uri, isNot(contains('am=')));
      expect(uri, contains('cu=INR'));
    });

    test('returns empty string when UPI ID is blank', () {
      expect(
        InvoicePdfService.buildUpiUri(
          upiId: '   ',
          businessName: 'PS Tax Consultancy',
          amount: 100,
        ),
        isEmpty,
      );
    });
  });

  group('FinancialYear', () {
    test('matches Indian FY April to March boundaries', () {
      expect(FinancialYear.forDate(DateTime(2026, 4, 1)), 'FY 2026-27');
      expect(FinancialYear.forDate(DateTime(2027, 3, 31)), 'FY 2026-27');
      expect(FinancialYear.matches('2026-04-01', 'FY 2026-27'), isTrue);
      expect(FinancialYear.matches('2026-03-31', 'FY 2026-27'), isFalse);
      expect(FinancialYear.matches('15-05-2026', 'FY 2026-27'), isTrue);
    });
  });

  group('PaymentReminderService', () {
    test('normalizes 10-digit and leading-zero Indian numbers for WhatsApp', () {
      expect(
        PaymentReminderService.formatPhoneForWhatsApp('73395 33148'),
        '917339533148',
      );
      expect(
        PaymentReminderService.formatPhoneForWhatsApp('07339533148'),
        '917339533148',
      );
      expect(
        PaymentReminderService.formatPhoneForWhatsApp('+91 73395-33148'),
        '917339533148',
      );
    });
  });

  group('DatabaseHelper integrity & sync fixes', () {
    late Directory tempDir;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      await DatabaseHelper.resetForTesting();
      tempDir = await Directory.systemTemp.createTemp('pstc_db_test_');
      DatabaseHelper.testDatabaseDirectory = tempDir.path;
    });

    tearDown(() async {
      await DatabaseHelper.resetForTesting();
      DatabaseHelper.testDatabaseDirectory = null;
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('synced invoice updates re-enqueue in sync_queue on payment record and delete', () async {
      final helper = DatabaseHelper.instance;
      final db = await helper.database;

      final custId = await helper.insertCustomer({
        'name': 'Client A',
        'mobile': '9876543210',
      });
      final invId = await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'INV-001',
          'invoice_date': '2026-06-10',
          'customer_id': custId,
          'service': 'GST Return',
          'quantity': 1.0,
          'rate': 1000.0,
          'gst_percent': 0.0,
          'gst_type': 'LOCAL',
          'subtotal': 1000.0,
          'cgst': 0.0,
          'sgst': 0.0,
          'igst': 0.0,
          'gst_amount': 0.0,
          'total': 1000.0,
          'payment_status': 'PENDING',
          'paid_amount': 0.0,
        },
        items: const [],
      );

      // Simulate synced invoice and clear queue
      await db.update(
        'invoices',
        {'sync_status': 'synced', 'version': 1},
        where: 'id = ?',
        whereArgs: [invId],
      );
      await db.delete('sync_queue');

      final payId = await helper.recordInvoicePayment(
        invoiceId: invId,
        amount: 600.0,
        paymentMode: 'UPI',
      );

      var invRow = (await db.query('invoices', where: 'id = ?', whereArgs: [invId])).first;
      expect(invRow['payment_status'], 'PARTIAL');
      expect((invRow['paid_amount'] as num).toDouble(), 600.0);
      expect((invRow['version'] as num).toInt(), 2);

      var queueRows = await db.query(
        'sync_queue',
        where: "entity_type = 'invoices' AND local_id = ?",
        whereArgs: [invId],
      );
      expect(queueRows, hasLength(1));
      expect(queueRows.first['operation'], 'upsert');

      // Re-mark synced, clear queue, then delete payment
      await db.update('invoices', {'sync_status': 'synced'}, where: 'id = ?', whereArgs: [invId]);
      await db.delete('sync_queue');

      await helper.deletePayment(payId);

      invRow = (await db.query('invoices', where: 'id = ?', whereArgs: [invId])).first;
      expect(invRow['payment_status'], 'PENDING');
      expect((invRow['paid_amount'] as num).toDouble(), 0.0);
      expect((invRow['version'] as num).toInt(), 3);

      queueRows = await db.query(
        'sync_queue',
        where: "entity_type = 'invoices' AND local_id = ?",
        whereArgs: [invId],
      );
      expect(queueRows, hasLength(1));
      expect(queueRows.first['operation'], 'upsert');
    });

    test('applyRemotePayment never assigns orphan payment to unrelated customer and recalculates on delete', () async {
      final helper = DatabaseHelper.instance;
      final db = await helper.database;

      final cust1Id = await helper.insertCustomer({
        'name': 'Existing Client',
        'mobile': '9000000001',
        'sync_id': 'sync_cust_1',
        'sync_status': 'synced',
      });

      await helper.applyRemoteInvoice({
        'sync_id': 'sync_inv_2',
        'customer_sync_id': 'sync_cust_2',
        'customer_name': 'Second Client',
        'invoice_number': 'INV-002',
        'invoice_date': '2026-07-01',
        'total': 500.0,
        'paid_amount': 500.0,
        'payment_status': 'PAID',
        'version': 1,
      });

      // Unmatched customer_sync_id must create placeholder customer, NOT attach to cust1Id
      await helper.applyRemotePayment({
        'sync_id': 'sync_pay_orphan',
        'customer_sync_id': 'sync_cust_3',
        'amount': 250.0,
        'payment_date': '2026-07-02',
        'payment_mode': 'CASH',
        'version': 1,
      });

      final cust1Paid = await helper.getCustomerTotalPaid(cust1Id);
      expect(cust1Paid, 0.0);

      // Remote payment linked to sync_inv_2 -> remote delete recalculates invoice status
      await helper.applyRemotePayment({
        'sync_id': 'sync_pay_inv2',
        'customer_sync_id': 'sync_cust_2',
        'invoice_sync_id': 'sync_inv_2',
        'amount': 500.0,
        'payment_date': '2026-07-03',
        'payment_mode': 'UPI',
        'version': 1,
      });

      await helper.applyRemotePayment({
        'sync_id': 'sync_pay_inv2',
        'deleted_at': '2026-07-04T10:00:00Z',
      });

      final inv2 = (await db.query('invoices', where: 'sync_id = ?', whereArgs: ['sync_inv_2'])).first;
      expect(inv2['payment_status'], 'PENDING');
      expect((inv2['paid_amount'] as num).toDouble(), 0.0);
    });

    test('applyRemoteCustomer delete cascades to invoices, items, and payments', () async {
      final helper = DatabaseHelper.instance;
      final db = await helper.database;

      final custId = await helper.insertCustomer({
        'name': 'Cascade Client',
        'mobile': '9111111111',
        'sync_id': 'sync_cust_cascade',
        'sync_status': 'synced',
      });
      final invId = await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'INV-CAS-1',
          'invoice_date': '2026-08-01',
          'customer_id': custId,
          'service': 'Audit',
          'quantity': 1.0,
          'rate': 1000.0,
          'gst_percent': 0.0,
          'subtotal': 1000.0,
          'gst_amount': 0.0,
          'total': 1000.0,
        },
        items: const [
          {'service': 'Audit', 'rate': 1000.0, 'total': 1000.0},
        ],
      );
      await helper.recordInvoicePayment(
        invoiceId: invId,
        amount: 400.0,
        paymentMode: 'Cash',
      );

      await helper.applyRemoteCustomer({
        'sync_id': 'sync_cust_cascade',
        'deleted_at': '2026-08-02T10:00:00Z',
      });

      expect(await db.query('customers', where: 'id = ?', whereArgs: [custId]), isEmpty);
      expect(await db.query('invoices', where: 'customer_id = ?', whereArgs: [custId]), isEmpty);
      expect(await db.query('invoice_items', where: 'invoice_id = ?', whereArgs: [invId]), isEmpty);
      expect(await db.query('payments', where: 'customer_id = ?', whereArgs: [custId]), isEmpty);
    });

    test('restoreBackupBytes works on fresh install without existing database file', () async {
      final helper = DatabaseHelper.instance;
      final custId = await helper.insertCustomer({
        'name': 'Backup Client',
        'mobile': '9222222222',
      });
      expect(custId, greaterThan(0));

      final backupBytes = await helper.createBackupBytes();

      // Simulate fresh device where DB file does not exist yet
      await DatabaseHelper.resetForTesting();
      final freshDir = await Directory.systemTemp.createTemp('pstc_fresh_test_');
      try {
        DatabaseHelper.testDatabaseDirectory = freshDir.path;
        await helper.restoreBackupBytes(backupBytes);
        final customers = await helper.getCustomers();
        expect(customers.map((c) => c['name']), contains('Backup Client'));
      } finally {
        await DatabaseHelper.resetForTesting();
        await freshDir.delete(recursive: true);
      }
    });

    test('getDashboardTotals computes FY outstanding per invoice accurately', () async {
      final helper = DatabaseHelper.instance;
      final custId = await helper.insertCustomer({
        'name': 'FY Client',
        'mobile': '9333333333',
      });

      // Prior FY unpaid invoice (FY 2025-26) paid during FY 2026-27
      final oldInvId = await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'INV-OLD',
          'invoice_date': '2026-03-15',
          'customer_id': custId,
          'service': 'Old Return',
          'quantity': 1.0,
          'rate': 500.0,
          'gst_percent': 0.0,
          'subtotal': 500.0,
          'gst_amount': 0.0,
          'total': 500.0,
          'payment_status': 'PENDING',
          'paid_amount': 0.0,
        },
        items: const [],
      );
      await helper.recordInvoicePayment(
        invoiceId: oldInvId,
        amount: 500.0,
        paymentMode: 'UPI',
        paymentDate: DateTime(2026, 4, 10),
      );

      // Current FY unpaid invoice (FY 2026-27)
      await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'INV-NEW',
          'invoice_date': '2026-05-10',
          'customer_id': custId,
          'service': 'New Audit',
          'quantity': 1.0,
          'rate': 1000.0,
          'gst_percent': 0.0,
          'subtotal': 1000.0,
          'gst_amount': 0.0,
          'total': 1000.0,
          'payment_status': 'PENDING',
          'paid_amount': 0.0,
        },
        items: const [],
      );

      final fyTotals = await helper.getDashboardTotals(fyLabel: 'FY 2026-27');
      expect(fyTotals['billing'], 1000.0);
      expect(fyTotals['paid'], 500.0);
      expect(fyTotals['outstanding'], 1000.0);
    });

    test('concurrent remote sync calls for same customer link invoices and payments without race errors', () async {
      final helper = DatabaseHelper.instance;

      await Future.wait([
        helper.applyRemoteCustomer({
          'sync_id': 'cust_race_1',
          'name': 'Race Client',
          'business_name': 'Race Traders',
          'mobile': '9888877777',
          'version': 1,
        }),
        helper.applyRemoteInvoice({
          'sync_id': 'inv_race_1',
          'customer_sync_id': 'cust_race_1',
          'customer_name': 'Race Client',
          'invoice_number': 'INV-RACE-01',
          'invoice_date': '2026-09-15',
          'service': 'GST Filing',
          'quantity': '1',
          'rate': '1500.50',
          'total': '1500.50',
          'paid_amount': '500',
          'payment_status': 'PARTIAL',
          'version': '1',
        }),
        helper.applyRemotePayment({
          'sync_id': 'pay_race_1',
          'customer_sync_id': 'cust_race_1',
          'invoice_sync_id': 'inv_race_1',
          'amount': '500.0',
          'payment_date': '2026-09-16',
          'payment_mode': 'UPI',
          'version': 1,
        }),
      ]);

      final invoices = await helper.getInvoices();
      final payments = await helper.getAllPayments();
      final summaries = await helper.getAllCustomerAccountSummaries();

      expect(invoices, hasLength(1));
      expect(invoices.first['invoice_number'], 'INV-RACE-01');
      expect((invoices.first['total'] as num).toDouble(), 1500.50);
      expect(payments, hasLength(1));
      expect((payments.first['amount'] as num).toDouble(), 500.0);

      final custId = (invoices.first['customer_id'] as num).toInt();
      expect(summaries[custId]?['invoiced'], 1500.50);
      expect(summaries[custId]?['paid'], 500.0);
      expect(summaries[custId]?['outstanding'], 1000.50);

      // Synced records should not bloat sync_queue
      final queued = await helper.queueAllLocalRecordsForSync();
      expect(queued, 0);
    });
  });
}
