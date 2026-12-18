class FinancialYear {
  static const String allTime = 'All Time';

  /// Returns the Indian Financial Year string for a given date (e.g. "FY 2025-26").
  /// Indian Financial Year runs from April 1 to March 31.
  static String forDate(DateTime date) {
    final int startYear;
    final int endYear;

    if (date.month >= 4) {
      startYear = date.year;
      endYear = date.year + 1;
    } else {
      startYear = date.year - 1;
      endYear = date.year;
    }

    final endSuffix = (endYear % 100).toString().padLeft(2, '0');
    return 'FY $startYear-$endSuffix';
  }

  /// Returns current Indian Financial Year (e.g. "FY 2025-26" or "FY 2026-27").
  static String get current {
    return forDate(DateTime.now());
  }

  /// Returns a curated list of financial years for pickers/dropdowns.
  static List<String> get options {
    final now = DateTime.now();
    final currentStartYear = now.month >= 4 ? now.year : now.year - 1;

    final list = <String>[allTime];
    for (int y = currentStartYear + 1; y >= currentStartYear - 4; y--) {
      final endSuffix = ((y + 1) % 100).toString().padLeft(2, '0');
      list.add('FY $y-$endSuffix');
    }
    return list;
  }

  /// Returns the [DateTime] range for a given FY label (e.g. "FY 2025-26").
  /// Returns null if 'All Time'.
  static DateTimeRange? getRange(String fyLabel) {
    if (fyLabel == allTime || !fyLabel.startsWith('FY ')) {
      return null;
    }

    try {
      final parts = fyLabel.replaceFirst('FY ', '').split('-');
      if (parts.length != 2) return null;

      final startYear = int.parse(parts[0].trim());
      final endSuffix = int.tryParse(parts[1].trim());
      final expected2Digit = (startYear + 1) % 100;
      if (endSuffix == null ||
          (endSuffix != expected2Digit && endSuffix != startYear + 1)) {
        return null;
      }
      // Start: April 1, 00:00:00
      final start = DateTime(startYear, 4, 1, 0, 0, 0);
      // End: March 31 of next year, 23:59:59.999999
      final end = DateTime(startYear + 1, 3, 31, 23, 59, 59, 999, 999);
      return DateTimeRange(start: start, end: end);
    } catch (_) {
      return null;
    }
  }

  /// Checks if a date falls within the selected FY.
  static bool matches(dynamic dateValue, String fyLabel) {
    if (fyLabel == allTime) return true;
    final range = getRange(fyLabel);
    if (range == null) return false;
    final parsed = parseDate(dateValue);
    if (parsed == null) return false;

    final nextFyStart = DateTime(range.start.year + 1, 4, 1);
    return !parsed.isBefore(range.start) && parsed.isBefore(nextFyStart);
  }

  /// Safe date parser supporting ISO strings and DD-MM-YYYY / YYYY-MM-DD.
  static DateTime? parseDate(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) {
      return value.isUtc ? value.toLocal() : value;
    }

    final text = value.toString().trim();
    if (text.isEmpty) return null;

    final ymdMatch = RegExp(
      r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?:$|[T\s]\d{1,2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?$)',
      caseSensitive: false,
    ).firstMatch(text);
    if (ymdMatch != null) {
      final y = int.tryParse(ymdMatch.group(1)!);
      final m = int.tryParse(ymdMatch.group(2)!);
      final d = int.tryParse(ymdMatch.group(3)!);
      if (y == null ||
          m == null ||
          d == null ||
          y < 1900 ||
          y > 9999 ||
          m < 1 ||
          m > 12 ||
          d < 1 ||
          d > 31) {
        return null;
      }
      final strictDate = DateTime(y, m, d);
      if (strictDate.year != y ||
          strictDate.month != m ||
          strictDate.day != d) {
        return null;
      }
      if (!text.contains(RegExp(r'[T\s]'))) {
        return strictDate;
      }
      final parsed = DateTime.tryParse(text.replaceAll('/', '-'));
      if (parsed == null) return strictDate;
      return parsed.isUtc ? parsed.toLocal() : parsed;
    }

    final dmyMatch = RegExp(
      r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})(?:$|[T\s]\d{1,2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?$)',
      caseSensitive: false,
    ).firstMatch(text);
    if (dmyMatch != null) {
      final d = int.tryParse(dmyMatch.group(1)!);
      final m = int.tryParse(dmyMatch.group(2)!);
      final y = int.tryParse(dmyMatch.group(3)!);
      if (d == null ||
          m == null ||
          y == null ||
          y < 1900 ||
          y > 9999 ||
          m < 1 ||
          m > 12 ||
          d < 1 ||
          d > 31) {
        return null;
      }
      final dt = DateTime(y, m, d);
      if (dt.year != y || dt.month != m || dt.day != d) return null;
      return dt;
    }

    final parsed = DateTime.tryParse(text);
    if (parsed == null) return null;
    if (parsed.year < 1900 || parsed.year > 9999) return null;
    return parsed.isUtc ? parsed.toLocal() : parsed;
  }
}

class DateTimeRange {
  final DateTime start;
  final DateTime end;
  const DateTimeRange({required this.start, required this.end});
}

