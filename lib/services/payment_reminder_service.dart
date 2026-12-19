import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../utils/app_strings.dart';
import '../utils/financial_year.dart';
import '../widgets/app_lock_gate.dart';

class PaymentReminderService {
  static String _firstNonEmptyPref(
    SharedPreferences prefs,
    List<String> keys, {
    String fallback = '',
  }) {
    for (final k in keys) {
      final v = (prefs.getString(k) ?? '').trim();
      if (v.isNotEmpty && v.toLowerCase() != 'null') return v;
    }
    return fallback;
  }

  static Future<String> _shareSubject() async {
    final prefs = await SharedPreferences.getInstance();
    final biz = _firstNonEmptyPref(prefs, ['business_name'], fallback: 'PS Tax Consultancy');
    return 'Payment Reminder - $biz';
  }

  static Future<bool> _shareFallback(String message) async {
    try {
      final subject = await _shareSubject();
      final result = await AppLockGate.runWithoutLock(
        () => SharePlus.instance.share(
          ShareParams(text: message, subject: subject),
        ),
      );
      return result.status != ShareResultStatus.dismissed &&
          result.status != ShareResultStatus.unavailable;
    } catch (_) {
      return false;
    }
  }
  /// Builds the complete payment reminder text including office bank details and UPI ID.
  static Future<String> buildReminderMessage({
    required Map<String, dynamic> customer,
    required double pendingAmount,
    String? invoiceNumber,
    String? invoiceDate,
    bool? useTamil,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final isTamil = useTamil ?? AppStrings.isTamil;

    final businessName = _firstNonEmptyPref(
      prefs,
      ['business_name'],
      fallback: 'PS TAX CONSULTANCY',
    );
    final businessPhone = _firstNonEmptyPref(
      prefs,
      ['business_phone', 'business_mobile', 'business_whatsapp'],
      fallback: '7339533148 / 7010309360',
    );
    final businessEmail = _firstNonEmptyPref(
      prefs,
      ['business_email', 'email'],
      fallback: 'pskumarconsultant@gmail.com',
    );

    // Bank Details
    final bankName = _firstNonEmptyPref(prefs, ['bank_name']);
    final bankHolder = _firstNonEmptyPref(
      prefs,
      ['bank_account_holder'],
      fallback: businessName,
    );
    final bankAcc = _firstNonEmptyPref(
      prefs,
      ['bank_account_number', 'account_number'],
    );
    final bankIfsc = _firstNonEmptyPref(prefs, ['bank_ifsc', 'ifsc_code']);
    final bankBranch = _firstNonEmptyPref(prefs, ['bank_branch', 'branch']);
    final upiId = _firstNonEmptyPref(prefs, ['bank_upi', 'upi_id']);

    final name = (customer['name'] ?? customer['customer_name'] ?? 'Sir/Madam')
        .toString();
    final business = (customer['business_name'] ?? '').toString().trim();
    final safePending = pendingAmount < 0 ? 0.0 : pendingAmount;
    final amountFormatted = '₹${safePending.toStringAsFixed(2)}';
    String formattedDate = '';
    if (invoiceDate != null && invoiceDate.trim().isNotEmpty) {
      final parsed = FinancialYear.parseDate(invoiceDate);
      if (parsed != null) {
        formattedDate =
            '${parsed.day.toString().padLeft(2, '0')}-${parsed.month.toString().padLeft(2, '0')}-${parsed.year}';
      } else {
        formattedDate = invoiceDate.trim();
      }
    }

    final buffer = StringBuffer();
    if (isTamil) {
      buffer.writeln('வணக்கம் $name${business.isNotEmpty ? ' ($business)' : ''},');
      buffer.writeln();
      buffer.writeln('$businessName சார்பாக இனிய வாழ்த்துகள்!');
      buffer.writeln();
      if (invoiceNumber != null && invoiceNumber.isNotEmpty) {
        buffer.writeln(
          'பில் எண் #$invoiceNumber${formattedDate.isNotEmpty ? ' ($formattedDate)' : ''} க்கான நிலுவைத் தொகை *$amountFormatted* செலுத்த வேண்டியதை நினைவூட்டுகிறோம்.',
        );
      } else {
        buffer.writeln(
          'உங்களது நிலுவைத் தொகை *$amountFormatted* விரைவில் செலுத்தும்படி அன்புடன் கேட்டுக்கொள்கிறோம்.',
        );
      }

      final hasBankSection =
          bankAcc.isNotEmpty || bankName.isNotEmpty || bankIfsc.isNotEmpty;
      if (hasBankSection || upiId.isNotEmpty) {
        buffer.writeln();
        buffer.writeln('கீழ்க்காணும் வங்கி அல்லது UPI மூலம் தொகையைச் செலுத்தலாம்:');
        buffer.writeln();
      }
      if (hasBankSection) {
        buffer.writeln('🏦 வங்கி விவரங்கள்:');
        if (bankHolder.isNotEmpty) buffer.writeln('• பெயர்: $bankHolder');
        if (bankName.isNotEmpty) buffer.writeln('• வங்கி: $bankName');
        if (bankAcc.isNotEmpty) buffer.writeln('• கணக்கு எண்: $bankAcc');
        if (bankIfsc.isNotEmpty) buffer.writeln('• IFSC: $bankIfsc');
        if (bankBranch.isNotEmpty) buffer.writeln('• கிளை: $bankBranch');
        buffer.writeln();
      }
      if (upiId.isNotEmpty) {
        buffer.writeln('📲 UPI PAYMENT:');
        buffer.writeln('• UPI ID: $upiId');
        buffer.writeln();
      }
      final contactParts = [
        if (businessPhone.isNotEmpty) businessPhone,
        if (businessEmail.isNotEmpty) businessEmail,
      ];
      if (contactParts.isNotEmpty) {
        buffer.writeln('தொடர்புக்கு: ${contactParts.join(' / ')}');
        buffer.writeln();
      }
      buffer.writeln('மிக்க நன்றி!');
      buffer.writeln(businessName);
      return buffer.toString().trim();
    }

    buffer.writeln('Dear $name${business.isNotEmpty ? ' ($business)' : ''},');
    buffer.writeln();
    buffer.writeln('Greetings from $businessName!');
    buffer.writeln();

    if (invoiceNumber != null && invoiceNumber.isNotEmpty) {
      buffer.writeln(
        'This is a gentle reminder that payment for Tax Invoice #$invoiceNumber${formattedDate.isNotEmpty ? ' dated $formattedDate' : ''} for the amount of $amountFormatted is due for payment.',
      );
    } else {
      buffer.writeln(
        'This is a gentle reminder that your outstanding balance amount of $amountFormatted is due for payment.',
      );
    }

    final hasBankSection =
        bankAcc.isNotEmpty || bankName.isNotEmpty || bankIfsc.isNotEmpty;
    if (hasBankSection || upiId.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('Kindly arrange to clear the dues via UPI or Bank Transfer:');
      buffer.writeln();
    }

    // Bank section
    if (hasBankSection) {
      buffer.writeln('🏦 BANK ACCOUNT DETAILS:');
      if (bankHolder.isNotEmpty) buffer.writeln('• Account Name: $bankHolder');
      if (bankName.isNotEmpty) buffer.writeln('• Bank: $bankName');
      if (bankAcc.isNotEmpty) buffer.writeln('• Account No: $bankAcc');
      if (bankIfsc.isNotEmpty) buffer.writeln('• IFSC Code: $bankIfsc');
      if (bankBranch.isNotEmpty) buffer.writeln('• Branch: $bankBranch');
      buffer.writeln();
    }

    // UPI section
    if (upiId.isNotEmpty) {
      buffer.writeln('📲 UPI PAYMENT:');
      buffer.writeln('• UPI ID: $upiId');
      buffer.writeln();
    }

    final contactParts = [
      if (businessPhone.isNotEmpty) businessPhone,
      if (businessEmail.isNotEmpty) businessEmail,
    ];
    if (contactParts.isNotEmpty) {
      buffer.writeln(
        'For any queries regarding your statement, please feel free to reach out to us at ${contactParts.join(' or ')}.',
      );
      buffer.writeln();
    }
    buffer.writeln('Thank you for your valued association!');
    buffer.writeln(businessName);

    return buffer.toString().trim();
  }

  /// Formats phone number for WhatsApp with India (+91) country code.
  static String formatPhoneForWhatsApp(String rawPhone) {
    final segments = rawPhone.split(RegExp(r'[/,;|]'));
    String digits = '';
    for (final seg in segments) {
      final d = seg.replaceAll(RegExp(r'\D'), '');
      if (d.length >= 7) {
        digits = d;
        break;
      }
      if (digits.isEmpty && d.isNotEmpty) {
        digits = d;
      }
    }
    if (digits.isEmpty) return '';

    // If 10 digits Indian mobile, prefix with 91
    if (digits.length == 10) {
      return '91$digits';
    }

    // If starts with 0 and 11 digits, strip leading 0 and prefix with 91
    if (digits.length == 11 && digits.startsWith('0')) {
      return '91${digits.substring(1)}';
    }

    return digits;
  }

  /// Formats phone number for SMS.
  static String formatPhoneForSms(String rawPhone) {
    final primary = rawPhone.split(RegExp(r'[/,;|]')).first.trim();
    if (primary.startsWith('+')) {
      return '+${primary.substring(1).replaceAll(RegExp(r'\D'), '')}';
    }
    return primary.replaceAll(RegExp(r'\D'), '');
  }

  /// Sends reminder directly via WhatsApp.
  static Future<bool> sendWhatsApp({
    required String rawPhone,
    required String message,
  }) async {
    final formattedPhone = formatPhoneForWhatsApp(rawPhone);
    final encodedText = Uri.encodeComponent(message);

    final bool tryNativeScheme =
        !kIsWeb && (Platform.isAndroid || Platform.isIOS);

    // Try direct WhatsApp app scheme on mobile, and web link directly on desktop
    final List<Uri> urisToTry = [];

    if (formattedPhone.isNotEmpty) {
      if (tryNativeScheme) {
        urisToTry.add(
          Uri.parse('whatsapp://send?phone=$formattedPhone&text=$encodedText'),
        );
      }
      urisToTry.add(
        Uri.parse('https://wa.me/$formattedPhone?text=$encodedText'),
      );
    } else {
      if (tryNativeScheme) {
        urisToTry.add(
          Uri.parse('whatsapp://send?text=$encodedText'),
        );
      }
      urisToTry.add(
        Uri.parse('https://api.whatsapp.com/send?text=$encodedText'),
      );
    }

    for (final uri in urisToTry) {
      try {
        final launched = await AppLockGate.runWithoutLock(() async {
          if (await canLaunchUrl(uri)) {
            return await launchUrl(
              uri,
              mode: LaunchMode.externalApplication,
            );
          }
          return false;
        });
        if (launched) return true;
      } catch (_) {
        // Try next URI
      }
    }

    // Fallback: system share sheet
    return _shareFallback(message);
  }

  static String buildDscRenewalMessage({
    required String clientName,
    required String expiryDate,
    int daysRemaining = 0,
    bool isExpired = false,
    bool useTamil = false,
    String businessName = 'PS TAX CONSULTANCY',
  }) {
    if (useTamil) {
      final statusText = isExpired
          ? '*$expiryDate* அன்று காலாவதியாகிவிட்டது'
          : 'இன்னும் *$daysRemaining நாட்களில் ($expiryDate)* காலாவதியாகிறது';
      return 'வணக்கம் $clientName,\n\n'
          'உங்களது *Digital Signature Certificate (DSC)* $statusText.\n'
          'GST, Income Tax & ROC தாக்கல்களில் தாமதமின்றி இருக்க, தயவுசெய்து புதிய DSC புதுப்பித்தலுக்கு:\n'
          '1️⃣ PAN & Aadhaar நகல்\n'
          '2️⃣ சிறிய Video KYC சரிபார்ப்பு\n'
          'ஆகியவற்றிற்கு எங்களைத் தொடர்பு கொள்ளவும்.\n\n'
          'நன்றி,\n$businessName';
    }
    final statusText = isExpired
        ? 'expired on *$expiryDate*'
        : 'expiring in *$daysRemaining days ($expiryDate)*';
    return 'Dear $clientName,\n\n'
        'Gentle reminder from *$businessName*: Your Digital Signature Certificate (DSC) is $statusText.\n'
        'To avoid interruption in GST, Income Tax & MCA/ROC filings, kindly initiate renewal.\n'
        'Required: PAN, Aadhaar copy & 2-min Video KYC.\n\n'
        'Thank you!';
  }

  static String buildComplianceDocsRequestMessage({
    required String clientName,
    required String filingType,
    required String periodLabel,
    required String dueDate,
    bool useTamil = false,
    String businessName = 'PS TAX CONSULTANCY',
  }) {
    final upper = filingType.toUpperCase();
    final checklist = upper.contains('GSTR')
        ? (useTamil
            ? '• விற்பனை பில்கள் (Sales Invoices)\n• கொள்முதல் பில்கள் (Purchase Bills / ITC)\n• வங்கி அறிக்கை (Bank Statement)'
            : '• Sales Invoices / Credit Notes\n• Purchase Bills for Input Tax Credit\n• Monthly Bank Statement')
        : upper.contains('TDS')
            ? (useTamil
                ? '• TDS சலான்கள் & கழிவு விவரம் (Challan & PAN list)'
                : '• Challan Details & Party-wise Deductee PAN List')
            : (useTamil
                ? '• படிவம் 16 / வங்கி அறிக்கை / முதலீட்டு ஆதாரங்கள்'
                : '• Bank Statements, AIS/26AS & Form 16 / Investment Proofs');
    if (useTamil) {
      return 'வணக்கம் $clientName,\n\n'
          '*$periodLabel* காலத்திற்கான *$filingType* தாக்கல் செய்ய கடைசி தேதி *$dueDate* ஆகும்.\n'
          'தயவுசெய்து கீழ்க்காணும் ஆவணங்களை அனுப்பி வைக்கவும்:\n$checklist\n\n'
          'நன்றி,\n$businessName';
    }
    return 'Dear $clientName,\n\n'
        'Reminder from *$businessName*: Your *$filingType* filing for *$periodLabel* is due on *$dueDate*.\n'
        'Kindly share the following documents at the earliest:\n$checklist\n\n'
        'Thank you!';
  }

  /// Sends reminder directly via SMS.
  static Future<bool> sendSms({
    required String rawPhone,
    required String message,
  }) async {
    final phone = formatPhoneForSms(rawPhone);

    try {
      // Keep unencoded phone digits/+ in sms: opaque URI while encoding body with %20
      final encodedBody = Uri.encodeComponent(message);
      final Uri smsUri = Uri.parse('sms:$phone?body=$encodedBody');

      final launched = await AppLockGate.runWithoutLock(() async {
        if (await canLaunchUrl(smsUri)) {
          return await launchUrl(
            smsUri,
            mode: LaunchMode.externalApplication,
          );
        }
        return false;
      });
      if (launched) return true;
    } catch (_) {
      // Fallback
    }

    // Fallback to native share
    return _shareFallback(message);
  }

  /// Opens the interactive Reminder Sheet allowing staff to choose WhatsApp, SMS, or Share.
  static Future<void> showReminderSheet(
    BuildContext context, {
    required Map<String, dynamic> customer,
    required double pendingAmount,
    String? invoiceNumber,
    String? invoiceDate,
  }) async {
    final name = (customer['name'] ?? customer['customer_name'] ?? 'Customer')
        .toString();
    final mobile = (customer['mobile'] ?? customer['phone'] ?? '').toString();

    final message = await buildReminderMessage(
      customer: customer,
      pendingAmount: pendingAmount,
      invoiceNumber: invoiceNumber,
      invoiceDate: invoiceDate,
    );

    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFB91C1C).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.notifications_active_rounded,
                            color: Color(0xFFB91C1C),
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Payment Reminder',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            Text(
                              name,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),

                const SizedBox(height: 14),

                // Amount Highlight Card
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Outstanding Balance',
                            style: TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                          Text(
                            '₹${pendingAmount.toStringAsFixed(2)}',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFFB91C1C),
                            ),
                          ),
                        ],
                      ),
                      if (mobile.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.grey.shade300),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.phone, size: 14, color: Colors.grey),
                              const SizedBox(width: 4),
                              Text(
                                mobile,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),

                const SizedBox(height: 14),

                // Message Preview
                const Text(
                  'Message Preview (with Office Bank & UPI Details):',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF444444),
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(maxHeight: 180),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: SingleChildScrollView(
                    child: Text(
                      message,
                      style: const TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color: Color(0xFF222222),
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 18),

                // Delivery Options (WhatsApp, SMS, Copy)
                Row(
                  children: [
                    // WhatsApp Button
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF25D366),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          elevation: 1,
                        ),
                        icon: const Icon(Icons.chat_bubble_rounded, size: 18),
                        label: const Text(
                          'WhatsApp',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        onPressed: () async {
                          Navigator.pop(ctx);
                          final ok = await sendWhatsApp(
                            rawPhone: mobile,
                            message: message,
                          );
                          if (!ok) {
                            messenger?.showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Could not open WhatsApp or share sheet.',
                                ),
                              ),
                            );
                          }
                        },
                      ),
                    ),

                    const SizedBox(width: 10),

                    // SMS Button
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0288D1),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          elevation: 1,
                        ),
                        icon: const Icon(Icons.sms_rounded, size: 18),
                        label: const Text(
                          'SMS',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        onPressed: () async {
                          Navigator.pop(ctx);
                          final ok = await sendSms(
                            rawPhone: mobile,
                            message: message,
                          );
                          if (!ok) {
                            messenger?.showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Could not open SMS app or share sheet.',
                                ),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 10),

                // Secondary Row: Share / Copy
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: const Icon(Icons.share_rounded, size: 16),
                        label: const Text('Share Other Apps'),
                        onPressed: () async {
                          Navigator.pop(ctx);
                          final ok = await _shareFallback(message);
                          if (!ok) {
                            messenger?.showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Could not open share sheet on this device.',
                                ),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          vertical: 12,
                          horizontal: 14,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Copy'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: message));
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Reminder message copied to clipboard!'),
                              backgroundColor: Colors.green,
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

