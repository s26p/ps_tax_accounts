import 'package:flutter_test/flutter_test.dart';
import 'package:ps_tax_accounts/services/invoice_pdf_service.dart';
import 'package:ps_tax_accounts/utils/financial_year.dart';
import 'package:ps_tax_accounts/utils/validators.dart';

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
}
