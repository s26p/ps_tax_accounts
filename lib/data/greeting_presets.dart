import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'daily_calendar_events.dart';

enum GreetingOccasion {
  diwali,
  pongal,
  birthday,
  newYear,
  tamilNewYear,
  ayudhaPooja,
  nationalDay,
  financialYear,
}

enum PosterFrameStyle {
  festivalPostApp,
  adBanaoWave,
  corporatePro,
  royalGold,
  headerRibbon,
  frostedGlass,
  dualToneCrimson,
  modernMinimalist,
  festiveMandala,
  transparentWatermark,
}

enum PosterAspectMode {
  square1x1,
  portrait4x5,
  story9x16,
}

enum GreetingLanguage {
  english,
  tamil,
  bilingual,
}

enum PosterLayoutMode {
  splitEditorial,
  canvaShowcase,
  fullBleedOverlay,
  framedExecutive,
}

class LocalizedPosterCopy {
  final String title;
  final String subtitle;
  final String message;
  final String highlightPill;

  const LocalizedPosterCopy({
    required this.title,
    required this.subtitle,
    required this.message,
    required this.highlightPill,
  });
}

class BusinessBrandProfile {
  final String businessName;
  final String ownerName;
  final String mobile;
  final String email;
  final String address;
  final String website;
  final String gstin;

  const BusinessBrandProfile({
    this.businessName = 'PS TAX CONSULTANCY',
    this.ownerName = 'Tax & Accounts Consultant',
    this.mobile = '',
    this.email = '',
    this.address = '',
    this.website = '',
    this.gstin = '',
  });

  static Future<BusinessBrandProfile> loadFromPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = (prefs.getString('business_name') ?? '').trim();
      final owner = (prefs.getString('owner_name') ?? '').trim();
      final mob = (prefs.getString('business_mobile') ??
              prefs.getString('business_whatsapp') ??
              prefs.getString('business_phone') ??
              '')
          .trim();
      final email = (prefs.getString('business_email') ?? '').trim();
      final addr = (prefs.getString('business_address') ?? '').trim();
      final web = (prefs.getString('business_website') ?? '').trim();
      final gstin = (prefs.getString('business_gstin') ?? '').trim();

      return BusinessBrandProfile(
        businessName: name.isNotEmpty ? name.toUpperCase() : 'PS TAX CONSULTANCY',
        ownerName: owner.isNotEmpty ? owner : 'Income Tax & GST Consultant',
        mobile: mob,
        email: email,
        address: addr,
        website: web,
        gstin: gstin,
      );
    } catch (_) {
      return const BusinessBrandProfile();
    }
  }

  String get displayDesignation {
    final cleanOwner = ownerName.trim();
    if (cleanOwner.isNotEmpty &&
        cleanOwner.toLowerCase() != 'tax consultant' &&
        cleanOwner.toLowerCase() != 'tax & accounts consultant') {
      return '$cleanOwner • Income Tax & GST Advisory';
    }
    return 'Income Tax, GST & Accounting Advisory';
  }
}

class CustomerBirthdayMatch {
  final Map<String, dynamic> customer;
  final DateTime nextBirthday;
  final int daysUntil;

  const CustomerBirthdayMatch({
    required this.customer,
    required this.nextBirthday,
    required this.daysUntil,
  });

  bool get isToday => daysUntil == 0;
}

class GreetingPresets {
  static final DailyEventPoster businessAnniversaryPoster = DailyEventPoster(
    id: 'template_business_anniversary',
    category: 'Special Day',
    badgeLabel: 'BUSINESS MILESTONE',
    subtitleEnglish: 'Congratulations on Another Year of Excellence',
    titleEnglish: 'Happy Business Anniversary!',
    titleTamil: 'வணிக ஆண்டு விழா நல்வாழ்த்துகள்!',
    messageEnglish:
        'Wishing your enterprise continued growth, strong profitability, and many more years of trusted success.',
    messageTamil:
        'உங்கள் தொழில் மேலும் பல ஆண்டுகள் வளர்ச்சியும் வெற்றியும் செழிப்பும் அடைய மனமார்ந்த நல்வாழ்த்துகள்.',
    emoji: '🏆',
    icon: Icons.workspace_premium_rounded,
    gradientColors: const [Color(0xFF0F172A), Color(0xFF1E293B)],
    accentGold: const Color(0xFFF5C84C),
    backgroundAsset: PosterAssets.corporate,
    highlightPill: 'Enterprise Growth & Success',
    highlightPillTamil: 'வணிக வளர்ச்சி & வெற்றி',
  );

  static final DailyEventPoster thankYouAdvisoryPoster = DailyEventPoster(
    id: 'template_thank_you_client',
    category: 'Tax & Finance',
    badgeLabel: 'CLIENT APPRECIATION',
    subtitleEnglish: 'Thank You for Trusting Our Advisory',
    titleEnglish: 'Thank You for Your Continued Trust!',
    titleTamil: 'உங்கள் நம்பிக்கைக்கு மனமார்ந்த நன்றி!',
    messageEnglish:
        'We sincerely appreciate your partnership. Wishing your business smooth compliance, financial clarity, and steady prosperity.',
    messageTamil:
        'எங்கள் ஆலோசனை சேவையின் மீது நீங்கள் வைத்திருக்கும் நம்பிக்கைக்கு நன்றி. உங்கள் வணிகம் மென்மேலும் செழிக்க வாழ்த்துகிறோம்.',
    emoji: '🤝',
    icon: Icons.handshake_rounded,
    gradientColors: const [Color(0xFF0F172A), Color(0xFF334155)],
    accentGold: const Color(0xFFF5C84C),
    backgroundAsset: PosterAssets.taxFinance,
    highlightPill: 'Trusted Tax & Accounts Partner',
    highlightPillTamil: 'நம்பகமான வரி & கணக்கு ஆலோசனை',
  );

  static final DailyEventPoster taxComplianceReminderPoster = DailyEventPoster(
    id: 'template_tax_compliance',
    category: 'Tax & Finance',
    badgeLabel: 'COMPLIANCE ADVISORY',
    subtitleEnglish: 'Stay Ahead on GST, Income Tax & Audit Filings',
    titleEnglish: 'Timely Tax Compliance Advisory',
    titleTamil: 'நேரடி வரி & GST தாக்கல் நினைவூட்டல்',
    messageEnglish:
        'Avoid late fees and interest—share your monthly invoices, bank statements, and ITC documents on time for stress-free filing.',
    messageTamil:
        'தாமத கட்டணத்தைத் தவிர்க்க உங்கள் மாத விற்பனை, கொள்முதல் பில்கள் மற்றும் வங்கி விவரங்களை முன்கூட்டியே அனுப்பி உதவுங்கள்.',
    emoji: '📊',
    icon: Icons.account_balance_rounded,
    gradientColors: const [Color(0xFF0F172A), Color(0xFF1E293B)],
    accentGold: const Color(0xFFF5C84C),
    backgroundAsset: PosterAssets.taxFinance,
    highlightPill: 'GST • ITR • TDS • Audit',
    highlightPillTamil: 'GST • வருமான வரி • தணிக்கை',
  );

  static final DailyEventPoster goodMorningExecutivePoster = DailyEventPoster(
    id: 'template_good_morning',
    category: 'Daily Post',
    badgeLabel: 'EXECUTIVE MORNING WISH',
    subtitleEnglish: 'Fresh Beginnings & Productive Progress',
    titleEnglish: 'Good Morning & Have a Productive Day!',
    titleTamil: 'இனிய காலை வணக்கம் & வளமான நாள் வாழ்த்துகள்!',
    messageEnglish:
        'May today bring clarity in decisions, smooth operations, and prosperous outcomes for you and your team.',
    messageTamil:
        'இன்றைய நாள் உங்களுக்கும் உங்கள் வணிகத்திற்கும் புதிய வாய்ப்புகளையும் வெற்றியையும் தர மனமார்ந்த வாழ்த்துகள்.',
    emoji: '☀️',
    icon: Icons.wb_sunny_rounded,
    gradientColors: const [Color(0xFF0F172A), Color(0xFF1E293B)],
    accentGold: const Color(0xFFF5C84C),
    backgroundAsset: PosterAssets.natureWellness,
    highlightPill: 'Prosperity & Clarity',
    highlightPillTamil: 'வளமும் வெற்றியும்',
  );

  static List<DailyEventPoster> get clientCareTemplates => [
        DailyCalendarEvents.birthdayPoster,
        businessAnniversaryPoster,
        thankYouAdvisoryPoster,
        taxComplianceReminderPoster,
        goodMorningExecutivePoster,
      ];

  static LocalizedPosterCopy localizedCopy(
    DailyEventPoster evt,
    GreetingLanguage lang,
  ) {
    final enTitle = evt.titleEnglish.trim();
    final taTitle = evt.titleTamil.trim();
    final enSub = evt.subtitleEnglish.trim();
    final enMsg = evt.messageEnglish.trim();
    final taMsg = evt.messageTamil.trim();
    final enPill = evt.displayHighlightPill.trim();
    final taPill = evt.displayHighlightPillTamil.trim();

    switch (lang) {
      case GreetingLanguage.english:
        return LocalizedPosterCopy(
          title: enTitle,
          subtitle: enSub,
          message: enMsg,
          highlightPill: enPill,
        );
      case GreetingLanguage.tamil:
        return LocalizedPosterCopy(
          title: taTitle.isNotEmpty ? taTitle : enTitle,
          subtitle: enTitle,
          message: taMsg.isNotEmpty ? taMsg : enMsg,
          highlightPill: taPill.isNotEmpty ? taPill : enPill,
        );
      case GreetingLanguage.bilingual:
        final mergedTitle = taTitle.isNotEmpty && taTitle != enTitle
            ? '$enTitle\n$taTitle'
            : enTitle;
        final mergedMsg = taMsg.isNotEmpty && taMsg != enMsg
            ? '$enMsg\n$taMsg'
            : enMsg;
        return LocalizedPosterCopy(
          title: mergedTitle,
          subtitle: enSub,
          message: mergedMsg,
          highlightPill: taPill.isNotEmpty ? taPill : enPill,
        );
    }
  }

  static String formatWhatsAppCaption({
    required DailyEventPoster event,
    required DateTime date,
    required String title,
    required String message,
    required String recipientName,
    required bool showDateBadge,
    required bool showRecipientBanner,
    required BusinessBrandProfile profile,
    GreetingLanguage language = GreetingLanguage.english,
  }) {
    final dd = date.day.toString().padLeft(2, '0');
    final mm = date.month.toString().padLeft(2, '0');
    final dateHeader = showDateBadge ? '📅 $dd/$mm/${date.year}\n' : '';
    final cleanTitle = title.replaceAll('\n', ' • ').trim();

    final String greetingLine;
    if (showRecipientBanner && recipientName.trim().isNotEmpty) {
      greetingLine = language == GreetingLanguage.tamil
          ? 'அன்பார்ந்த *${recipientName.trim()}* அவர்களுக்கு,\n\n'
          : 'Warm Wishes to *${recipientName.trim()}*,\n\n';
    } else {
      greetingLine = '';
    }

    final footerLines = <String>[
      if (language == GreetingLanguage.tamil) 'நல்வாழ்த்துகளுடன்:' else 'Warm regards:',
      '*${profile.businessName}*',
      if (profile.ownerName.trim().isNotEmpty) profile.ownerName.trim(),
      if (profile.mobile.trim().isNotEmpty) '📞 ${profile.mobile.trim()}',
      if (profile.email.trim().isNotEmpty) '✉️ ${profile.email.trim()}',
      if (profile.address.trim().isNotEmpty) '📍 ${profile.address.trim()}',
    ];

    return '$dateHeader*${event.emoji} $cleanTitle*\n\n'
        '$greetingLine'
        '${message.trim()}\n\n'
        '${footerLines.join('\n')}';
  }

  static DateTime? parseDob(dynamic rawDob) {
    final text = rawDob?.toString().trim() ?? '';
    if (text.isEmpty) return null;

    final iso = DateTime.tryParse(text);
    if (iso != null) return DateTime(iso.year, iso.month, iso.day);

    final match = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{2,4})$').firstMatch(text);
    if (match != null) {
      final d = int.tryParse(match.group(1)!);
      final m = int.tryParse(match.group(2)!);
      var y = int.tryParse(match.group(3)!);
      if (d != null && m != null && y != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        if (y < 100) y += 1900;
        return DateTime(y, m, d);
      }
    }
    return null;
  }

  static List<CustomerBirthdayMatch> findUpcomingBirthdays(
    List<Map<String, dynamic>> customers,
    DateTime anchorDate, {
    int withinDays = 45,
  }) {
    final anchorDay = DateTime(anchorDate.year, anchorDate.month, anchorDate.day);
    final matches = <CustomerBirthdayMatch>[];

    for (final c in customers) {
      final dob = parseDob(c['dob']);
      if (dob == null) continue;

      final safeDayThisYear = dob.month == 2 &&
              dob.day == 29 &&
              !_isLeapYear(anchorDay.year)
          ? 28
          : dob.day;
      var next = DateTime(anchorDay.year, dob.month, safeDayThisYear);
      if (next.isBefore(anchorDay)) {
        final nextYear = anchorDay.year + 1;
        final safeDayNextYear =
            dob.month == 2 && dob.day == 29 && !_isLeapYear(nextYear)
                ? 28
                : dob.day;
        next = DateTime(nextYear, dob.month, safeDayNextYear);
      }

      final diff = next.difference(anchorDay).inDays;
      if (diff >= 0 && diff <= withinDays) {
        matches.add(
          CustomerBirthdayMatch(
            customer: c,
            nextBirthday: next,
            daysUntil: diff,
          ),
        );
      }
    }

    matches.sort((a, b) => a.daysUntil.compareTo(b.daysUntil));
    return matches;
  }

  static bool _isLeapYear(int year) =>
      (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0);
}
