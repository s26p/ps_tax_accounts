import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ps_tax_accounts/database/database_helper.dart';
import 'package:ps_tax_accounts/models/invoice.dart';
import 'package:ps_tax_accounts/services/csv_export_service.dart';
import 'package:ps_tax_accounts/services/customer_ledger_pdf_service.dart';
import 'package:ps_tax_accounts/services/firestore_sync_service.dart';
import 'package:ps_tax_accounts/services/invoice_pdf_service.dart';
import 'package:ps_tax_accounts/theme/app_theme.dart';
import 'package:ps_tax_accounts/services/payment_reminder_service.dart';
import 'package:ps_tax_accounts/utils/financial_year.dart';
import 'package:ps_tax_accounts/utils/number_to_words.dart';
import 'package:ps_tax_accounts/utils/validators.dart';
import 'package:shared_preferences/shared_preferences.dart';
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

    test('sync queue preview, failure reset, and forceQueueAllLocalRecordsForSync work cleanly', () async {
      final helper = DatabaseHelper.instance;
      final db = await helper.database;

      final custId = await helper.insertCustomer({
        'name': 'Preview Client',
        'mobile': '9333333333',
      });
      final invId = await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'INV-PREV-01',
          'invoice_date': '2026-09-01',
          'customer_id': custId,
          'service': 'GST Filing',
          'quantity': 1.0,
          'rate': 1200.0,
          'gst_percent': 0.0,
          'subtotal': 1200.0,
          'gst_amount': 0.0,
          'total': 1200.0,
        },
        items: const [
          {'service': 'GST Filing', 'rate': 1200.0, 'total': 1200.0},
        ],
      );
      await helper.recordInvoicePayment(
        invoiceId: invId,
        amount: 600.0,
        paymentMode: 'UPI',
      );

      final breakdown = await helper.getPendingBreakdownByEntity();
      expect(breakdown['customers'], 1);
      expect(breakdown['invoices'], 1);
      expect(breakdown['payments'], 1);
      expect(breakdown['failed'], 0);

      final preview = await helper.getSyncQueuePreview();
      final customerItem = preview.firstWhere((r) => r['entity_type'] == 'customers');
      final invoiceItem = preview.firstWhere((r) => r['entity_type'] == 'invoices');
      final paymentItem = preview.firstWhere((r) => r['entity_type'] == 'payments');

      expect(customerItem['display_label'], 'Preview Client');
      expect(invoiceItem['display_label'], 'INV-PREV-01');
      expect(invoiceItem['secondary_label'], 'Preview Client');
      expect(paymentItem['secondary_label'], 'Preview Client');

      final rawQueue = await db.query('sync_queue');
      final customerQueueRow = rawQueue.firstWhere((r) => r['entity_type'] == 'customers');
      final customerQueueId = (customerQueueRow['id'] as num).toInt();

      // Simulate 5 sync failures on the customer item
      for (var i = 0; i < 5; i++) {
        await helper.recordSyncFailure(
          queueId: customerQueueId,
          message: 'Network timeout $i',
        );
      }

      final afterFailBreakdown = await helper.getPendingBreakdownByEntity();
      expect(afterFailBreakdown['failed'], 1);

      final resetCount = await helper.resetFailedSyncQueueItems();
      expect(resetCount, 1);

      final afterResetBreakdown = await helper.getPendingBreakdownByEntity();
      expect(afterResetBreakdown['failed'], 0);

      // Acknowledge all items and mark records as synced, then test forceQueueAllLocalRecordsForSync
      var cloudSeq = 100;
      for (final row in rawQueue) {
        await helper.acknowledgeSyncQueueItem(
          queueId: (row['id'] as num).toInt(),
          entityType: row['entity_type'] as String,
          localId: (row['local_id'] as num).toInt(),
          syncId: row['sync_id'] as String,
          recordVersion: (row['record_version'] as num?)?.toInt() ?? 1,
          cloudId: cloudSeq++,
        );
      }
      expect(await db.query('sync_queue'), isEmpty);

      final forceQueued = await helper.forceQueueAllLocalRecordsForSync();
      expect(forceQueued, greaterThanOrEqualTo(3));
      final forcedBreakdown = await helper.getPendingBreakdownByEntity();
      expect(forcedBreakdown['customers'], 1);
      expect(forcedBreakdown['invoices'], 1);
      expect(forcedBreakdown['payments'], 1);
    });
  });

  group('SyncProgress', () {
    test('calculates fraction safely for idle and active totals', () {
      const idle = SyncProgress.idle();
      expect(idle.isActive, isFalse);
      expect(idle.fraction, isNull);

      const active = SyncProgress(
        phase: 'Uploading',
        completed: 3,
        total: 6,
        currentEntity: 'invoices',
        uploadedCustomers: 1,
        uploadedInvoices: 2,
        uploadedPayments: 0,
        isActive: true,
      );
      expect(active.isActive, isTrue);
      expect(active.fraction, closeTo(0.5, 0.0001));
    });
  });

  group('Bugfix regressions', () {
    test('NumberToWords.rupees handles fractional paise rounding cleanly without 100 Paise overflow', () {
      expect(NumberToWords.rupees(99.996), 'Rupees One Hundred Only');
      expect(NumberToWords.rupees(125.50), 'Rupees One Hundred Twenty Five and Fifty Paise Only');
    });

    test('peekNextInvoiceNumber does not increment sequence across calls', () async {
      final dir = await Directory.systemTemp.createTemp('pstc_seq_test_');
      DatabaseHelper.testDatabaseDirectory = dir.path;
      await DatabaseHelper.resetForTesting();
      final helper = DatabaseHelper.instance;

      final p1 = await helper.peekNextInvoiceNumber();
      final p2 = await helper.peekNextInvoiceNumber();
      expect(p1, p2);

      final actual = await helper.getNextInvoiceNumber();
      expect(actual, p1);
      final p3 = await helper.peekNextInvoiceNumber();
      expect(p3, isNot(actual));

      await DatabaseHelper.resetForTesting();
      await dir.delete(recursive: true);
      DatabaseHelper.testDatabaseDirectory = null;
    });

    test('recordQuickPayment multi-invoice split recalculates cleanly on delete', () async {
      final dir = await Directory.systemTemp.createTemp('pstc_quickpay_test_');
      DatabaseHelper.testDatabaseDirectory = dir.path;
      await DatabaseHelper.resetForTesting();
      final helper = DatabaseHelper.instance;

      final custId = await helper.insertCustomer({
        'name': 'QuickPay Client',
        'mobile': '9876543210',
      });
      final inv1 = await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-INV-0001',
          'invoice_date': '2026-04-01',
          'customer_id': custId,
          'service': 'GST Filing',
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
          'payment_status': 'PENDING',
          'paid_amount': 0.0,
        },
        items: const [],
      );
      final inv2 = await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-INV-0002',
          'invoice_date': '2026-04-02',
          'customer_id': custId,
          'service': 'ITR Filing',
          'quantity': 1.0,
          'rate': 1500.0,
          'gst_percent': 0.0,
          'gst_type': 'WITHOUT_GST',
          'subtotal': 1500.0,
          'cgst': 0.0,
          'sgst': 0.0,
          'igst': 0.0,
          'gst_amount': 0.0,
          'total': 1500.0,
          'payment_status': 'PENDING',
          'paid_amount': 0.0,
        },
        items: const [],
      );

      final firstPid = await helper.recordQuickPayment(
        customerId: custId,
        amount: 2500.0,
        paymentMode: 'UPI',
      );
      expect(firstPid, greaterThan(0));

      final row1 = await helper.getInvoiceById(inv1);
      final row2 = await helper.getInvoiceById(inv2);
      expect(row1?['payment_status'], 'PAID');
      expect(row2?['payment_status'], 'PAID');

      // Delete payment on first invoice; inv2 stays paid while inv1 reverts cleanly
      await helper.deletePayment(firstPid);
      final after1 = await helper.getInvoiceById(inv1);
      final after2 = await helper.getInvoiceById(inv2);
      expect(after1?['payment_status'], 'PENDING');
      expect((after1?['paid_amount'] as num?)?.toDouble(), 0.0);
      expect(after2?['payment_status'], 'PAID');

      await DatabaseHelper.resetForTesting();
      await dir.delete(recursive: true);
      DatabaseHelper.testDatabaseDirectory = null;
    });

    test('applyRemotePayment live upsert recalculates linked invoice payment status', () async {
      final dir = await Directory.systemTemp.createTemp('pstc_remotepay_test_');
      DatabaseHelper.testDatabaseDirectory = dir.path;
      await DatabaseHelper.resetForTesting();
      final helper = DatabaseHelper.instance;

      await helper.applyRemoteCustomer({
        'sync_id': 'cust_rp_1',
        'name': 'Remote Client',
        'mobile': '9111222333',
        'version': 1,
      });
      await helper.applyRemoteInvoice({
        'sync_id': 'inv_rp_1',
        'customer_sync_id': 'cust_rp_1',
        'invoice_number': 'PSTC-INV-0099',
        'invoice_date': '2026-05-01',
        'service': 'Audit Fee',
        'quantity': 1.0,
        'rate': 2000.0,
        'gst_percent': 0.0,
        'gst_type': 'WITHOUT_GST',
        'subtotal': 2000.0,
        'gst_amount': 0.0,
        'total': 2000.0,
        'payment_status': 'PENDING',
        'paid_amount': 0.0,
        'version': 1,
      });
      await helper.applyRemotePayment({
        'sync_id': 'pay_rp_1',
        'customer_sync_id': 'cust_rp_1',
        'invoice_sync_id': 'inv_rp_1',
        'amount': 2000.0,
        'payment_date': '2026-05-02',
        'payment_mode': 'UPI',
        'version': 1,
      });

      final invId = await helper.getInvoiceIdBySyncId('inv_rp_1');
      final inv = await helper.getInvoiceById(invId!);
      expect(inv?['payment_status'], 'PAID');
      expect((inv?['paid_amount'] as num?)?.toDouble(), 2000.0);

      await DatabaseHelper.resetForTesting();
      await dir.delete(recursive: true);
      DatabaseHelper.testDatabaseDirectory = null;
    });
  });

  group('Vyapar / MyBillBook Billing & Cashbook Engine', () {
    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    test('Quotations are excluded from dashboard totals until converted to Tax Invoice', () async {
      final dir = await Directory.systemTemp.createTemp('pstc_vyapar_quote_');
      DatabaseHelper.testDatabaseDirectory = dir.path;
      await DatabaseHelper.resetForTesting();
      final helper = DatabaseHelper.instance;

      final custId = await helper.insertCustomer({
        'name': 'Sri Murugan Traders',
        'business_name': 'Sri Murugan Traders',
        'mobile': '9876500001',
      });

      final quoteId = await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-QTN-0001',
          'invoice_date': '2026-06-10',
          'customer_id': custId,
          'service': 'GST Annual Return',
          'quantity': 1.0,
          'rate': 5000.0,
          'gst_percent': 18.0,
          'gst_type': 'LOCAL',
          'subtotal': 5000.0,
          'cgst': 450.0,
          'sgst': 450.0,
          'igst': 0.0,
          'gst_amount': 900.0,
          'total': 5900.0,
          'payment_status': 'PENDING',
          'paid_amount': 0.0,
          'doc_type': 'QUOTATION',
        },
        items: [
          {
            'service_name': 'GST Annual Return',
            'sac_hsn': '998231',
            'quantity': 1.0,
            'rate': 5000.0,
            'gst_percent': 18.0,
            'amount': 5000.0,
          }
        ],
      );

      final totalsBefore = await helper.getDashboardTotals();
      expect(totalsBefore['billing'], 0.0);
      expect(totalsBefore['outstanding'], 0.0);
      expect(await helper.getInvoiceCount(), 0);

      final convertedInvId = await helper.convertQuotationToInvoice(quoteId);
      expect(convertedInvId, greaterThan(0));

      final convertedInv = await helper.getInvoiceById(convertedInvId);
      expect(convertedInv?['doc_type'], 'INVOICE');
      expect(convertedInv?['converted_from_id'], quoteId);

      final totalsAfter = await helper.getDashboardTotals();
      expect(totalsAfter['billing'], closeTo(5900.0, 0.01));
      expect(totalsAfter['outstanding'], closeTo(5900.0, 0.01));
      expect(await helper.getInvoiceCount(), 1);

      await DatabaseHelper.resetForTesting();
      await dir.delete(recursive: true);
      DatabaseHelper.testDatabaseDirectory = null;
    });

    test('Catalog master seeds consultancy items and Cashbook tracks IN/OUT flow', () async {
      final dir = await Directory.systemTemp.createTemp('pstc_vyapar_cashbook_');
      DatabaseHelper.testDatabaseDirectory = dir.path;
      await DatabaseHelper.resetForTesting();
      final helper = DatabaseHelper.instance;

      final seededItems = await helper.getCatalogItems();
      expect(seededItems.length, greaterThanOrEqualTo(5));

      final customId = await helper.insertCatalogItem({
        'name': 'ROC Annual AOC-4 Filing',
        'item_type': 'SERVICE',
        'hsn_sac': '998232',
        'unit': 'Service',
        'rate': 3500.0,
        'gst_percent': 18.0,
      });
      expect(customId, greaterThan(0));
      final updatedCatalog = await helper.getCatalogItems();
      expect(
        updatedCatalog.any((e) => e['name'] == 'ROC Annual AOC-4 Filing'),
        isTrue,
      );

      final custId = await helper.insertCustomer({
        'name': 'Cashbook Client',
        'mobile': '9888811111',
      });
      await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-INV-0101',
          'invoice_date': '2026-07-01',
          'customer_id': custId,
          'service': 'Tax Advisory',
          'quantity': 1.0,
          'rate': 4000.0,
          'gst_percent': 0.0,
          'gst_type': 'WITHOUT_GST',
          'subtotal': 4000.0,
          'gst_amount': 0.0,
          'total': 4000.0,
          'payment_status': 'PENDING',
          'paid_amount': 0.0,
          'doc_type': 'INVOICE',
        },
        items: const [],
      );
      await helper.recordQuickPayment(
        customerId: custId,
        amount: 4000.0,
        paymentMode: 'UPI',
      );
      await helper.insertExpense({
        'title': 'Office Internet & Paper',
        'category': 'Office Utilities',
        'amount': 1250.0,
        'payment_mode': 'Cash',
        'expense_date': '2026-07-02',
      });

      final cashbook = await helper.getCashbookData();
      expect((cashbook['totalIn'] as num).toDouble(), closeTo(4000.0, 0.01));
      expect((cashbook['totalOut'] as num).toDouble(), closeTo(1250.0, 0.01));
      expect(
        (cashbook['netCashflow'] as num).toDouble(),
        closeTo(2750.0, 0.01),
      );
      final entries = cashbook['entries'] as List<Map<String, dynamic>>;
      expect(entries.length, 2);

      await DatabaseHelper.resetForTesting();
      await dir.delete(recursive: true);
      DatabaseHelper.testDatabaseDirectory = null;
    });

    test('InvoicePdfService.createThermalReceiptPdf generates valid 80mm and 58mm PDF bytes', () async {
      WidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({
        'business_name': 'PS Tax Consultancy',
        'business_city': 'Chennai',
      });

      final inv = <String, dynamic>{
        'invoice_number': 'PSTC-INV-0501',
        'invoice_date': '2026-07-10',
        'doc_type': 'INVOICE',
        'service': 'GSTR-3B Monthly Filing',
        'subtotal': 1000.0,
        'cgst': 90.0,
        'sgst': 90.0,
        'igst': 0.0,
        'gst_amount': 180.0,
        'discount_amount': 50.0,
        'round_off': 0.0,
        'total': 1130.0,
        'paid_amount': 1130.0,
        'payment_status': 'PAID',
        'items': [
          {
            'service_name': 'GSTR-3B Monthly Filing',
            'sac_hsn': '998231',
            'quantity': 1.0,
            'rate': 1000.0,
            'gst_percent': 18.0,
            'amount': 1000.0,
          },
        ],
      };
      final cust = <String, dynamic>{
        'name': 'Arun Textiles',
        'business_name': 'Arun Textiles Pvt Ltd',
        'mobile': '9840012345',
        'gstin': '33AAAAA0000A1Z5',
      };

      final bytes80 = await InvoicePdfService.createThermalReceiptPdf(
        inv,
        cust,
        width58mm: false,
      );
      final bytes58 = await InvoicePdfService.createThermalReceiptPdf(
        inv,
        cust,
        width58mm: true,
      );

      expect(bytes80.length, greaterThan(500));
      expect(String.fromCharCodes(bytes80.take(4)), '%PDF');
      expect(bytes58.length, greaterThan(500));
      expect(String.fromCharCodes(bytes58.take(4)), '%PDF');
    });

    test('Audit regressions: NumberToWords negatives, Quotation sync & isolation, remote delete tombstones', () async {
      expect(NumberToWords.rupees(0), 'Rupees Zero Only');
      expect(NumberToWords.rupees(-0.50), 'Minus Rupees Zero and Fifty Paise Only');
      expect(NumberToWords.rupees(-10.25), 'Minus Rupees Ten and Twenty Five Paise Only');
      expect(InvoicePdfService.amountToWords(0), 'Zero');

      final dir = await Directory.systemTemp.createTemp('pstc_audit_reg_');
      DatabaseHelper.testDatabaseDirectory = dir.path;
      await DatabaseHelper.resetForTesting();
      final helper = DatabaseHelper.instance;
      final db = await helper.database;

      final custId = await helper.insertCustomer({
        'name': 'Audit Client',
        'mobile': '9777711111',
      });
      final quoteId = await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-EST-0001',
          'invoice_date': '2026-08-01',
          'due_date': '2026-08-15',
          'customer_id': custId,
          'service': 'Tax Advisory',
          'quantity': 1.0,
          'rate': 2000.0,
          'gst_percent': 18.0,
          'gst_type': 'LOCAL',
          'subtotal': 2000.0,
          'discount_amount': 200.0,
          'discount_percent': 10.0,
          'cgst': 162.0,
          'sgst': 162.0,
          'igst': 0.0,
          'gst_amount': 324.0,
          'round_off': -0.4,
          'total': 2123.6,
          'doc_type': 'QUOTATION',
          'notes': 'Valid 15 days',
          'payment_status': 'PENDING',
          'paid_amount': 0.0,
        },
        items: const [],
      );

      // Recent invoices must exclude Quotations
      expect(await helper.getRecentInvoices(limit: 5), isEmpty);

      // recordQuickPayment with specificInvoiceId must not settle a Quotation
      await helper.recordQuickPayment(
        customerId: custId,
        amount: 500.0,
        paymentMode: 'Cash',
        specificInvoiceId: quoteId,
      );
      final quoteAfterPay = await helper.getInvoiceById(quoteId);
      expect(quoteAfterPay?['payment_status'], 'PENDING');

      // buildSyncQueuePayload must preserve extended invoice columns
      final queueRows = await helper.getPendingSyncQueue(limit: 20);
      final invQueueRow =
          queueRows.firstWhere((r) => r['entity_type'] == 'invoices');
      final payload = await helper.buildSyncQueuePayload(invQueueRow);
      final data = payload?['data'] as Map<String, dynamic>;
      expect(data['doc_type'], 'QUOTATION');
      expect((data['discount_amount'] as num).toDouble(), closeTo(200.0, 0.01));
      expect((data['round_off'] as num).toDouble(), closeTo(-0.4, 0.01));
      expect(data['due_date'], '2026-08-15');
      expect(data['notes'], 'Valid 15 days');

      // applyRemoteInvoice preserves doc_type and extended columns; remote delete causes zero sync echo
      await helper.applyRemoteInvoice({
        'sync_id': 'inv_remote_q_1',
        'customer_sync_id': 'cust_remote_q_1',
        'customer_name': 'Remote Quote Client',
        'invoice_number': 'PSTC-EST-0099',
        'invoice_date': '2026-08-05',
        'due_date': '2026-08-20',
        'doc_type': 'QUOTATION',
        'discount_amount': 100.0,
        'discount_percent': 0.0,
        'round_off': 0.5,
        'notes': 'Remote est',
        'subtotal': 1000.0,
        'total': 900.5,
        'version': 1,
      });
      final remId = await helper.getInvoiceIdBySyncId('inv_remote_q_1');
      final remRow = await helper.getInvoiceById(remId!);
      expect(remRow?['doc_type'], 'QUOTATION');
      expect((remRow?['discount_amount'] as num).toDouble(), closeTo(100.0, 0.01));

      await db.delete('sync_queue');
      await helper.applyRemoteInvoice({
        'sync_id': 'inv_remote_q_1',
        'deleted_at': '2026-08-06T00:00:00Z',
      });
      expect(await helper.getInvoiceIdBySyncId('inv_remote_q_1'), isNull);
      expect(await db.query('sync_queue'), isEmpty);

      // Remote Expense & CatalogItem roundtrip + remote delete
      await helper.applyRemoteExpense({
        'sync_id': 'exp_r_1',
        'title': 'Cloud Office Rent',
        'category': 'Office Rent',
        'amount': 8000.0,
        'expense_date': '2026-08-01',
        'version': 1,
      });
      final expenses = await helper.getExpenses();
      expect(expenses.any((e) => e['title'] == 'Cloud Office Rent'), isTrue);

      await db.delete('sync_queue');
      await helper.applyRemoteExpense({
        'sync_id': 'exp_r_1',
        'deleted_at': '2026-08-02T00:00:00Z',
      });
      expect(await helper.getExpenses(), isEmpty);
      expect(await db.query('sync_queue'), isEmpty);

      await DatabaseHelper.resetForTesting();
      await dir.delete(recursive: true);
      DatabaseHelper.testDatabaseDirectory = null;
    });

    test('adjustStockForInvoiceItems deducts on INVOICE, restores on CREDIT_NOTE, and flags low stock', () async {
      await DatabaseHelper.resetForTesting();
      final dir = await Directory.systemTemp.createTemp('pstc_stock_');
      DatabaseHelper.testDatabaseDirectory = dir.path;
      final helper = DatabaseHelper.instance;

      final itemId = await helper.insertCatalogItem({
        'name': 'DSC USB Token',
        'item_type': 'PRODUCT',
        'hsn_sac': '85235100',
        'unit': 'Nos',
        'rate': 1800.0,
        'purchase_price': 1100.0,
        'gst_percent': 18.0,
        'track_stock': 1,
        'stock_qty': 6.0,
        'low_stock_alert': 3.0,
      });

      expect(await helper.getLowStockCatalogItems(), isEmpty);

      await helper.adjustStockForInvoiceItems(
        items: [
          {'service': 'DSC USB Token', 'quantity': 4.0},
        ],
        docType: 'INVOICE',
      );

      final lowAfterSale = await helper.getLowStockCatalogItems();
      expect(lowAfterSale.length, 1);
      expect((lowAfterSale.first['stock_qty'] as num).toDouble(), closeTo(2.0, 0.01));

      await helper.adjustStockForInvoiceItems(
        items: [
          {'service': 'DSC USB Token', 'quantity': 2.0},
        ],
        docType: 'CREDIT_NOTE',
      );
      expect(await helper.getLowStockCatalogItems(), isEmpty);

      await helper.adjustCatalogItemStock(itemId, -3.0);
      final lowAfterManual = await helper.getLowStockCatalogItems();
      expect(lowAfterManual.length, 1);
      expect((lowAfterManual.first['stock_qty'] as num).toDouble(), closeTo(1.0, 0.01));

      await DatabaseHelper.resetForTesting();
      await dir.delete(recursive: true);
      DatabaseHelper.testDatabaseDirectory = null;
    });

    test('reconciles tracked stock cleanly on updateInvoiceWithItems and deleteInvoice', () async {
      await DatabaseHelper.resetForTesting();
      final dir = await Directory.systemTemp.createTemp('pstc_stock_edit_del_');
      DatabaseHelper.testDatabaseDirectory = dir.path;
      final helper = DatabaseHelper.instance;

      await helper.insertCatalogItem({
        'name': 'Tax Filing Kit',
        'item_type': 'PRODUCT',
        'hsn_sac': '4901',
        'unit': 'Nos',
        'rate': 500.0,
        'purchase_price': 200.0,
        'gst_percent': 18.0,
        'track_stock': 1,
        'stock_qty': 10.0,
        'low_stock_alert': 2.0,
      });

      final customerId = await helper.insertCustomer({
        'name': 'Stock Check Client',
        'mobile': '9876543210',
      });

      final invId = await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-STK-1',
          'customer_id': customerId,
          'service': 'Tax Filing Kit',
          'quantity': 4.0,
          'rate': 500.0,
          'doc_type': 'INVOICE',
          'invoice_date': '2026-08-10',
          'gst_type': 'LOCAL',
          'gst_percent': 18.0,
          'subtotal': 2000.0,
          'cgst': 180.0,
          'sgst': 180.0,
          'igst': 0.0,
          'gst_amount': 360.0,
          'total': 2360.0,
          'payment_status': 'PENDING',
        },
        items: [
          {'service': 'Tax Filing Kit', 'quantity': 4.0, 'rate': 500.0, 'total': 2360.0},
        ],
      );

      await helper.adjustStockForInvoiceItems(
        items: [
          {'service': 'Tax Filing Kit', 'quantity': 4.0},
        ],
        docType: 'INVOICE',
      );

      var catalog = await helper.getCatalogItems();
      var kit = catalog.firstWhere((e) => e['name'] == 'Tax Filing Kit');
      expect((kit['stock_qty'] as num).toDouble(), closeTo(6.0, 0.01));

      // Edit invoice qty from 4 -> 2: stock should reconcile to 10 - 2 = 8
      await helper.updateInvoiceWithItems(
        invoiceId: invId,
        invoice: {
          'service': 'Tax Filing Kit',
          'quantity': 2.0,
          'rate': 500.0,
          'doc_type': 'INVOICE',
          'gst_type': 'LOCAL',
          'gst_percent': 18.0,
          'subtotal': 1000.0,
          'cgst': 90.0,
          'sgst': 90.0,
          'igst': 0.0,
          'gst_amount': 180.0,
          'total': 1180.0,
        },
        items: [
          {'service': 'Tax Filing Kit', 'quantity': 2.0, 'rate': 500.0, 'total': 1180.0},
        ],
      );

      catalog = await helper.getCatalogItems();
      kit = catalog.firstWhere((e) => e['name'] == 'Tax Filing Kit');
      expect((kit['stock_qty'] as num).toDouble(), closeTo(8.0, 0.01));

      // Delete invoice: stock should restore back to 10
      await helper.deleteInvoice(invId);

      catalog = await helper.getCatalogItems();
      kit = catalog.firstWhere((e) => e['name'] == 'Tax Filing Kit');
      expect((kit['stock_qty'] as num).toDouble(), closeTo(10.0, 0.01));

      await DatabaseHelper.resetForTesting();
      await dir.delete(recursive: true);
      DatabaseHelper.testDatabaseDirectory = null;
    });

    test('cloud upload queue & acknowledgeSyncQueueItem work for all 7 synced entities and updates', () async {
      await DatabaseHelper.resetForTesting();
      final dir = await Directory.systemTemp.createTemp('pstc_cloud_all_');
      DatabaseHelper.testDatabaseDirectory = dir.path;
      final helper = DatabaseHelper.instance;
      final db = await helper.database;

      final custId = await helper.insertCustomer({
        'name': 'Cloud Test Client',
        'mobile': '9876543211',
      });
      final invId = await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-CLD-1',
          'customer_id': custId,
          'service': 'GST Monthly Return (GSTR-1 / 3B)',
          'quantity': 1.0,
          'rate': 2000.0,
          'doc_type': 'INVOICE',
          'invoice_date': '2026-08-12',
          'gst_type': 'LOCAL',
          'gst_percent': 18.0,
          'subtotal': 2000.0,
          'cgst': 180.0,
          'sgst': 180.0,
          'igst': 0.0,
          'gst_amount': 360.0,
          'total': 2360.0,
          'payment_status': 'PENDING',
        },
        items: [
          {
            'service': 'GST Monthly Return (GSTR-1 / 3B)',
            'quantity': 1.0,
            'rate': 2000.0,
            'total': 2360.0,
          },
        ],
      );
      final expId = await helper.insertExpense({
        'title': 'Internet Fiber',
        'category': 'Electricity & Internet',
        'amount': 1200.0,
        'expense_date': '2026-08-12',
      });
      final catId = await helper.insertCatalogItem({
        'name': 'DSC Hardware Token',
        'item_type': 'PRODUCT',
        'rate': 1500.0,
        'track_stock': 1,
        'stock_qty': 5.0,
      });
      final compId = await helper.insertComplianceFiling({
        'customer_id': custId,
        'filing_type': 'GSTR-3B',
        'period_label': 'Aug 2026',
        'due_date': '2026-09-20',
      });
      final retId = await helper.insertRecurringRetainer({
        'customer_id': custId,
        'service_name': 'Monthly GST Filing',
        'rate': 2000.0,
        'next_due_date': '2026-09-01',
      });

      final diag = await helper.getSyncDiagnosticsCounts();
      expect(diag['customers'], 1);
      expect(diag['invoices'], 1);
      expect(diag['expenses'], 1);
      expect(diag['compliance_filings'], 1);
      expect(diag['recurring_retainers'], 1);
      expect(diag['catalog_items'], greaterThanOrEqualTo(1));

      // Verify all pending queue items build payloads and acknowledge cleanly
      var queue = await helper.getPendingSyncQueue(limit: 500);
      final entityTypesSeen = queue.map((q) => q['entity_type'].toString()).toSet();
      expect(
        entityTypesSeen,
        containsAll([
          'customers',
          'invoices',
          'expenses',
          'catalog_items',
          'compliance_filings',
          'recurring_retainers',
        ]),
      );

      for (final item in queue) {
        final payload = await helper.buildSyncQueuePayload(item);
        expect(payload, isNotNull);
        if (item['entity_type'] == 'invoices') {
          expect(payload!['data']['items'], isA<List<Map<String, dynamic>>>());
        }
        await helper.acknowledgeSyncQueueItem(
          queueId: (item['id'] as num).toInt(),
          entityType: item['entity_type'].toString(),
          localId: (item['local_id'] as num).toInt(),
          syncId: item['sync_id'].toString(),
          recordVersion: (item['record_version'] as num).toInt(),
          cloudId: 1,
        );
      }

      expect(await helper.getPendingSyncQueue(limit: 500), isEmpty);

      // Edits on expenses, catalog_items, stock, compliance_filings, and retainers
      // must re-enqueue into sync_queue (previously broken by Dart setting updated_at).
      await helper.updateExpense(expId, {'amount': 1350.0});
      await helper.updateCatalogItem(catId, {'rate': 1650.0});
      await helper.adjustCatalogItemStock(catId, -1.0);
      await helper.updateComplianceFiling(compId, {'status': 'FILED'});
      await helper.updateRecurringRetainer(retId, {'rate': 2500.0});

      queue = await helper.getPendingSyncQueue(limit: 500);
      expect(
        queue.map((q) => q['entity_type'].toString()).toSet(),
        containsAll([
          'expenses',
          'catalog_items',
          'compliance_filings',
          'recurring_retainers',
        ]),
      );

      // Deletes must produce tombstones and acknowledge cleanly for extended tables
      await helper.deleteExpense(expId);
      await helper.deleteCatalogItem(catId);
      await helper.deleteComplianceFiling(compId);
      await helper.deleteRecurringRetainer(retId);
      await helper.deleteInvoice(invId);

      queue = await helper.getPendingSyncQueue(limit: 500);
      for (final item in queue) {
        await helper.acknowledgeSyncQueueItem(
          queueId: (item['id'] as num).toInt(),
          entityType: item['entity_type'].toString(),
          localId: (item['local_id'] as num).toInt(),
          syncId: item['sync_id'].toString(),
          recordVersion: (item['record_version'] as num).toInt(),
          cloudId: 0,
        );
      }
      expect(
        await db.query('sync_queue', where: "entity_type <> 'invoice_items'"),
        isEmpty,
      );

      await DatabaseHelper.resetForTesting();
      await dir.delete(recursive: true);
      DatabaseHelper.testDatabaseDirectory = null;
    });
  });

  group('Regression tests for FY, models, formatting & PDF ledger', () {
    test('FinancialYear validates ranges, rejects invalid leap/month dates, and checks inclusive FY bounds', () {
      final range = FinancialYear.getRange('FY 2025-26');
      expect(range, isNotNull);
      expect(range!.start, DateTime(2025, 4, 1));
      expect(FinancialYear.getRange('FY 2025-99'), isNull);
      expect(FinancialYear.getRange('All'), isNull);

      expect(FinancialYear.parseDate('2026-02-29'), isNull);
      expect(FinancialYear.parseDate('2024-02-29'), DateTime(2024, 2, 29));
      expect(FinancialYear.parseDate('15/01/2026'), DateTime(2026, 1, 15));

      expect(FinancialYear.matches('2026-03-31 18:45:00', 'FY 2025-26'), isTrue);
      expect(FinancialYear.matches('2026-04-01', 'FY 2025-26'), isFalse);
      expect(FinancialYear.matches('2026-04-01', 'FY 2025-99'), isFalse);
    });

    test('NumberToWords.rupees handles non-finite inputs gracefully', () {
      expect(NumberToWords.rupees(double.nan), 'Rupees Zero Only');
      expect(NumberToWords.rupees(double.infinity), 'Rupees Zero Only');
    });

    test('Invoice.fromMap safely coerces stringified numeric fields', () {
      final inv = Invoice.fromMap({
        'id': '42',
        'invoice_number': 'PST-042',
        'invoice_date': '2026-03-10',
        'customer_id': '7',
        'service': 'GST Return',
        'quantity': '2',
        'rate': '1500.5',
        'gst_percent': '18',
        'subtotal': '3001',
        'gst_amount': '540.18',
        'total': '3541.18',
      });

      expect(inv.id, 42);
      expect(inv.customerId, 7);
      expect(inv.quantity, 2);
      expect(inv.rate, 1500.5);
      expect(inv.total, 3541.18);
    });

    test('CustomerLedgerPdfService does not mutate input transactions and generates PDF for advance credit balance', () async {
      WidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({'business_name': 'PS TAX CONSULTANCY'});

      final tx1 = <String, dynamic>{
        'type': 'INVOICE',
        'date_str': '2026-02-10',
        'particulars': 'Tax Consultation',
        'ref_no': 'INV-10',
        'debit': 1000.0,
        'credit': 0.0,
      };
      final tx2 = <String, dynamic>{
        'type': 'PAYMENT',
        'date_str': '2026-02-12',
        'particulars': 'UPI Advance',
        'ref_no': 'PAY-1',
        'debit': 0.0,
        'credit': 1500.0,
      };

      final bytes = await CustomerLedgerPdfService.generateLedgerPdf(
        ledgerData: {
          'customer': {'name': 'Arun', 'business_name': 'Arun Traders'},
          'transactions': [tx1, tx2],
        },
        fyFilter: 'FY 2025-26',
      );

      expect(bytes.length, greaterThan(500));
      expect(String.fromCharCodes(bytes.take(4)), '%PDF');
      expect(tx1.containsKey('running_balance'), isFalse);
      expect(tx2.containsKey('running_balance'), isFalse);
    });
  });

  group('Deep audit fixes: sync safety, GST/CreditNote math, CSV & UI theme', () {
    test('Remote pull skips idempotent echo, blocks deleted resurrection, preserves unrelated queue, and links out-of-order payments', () async {
      await DatabaseHelper.resetForTesting();
      final dir = await Directory.systemTemp.createTemp('pstc_sync_hard_');
      DatabaseHelper.testDatabaseDirectory = dir.path;
      final helper = DatabaseHelper.instance;
      final db = await helper.database;

      // 1. Out-of-order remote payment arrives BEFORE its parent invoice
      await helper.applyRemoteCustomer({
        'sync_id': 'c_ooo_1',
        'name': 'OOO Client',
        'mobile': '9811111111',
        'version': 1,
        'updated_at': '2026-10-01T10:00:00Z',
      });
      await helper.applyRemotePayment({
        'sync_id': 'p_ooo_1',
        'customer_sync_id': 'c_ooo_1',
        'invoice_sync_id': 'inv_ooo_1',
        'amount': 600.0,
        'payment_date': '2026-10-02',
        'payment_mode': 'UPI',
        'version': 1,
        'updated_at': '2026-10-02T10:00:00Z',
      });
      await helper.applyRemoteInvoice({
        'sync_id': 'inv_ooo_1',
        'customer_sync_id': 'c_ooo_1',
        'invoice_number': 'PSTC-OOO-1',
        'invoice_date': '2026-10-01',
        'total': 1000.0,
        'paid_amount': 0.0,
        'payment_status': 'PENDING',
        'version': 1,
        'updated_at': '2026-10-01T10:05:00Z',
        'items': [
          {'service': 'GST Advisory', 'quantity': 1.0, 'rate': 1000.0, 'total': 1000.0},
        ],
      });

      final invId = await helper.getInvoiceIdBySyncId('inv_ooo_1');
      final linkedInv = await helper.getInvoiceById(invId!);
      expect((linkedInv?['paid_amount'] as num).toDouble(), closeTo(600.0, 0.01));
      expect(linkedInv?['payment_status'], 'PARTIAL');

      // invoice_items triggers must NOT bloat sync_queue
      expect(
        await db.query('sync_queue', where: "entity_type = 'invoice_items'"),
        isEmpty,
      );

      // 2. Identical repeat pull must cause ZERO trigger echo
      await helper.applyRemoteCustomer({
        'sync_id': 'c_ooo_1',
        'name': 'OOO Client',
        'mobile': '9811111111',
        'version': 1,
        'updated_at': '2026-10-01T10:00:00Z',
      });
      expect(await helper.getPendingSyncQueue(limit: 50), isEmpty);

      // 3. Pending catalog item must NOT be wiped by unrelated remote invoice delete
      final catId = await helper.insertCatalogItem({
        'name': 'Retained Catalog Item',
        'rate': 999.0,
      });
      await helper.applyRemoteInvoice({
        'sync_id': 'inv_ooo_1',
        'deleted_at': '2026-10-03T10:00:00Z',
      });
      final queueAfterDel = await helper.getPendingSyncQueue(limit: 50);
      expect(
        queueAfterDel.any(
          (q) => q['entity_type'] == 'catalog_items' && q['local_id'] == catId,
        ),
        isTrue,
      );

      // 4. Locally deleted record with pending tombstone must NOT resurrect on pull
      final delCustId = await helper.insertCustomer({
        'name': 'Tombstone Client',
        'mobile': '9700000001',
        'sync_id': 'c_tomb_1',
      });
      await helper.deleteCustomer(delCustId);
      await helper.applyRemoteCustomer({
        'sync_id': 'c_tomb_1',
        'name': 'Tombstone Client',
        'mobile': '9700000001',
        'version': 1,
        'updated_at': '2026-10-01T12:00:00Z',
      });
      expect(await helper.getCustomerIdBySyncId('c_tomb_1'), isNull);

      await DatabaseHelper.resetForTesting();
      await dir.delete(recursive: true);
      DatabaseHelper.testDatabaseDirectory = null;
    });

    test('Receivables, Credit Notes, Unallocated Advances, GSTR-3B FY ITC & Atomic Invoice Stay Consistent', () async {
      await DatabaseHelper.resetForTesting();
      final dir = await Directory.systemTemp.createTemp('pstc_fin_math_');
      DatabaseHelper.testDatabaseDirectory = dir.path;
      final helper = DatabaseHelper.instance;

      final custA = await helper.insertCustomer({
        'name': 'Client Alpha',
        'mobile': '9123456780',
      });
      final custB = await helper.insertCustomer({
        'name': 'Client Beta',
        'mobile': '9123456781',
      });
      await helper.insertCatalogItem({
        'name': 'Hardware Token',
        'item_type': 'PRODUCT',
        'rate': 1000.0,
        'gst_percent': 18.0,
        'track_stock': 1,
        'stock_qty': 10.0,
      });

      // Atomic invoice with stock deduction & initial partial payment inside one transaction
      final seqNo = await helper.peekNextVoucherNumber('INVOICE');
      await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': seqNo,
          'invoice_date': '15/06/2025', // DD/MM/YYYY FY 2025-26
          'customer_id': custA,
          'service': 'Hardware Token',
          'quantity': 2.0,
          'rate': 1000.0,
          'gst_percent': 18.0,
          'gst_type': 'LOCAL',
          'subtotal': 2000.0,
          'cgst': 180.0,
          'sgst': 180.0,
          'igst': 0.0,
          'gst_amount': 360.0,
          'total': 2360.0,
          'doc_type': 'INVOICE',
        },
        items: const [
          {
            'service': 'Hardware Token',
            'quantity': 2.0,
            'rate': 1000.0,
            'subtotal': 2000.0,
            'cgst': 180.0,
            'sgst': 180.0,
            'gst_amount': 360.0,
            'total': 2360.0,
          },
        ],
        adjustStock: true,
        syncSequenceNumber: seqNo,
        initialPaymentAmount: 360.0,
        initialPaymentDate: DateTime(2025, 6, 16),
      );

      // Client A credit note of ₹500
      await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-CN-1',
          'invoice_date': '2025-06-20',
          'customer_id': custA,
          'service': 'Rebate',
          'quantity': 1.0,
          'rate': 423.72,
          'gst_percent': 18.0,
          'subtotal': 0.0, // Trigger total - gst fallback in GSTR-3B!
          'cgst': 38.14,
          'sgst': 38.14,
          'igst': 0.0,
          'gst_amount': 76.28,
          'total': 500.0,
          'doc_type': 'CREDIT_NOTE',
        },
        items: const [],
      );

      // Client A overpays ₹2500 (more than remaining ₹1500 due -> creates unallocated excess payment)
      await helper.recordQuickPayment(
        customerId: custA,
        amount: 2500.0,
        paymentMode: 'UPI',
        paymentDate: DateTime(2025, 6, 25),
      );

      // Client B owes ₹1000 in FY 2025-26
      await helper.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-INV-B1',
          'invoice_date': '2025-07-01',
          'customer_id': custB,
          'service': 'Audit Fee',
          'quantity': 1.0,
          'rate': 1000.0,
          'gst_percent': 0.0,
          'gst_amount': 0.0,
          'subtotal': 1000.0,
          'total': 1000.0,
          'doc_type': 'INVOICE',
          'payment_status': 'PENDING',
          'paid_amount': 0.0,
        },
        items: const [],
      );

      // Client A net due is 0, Client B net due is 1000 (A's excess never hides B's receivable)
      expect(await helper.getCustomerOutstanding(custA), closeTo(0.0, 0.01));
      expect(await helper.getCustomerOutstanding(custB), closeTo(1000.0, 0.01));
      expect(await helper.getTotalOutstandingAmount(), closeTo(1000.0, 0.01));
      final fyTotals = await helper.getDashboardTotals(fyLabel: 'FY 2025-26');
      expect(fyTotals['outstanding'], closeTo(1000.0, 0.01));
      expect(fyTotals['billing'], closeTo(2860.0, 0.01)); // 2360 + 1000 - 500 CN

      // Verify stock deducted atomically
      final token = (await helper.getCatalogItems())
          .firstWhere((e) => e['name'] == 'Hardware Token');
      expect((token['stock_qty'] as num).toDouble(), closeTo(8.0, 0.01));

      // Verify GSTR-3B filters Expenses strictly by selected FY & exposes CN CGST/SGST
      await helper.insertExpense({
        'title': 'Office Laptop FY25',
        'category': 'Equipment',
        'amount': 5000.0,
        'gst_amount': 90.0,
        'expense_date': '2025-08-01',
      });
      await helper.insertExpense({
        'title': 'Office Printer FY26',
        'category': 'Equipment',
        'amount': 5000.0,
        'gst_amount': 150.0,
        'expense_date': '2026-08-01',
      });
      final gstr3b = await helper.getGstr3bItcSummary(fyLabel: 'FY 2025-26');
      expect((gstr3b['inputItcTotal'] as num).toDouble(), closeTo(90.0, 0.01));
      expect((gstr3b['creditNoteCgst'] as num).toDouble(), closeTo(38.14, 0.01));
      expect((gstr3b['creditNoteTaxable'] as num).toDouble(), closeTo(423.72, 0.01));

      // Verify ledger parses dd/MM/yyyy accurately without defaulting to 2000
      final ledger = await helper.getCustomerLedgerData(custA);
      final txList = ledger['transactions'] as List<Map<String, dynamic>>;
      expect(
        txList.any((t) => (t['date'] as DateTime) == DateTime(2025, 6, 15)),
        isTrue,
      );

      await DatabaseHelper.resetForTesting();
      await dir.delete(recursive: true);
      DatabaseHelper.testDatabaseDirectory = null;
    });

    test('CsvExportService neutralizes formula injection and prepends UTF-8 BOM', () {
      expect(CsvExportService.sanitizeCsvCell('=CMD|"/C calc"!A0'), '"\'=CMD|""/C calc""!A0"');
      expect(CsvExportService.sanitizeCsvCell('+SUM(A1:A2)'), '"\'+SUM(A1:A2)"');
      expect(CsvExportService.sanitizeCsvCell('-125.50'), '"-125.50"');
      expect(CsvExportService.sanitizeCsvCell('PS Tax "Corp"'), '"PS Tax ""Corp"""');

      final encoded = CsvExportService.encodeCsvWithBom('A,B\n1,2');
      expect(encoded.take(3).toList(), [0xEF, 0xBB, 0xBF]);
    });

    testWidgets('AppTheme gives white AppBars dark foreground and obsidian AppBars white foreground', (tester) async {
      Color? whiteBarTitleColor;
      Color? darkBarTitleColor;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme(),
          home: Column(
            children: [
              SizedBox(
                height: 80,
                child: Scaffold(
                  appBar: AppBar(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF0F172A),
                    title: Builder(
                      builder: (ctx) {
                        whiteBarTitleColor = DefaultTextStyle.of(ctx).style.color;
                        return const Text('Enterprise Settings');
                      },
                    ),
                  ),
                ),
              ),
              SizedBox(
                height: 80,
                child: Scaffold(
                  appBar: AppBar(
                    title: Builder(
                      builder: (ctx) {
                        darkBarTitleColor = DefaultTextStyle.of(ctx).style.color;
                        return const Text('Dark Header');
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );

      expect(whiteBarTitleColor, const Color(0xFF0F172A));
      expect(darkBarTitleColor, Colors.white);
    });
  });
}
