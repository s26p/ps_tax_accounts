import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ps_tax_accounts/database/database_helper.dart';
import 'package:ps_tax_accounts/services/invoice_pdf_service.dart';
import 'package:ps_tax_accounts/services/itr_computation_service.dart';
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
    final dir = await Directory.systemTemp.createTemp('pstc_wave4_test_');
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

  group('DB v17 Wave-4 Tables, Sync & Cascade Cleanup', () {
    test('Service jobs, enquiries, licenses, govt fees & physical docs persist, queue & wipe cleanly', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;
      final sqlDb = await db.database;

      final custId = await db.insertCustomer({
        'name': 'Cholan Hardware',
        'mobile': '9842255555',
        'gstin': '33AAACC5555F1Z1',
        'gst_scheme': 'COMPOSITION_CMP08',
      });
      final cust = await db.getCustomerById(custId);
      expect(cust?['gst_scheme'], 'COMPOSITION_CMP08');

      final jobId = await db.saveServiceJob({
        'customer_id': custId,
        'client_name': 'Cholan Hardware',
        'job_type': 'FSSAI',
        'job_title': 'FSSAI State Reg',
        'status': 'ARN_GENERATED',
        'arn_reference': 'FS-2026-9988',
        'fee_quoted': 2000.0,
        'govt_fee': 100.0,
      });
      expect(jobId, greaterThan(0));

      final enqId = await db.saveClientEnquiry({
        'prospect_name': 'Senthil Enterprises',
        'mobile': '9842266666',
        'service_needed': 'New GST Reg',
        'quoted_fee': 1500.0,
        'status': 'QUOTED',
      });
      expect(enqId, greaterThan(0));

      final expSoon = DateTime.now()
          .add(const Duration(days: 20))
          .toIso8601String()
          .split('T')
          .first;
      final licId = await db.saveClientLicense({
        'customer_id': custId,
        'license_type': 'TRADE_LICENSE',
        'license_number': 'TL-CHN-009',
        'expiry_date': expSoon,
        'renewal_fee': 1200.0,
      });
      expect(licId, greaterThan(0));

      final gfId = await db.saveGovtFeeEntry({
        'customer_id': custId,
        'fee_date': '2026-12-20',
        'fee_type': 'GST_CHALLAN',
        'description': 'GST Late Fee Challan',
        'paid_by_office': 5000.0,
        'recovered_from_client': 2000.0,
      });
      expect(gfId, greaterThan(0));

      final docId = await db.savePhysicalDocument({
        'customer_id': custId,
        'doc_item': 'SBI Current A/c Passbook & Cheque',
        'doc_category': 'PASSBOOK_CHEQUES',
        'rack_location': 'Rack B2',
        'received_date': '2026-12-20',
      });
      expect(docId, greaterThan(0));

      final bd = await db.getPendingBreakdownByEntity();
      expect(bd['service_jobs'], 1);
      expect(bd['client_enquiries'], 1);
      expect(bd['client_licenses'], 1);
      expect(bd['govt_fee_entries'], 1);
      expect(bd['physical_documents'], 1);

      // Verify expiring licenses, govt fee net balance & digest snapshot
      final expList = await db.getExpiringClientLicenses(daysThreshold: 30);
      expect(expList.length, 1);

      final gfSummary = await db.getGovtFeeBalanceSummary(customerId: custId);
      expect(gfSummary['netRecoverable'], closeTo(3000.0, 0.01));

      final snap = await db.getPracticeDigestSnapshot();
      expect(snap['openServiceJobsCount'], 1);
      expect(snap['expiringLicensesCount'], 1);
      expect(snap['pendingEnquiriesCount'], 1);
      expect(snap['docsInOfficeCount'], 1);

      await db.clearLocalBusinessDataForAccountSwitch();
      expect(await sqlDb.query('service_jobs'), isEmpty);
      expect(await sqlDb.query('client_enquiries'), isEmpty);
      expect(await sqlDb.query('client_licenses'), isEmpty);
      expect(await sqlDb.query('govt_fee_entries'), isEmpty);
      expect(await sqlDb.query('physical_documents'), isEmpty);
      expect(await sqlDb.query('sync_queue'), isEmpty);
    });
  });

  group('Pure Agent Govt Fee Rule 33, Jobs Invoice, Leads CRM & Scorecard', () {
    test('convertServiceJobToInvoice keeps Govt Fee tax-exempt in GST & PDFs', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      final jobId = await db.saveServiceJob({
        'client_name': 'Walkin Trader',
        'client_mobile': '9842211223',
        'job_type': 'GST_REG',
        'job_title': 'New GST Registration + Portal Setup',
        'status': 'APPLIED',
        'fee_quoted': 2000.0,
        'govt_fee': 1500.0,
        'assigned_staff': 'Priya TRP',
      });

      final invId = await db.convertServiceJobToInvoice(
        jobId: jobId,
        gstPercent: 18.0,
      );
      expect(invId, greaterThan(0));

      final inv = await db.getInvoiceById(invId);
      expect(inv, isNotNull);
      expect((inv!['subtotal'] as num).toDouble(), closeTo(2000.0, 0.01));
      expect((inv['gst_amount'] as num).toDouble(), closeTo(360.0, 0.01));
      expect((inv['govt_fee_reimbursement'] as num).toDouble(), closeTo(1500.0, 0.01));
      expect((inv['total'] as num).toDouble(), closeTo(3860.0, 0.01));

      final g3b = await db.getGstr3bItcSummary();
      expect((g3b['outwardTaxable'] as num).toDouble(), closeTo(2000.0, 0.01));
      expect((g3b['outwardCgst'] as num).toDouble(), closeTo(180.0, 0.01));
      expect((g3b['outwardSgst'] as num).toDouble(), closeTo(180.0, 0.01));

      final cust = await db.getCustomerById((inv['customer_id'] as num).toInt());
      final a4Pdf = await InvoicePdfService.createPdf(
        inv,
        cust!,
      );
      final thermalPdf = await InvoicePdfService.createThermalReceiptPdf(
        inv,
        cust,
      );
      expect(String.fromCharCodes(a4Pdf.take(4)), '%PDF');
      expect(String.fromCharCodes(thermalPdf.take(4)), '%PDF');
    });

    test('convertEnquiryToCustomer & getStaffPerformanceScorecard work end-to-end', () async {
      await useIsolatedDb();
      final db = DatabaseHelper.instance;

      final enqId = await db.saveClientEnquiry({
        'prospect_name': 'Karpagam Silks',
        'business_name': 'Karpagam Silks',
        'mobile': '9842277777',
        'service_needed': 'ITR + GST Monthly',
        'quoted_fee': 3000.0,
      });

      final c1 = await db.convertEnquiryToCustomer(enqId);
      final c2 = await db.convertEnquiryToCustomer(enqId);
      expect(c1, greaterThan(0));
      expect(c2, c1);

      final leads = await db.getClientEnquiries(statusFilter: 'WON');
      expect(leads.length, 1);

      await db.saveStaffTask({
        'customer_id': c1,
        'title': 'File GSTR-1',
        'assigned_to': 'Arun Kumar',
        'status': 'FILED',
      });
      final scorecard = await db.getStaffPerformanceScorecard();
      final arun = scorecard.firstWhere((e) => e['staffName'] == 'Arun Kumar');
      expect(arun['tasksFiled'], 1);
    });
  });

  group('ITR Computation Service (44AD/44ADA + Adv Tax + PDF)', () {
    test('computes 44ADA 50% presumptive profit, advance tax schedule & generates PDF', () async {
      final summary = ItrComputationService.computeItrSummary(
        clientName: 'Dr. Ramesh Clinic',
        pan: 'ABCDR1234K',
        fyLabel: 'FY 2026-27',
        presumptiveScheme: '44ADA_50',
        presumptiveTurnover: 3000000.0, // 50% = 15,00,000
        otherSources: 50000.0, // GTI = 15,50,000
        tdsPaid: 20000.0,
      );

      expect(summary.businessProfit, closeTo(1500000.0, 0.01));
      expect(summary.grossTotalNew, closeTo(1550000.0, 0.01));
      expect(summary.newTaxWithCess, greaterThan(0.0));
      expect(summary.advanceTaxSchedule.length, 4);
      expect(summary.advanceTaxSchedule.first['pct'], '15%');
      expect(summary.advanceTaxSchedule.last['pct'], '100%');

      final pdf = await ItrComputationService.generateComputationPdf(summary);
      expect(pdf.length, greaterThan(500));
      expect(String.fromCharCodes(pdf.take(4)), '%PDF');
    });
  });
}
