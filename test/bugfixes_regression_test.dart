import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ps_tax_accounts/database/database_helper.dart';
import 'package:ps_tax_accounts/screens/bank_reconciliation_screen.dart';
import 'package:ps_tax_accounts/screens/statutory_calendar_screen.dart';
import 'package:ps_tax_accounts/services/ais_reconciliation_service.dart';
import 'package:ps_tax_accounts/services/balance_confirmation_pdf_service.dart';
import 'package:ps_tax_accounts/services/csv_export_service.dart';
import 'package:ps_tax_accounts/services/itr_computation_service.dart';
import 'package:ps_tax_accounts/services/notification_service.dart';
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
    final dir = await Directory.systemTemp.createTemp('pstc_bugfix_test_');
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

  group('Regression Tests for Tax, PDF, CSV & Sync Fixes', () {
    test('BalanceConfirmationPdfService reads snake_case ledger keys', () async {
      SharedPreferences.setMockInitialValues({
        'business_name': 'PS Tax Test Firm',
        'invoice_pdf_show_logo': false,
        'invoice_pdf_show_signature': false,
        'invoice_pdf_show_seal': false,
      });

      final bytes = await BalanceConfirmationPdfService.generateConfirmationPdf(
        fyLabel: 'FY 2026-27',
        ledgerData: {
          'customer': {
            'name': 'Sri Murugan Traders',
            'business_name': 'Sri Murugan Traders',
            'gstin': '33ABCDE1234F1Z5',
          },
          'total_invoiced': 50000.0,
          'total_credit_notes': 5000.0,
          'total_paid': 20000.0,
          'total_tds': 2500.0,
          'net_balance': 22500.0,
        },
      );
      expect(bytes.length, greaterThan(500));
      expect(ascii.decode(bytes.take(4).toList()), '%PDF');
    });

    test('DatabaseHelper joined-row update & account switch wipe', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;
      final sqlDb = await db.database;

      final custId = await db.insertCustomer({
        'name': 'Ravi Kumar',
        'business_name': 'RK Enterprises',
        'mobile': '9840098400',
      });

      final taskId = await db.saveStaffTask({
        'customer_id': custId,
        'title': 'File GSTR-9',
        'task_type': 'GST',
        'assigned_to': 'Arun',
        'priority': 'HIGH',
        'due_date': '2026-12-31',
        'status': 'PENDING',
      });
      final noticeId = await db.saveTaxNotice({
        'customer_id': custId,
        'authority': 'Income Tax',
        'section_code': '143(1)',
        'notice_date': '2026-12-01',
        'due_date': '2026-12-30',
        'status': 'OPEN',
      });

      // Partial/joined update should strip joined aliases without throwing SQL error
      await db.saveStaffTask({
        'id': taskId,
        'status': 'COMPLETED',
        'customer_name': 'Ravi Kumar',
        'business_name': 'RK Enterprises',
      });
      await db.saveTaxNotice({
        'id': noticeId,
        'status': 'REPLIED',
        'customer_name': 'Ravi Kumar',
      });

      final staffList = await sqlDb.query('staff_tasks', where: 'id = ?', whereArgs: [taskId]);
      expect(staffList.first['status'], 'COMPLETED');
      final noticeList = await sqlDb.query('tax_notices', where: 'id = ?', whereArgs: [noticeId]);
      expect(noticeList.first['status'], 'REPLIED');

      // Seed staff_members & audit_logs then wipe on account switch
      await sqlDb.insert('staff_members', {'name': 'Operator X', 'role': 'STAFF'});
      await db.clearLocalBusinessDataForAccountSwitch();

      final staffAfter = await sqlDb.query('staff_members');
      expect(staffAfter.any((r) => r['name'] == 'Operator X'), isFalse);
      expect(staffAfter.length, 1);
      expect(staffAfter.first['role'], 'OWNER');
      expect(await sqlDb.query('audit_logs'), isEmpty);
      expect(await sqlDb.query('customers'), isEmpty);
    });

    test('DatabaseHelper resolves remote sync FKs by sync_id & calculates GSTR-9 monthly order', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;
      final sqlDb = await db.database;

      await db.applyRemoteCustomer({
        'sync_id': 'cust_remote_fk_1',
        'name': 'Remote FK Party',
        'mobile': '9840055555',
        'version': 1,
        'updated_at': '2026-12-20T10:00:00Z',
      });

      await db.applyRemoteInvoice({
        'sync_id': 'inv_remote_fk_1',
        'invoice_number': 'INV-REM-1',
        'invoice_date': '2026-04-15',
        'customer_id': 99999, // mismatched remote local ID; must resolve via customer_sync_id
        'customer_sync_id': 'cust_remote_fk_1',
        'subtotal': 10000.0,
        'gst_percent': 18.0,
        'gst_amount': 1800.0,
        'total': 11800.0,
        'doc_type': 'INVOICE',
        'version': 1,
        'updated_at': '2026-12-20T10:01:00Z',
      });

      await db.applyRemoteInvoice({
        'sync_id': 'cn_remote_fk_1',
        'invoice_number': 'CN-REM-1',
        'invoice_date': '2026-04-20',
        'customer_id': 99999,
        'customer_sync_id': 'cust_remote_fk_1',
        'subtotal': 2000.0,
        'gst_percent': 18.0,
        'gst_amount': 360.0,
        'total': 2360.0,
        'doc_type': 'CREDIT_NOTE',
        'version': 1,
        'updated_at': '2026-12-20T10:02:00Z',
      });

      final invRow = (await sqlDb.query('invoices', where: 'sync_id = ?', whereArgs: ['inv_remote_fk_1'])).first;
      final custRow = (await sqlDb.query('customers', where: 'sync_id = ?', whereArgs: ['cust_remote_fk_1'])).first;
      expect(invRow['customer_id'], custRow['id']);

      final gstr9 = await db.getGstr9AnnualSummary('FY 2026-27');
      expect(gstr9.length, 12);
      expect(gstr9.first['label'], 'Apr 2026');
      expect(gstr9.last['label'], 'Mar 2027');
      expect(gstr9.first['outTaxable'], closeTo(8000.0, 0.01));
      expect(gstr9.first['outTax'], closeTo(1440.0, 0.01));
      expect(gstr9.first['creditNotes'], closeTo(2360.0, 0.01));
    });

    test('ItrComputationService separates 111A/112A CG from 87A & TaxCalculator applies Marginal Relief + 119A', () {
      final itr = ItrComputationService.computeItrSummary(
        clientName: 'CG Investor',
        fyLabel: 'FY 2026-27',
        salaryGross: 0.0,
        otherSources: 1000000.0,
        stcg111a: 300000.0,
        ltcg112a: 225000.0,
        preferredRegime: 'NEW',
      );
      expect(itr.ayLabel, 'AY 2027-28');
      // Normal income 10L gets Sec 87A in New Regime -> 0 normal tax; CG tax = 3L*20% + (2.25L-1.25L)*12.5% = 72500, +4% cess = 75400
      expect(itr.newTaxWithCess, closeTo(75400.0, 1.0));

      // Surcharge Marginal Relief check at 51L vs 50L
      final at50L = TaxCalculatorService.compareIncomeTax(
        grossIncome: 5000000.0,
        isSalaried: false,
      );
      final at51L = TaxCalculatorService.compareIncomeTax(
        grossIncome: 5100000.0,
        isSalaried: false,
      );
      expect(
        at51L.newBaseTax - at50L.newBaseTax,
        lessThanOrEqualTo(100000.0),
      );

      // Rule 119A Rs. 100 floor rounding
      final intRes = TaxCalculatorService.computeItrInterestAndFee(
        assessedTax: 150099.0,
        tdsTcsCredit: 0.0,
        advanceTaxPaid: 0.0,
        monthsDelay234A: 2,
        monthsDelay234B: 3,
        grossTotalIncome: 1200000.0,
      );
      expect(intRes['interest234A'], 3000.0);
      expect(intRes['interest234B'], 4500.0);
      expect(intRes['lateFee234F'], 5000.0);
    });

    test('CsvExportService CONTRA rows, AisReconciliationService quoted CSV, Bank CSV headers & QRMP Calendar', () {
      final csv = CsvExportService.buildCashbookCsv([
        {
          'date': '2026-12-28',
          'type': 'CONTRA',
          'title': 'Cash Deposit to Bank',
          'subtitle': 'Cash -> Indian Bank',
          'mode': 'Contra',
          'amount': 25000.0,
        },
        {
          'date': '2026-12-28',
          'type': 'IN',
          'title': 'Client Receipt',
          'subtitle': 'INV-1',
          'mode': 'UPI',
          'amount': 12000.0,
        },
      ]);
      final csvLines = csv.trim().split('\n');
      expect(csvLines[1], contains('"CONTRA"'));
      expect(csvLines[1], contains('"0.00","0.00"'));
      expect(csvLines[2], contains('"CASH IN"'));
      expect(csvLines[2], contains('"12000.00","0.00"'));

      final aisRows = AisReconciliationService.parseAisOr26AsText(
        'Category,Deductor Name,TAN,Amount,TDS\n'
        '"194J(b)","ABC, Pvt Ltd","CHEA00001A","1,25,000.50","12,500.00"\n',
      );
      expect(aisRows.length, 1);
      expect(aisRows.first['deductor_name'], 'ABC, Pvt Ltd');
      expect(aisRows.first['amount'], closeTo(125000.50, 0.01));
      expect(aisRows.first['tds_amount'], closeTo(12500.00, 0.01));

      final bankRows = BankStatementReconciler.parseCsv(
        'Txn Date,Description,Debit,Credit,Balance\n'
        '28-12-2026,NEFT Receipt Client A,,15000.00,95000.00\n',
      );
      expect(bankRows.length, 1);
      expect(bankRows.first['description'], 'NEFT Receipt Client A');
      expect(bankRows.first['credit_amount'], 15000.0);
      expect(bankRows.first['debit_amount'], 0.0);

      final octEvents = StatutoryCalendarService.getMonthlyStatutoryDates(2026, 10);
      final novEvents = StatutoryCalendarService.getMonthlyStatutoryDates(2026, 11);
      expect(
        octEvents.any((e) => e.title.contains('QRMP') && (e.dayOfMonth == 22 || e.dayOfMonth == 24)),
        isTrue,
      );
      expect(
        novEvents.any((e) => e.title.contains('GSTR-3B (QRMP')),
        isFalse,
      );

      final advSchedule = DatabaseHelper.buildAdvanceTaxSchedule(
        200000.0,
        tdsCredit: 50000.0,
        alreadyPaidCumulative: 10000.0,
      );
      expect(advSchedule.length, 4);
      expect(advSchedule.first['cumulative_target'], 22500.0);
      expect(advSchedule.first['balance_payable'], 12500.0);

      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        expect(NotificationService.isSupportedPlatform, isFalse);
      }
    });
  });
}
