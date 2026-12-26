import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ps_tax_accounts/database/database_helper.dart';
import 'package:ps_tax_accounts/screens/gstr3b_itc_screen.dart';
import 'package:ps_tax_accounts/services/ais_reconciliation_service.dart';
import 'package:ps_tax_accounts/services/csv_export_service.dart';
import 'package:ps_tax_accounts/services/dossier_and_payslip_pdf_service.dart';
import 'package:ps_tax_accounts/services/final_accounts_service.dart';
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
    final dir = await Directory.systemTemp.createTemp('pstc_wave5_test_');
    DatabaseHelper.testDatabaseDirectory = dir.path;
    SharedPreferences.setMockInitialValues({
      'business_name': 'PS TAX CONSULTANCY',
      'business_gstin': '33AAAAA0000A1Z5',
    });
    addTearDown(() async {
      await DatabaseHelper.resetForTesting();
      DatabaseHelper.testDatabaseDirectory = null;
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });
  }

  group('DB v18 Wave-5 Tables, Sync, Seed & Global Search', () {
    test('staff_payroll & whatsapp_templates persist, sync remote & clear cleanly', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;
      final sqlDb = await db.database;

      // Default 6 EN/TA templates should be seeded on init
      final initialTpls = await db.getWhatsappTemplates();
      expect(initialTpls.length, greaterThanOrEqualTo(6));

      // Create custom WhatsApp template + payroll row
      final tplId = await db.saveWhatsappTemplate({
        'title': 'Audit Docs Followup',
        'category': 'AUDIT',
        'lang': 'EN',
        'body': 'Dear {client_name}, please share FY {fy} tally backup.',
      });
      expect(tplId, greaterThan(0));

      final payId = await db.saveStaffPayrollEntry({
        'staff_name': 'Karthik CA Article',
        'role': 'STAFF',
        'salary_month': '2026-12',
        'working_days': 26,
        'present_days': 24,
        'leave_days': 2,
        'basic_salary': 26000.0,
        'filing_commission': 2500.0,
        'bonus': 1000.0,
        'deductions': 500.0,
      });
      expect(payId, greaterThan(0));

      final rows = await db.getStaffPayrollEntries(salaryMonth: '2026-12');
      expect(rows.length, 1);
      // Earned basic: 26000 * (24/26) = 24000; + 2500 + 1000 - 500 = 27000
      expect((rows.first['net_payable'] as num).toDouble(), closeTo(27000.0, 0.01));

      // Mark paid -> auto creates Staff Salary expense idempotently
      final expId1 = await db.markStaffPayrollPaidAsExpense(
        payrollId: payId,
        paymentMode: 'Bank',
      );
      final expId2 = await db.markStaffPayrollPaidAsExpense(
        payrollId: payId,
        paymentMode: 'Bank',
      );
      expect(expId1, greaterThan(0));
      expect(expId2, expId1);

      final expenses = await db.getExpenses();
      expect(expenses.where((e) => e['id'] == expId1).length, 1);

      final bd = await db.getPendingBreakdownByEntity();
      expect(bd['staff_payroll'], 1);
      expect(bd['whatsapp_templates'], 1);

      // Remote upsert handlers
      await db.applyRemoteStaffPayroll({
        'sync_id': 'pay-remote-001',
        'staff_name': 'Meena TRP',
        'role': 'ACCOUNTANT',
        'salary_month': '2026-12',
        'working_days': 26,
        'present_days': 26,
        'basic_salary': 22000.0,
        'net_payable': 22000.0,
        'version': 1,
      });
      await db.applyRemoteWhatsappTemplate({
        'sync_id': 'tpl-remote-001',
        'title': 'Remote Pongal',
        'category': 'GENERAL',
        'lang': 'TA',
        'body': 'வணக்கம் {client_name}',
        'version': 1,
      });

      final allPay = await db.getStaffPayrollEntries(salaryMonth: '2026-12');
      expect(allPay.any((p) => p['staff_name'] == 'Meena TRP'), isTrue);

      await db.clearLocalBusinessDataForAccountSwitch();
      expect(await sqlDb.query('staff_payroll'), isEmpty);
      // Account switch wipes custom templates and re-seeds clean synced defaults
      final customTplsAfter = await sqlDb.query(
        'whatsapp_templates',
        where: 'is_default = 0',
      );
      expect(customTplsAfter, isEmpty);
      final seededAfter = await sqlDb.query('whatsapp_templates');
      expect(seededAfter.length, 6);
      expect(
        seededAfter.every((t) => t['sync_status'] == 'synced'),
        isTrue,
      );
      expect(await sqlDb.query('sync_queue'), isEmpty);
    });

    test('getBroadcastClientsForCohort filters GST schemes, pending ITR & expiring licenses', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      final cReg = await db.insertCustomer({
        'name': 'Regular Co',
        'mobile': '9842211111',
        'gst_scheme': 'REGULAR_MONTHLY',
      });
      final cQrmp = await db.insertCustomer({
        'name': 'QRMP Traders',
        'mobile': '9842222222',
        'gst_scheme': 'QRMP_QUARTERLY',
      });
      final cCmp = await db.insertCustomer({
        'name': 'Cmp Hotel',
        'mobile': '9842233333',
        'gst_scheme': 'COMPOSITION_CMP08',
      });

      await db.insertComplianceFiling({
        'customer_id': cReg,
        'filing_type': 'ITR',
        'period_label': 'AY 2026-27',
        'status': 'PENDING',
      });
      final soon = DateTime.now().add(const Duration(days: 15)).toIso8601String().split('T').first;
      await db.saveClientLicense({
        'customer_id': cQrmp,
        'license_type': 'FSSAI',
        'license_number': '12426000011',
        'expiry_date': soon,
      });

      expect((await db.getBroadcastClientsForCohort('REGULAR_MONTHLY')).map((e) => e['id']), contains(cReg));
      expect((await db.getBroadcastClientsForCohort('QRMP_QUARTERLY')).map((e) => e['id']), contains(cQrmp));
      expect((await db.getBroadcastClientsForCohort('COMPOSITION_CMP08')).map((e) => e['id']), contains(cCmp));
      expect((await db.getBroadcastClientsForCohort('PENDING_ITR')).map((e) => e['id']), contains(cReg));
      expect((await db.getBroadcastClientsForCohort('EXPIRING_LICENSES')).map((e) => e['id']), contains(cQrmp));
    });

    test('expanded globalSearch searches jobs, enquiries, licenses, notices & physical_docs', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      final cid = await db.insertCustomer({
        'name': 'Meenakshi Bakers',
        'mobile': '9842244444',
      });
      await db.saveServiceJob({
        'customer_id': cid,
        'client_name': 'Meenakshi Bakers',
        'job_type': 'FSSAI',
        'job_title': 'Central License Renewal',
        'arn_reference': 'ARN-ZETA-771',
      });
      await db.saveClientEnquiry({
        'prospect_name': 'Zeta Lead Logistics',
        'mobile': '9842299999',
        'service_needed': 'Import Export Code',
      });
      await db.saveClientLicense({
        'customer_id': cid,
        'license_type': 'FSSAI',
        'license_number': 'LIC-ZETA-22',
        'expiry_date': '2027-03-31',
      });
      await db.saveTaxNotice({
        'customer_id': cid,
        'authority': 'GST',
        'section_code': 'ASMT-10-ZETA',
      });
      await db.savePhysicalDocument({
        'customer_id': cid,
        'doc_item': 'ZETA Original Lease Deed',
        'rack_location': 'Rack Z9',
      });

      final res = await db.globalSearch('ZETA');
      expect((res['jobs'] ?? []).length, 1);
      expect((res['enquiries'] ?? []).length, 1);
      expect((res['licenses'] ?? []).length, 1);
      expect((res['notices'] ?? []).length, 1);
      expect((res['physical_docs'] ?? []).length, 1);
    });
  });

  group('GST Calculators (CMP-08, QRMP PMT-06, Threshold & 2B+Purchases Match)', () {
    test('computeCompositionTax, computeQrmpPmt06 & evaluateGstThreshold work accurately', () {
      final cmp1 = TaxCalculatorService.computeCompositionTax(
        quarterlyTurnover: 1000000,
        businessType: 'TRADER_MANUFACTURER',
      );
      expect(cmp1['totalTax'], closeTo(10000.0, 0.01));
      expect(cmp1['cgst'], closeTo(5000.0, 0.01));

      final cmp5 = TaxCalculatorService.computeCompositionTax(
        quarterlyTurnover: 500000,
        businessType: 'RESTAURANT',
      );
      expect(cmp5['totalTax'], closeTo(25000.0, 0.01));

      final cmp6 = TaxCalculatorService.computeCompositionTax(
        quarterlyTurnover: 200000,
        businessType: 'SERVICE_SEC10_2A',
      );
      expect(cmp6['totalTax'], closeTo(12000.0, 0.01));

      final pmt = TaxCalculatorService.computeQrmpPmt06(
        previousPeriodNetCashTax: 100000, // 35% = 35,000
        currentMonthOutwardTax: 40000,
        currentMonthItc: 18000, // SAM = 22,000
      );
      expect(pmt['fixedSumPayable'], closeTo(35000.0, 0.01));
      expect(pmt['selfAssessmentPayable'], closeTo(22000.0, 0.01));
      expect(pmt['recommendedMethod'], 'SELF_ASSESSMENT');
      expect(pmt['potentialCashSaved'], closeTo(13000.0, 0.01));

      final thUnregExceeded = TaxCalculatorService.evaluateGstThreshold(
        annualTurnover: 4200000,
        currentScheme: 'UNREGISTERED',
      );
      expect(thUnregExceeded['level'], 'EXCEEDED');

      final thCmpApp = TaxCalculatorService.evaluateGstThreshold(
        annualTurnover: 13000000, // >= 80% of 1.5Cr
        currentScheme: 'COMPOSITION_CMP08',
      );
      expect(thCmpApp['level'], 'APPROACHING');

      final th5CrSafe = TaxCalculatorService.evaluateGstThreshold(
        annualTurnover: 20000000,
        currentScheme: 'REGULAR_MONTHLY',
      );
      expect(th5CrSafe['level'], 'SAFE');
    });

    test('getGstr2bMatchableBooks combines BOTH purchase_bills & expenses for GSTR-2B match', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      await db.insertExpense({
        'title': 'Cloud Hosting Bill',
        'category': 'Software',
        'vendor_name': 'Zoho Corp',
        'vendor_gstin': '33AAACZ1234A1Z1',
        'invoice_no': 'ZOH-101',
        'amount': 1180.0,
        'gst_amount': 180.0,
        'payment_mode': 'Bank',
        'expense_date': '2026-12-10',
      });

      await db.savePurchaseBill({
        'vendor_name': 'Kaveri Paper Mart',
        'vendor_gstin': '33AAACK9876B1Z2',
        'bill_number': 'KPM-202',
        'bill_date': '2026-12-12',
        'taxable_amount': 5000.0,
        'gst_amount': 900.0,
        'total': 5900.0,
        'itc_eligible': 1,
      });

      final books = await db.getGstr2bMatchableBooks();
      expect(books.length, 2);

      final portalDocs = Gstr2bReconciler.parsePortalFileContent(
        'GSTIN,Supplier,InvNo,Tax\n'
        '33AAACZ1234A1Z1,Zoho Corp,ZOH-101,180\n'
        '33AAACK9876B1Z2,Kaveri Paper Mart,KPM-202,900\n',
      );
      final recon = Gstr2bReconciler.reconcile(
        portalDocs: portalDocs,
        bookExpenses: books,
      );
      expect(recon.length, 2);
      expect(recon.every((r) => r['status'] == 'MATCHED'), isTrue);
    });
  });

  group('Final Accounts, AIS/26AS, Dossier & Salary Slip PDF/CSV', () {
    test('FinalAccountsService computes balanced TB, P&L, B/S and builds PDF & CSV', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      final cid = await db.insertCustomer({
        'name': 'Bharath Traders',
        'mobile': '9842288888',
        'gst_scheme': 'REGULAR_MONTHLY',
      });
      await db.insertInvoiceWithItems(
        invoice: {
          'customer_id': cid,
          'invoice_number': 'PST-2026-001',
          'invoice_date': '2026-06-15',
          'service': 'GST Retainer',
          'quantity': 1.0,
          'rate': 100000.0,
          'gst_percent': 18.0,
          'gst_type': 'LOCAL',
          'subtotal': 100000.0,
          'cgst': 9000.0,
          'sgst': 9000.0,
          'igst': 0.0,
          'gst_amount': 18000.0,
          'total': 118000.0,
          'paid_amount': 50000.0,
          'payment_status': 'PARTIAL',
        },
        items: const [],
      );
      await db.insertPayment({
        'customer_id': cid,
        'amount': 45000.0,
        'tds_amount': 5000.0,
        'payment_mode': 'Bank',
        'payment_date': '2026-06-18',
      });

      final raw = await db.getFinalAccountsData();
      final summary = FinalAccountsService.computeStatements(
        entityName: 'PS Tax Consultancy',
        fyLabel: (raw['fyLabel'] ?? 'FY 2026-27').toString(),
        totalSalesTaxable: (raw['totalSalesTaxable'] as num).toDouble(),
        outputGstCollected: (raw['outputGstCollected'] as num).toDouble(),
        totalPurchasesTaxable: (raw['totalPurchasesTaxable'] as num).toDouble(),
        inputGstClaimed: (raw['inputGstClaimed'] as num).toDouble(),
        expensesByCategory:
            (raw['expensesByCategory'] as Map).cast<String, double>(),
        totalCashCollected: (raw['totalCashCollected'] as num).toDouble(),
        totalBankCollected: (raw['totalBankCollected'] as num).toDouble(),
        totalExpensesCashPaid: (raw['totalExpensesCashPaid'] as num).toDouble(),
        totalExpensesBankPaid: (raw['totalExpensesBankPaid'] as num).toDouble(),
        sundriesReceivable: (raw['sundriesReceivable'] as num).toDouble(),
        sundriesPayable: (raw['sundriesPayable'] as num).toDouble(),
        fixedAssetsClosingWdv: (raw['fixedAssetsClosingWdv'] as num).toDouble(),
        depreciationTotal: (raw['depreciationTotal'] as num).toDouble(),
        tdsReceivableAsset: (raw['tdsReceivableAsset'] as num).toDouble(),
        govtFeeNetRecoverable: (raw['govtFeeNetRecoverable'] as num).toDouble(),
      );

      expect(
        summary.trialDebitTotal,
        closeTo(summary.trialCreditTotal, 0.05),
      );
      expect(summary.grossIncome, closeTo(100000.0, 0.01));

      final pdf = await FinalAccountsService.generateFinalAccountsPdf(summary);
      expect(String.fromCharCodes(pdf.take(4)), '%PDF');

      final csv = CsvExportService.buildFinalAccountsCsv(
        entityName: summary.entityName,
        fyLabel: summary.fyLabel,
        trialBalanceRows: summary.trialBalanceRows,
        pnlRows: summary.pnlRows,
        balanceSheetRows: summary.balanceSheetRows,
      );
      expect(csv, contains('TRIAL BALANCE'));
      expect(csv, contains('BALANCE SHEET'));

      final dossier = await db.getClientComplianceDossier(cid);
      expect((dossier['totalInvoiced'] as num).toDouble(), closeTo(118000.0, 0.01));
      final dossierPdf =
          await DossierAndPayslipPdfService.generateClientAnnualDossierPdf(
        dossier: dossier,
      );
      expect(String.fromCharCodes(dossierPdf.take(4)), '%PDF');

      final slipPdf = await DossierAndPayslipPdfService.generateSalarySlipPdf(
        payroll: {
          'staff_name': 'Suresh Article',
          'role': 'STAFF',
          'salary_month': '2026-12',
          'working_days': 26,
          'present_days': 26,
          'basic_salary': 20000.0,
          'filing_commission': 1500.0,
          'net_payable': 21500.0,
        },
      );
      expect(String.fromCharCodes(slipPdf.take(4)), '%PDF');
    });

    test('AisReconciliationService parses CSV & JSON, reconciles & produces PDF/CSV', () async {
      final parsed = AisReconciliationService.parseAisOr26AsText(
        'Category,Deductor Name,TAN/PAN,Amount,TDS\n'
        '194J,Omega Tech Pvt Ltd,CHEO12345A,120000,12000\n'
        'INTEREST,SBI Interest,AADCS1111B,25000,2500\n',
      );
      expect(parsed.length, 2);

      final matched = AisReconciliationService.reconcile(
        aisEntries: parsed,
        bookEntries: [
          {
            'category': 'INV',
            'deductor_name': 'Omega Tech Pvt Ltd',
            'tan_pan': 'CHEO12345A',
            'amount': 120000.0,
            'tds_amount': 12000.0,
          },
        ],
      );

      expect(matched.where((r) => r['status'] == 'MATCHED').length, 1);
      expect(matched.where((r) => r['status'] == 'ONLY_IN_AIS').length, 1);

      final csv = CsvExportService.buildAisReconciliationCsv(matched);
      expect(csv, contains('Omega Tech Pvt Ltd'));

      final pdf = await AisReconciliationService.generateReconciliationPdf(
        clientName: 'PS Tax Client',
        fyLabel: 'FY 2026-27',
        rows: matched,
      );
      expect(String.fromCharCodes(pdf.take(4)), '%PDF');

      final payCsv = CsvExportService.buildStaffPayrollCsv([
        {
          'salary_month': '2026-12',
          'staff_name': 'Anand',
          'net_payable': 25000.0,
          'payment_status': 'PAID',
        },
      ]);
      expect(payCsv, contains('Anand'));
    });
  });
}
