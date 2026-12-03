import '../services/gst_lookup_service.dart';

class AppValidators {
  static final RegExp _panRegex = RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$');
  static final RegExp _ifscRegex = RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$');
  static final RegExp _emailRegex = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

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
    return _emailRegex.hasMatch(value.trim());
  }

  static bool isValidPhone(String value) {
    final digits = value.replaceAll(RegExp(r'\D'), '');
    return digits.length >= 10 && digits.length <= 13;
  }
}
