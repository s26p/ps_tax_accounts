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
      // Start: April 1, 00:00:00
      final start = DateTime(startYear, 4, 1, 0, 0, 0);
      // End: March 31 of next year, 23:59:59
      final end = DateTime(startYear + 1, 3, 31, 23, 59, 59, 999);
      return DateTimeRange(start: start, end: end);
    } catch (_) {
      return null;
    }
  }

  /// Checks if a date falls within the selected FY.
  static bool matches(dynamic dateValue, String fyLabel) {
    if (fyLabel == allTime) return true;
    final parsed = parseDate(dateValue);
    if (parsed == null) return false;

    final range = getRange(fyLabel);
    if (range == null) return true;

    return !parsed.isBefore(range.start) && !parsed.isAfter(range.end);
  }

  /// Safe date parser supporting ISO strings and DD-MM-YYYY / YYYY-MM-DD.
  static DateTime? parseDate(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value;

    final text = value.toString().trim();
    if (text.isEmpty) return null;

    final parsed = DateTime.tryParse(text);
    if (parsed != null) return parsed;

    final parts = text.split(RegExp(r'[-/]'));
    if (parts.length == 3) {
      try {
        if (parts[0].length == 4) {
          return DateTime(
            int.parse(parts[0]),
            int.parse(parts[1]),
            int.parse(parts[2]),
          );
        }
        return DateTime(
          int.parse(parts[2]),
          int.parse(parts[1]),
          int.parse(parts[0]),
        );
      } catch (_) {
        return null;
      }
    }

    return null;
  }
}

class DateTimeRange {
  final DateTime start;
  final DateTime end;
  const DateTimeRange({required this.start, required this.end});
}

