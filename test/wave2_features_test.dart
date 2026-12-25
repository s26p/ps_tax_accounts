import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ps_tax_accounts/database/database_helper.dart';
import 'package:ps_tax_accounts/screens/statutory_calendar_screen.dart';
import 'package:ps_tax_accounts/services/balance_confirmation_pdf_service.dart';
import 'package:ps_tax_accounts/services/tax_calculator_service.dart';
import 'package:ps_tax_accounts/theme/app_theme.dart';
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
    final dir = await Directory.systemTemp.createTemp('pstc_wave2_test_');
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

  group('DB v15 Credentials, Notices, Purchase Bills, Fixed Assets & Cloud Sync', () {
    test('Secret obfuscation roundtrips Unicode & ASCII safely', () {
      const secret = 'P@ssw0rd#2026!தமிழ்';
      final enc = DatabaseHelper.protectSecret(secret);
      expect(enc, startsWith('enc1:'));
      expect(enc, isNot(contains(secret)));
      expect(DatabaseHelper.revealSecret(enc), secret);
      // Plain legacy strings still reveal cleanly
      expect(DatabaseHelper.revealSecret('legacyPlain'), 'legacyPlain');
    });

    test('Credentials, Notices, Purchase Bills & Fixed Assets queue in sync & wipe cleanly', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;
      final sqlDb = await db.database;

      final custId = await db.insertCustomer({
        'name': 'Sri Murugan Traders',
        'mobile': '9842212345',
        'pan': 'ABCDE1234F',
        'gstin': '33ABCDE1234F1Z5',
      });

      final credId = await db.saveClientCredential({
        'customer_id': custId,
        'portal_name': 'INCOME_TAX',
        'login_id': 'ABCDE1234F',
        'password_secret': 'Secret#99',
        'portal_url': 'https://www.incometax.gov.in',
      });
      expect(credId, greaterThan(0));

      final noticeId = await db.saveTaxNotice({
        'customer_id': custId,
        'authority': 'GST',
        'section_code': 'ASMT-10',
        'din_number': 'DIN-GST-2026-01',
        'notice_date': '2026-12-10',
        'due_date': '2026-12-30',
        'demand_amount': 25000.0,
        'status': 'RECEIVED',
      });
      expect(noticeId, greaterThan(0));

      final billId = await db.savePurchaseBill({
        'customer_id': custId,
        'vendor_name': 'Zoho Books India',
        'vendor_gstin': '33AAACZ1234F1Z1',
        'bill_number': 'PUR-2026-01',
        'bill_date': '2026-12-15',
        'doc_type': 'PURCHASE',
        'gst_type': 'LOCAL',
        'taxable_amount': 5000.0,
        'cgst': 450.0,
        'sgst': 450.0,
        'igst': 0.0,
        'gst_amount': 900.0,
        'total': 5900.0,
        'is_rcm': 1,
        'itc_eligible': 1,
        'payment_status': 'PENDING',
      });
      expect(billId, greaterThan(0));

      final assetId = await db.saveFixedAsset({
        'customer_id': custId,
        'asset_name': 'Workstations',
        'asset_block': 'COMPUTER_40',
        'rate_percent': 40.0,
        'opening_wdv': 100000.0,
        'additions_more_180': 40000.0,
        'additions_less_180': 20000.0,
        'deletions': 20000.0,
        'fy_label': 'FY 2026-27',
      });
      expect(assetId, greaterThan(0));

      final bd = await db.getPendingBreakdownByEntity();
      expect(bd['client_credentials'], 1);
      expect(bd['tax_notices'], 1);
      expect(bd['purchase_bills'], 1);
      expect(bd['fixed_assets'], 1);

      // Remote apply check
      await db.applyRemoteTaxNotice({
        'sync_id': 'notice_rem_1',
        'customer_sync_id': (await sqlDb.query('customers')).first['sync_id'],
        'authority': 'INCOME_TAX',
        'section_code': 'u/s 143(1)',
        'due_date': '2027-01-15',
        'status': 'DRAFTING',
        'version': 1,
        'updated_at': '2026-12-25T10:00:00Z',
      });
      final allNotices = await db.getTaxNotices();
      expect(allNotices.any((n) => n['section_code'] == 'u/s 143(1)'), isTrue);

      await db.clearLocalBusinessDataForAccountSwitch();
      expect(await db.getClientCredentials(), isEmpty);
      expect(await db.getTaxNotices(), isEmpty);
      expect(await db.getPurchaseBills(), isEmpty);
      expect(await db.getFixedAssets(), isEmpty);
      expect(await sqlDb.query('sync_queue'), isEmpty);
    });

    test('Purchase bills + Debit notes + RCM integrate cleanly into GSTR-3B summary', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      final custId = await db.insertCustomer({'name': 'GST Buyer', 'mobile': '9111122222'});
      await db.insertInvoiceWithItems(
        invoice: {
          'invoice_number': 'INV-G3B-01',
          'invoice_date': '2026-06-10',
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
        },
        items: const [],
      );

      // Purchase Bill with RCM + ITC eligible: Rs 900 GST
      await db.savePurchaseBill({
        'vendor_name': 'Legal Consultant (RCM)',
        'bill_number': 'RCM-01',
        'bill_date': '2026-06-12',
        'doc_type': 'PURCHASE',
        'gst_type': 'LOCAL',
        'taxable_amount': 5000.0,
        'cgst': 450.0,
        'sgst': 450.0,
        'gst_amount': 900.0,
        'total': 5900.0,
        'is_rcm': 1,
        'itc_eligible': 1,
      });

      // Debit Note reducing purchase by Rs 1000 + Rs 180 GST
      await db.savePurchaseBill({
        'vendor_name': 'Legal Consultant (RCM)',
        'bill_number': 'DN-01',
        'bill_date': '2026-06-15',
        'doc_type': 'DEBIT_NOTE',
        'gst_type': 'LOCAL',
        'taxable_amount': 1000.0,
        'cgst': 90.0,
        'sgst': 90.0,
        'gst_amount': 180.0,
        'total': 1180.0,
        'is_rcm': 1,
        'itc_eligible': 1,
      });

      final sum = await db.getGstr3bItcSummary(fyLabel: 'FY 2026-27');
      expect((sum['purchaseItcTotal'] as num).toDouble(), closeTo(720.0, 0.01));
      expect((sum['rcmPayableTotal'] as num).toDouble(), closeTo(720.0, 0.01));
      expect((sum['netGstPayable'] as num).toDouble(), closeTo(1080.0, 0.01));
      expect((sum['totalCashWithRcm'] as num).toDouble(), closeTo(1800.0, 0.01));
    });

    test('Fixed Asset Income Tax Act Sec 32 block depreciation & 180-day rule', () {
      final res = DatabaseHelper.computeAssetDepreciation({
        'opening_wdv': 100000.0,
        'additions_more_180': 40000.0,
        'additions_less_180': 20000.0,
        'deletions': 20000.0,
        'rate_percent': 40.0,
      });
      // Full pool = 100k + 40k - 20k = 120k @ 40% = 48,000
      // Half pool = 20k @ 20% = 4,000 -> total 52,000, closing 88,000
      expect(res['depreciation'], closeTo(52000.0, 0.01));
      expect(res['closingWdv'], closeTo(88000.0, 0.01));

      // Deletion exceeding full pool spills cleanly into half-rate pool
      final spill = DatabaseHelper.computeAssetDepreciation({
        'opening_wdv': 10000.0,
        'additions_more_180': 0.0,
        'additions_less_180': 30000.0,
        'deletions': 15000.0,
        'rate_percent': 40.0,
      });
      // Remaining half pool = 25,000 @ 20% = 5,000 -> closing 20,000
      expect(spill['depreciation'], closeTo(5000.0, 0.01));
      expect(spill['closingWdv'], closeTo(20000.0, 0.01));
    });
  });

  group('Income Tax Comparator, Utility Calculators, PDFs, Calendar & Dark Theme', () {
    test('New Regime gives zero tax up to 12L taxable & marginal relief above 12L', () {
      final zeroTax = TaxCalculatorService.compareIncomeTax(
        grossIncome: 1275000.0,
        isSalaried: true,
      );
      expect(zeroTax.newTaxableIncome, closeTo(1200000.0, 0.01));
      expect(zeroTax.newTotalTax, 0.0);

      final marginal = TaxCalculatorService.compareIncomeTax(
        grossIncome: 1290000.0, // taxable = 12,15,000
        isSalaried: true,
      );
      expect(marginal.newTaxableIncome, closeTo(1215000.0, 0.01));
      expect(marginal.newBaseTax, closeTo(15000.0, 0.01));
      expect(marginal.newTotalTax, closeTo(15600.0, 0.01)); // 15000 + 4% cess
    });

    test('GST Late Fee, ITR 234A/B/F & Reverse GST calculations match statutory rules', () {
      final gst = TaxCalculatorService.computeGstLateFee(
        daysLate: 10,
        netCashTaxPayable: 36500.0,
        isNilReturn: false,
      );
      expect(gst['totalLateFee'], closeTo(500.0, 0.01));
      // 36500 * 18% * (10 / 365) = 180.0
      expect(gst['interest'], closeTo(180.0, 0.01));

      final rev = TaxCalculatorService.reverseGst(
        inclusiveTotal: 11800.0,
        gstPercent: 18.0,
      );
      expect(rev['base'], closeTo(10000.0, 0.01));
      expect(rev['cgst'], closeTo(900.0, 0.01));
      expect(rev['sgst'], closeTo(900.0, 0.01));

      final itr = TaxCalculatorService.computeItrInterestAndFee(
        assessedTax: 120000.0,
        tdsTcsCredit: 20000.0,
        advanceTaxPaid: 50000.0,
        monthsDelay234A: 2,
        monthsDelay234B: 4,
        grossTotalIncome: 900000.0,
      );
      // Shortfall = 100k - 50k = 50k; 234A = 1,000; 234B = 2,000; 234F = 5,000
      expect(itr['interest234A'], closeTo(1000.0, 0.01));
      expect(itr['interest234B'], closeTo(2000.0, 0.01));
      expect(itr['lateFee234F'], closeTo(5000.0, 0.01));
    });

    test('Balance Confirmation PDF & Tax Comparison PDF generate valid PDF bytes', () async {
      SharedPreferences.setMockInitialValues({'business_name': 'PS TAX TEST'});
      final taxPdf = await TaxCalculatorService.buildTaxComparisonPdf(
        clientName: 'Siva Enterprises',
        financialYear: 'FY 2026-27',
        result: TaxCalculatorService.compareIncomeTax(grossIncome: 1800000.0),
      );
      expect(ascii.decode(taxPdf.sublist(0, 4)), '%PDF');

      final confPdf = await BalanceConfirmationPdfService.generateConfirmationPdf(
        ledgerData: {
          'customer': {
            'name': 'Raja Traders',
            'gstin': '33ABCDE1234F1Z5',
            'pan': 'ABCDE1234F',
          },
          'totalInvoiced': 50000.0,
          'totalCreditNotes': 2000.0,
          'totalPaid': 40000.0,
          'totalTds': 3000.0,
          'netBalance': 5000.0,
        },
        fyLabel: 'FY 2026-27',
      );
      expect(ascii.decode(confPdf.sublist(0, 4)), '%PDF');
    });

    test('Statutory Calendar returns key quarterly dates & Dark Theme persists', () async {
      final sepEvents = StatutoryCalendarService.getMonthlyStatutoryDates(2026, 9);
      expect(sepEvents.any((e) => e.title.contains('Tax Audit') && e.dayOfMonth == 30), isTrue);
      expect(sepEvents.any((e) => e.title.contains('Advance Tax Q2') && e.dayOfMonth == 15), isTrue);

      SharedPreferences.setMockInitialValues({});
      await AppTheme.setThemeMode(ThemeMode.dark);
      expect(AppTheme.themeModeNotifier.value, ThemeMode.dark);
      await AppTheme.loadSavedThemeMode();
      expect(AppTheme.themeModeNotifier.value, ThemeMode.dark);
      expect(AppTheme.darkTheme().brightness, Brightness.dark);
    });
  });
}
