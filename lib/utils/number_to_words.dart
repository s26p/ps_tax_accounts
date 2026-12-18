class NumberToWords {
  static String convert(int number) {
    return _convertBig(BigInt.from(number));
  }

  static String _convertBig(BigInt number) {
    if (number == BigInt.zero) {
      return 'Zero';
    }

    if (number.isNegative) {
      return 'Minus ${_convertBig(-number)}';
    }

    final parts = <String>[];
    final crore = BigInt.from(10000000);
    final lakh = BigInt.from(100000);
    final thousand = BigInt.from(1000);
    final hundred = BigInt.from(100);

    if (number >= crore) {
      parts.add('${_convertBig(number ~/ crore)} Crore');
      number %= crore;
    }

    if (number >= lakh) {
      parts.add('${_convertBig(number ~/ lakh)} Lakh');
      number %= lakh;
    }

    if (number >= thousand) {
      parts.add('${_convertBig(number ~/ thousand)} Thousand');
      number %= thousand;
    }

    if (number >= hundred) {
      parts.add('${_convertBig(number ~/ hundred)} Hundred');
      number %= hundred;
    }

    if (number > BigInt.zero) {
      parts.add(_belowHundred(number.toInt()));
    }

    return parts.join(' ');
  }

  static String _belowHundred(int number) {
    const ones = [
      '',
      'One',
      'Two',
      'Three',
      'Four',
      'Five',
      'Six',
      'Seven',
      'Eight',
      'Nine',
      'Ten',
      'Eleven',
      'Twelve',
      'Thirteen',
      'Fourteen',
      'Fifteen',
      'Sixteen',
      'Seventeen',
      'Eighteen',
      'Nineteen',
    ];

    const tens = [
      '',
      '',
      'Twenty',
      'Thirty',
      'Forty',
      'Fifty',
      'Sixty',
      'Seventy',
      'Eighty',
      'Ninety',
    ];

    if (number < 20) {
      return ones[number];
    }

    if (number % 10 == 0) {
      return tens[number ~/ 10];
    }

    return '${tens[number ~/ 10]} ${ones[number % 10]}';
  }

  static String rupees(double amount) {
    if (!amount.isFinite) {
      return 'Rupees Zero Only';
    }
    if (amount < 0) {
      return 'Minus ${rupees(-amount)}';
    }
    // Limit huge out-of-range scientific doubles cleanly instead of int64 overflow.
    if (amount >= 1e14) {
      return 'Rupees ${_convertBig(BigInt.from(amount.truncateToDouble()))} Only';
    }
    final totalPaise = (amount * 100 + 1e-9).round();
    final rupeesVal = totalPaise ~/ 100;
    final paise = totalPaise % 100;

    String result = 'Rupees ${convert(rupeesVal)}';

    if (paise > 0) {
      result += ' and ${convert(paise)} Paise';
    }

    return '$result Only';
  }
}