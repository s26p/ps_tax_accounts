import 'package:flutter_test/flutter_test.dart';
import 'package:ps_tax_accounts/services/invoice_pdf_service.dart';

void main() {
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
}

