import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ps_tax_accounts/services/invoice_pdf_service.dart';
import 'package:ps_tax_accounts/services/tax_report_pdf_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('formatIndianNumber formats numbers in Indian lakh/crore format', () {
    expect(InvoicePdfService.formatIndianNumber(354000.0), '3,54,000.00');
    expect(InvoicePdfService.formatIndianNumber(125000.0), '1,25,000.00');
    expect(InvoicePdfService.formatIndianNumber(27000.0), '27,000.00');
    expect(InvoicePdfService.formatIndianNumber(3500.0), '3,500.00');
    expect(InvoicePdfService.formatIndianNumber(50000.0), '50,000.00');
    expect(InvoicePdfService.formatIndianNumber(0.0), '0.00');
  });

  test('amountToWords converts numbers to Indian English words', () {
    expect(
      InvoicePdfService.amountToWords(354000),
      'Three Lakh Fifty-Four Thousand',
    );
    expect(
      InvoicePdfService.amountToWords(125000),
      'One Lakh Twenty-Five Thousand',
    );
    expect(
      InvoicePdfService.amountToWords(300000),
      'Three Lakh',
    );
  });

  test('TaxReportPdfService generates valid invoice-styled PDF bytes', () async {
    SharedPreferences.setMockInitialValues({
      'business_name': 'PS TAX CONSULTANCY',
      'owner_name': 'Tax Consultant',
      'business_mobile': '9876543210',
      'business_gstin': '33ABCDE1234F1Z5',
    });

    final bytes = await TaxReportPdfService.createReportPdf(
      const TaxReportDocumentData(
        reportTitle: 'GSTR-1 Outward Supplies',
        periodLabel: 'December 2026',
        financialYear: 'FY 2026-27',
        reportReference: 'RPT-20261204',
        headers: ['GSTIN', 'Client', 'Inv No.', 'Date', 'Taxable', 'Tax', 'Total'],
        rows: [
          ['33AAAAA0000A1Z5', 'Arun Traders', 'INV-001', '04-12-2026', 'Rs. 1,000.00', 'Rs. 180.00', 'Rs. 1,180.00'],
        ],
        rightAlignedColumns: {4, 5, 6},
        kpis: [
          TaxReportKpi(label: 'Total Invoices', value: '1 Bills'),
          TaxReportKpi(label: 'Taxable Value', value: 'Rs. 1,000.00'),
          TaxReportKpi(label: 'Total GST', value: 'Rs. 180.00'),
          TaxReportKpi(label: 'Gross Billing', value: 'Rs. 1,180.00'),
        ],
        taxBreakdown: TaxBreakdownSummary(
          taxableValue: 1000.0,
          cgst: 90.0,
          sgst: 90.0,
          igst: 0.0,
          b2bCount: 1,
          b2cCount: 0,
        ),
        grandTotalLabel: 'Report Total',
        grandTotalAmount: 1180.0,
        landscape: true,
      ),
    );

    expect(bytes.length, greaterThan(1500));
    expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
  });

  test('InvoicePdfService generates valid PDFs across all 4 themes and thermal widths', () async {
    SharedPreferences.setMockInitialValues({
      'business_name': 'PS TAX CONSULTANCY',
      'owner_name': 'Tax Consultant',
      'business_mobile': '9876543210',
      'business_gstin': '33ABCDE1234F1Z5',
      'bank_upi': 'pstax@sbi',
    });

    final sampleInvoice = <String, dynamic>{
      'invoice_number': 'INV-2026-101',
      'invoice_date': '2026-12-07',
      'doc_type': 'INVOICE',
      'gst_type': 'LOCAL',
      'gst_percent': 18.0,
      'subtotal': 2000.0,
      'cgst': 180.0,
      'sgst': 180.0,
      'igst': 0.0,
      'total': 2360.0,
      'paid_amount': 0.0,
      'payment_status': 'PENDING',
      'items': [
        {
          'service': 'GST Filing Service',
          'sac_code': '998233',
          'quantity': 1.0,
          'unit': '1 Month',
          'rate': 2000.0,
          'subtotal': 2000.0,
        },
      ],
    };

    final sampleCustomer = <String, dynamic>{
      'business_name': 'Sri Murugan Traders',
      'name': 'Arun Kumar',
      'mobile': '9876543210',
      'gstin': '33AABCU9603R1ZM',
    };

    for (final theme in InvoicePdfTheme.values) {
      final bytes = await InvoicePdfService.createPdf(
        sampleInvoice,
        sampleCustomer,
        themeOverride: theme,
        accentColorOverride: 0xFF1D4ED8,
      );
      expect(bytes.length, greaterThan(1500), reason: 'Theme ${theme.id} failed');
      expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
    }

    final thermal80 = await InvoicePdfService.createThermalReceiptPdf(
      sampleInvoice,
      sampleCustomer,
      width58mm: false,
    );
    expect(latin1.decode(thermal80.sublist(0, 5)), '%PDF-');

    final thermal58 = await InvoicePdfService.createThermalReceiptPdf(
      sampleInvoice,
      sampleCustomer,
      width58mm: true,
    );
    expect(latin1.decode(thermal58.sublist(0, 5)), '%PDF-');
  });
}

