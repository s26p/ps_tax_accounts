import '../services/gst_lookup_service.dart';

class AppValidators {
  static final RegExp _panRegex = RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$');
  static final RegExp _ifscRegex = RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$');
  static final RegExp _emailRegex = RegExp(
    r'^[a-zA-Z0-9._%+\-]+@(?:[a-zA-Z0-9\-]+\.)+[a-zA-Z]{2,}$',
  );
  static final RegExp _upiRegex =
      RegExp(r'^[a-zA-Z0-9.\-_]{2,256}@[a-zA-Z0-9]{2,64}$');
  static final RegExp _allowedPhoneChars = RegExp(r'^[+\d\s\-()]+$');

  static bool isValidGstin(String value) {
    return GstLookupService.isValidGstinFormat(value);
  }

  static bool isValidPan(String value) {
    final clean = value.trim().toUpperCase();
    return _panRegex.hasMatch(clean);
  }

  static bool isValidIfsc(String value) {
    final clean = value.trim().toUpperCase();
    return _ifscRegex.hasMatch(clean);
  }

  static bool isValidEmail(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('.') ||
        trimmed.contains('..')) {
      return false;
    }
    final atIdx = trimmed.indexOf('@');
    if (atIdx <= 0 || trimmed.substring(0, atIdx).endsWith('.')) {
      return false;
    }
    return _emailRegex.hasMatch(trimmed);
  }

  static bool isValidUpi(String value) {
    final clean = value.trim();
    return clean.isNotEmpty && _upiRegex.hasMatch(clean);
  }

  static bool isValidPhone(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || !_allowedPhoneChars.hasMatch(trimmed)) {
      return false;
    }
    var digits = trimmed.replaceAll(RegExp(r'\D'), '');
    if (digits.startsWith('0091') && digits.length == 14) {
      digits = digits.substring(4);
    } else if (digits.startsWith('91') && digits.length == 12) {
      digits = digits.substring(2);
    } else if (digits.startsWith('0') && digits.length == 11) {
      digits = digits.substring(1);
    }
    if (digits.length != 10) return false;
    if (RegExp(r'^0+$').hasMatch(digits)) return false;
    return RegExp(r'^[6-9]\d{9}$').hasMatch(digits) ||
        RegExp(r'^[1-9]\d{9}$').hasMatch(digits);
  }
}
