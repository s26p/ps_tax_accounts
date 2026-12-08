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

class GreetingCopyVariation {
  final String label;
  final String title;
  final String subtitle;
  final String message;

  const GreetingCopyVariation({
    required this.label,
    required this.title,
    required this.subtitle,
    required this.message,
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
    backgroundAsset: PosterAssets.financialYear,
    highlightPill: 'Enterprise Growth & Success',
    highlightPillTamil: 'வணிக வளர்ச்சி & வெற்றி',
  );

  static final DailyEventPoster newBusinessOpeningPoster = DailyEventPoster(
    id: 'template_business_opening',
    category: 'Business Wishes',
    badgeLabel: 'GRAND OPENING WISHES',
    subtitleEnglish: 'Best Wishes on Your New Venture',
    titleEnglish: 'Congratulations on Your Grand Opening!',
    titleTamil: 'புதிய தொழில் தொடக்க நல்வாழ்த்துகள்!',
    messageEnglish:
        'Wishing your new venture abundant customers, steady growth, and resounding success from day one.',
    messageTamil:
        'நீங்கள் தொடங்கும் புதிய நிறுவனம் மென்மேலும் வளர்ந்து, செல்வமும் புகழும் பெற்று சிறக்க மனமார்ந்த நல்வாழ்த்துகள்!',
    emoji: '🎊',
    icon: Icons.storefront_rounded,
    gradientColors: const [Color(0xFF0F172A), Color(0xFF7F1D1D)],
    accentGold: const Color(0xFFF5C84C),
    backgroundAsset: PosterAssets.businessOpening,
    highlightPill: 'New Venture • New Heights',
    highlightPillTamil: 'புதிய தொடக்கம் • பெரும் வெற்றி',
  );

  static final DailyEventPoster weddingWishesPoster = DailyEventPoster(
    id: 'template_wedding_wishes',
    category: 'Special Day',
    badgeLabel: 'WEDDING BLESSINGS',
    subtitleEnglish: 'Wishing a Lifetime of Love & Togetherness',
    titleEnglish: 'Happy Married Life!',
    titleTamil: 'இனிய திருமண நல்வாழ்த்துகள்!',
    messageEnglish:
        'May your union be blessed with endless love, mutual harmony, prosperity, and cherished moments together.',
    messageTamil:
        'மணமக்கள் பதினாறும் பெற்று பெருவாழ்வு வாழவும், அன்பும் மகிழ்ச்சியும் நிலைத்திருக்கவும் மனமார்ந்த வாழ்த்துகள்!',
    emoji: '💐',
    icon: Icons.favorite_rounded,
    gradientColors: const [Color(0xFF450A0A), Color(0xFF7F1D1D)],
    accentGold: const Color(0xFFFDE68A),
    backgroundAsset: PosterAssets.weddingWishes,
    highlightPill: 'Joy • Harmony • Blessings',
    highlightPillTamil: 'மங்கல வாழ்த்து • இனிய இல்லறம்',
  );

  static final DailyEventPoster housewarmingPoster = DailyEventPoster(
    id: 'template_housewarming',
    category: 'Special Day',
    badgeLabel: 'GRIHA PRAVESH WISHES',
    subtitleEnglish: 'Warm Wishes for Your New Home',
    titleEnglish: 'Happy Housewarming!',
    titleTamil: 'இனிய புதுமனை புகுவிழா வாழ்த்துகள்!',
    messageEnglish:
        'May your new home be filled with peace, positive energy, abundance, and joyful memories for years to come.',
    messageTamil:
        'புதிய இல்லத்தில் அன்பும் அமைதியும் ஐஸ்வர்யமும் நிறைந்து எல்லா வளமும் நலமும் பெருக இனிய நல்வாழ்த்துகள்!',
    emoji: '🏡',
    icon: Icons.home_rounded,
    gradientColors: const [Color(0xFF064E3B), Color(0xFF0F172A)],
    accentGold: const Color(0xFFF5C84C),
    backgroundAsset: PosterAssets.housewarming,
    highlightPill: 'Peace • Abundance • New Home',
    highlightPillTamil: 'இல்லத்தில் இன்பம் • ஐஸ்வர்யம்',
  );

  static final DailyEventPoster financialYearPoster = DailyEventPoster(
    id: 'template_financial_year',
    category: 'Tax & Finance',
    badgeLabel: 'NEW FINANCIAL YEAR',
    subtitleEnglish: 'FY Growth, Clarity & Smart Tax Planning',
    titleEnglish: 'Prosperous Financial Year Ahead!',
    titleTamil: 'புதிய நிதியாண்டு நல்வாழ்த்துகள்!',
    messageEnglish:
        'May this financial year unlock higher turnover, clean GST compliance, and smart tax savings for your business.',
    messageTamil:
        'இந்த புதிய நிதியாண்டு உங்கள் வணிகத்திற்கு அதிக லாபத்தையும், சிறந்த வரிச் சேமிப்பையும், சீரான வளர்ச்சியையும் தர வாழ்த்துகிறோம்!',
    emoji: '📈',
    icon: Icons.trending_up_rounded,
    gradientColors: const [Color(0xFF0F172A), Color(0xFF1E3A8A)],
    accentGold: const Color(0xFFF5C84C),
    backgroundAsset: PosterAssets.financialYear,
    highlightPill: 'Smart Tax & Wealth Growth',
    highlightPillTamil: 'வளமான நிதியாண்டு • வரித் திட்டமிடல்',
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
    backgroundAsset: PosterAssets.goodMorning,
    highlightPill: 'Prosperity & Clarity',
    highlightPillTamil: 'வளமும் வெற்றியும்',
  );

  static List<DailyEventPoster> get clientCareTemplates => [
        DailyCalendarEvents.birthdayPoster,
        newBusinessOpeningPoster,
        weddingWishesPoster,
        housewarmingPoster,
        businessAnniversaryPoster,
        financialYearPoster,
        thankYouAdvisoryPoster,
        taxComplianceReminderPoster,
        goodMorningExecutivePoster,
      ];

  static List<GreetingCopyVariation> copyVariationsFor(
    DailyEventPoster evt,
    GreetingLanguage lang,
  ) {
    final base = localizedCopy(evt, lang);
    final cat = evt.category.toLowerCase();
    final isTa = lang == GreetingLanguage.tamil;
    final isBoth = lang == GreetingLanguage.bilingual;

    if (evt.id == DailyCalendarEvents.birthdayPoster.id ||
        evt.id == 'birthday_poster') {
      return [
        GreetingCopyVariation(
          label: 'Warm & Classic',
          title: base.title,
          subtitle: base.subtitle,
          message: base.message,
        ),
        GreetingCopyVariation(
          label: 'Business Leader',
          title: isTa
              ? 'இனிய பிறந்தநாள் நல்வாழ்த்துகள்!'
              : (isBoth
                  ? 'Happy Birthday & Continued Success!\nஇனிய பிறந்தநாள் நல்வாழ்த்துகள்!'
                  : 'Happy Birthday & Continued Success!'),
          subtitle: isTa ? 'வளமும் நலமும் பெருக வாழ்த்துகிறோம்' : 'CELEBRATING YOUR MILESTONE',
          message: isTa
              ? 'ஆரோக்கியம், மகிழ்ச்சி மற்றும் உங்கள் தொழிலில் புதிய சிகரங்களைத் தொட மனமார்ந்த பிறந்தநாள் வாழ்த்துகள்!'
              : (isBoth
                  ? 'Wishing you great health, joy, and remarkable business milestones ahead.\nஆரோக்கியமும் தொழிலில் புதிய வெற்றியும் பெற இனிய பிறந்தநாள் வாழ்த்துகள்!'
                  : 'Wishing you great health, joy, and remarkable business milestones in the year ahead.'),
        ),
        GreetingCopyVariation(
          label: 'Short Status',
          title: isTa ? 'பிறந்தநாள் வாழ்த்துகள் 🎂' : 'Happy Birthday! 🎂',
          subtitle: isTa ? 'நல்வாழ்த்துகளுடன்' : 'WARM WISHES',
          message: isTa
              ? 'என்றும் மகிழ்ச்சியும் வெற்றியும் உங்களோடு நிலைத்திருக்க இனிய பிறந்தநாள் நல்வாழ்த்துகள்!'
              : (isBoth
                  ? 'May your year ahead shine with health, happiness, and success!\nஎன்றும் மகிழ்ச்சியும் வெற்றியும் நிலைத்திருக்க இனிய பிறந்தநாள் நல்வாழ்த்துகள்!'
                  : 'May your year ahead shine with health, happiness, and success!'),
        ),
      ];
    }

    if (cat.contains('festival')) {
      return [
        GreetingCopyVariation(
          label: 'Festive & Warm',
          title: base.title,
          subtitle: base.subtitle,
          message: base.message,
        ),
        GreetingCopyVariation(
          label: 'Corporate Partner',
          title: base.title,
          subtitle: isTa ? 'வணிகக் கூட்டாளர்களுக்கு நல்வாழ்த்து' : 'FESTIVE GREETINGS TO OUR CLIENTS',
          message: isTa
              ? 'இந்த நன்னாளில் உங்கள் இல்லத்திலும் தொழில் நிறுவனத்திலும் செல்வமும் மகிழ்ச்சியும் பெருகிட மனமார்ந்த நல்வாழ்த்துகள்!'
              : (isBoth
                  ? 'Wishing you and your business prosperity, peace, and joyful celebrations!\nஇந்த நன்னாளில் உங்கள் இல்லத்திலும் தொழிலிலும் மகிழ்ச்சியும் வளமும் பெருக வாழ்த்துகள்!'
                  : 'Wishing you, your family, and your enterprise abundant prosperity, peace, and joyous celebrations!'),
        ),
        GreetingCopyVariation(
          label: 'Short Status',
          title: base.title,
          subtitle: isTa ? 'இனிய திருநாள் நல்வாழ்த்துகள்' : 'WARM CELEBRATIONS',
          message: isTa
              ? 'அன்பும் அமைதியும் வளமும் உங்கள் வாழ்வில் என்றும் நிலைத்திருக்க இனிய திருநாள் நல்வாழ்த்துகள்!'
              : (isBoth
                  ? 'Sending warm wishes of light, joy, and prosperity to you and your loved ones.\nஅன்பும் அமைதியும் வளமும் என்றும் நிலைத்திருக்க இனிய திருநாள் நல்வாழ்த்துகள்!'
                  : 'Sending warm wishes of light, joy, and prosperity to you and your loved ones.'),
        ),
      ];
    }

    if (cat.contains('tax') || cat.contains('business')) {
      return [
        GreetingCopyVariation(
          label: 'Advisory Standard',
          title: base.title,
          subtitle: base.subtitle,
          message: base.message,
        ),
        GreetingCopyVariation(
          label: 'Growth & Trust',
          title: base.title,
          subtitle: isTa ? 'உங்கள் நம்பிக்கைக்குரிய வரி ஆலோசகர்' : 'YOUR TRUSTED ADVISORY PARTNER',
          message: isTa
              ? 'துல்லியமான கணக்கு, நேரடி வரித் தாக்கல் மற்றும் சீரான தொழில் வளர்ச்சிக்கு எங்கள் குழு எப்போதும் உங்களுடன்!'
              : (isBoth
                  ? 'Clear accounts, timely GST/ITR compliance, and confident growth—we are proud to partner with you.\nதுல்லியமான கணக்கு மற்றும் வரி சேவைகளுக்கு நாங்கள் எப்போதும் உங்களுடன்!'
                  : 'Clear accounts, timely GST/ITR compliance, and confident growth—we are proud to support your success every step of the way.'),
        ),
        GreetingCopyVariation(
          label: 'Short Reminder',
          title: base.title,
          subtitle: isTa ? 'PS Tax Consultancy' : 'COMPLIANCE & GROWTH',
          message: isTa
              ? 'தடையற்ற GST & Income Tax சேவைகளுக்கு இன்றே தொடர்பு கொள்ளுங்கள்!'
              : (isBoth
                  ? 'Stay 100% compliant and stress-free with timely tax & accounting support.\nதடையற்ற GST & Income Tax சேவைகளுக்கு இன்றே தொடர்பு கொள்ளுங்கள்!'
                  : 'Stay 100% compliant and stress-free with timely tax & accounting support.'),
        ),
      ];
    }

    return [
      GreetingCopyVariation(
        label: 'Editorial Classic',
        title: base.title,
        subtitle: base.subtitle,
        message: base.message,
      ),
      GreetingCopyVariation(
        label: 'Inspirational',
        title: base.title,
        subtitle: isTa ? 'நல்வாழ்த்துகள் & பெருமிதம்' : 'VALUES & INSPIRATION',
        message: isTa
            ? '${base.message} நல்வாழ்த்துகளுடன்!'
            : (isBoth
                ? '${base.message}\nஇனிய நல்வாழ்த்துகள்!'
                : '${base.message} Wishing you strength, clarity, and continued progress.'),
      ),
      GreetingCopyVariation(
        label: 'Short Status',
        title: base.title,
        subtitle: isTa ? 'இனிய நல்வாழ்த்துகள்' : 'BEST WISHES',
        message: isTa
            ? 'இன்றைய நன்னாளில் அனைவருக்கும் அன்பும் அமைதியும் வெற்றியும் கிடைக்க வாழ்த்துகிறோம்.'
            : (isBoth
                ? 'Wishing you positivity, harmony, and success today and always.\nஅனைவருக்கும் அன்பும் அமைதியும் வெற்றியும் கிடைக்க இனிய நல்வாழ்த்துகள்!'
                : 'Wishing you positivity, harmony, and success today and always.'),
      ),
    ];
  }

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
          subtitle: taPill.isNotEmpty ? taPill : enSub,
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
        final mergedSub = taPill.isNotEmpty && taPill != enSub
            ? '$enSub • $taPill'
            : enSub;
        return LocalizedPosterCopy(
          title: mergedTitle,
          subtitle: mergedSub,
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

    final ymdMatch = RegExp(
      r'^(\d{4})[/-](\d{1,2})[/-](\d{1,2})(?:$|[\sT].*)',
    ).firstMatch(text);
    if (ymdMatch != null) {
      final y = int.tryParse(ymdMatch.group(1)!);
      final m = int.tryParse(ymdMatch.group(2)!);
      final d = int.tryParse(ymdMatch.group(3)!);
      if (y != null &&
          m != null &&
          d != null &&
          m >= 1 &&
          m <= 12 &&
          d >= 1 &&
          d <= 31) {
        final dt = DateTime(y, m, d);
        if (dt.year == y && dt.month == m && dt.day == d) return dt;
      }
      return null;
    }

    final match = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{2,4})$').firstMatch(text);
    if (match != null) {
      final d = int.tryParse(match.group(1)!);
      final m = int.tryParse(match.group(2)!);
      var y = int.tryParse(match.group(3)!);
      if (d != null &&
          m != null &&
          y != null &&
          m >= 1 &&
          m <= 12 &&
          d >= 1 &&
          d <= 31) {
        if (y < 100) {
          final currentTwoDigit = DateTime.now().year % 100;
          y += y <= currentTwoDigit ? 2000 : 1900;
        }
        final dt = DateTime(y, m, d);
        if (dt.year == y && dt.month == m && dt.day == d) return dt;
      }
      return null;
    }

    final iso = DateTime.tryParse(text);
    return iso != null ? DateTime(iso.year, iso.month, iso.day) : null;
  }

  static List<CustomerBirthdayMatch> findUpcomingBirthdays(
    List<Map<String, dynamic>> customers,
    DateTime anchorDate, {
    int withinDays = 45,
  }) {
    final anchorDay = DateTime(anchorDate.year, anchorDate.month, anchorDate.day);
    final anchorUtc =
        DateTime.utc(anchorDate.year, anchorDate.month, anchorDate.day);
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

      final nextUtc = DateTime.utc(next.year, next.month, next.day);
      final diff = nextUtc.difference(anchorUtc).inDays;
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
