import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ps_tax_accounts/database/database_helper.dart';
import 'package:ps_tax_accounts/screens/bank_reconciliation_screen.dart';
import 'package:ps_tax_accounts/services/app_update_service.dart';
import 'package:ps_tax_accounts/services/gst_tally_export_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<void> useIsolatedDb() async {
    await DatabaseHelper.resetForTesting();
    final dir = await Directory.systemTemp.createTemp('pstc_feat_test_');
    DatabaseHelper.testDatabaseDirectory = dir.path;
    SharedPreferences.setMockInitialValues({});
    addTearDown(() async {
      await DatabaseHelper.resetForTesting();
      DatabaseHelper.testDatabaseDirectory = null;
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });
  }

  group('DB v14 New Tables, Sync Queue, Cheque -> Payment & Role Permissions', () {
    test('Client documents, Advance tax & Staff tasks sync cleanly & clear on switch', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;
      final sqlDb = await db.database;

      final custId = await db.insertCustomer({
        'name': 'Apex Tax Client',
        'mobile': '9840011223',
        'gstin': '33AAAAA0000A1Z5',
      });

      final docId = await db.saveClientDocument({
        'customer_id': custId,
        'fy_label': 'FY 2026-27',
        'doc_category': 'ITR_ACK',
        'title': 'ITR-V FY 26-27',
        'file_name': 'itrv.pdf',
        'file_size_bytes': 1234,
        'file_data_b64': base64Encode(utf8.encode('sample-pdf')),
      });
      expect(docId, greaterThan(0));

      final advId = await db.saveAdvanceTaxChallan({
        'customer_id': custId,
        'fy_label': 'FY 2026-27',
        'quarter': 'Q1_JUN15',
        'estimated_total_tax': 200000.0,
        'challan_amount': 30000.0,
        'bsr_code': '0004321',
        'challan_no': '88991',
        'status': 'PAID',
      });
      expect(advId, greaterThan(0));

      final taskId = await db.saveStaffTask({
        'customer_id': custId,
        'title': 'Prepare GSTR-3B',
        'task_type': 'GST',
        'assigned_to': 'Arun',
        'priority': 'HIGH',
        'due_date': '2026-12-30',
        'status': 'PENDING',
      });
      expect(taskId, greaterThan(0));

      final breakdown = await db.getPendingBreakdownByEntity();
      expect(breakdown['client_documents'], 1);
      expect(breakdown['advance_tax_challans'], 1);
      expect(breakdown['staff_tasks'], 1);

      final queueRows = await db.getPendingSyncQueue();
      final docQueue = queueRows.firstWhere((r) => r['entity_type'] == 'client_documents');
      final docPayload = await db.buildSyncQueuePayload(docQueue);
      expect(docPayload?['data']['title'], 'ITR-V FY 26-27');
      expect(docPayload?['data']['customer_sync_id'], isNotEmpty);

      // Remote apply of another staff task & document
      await db.applyRemoteStaffTask({
        'sync_id': 'task_remote_1',
        'title': 'Remote Audit Review',
        'task_type': 'AUDIT',
        'assigned_to': 'Admin',
        'status': 'REVIEW',
        'version': 1,
        'updated_at': '2026-12-25T10:00:00Z',
      });
      final tasks = await db.getStaffTasks();
      expect(tasks.any((t) => t['title'] == 'Remote Audit Review'), isTrue);

      await db.clearLocalBusinessDataForAccountSwitch();
      expect(await db.getClientDocuments(), isEmpty);
      expect(await db.getAdvanceTaxChallans(), isEmpty);
      expect(await db.getStaffTasks(), isEmpty);
      expect(await sqlDb.query('sync_queue'), isEmpty);
    });

    test('Cheque PDC clear automatically records invoice payment & marks PAID', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      final custId = await db.insertCustomer({
        'name': 'Cheque Client',
        'mobile': '9998887770',
      });
      final invId = await db.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'PSTC-CHQ-01',
          'invoice_date': '2026-12-01',
          'customer_id': custId,
          'service': 'Audit Fee',
          'quantity': 1.0,
          'rate': 5000.0,
          'gst_percent': 0.0,
          'subtotal': 5000.0,
          'gst_amount': 0.0,
          'total': 5000.0,
        },
        items: const [],
      );

      final chequeId = await db.saveChequePdcEntry({
        'customer_id': custId,
        'invoice_id': invId,
        'cheque_number': '451209',
        'bank_name': 'SBI',
        'amount': 5000.0,
        'issue_date': '2026-12-10',
        'deposit_date': '2026-12-20',
        'status': 'PENDING',
      });

      final payId = await db.markChequeClearedAndRecordPayment(
        chequeId: chequeId,
        clearDate: DateTime(2026, 12, 22),
      );
      expect(payId, greaterThan(0));

      final cheques = await db.getChequePdcEntries(statusFilter: 'CLEARED');
      expect(cheques.length, 1);
      expect(cheques.first['payment_id'], payId);

      final invs = await db.getCustomerInvoices(custId);
      expect(invs.first['payment_status'], 'PAID');
      expect((invs.first['paid_amount'] as num).toDouble(), closeTo(5000.0, 0.01));
    });

    test('Expense receipt attachment persists & syncs in payload', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;
      final b64 = base64Encode([1, 2, 3, 4]);
      await db.insertExpense({
        'title': 'Printer Toner',
        'category': 'Stationery & Printing',
        'amount': 1200.0,
        'gst_amount': 0.0,
        'expense_date': '2026-12-15',
        'receipt_path': '/tmp/toner.jpg',
        'receipt_name': 'toner.jpg',
        'receipt_b64': b64,
      });

      final q = await db.getPendingSyncQueue(entityTypes: ['expenses']);
      expect(q.length, 1);
      final payload = await db.buildSyncQueuePayload(q.first);
      expect(payload?['data']['receipt_name'], 'toner.jpg');
      expect(payload?['data']['receipt_b64'], b64);
    });

    test('Staff role permissions block restricted staff & allow Owner', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      await db.saveStaffMember({
        'name': 'Junior Clerk',
        'role': 'STAFF',
        'can_delete': 0,
        'can_view_profit': 0,
        'can_edit_settings': 0,
      });

      await db.setActiveStaffName('Junior Clerk', role: 'STAFF');
      expect(await db.canActiveStaffDelete(), isFalse);
      expect(await db.canActiveStaffViewProfit(), isFalse);
      expect(await db.canActiveStaffEditSettings(), isFalse);

      await db.setActiveStaffName('Admin / Proprietor', role: 'OWNER');
      expect(await db.canActiveStaffDelete(), isTrue);
      expect(await db.canActiveStaffViewProfit(), isTrue);
      expect(await db.canActiveStaffEditSettings(), isTrue);
    });

    test('Advance Tax cumulative installment schedule math is accurate', () {
      final sched = DatabaseHelper.buildAdvanceTaxSchedule(
        200000.0,
        alreadyPaidCumulative: 25000.0,
      );
      expect(sched.length, 4);
      expect(sched[0]['cumulative_percent'], 15);
      expect(sched[0]['balance_payable'], closeTo(5000.0, 0.01));
      expect(sched[1]['cumulative_percent'], 45);
      expect(sched[1]['balance_payable'], closeTo(65000.0, 0.01));
      expect(sched[2]['cumulative_percent'], 75);
      expect(sched[2]['balance_payable'], closeTo(125000.0, 0.01));
      expect(sched[3]['cumulative_percent'], 100);
      expect(sched[3]['balance_payable'], closeTo(175000.0, 0.01));
    });
  });

  group('GSTR-1 JSON, Tally XML & Receivable Aging', () {
    test('buildGstr1Json separates B2B, B2CS, CDNR & HSN Table 12 accurately', () {
      final customersById = {
        1: {'id': 1, 'name': 'B2B Corp', 'gstin': '33AABCU9603R1ZM'},
        2: {'id': 2, 'name': 'Walk-in Client', 'gstin': ''},
      };
      final invoices = [
        {
          'customer_id': 1,
          'invoice_number': 'INV-001',
          'invoice_date': '2026-12-05',
          'subtotal': 10000.0,
          'cgst': 900.0,
          'sgst': 900.0,
          'igst': 0.0,
          'gst_amount': 1800.0,
          'gst_percent': 18.0,
          'gst_type': 'LOCAL',
          'total': 11800.0,
        },
        {
          'customer_id': 2,
          'invoice_number': 'INV-002',
          'invoice_date': '2026-12-06',
          'subtotal': 2000.0,
          'cgst': 180.0,
          'sgst': 180.0,
          'igst': 0.0,
          'gst_amount': 360.0,
          'gst_percent': 18.0,
          'gst_type': 'LOCAL',
          'total': 2360.0,
        },
      ];
      final creditNotes = [
        {
          'customer_id': 1,
          'invoice_number': 'CN-001',
          'invoice_date': '2026-12-10',
          'doc_type': 'CREDIT_NOTE',
          'subtotal': 1000.0,
          'cgst': 90.0,
          'sgst': 90.0,
          'igst': 0.0,
          'gst_amount': 180.0,
          'gst_percent': 18.0,
          'gst_type': 'LOCAL',
          'total': 1180.0,
        },
      ];
      final hsn = [
        {
          'hsn_sac': '998233',
          'description': 'Tax Consultancy',
          'qty': 2.0,
          'gst_rate': 18.0,
          'taxable_value': 11000.0,
          'cgst': 990.0,
          'sgst': 990.0,
          'igst': 0.0,
          'total_value': 12980.0,
        },
      ];

      final raw = GstTallyExportService.buildGstr1Json(
        supplierGstin: '33PSTAX1234A1Z5',
        returnPeriodMmYyyy: '122026',
        invoices: invoices,
        creditNotes: creditNotes,
        customersById: customersById,
        hsnRows: hsn,
      );
      final jsonMap = jsonDecode(raw) as Map<String, dynamic>;
      expect(jsonMap['gstin'], '33PSTAX1234A1Z5');
      expect(jsonMap['fp'], '122026');
      expect((jsonMap['b2b'] as List).length, 1);
      expect(jsonMap['b2b'][0]['ctin'], '33AABCU9603R1ZM');
      expect((jsonMap['b2cs'] as List).length, 1);
      expect((jsonMap['b2cs'][0]['txval'] as num).toDouble(), 2000.0);
      expect((jsonMap['cdnr'] as List).length, 1);
      expect((jsonMap['hsn']['data'] as List).length, 1);
    });

    test('buildTallyXml emits valid escaped Sales, Receipt and Payment vouchers', () {
      final xml = GstTallyExportService.buildTallyXml(
        companyName: 'PS Tax & Associates <HQ>',
        customersById: {
          1: {'id': 1, 'name': 'Raja & Sons'},
        },
        invoices: [
          {
            'customer_id': 1,
            'invoice_number': 'INV-10',
            'invoice_date': '2026-12-01',
            'service': 'ITR & GST Filing',
            'subtotal': 1000.0,
            'cgst': 90.0,
            'sgst': 90.0,
            'gst_amount': 180.0,
            'total': 1180.0,
          },
        ],
        payments: [
          {
            'customer_id': 1,
            'payment_date': '2026-12-05',
            'payment_mode': 'UPI',
            'amount': 1180.0,
            'notes': 'Full settled',
          },
        ],
        expenses: [
          {
            'expense_date': '2026-12-06',
            'category': 'Office Rent',
            'payment_mode': 'Cash',
            'amount': 5000.0,
            'title': 'Dec Rent',
          },
        ],
      );

      expect(xml, contains('PS Tax &amp; Associates &lt;HQ&gt;'));
      expect(xml, contains('Raja &amp; Sons'));
      expect(xml, contains('VOUCHER VCHTYPE="Sales"'));
      expect(xml, contains('VOUCHER VCHTYPE="Receipt"'));
      expect(xml, contains('VOUCHER VCHTYPE="Payment"'));
    });

    test('buildAgingReport classifies 0-30, 31-60, 61-90, 90+ & overdue interest', () {
      final ref = DateTime(2026, 12, 25);
      final customersById = {
        1: {'id': 1, 'name': 'Old Debtor', 'mobile': '9000011111'},
      };
      final invoices = [
        {
          'id': 1,
          'customer_id': 1,
          'invoice_number': 'INV-1',
          'invoice_date': '2026-12-01',
          'due_date': '2026-12-15', // 10 days overdue -> 0-30
          'total': 1000.0,
          'paid_amount': 0.0,
        },
        {
          'id': 2,
          'customer_id': 1,
          'invoice_number': 'INV-2',
          'invoice_date': '2026-10-20',
          'due_date': '2026-11-10', // 45 days overdue -> 31-60
          'total': 2000.0,
          'paid_amount': 500.0,
        },
        {
          'id': 3,
          'customer_id': 1,
          'invoice_number': 'INV-3',
          'invoice_date': '2026-08-01',
          'due_date': '2026-09-01', // 115 days overdue -> 90+
          'total': 3000.0,
          'paid_amount': 0.0,
        },
      ];

      final rep = GstTallyExportService.buildAgingReport(
        invoices: invoices,
        customersById: customersById,
        asOfDate: ref,
        annualInterestPercent: 18.0,
      );

      expect(rep.bucket0To30, closeTo(1000.0, 0.01));
      expect(rep.bucket31To60, closeTo(1500.0, 0.01));
      expect(rep.bucket61To90, 0.0);
      expect(rep.bucket90Plus, closeTo(3000.0, 0.01));
      expect(rep.totalPending, closeTo(5500.0, 0.01));
      expect(rep.totalInterest, greaterThan(100.0));
      expect(rep.topCustomers.first['max_overdue_days'], 115);
    });
  });

  group('Bank Statement Parser & Reconciliation + App Update Checker', () {
    test('parseCsv handles Indian bank formats & findAutoMatch avoids duplicate matches', () {
      const sampleCsv = '''
Account Statement - HDFC
Txn Date,Narration,Ref No,Withdrawal,Deposit,Balance
20-12-2026,"NEFT CREDIT, ABC CO",UTR111,,"5,000.00","25,000.00"
21-12-2026,"ATM RENT",REF222,"1,200.00",,"23,800.00"
22-12-2026,"UNKNOWN UPI",UTR333,,"750.00","24,550.00"
''';
      final rows = BankStatementReconciler.parseCsv(sampleCsv);
      expect(rows.length, 3);
      expect(rows[0]['credit_amount'], 5000.0);
      expect(rows[1]['debit_amount'], 1200.0);

      final usedP = <int>{};
      final usedE = <int>{};
      final payments = [
        {'id': 11, 'amount': 5000.0, 'payment_date': '2026-12-21', 'payment_mode': 'UPI'},
      ];
      final expenses = [
        {'id': 21, 'amount': 1200.0, 'expense_date': '2026-12-21', 'title': 'Rent'},
      ];

      final m0 = BankStatementReconciler.findAutoMatch(
        bankRow: rows[0],
        payments: payments,
        expenses: expenses,
        usedPaymentIds: usedP,
        usedExpenseIds: usedE,
      );
      final m1 = BankStatementReconciler.findAutoMatch(
        bankRow: rows[1],
        payments: payments,
        expenses: expenses,
        usedPaymentIds: usedP,
        usedExpenseIds: usedE,
      );
      final m2 = BankStatementReconciler.findAutoMatch(
        bankRow: rows[2],
        payments: payments,
        expenses: expenses,
        usedPaymentIds: usedP,
        usedExpenseIds: usedE,
      );

      expect(m0.matchStatus, 'MATCHED_PAYMENT');
      expect(m0.entityId, 11);
      expect(m1.matchStatus, 'MATCHED_EXPENSE');
      expect(m1.entityId, 21);
      expect(m2.matchStatus, 'UNMATCHED');
    });

    test('AppUpdateService compares semver & rolling tags and parses mock GitHub response', () async {
      SharedPreferences.setMockInitialValues({});
      expect(AppUpdateService.isNewerVersion('v1.0.1', '1.0.0'), isTrue);
      expect(AppUpdateService.isNewerVersion('v1.0.0-latest', '1.0.0'), isFalse);
      expect(
        AppUpdateService.isReleaseNewer(
          tagName: 'v1.0.0-latest',
          publishedAt: '2026-12-27T01:00:00Z',
          localVersion: '1.0.0',
          buildCutoffUtc: DateTime.utc(2026, 12, 26),
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isReleaseNewer(
          tagName: 'v1.0.0-latest',
          publishedAt: '2026-12-09T07:50:22Z',
          localVersion: '1.0.0',
          buildCutoffUtc: DateTime.utc(2026, 12, 26),
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isReleaseNewer(
          tagName: 'v1.1.0',
          publishedAt: '2026-12-30T10:00:00Z',
          localVersion: '1.2.1',
          buildCutoffUtc: DateTime.utc(2026, 12, 26),
        ),
        isFalse,
      );

      final client = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'tag_name': 'v1.2.2',
            'name': 'v1.2.2 Feature Release',
            'published_at': '2026-12-30T10:00:00Z',
            'html_url': 'https://github.com/s26p/ps_tax_accounts/releases/tag/v1.2.2',
            'body': 'Added Client Vault and Tally XML',
            'assets': [
              {
                'name': 'PS_Tax_Consultancy_Windows_Release.zip',
                'browser_download_url':
                    'https://github.com/s26p/ps_tax_accounts/releases/download/v1.2.2/PS_Tax_Consultancy_Windows_Release.zip',
              },
              {
                'name': 'app-release.apk',
                'browser_download_url':
                    'https://github.com/s26p/ps_tax_accounts/releases/download/v1.2.2/app-release.apk',
              },
            ],
          }),
          200,
        );
      });

      final upd = await AppUpdateService.checkForUpdate(client: client);
      expect(upd, isNotNull);
      expect(upd!.versionTag, 'v1.2.2');
      expect(upd.downloadUrl, contains('v1.2.2'));

      await AppUpdateService.dismissUpdate(upd);
      final suppressed = await AppUpdateService.checkForUpdate(client: client);
      expect(suppressed, isNull);
    });
  });
}
