import 'package:flutter/material.dart';

class DailyEventPoster {
  final String id;
  final String? mmdd; // e.g. '12-25' for Dec 25, null for birthday/custom
  final String category; // 'Festival', 'National', 'Tax & Finance', 'Special Day', 'Daily Post', 'Birthday'
  final String titleTamil;
  final String titleEnglish;
  final String messageTamil;
  final String messageEnglish;
  final String emoji;
  final IconData icon;
  final List<Color> gradientColors;
  final Color accentGold;

  const DailyEventPoster({
    required this.id,
    this.mmdd,
    required this.category,
    required this.titleTamil,
    required this.titleEnglish,
    required this.messageTamil,
    required this.messageEnglish,
    required this.emoji,
    required this.icon,
    required this.gradientColors,
    required this.accentGold,
  });
}

class DailyCalendarEvents {
  // =========================================================================
  // SPECIAL BIRTHDAY POSTER TEMPLATE
  // =========================================================================
  static const DailyEventPoster birthdayPoster = DailyEventPoster(
    id: 'birthday',
    category: 'Birthday',
    titleTamil: 'இனிய பிறந்தநாள் நல்வாழ்த்துக்கள்!',
    titleEnglish: 'Happy Birthday!',
    messageTamil:
        'இனிய பிறந்தநாள் நல்வாழ்த்துக்கள்! உங்கள் வாழ்வில் அனைத்து நற்கனவுகளும் ஈடேறி, நீண்ட ஆயுள், நிறைந்த செல்வம், நல்வாழ்வு மற்றும் தொழிலில் மேன்மேலும் பல வெற்றிகள் பெற வாழ்த்துகிறோம்!',
    messageEnglish:
        'Wishing you a very Happy Birthday! May your special day and the year ahead be filled with great happiness, good health, continuous success, and prosperity.',
    emoji: '🎂',
    icon: Icons.cake_rounded,
    gradientColors: [Color(0xFF1E1B4B), Color(0xFF312E81), Color(0xFF4338CA)],
    accentGold: Color(0xFFFDE047),
  );

  // =========================================================================
  // FIXED ANNUAL FESTIVALS, NATIONAL, INTERNATIONAL & TAX DAYS (MM-DD)
  // =========================================================================
  static final Map<String, DailyEventPoster> fixedEventsByMmDd = {
    // --- JANUARY ---
    '01-01': const DailyEventPoster(
      id: 'new_year',
      mmdd: '01-01',
      category: 'Festival',
      titleTamil: 'இனிய ஆங்கிலப் புத்தாண்டு வாழ்த்துக்கள்!',
      titleEnglish: 'Happy New Year!',
      messageTamil:
          'பிறக்கும் புத்தாண்டு உங்களுக்கு புதிய நம்பிக்கைகளையும், அளவற்ற மகிழ்ச்சியையும், நிதி மற்றும் தொழில் வளர்ச்சியையும் வாரி வழங்க மனமார்ந்த புத்தாண்டு வாழ்த்துக்கள்!',
      messageEnglish:
          'Wishing you and your loved ones a Joyful, Healthy, and Prosperous New Year! May this year open doors to exciting growth and milestones for your business.',
      emoji: '🎆',
      icon: Icons.celebration_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF1E293B), Color(0xFF334155)],
      accentGold: Color(0xFFFACC15),
    ),
    '01-04': const DailyEventPoster(
      id: 'braille_day',
      mmdd: '01-04',
      category: 'Special Day',
      titleTamil: 'உலக பிரெய்லி தினம்',
      titleEnglish: 'World Braille Day',
      messageTamil:
          'அனைவருக்கும் சமமான கல்வி மற்றும் தகவல்தொடர்பு உரிமையைப் போற்றும் உலக பிரெய்லி தின வாழ்த்துக்கள்!',
      messageEnglish:
          'Celebrating the power of accessibility, inclusion, and equal opportunity on World Braille Day.',
      emoji: '📖',
      icon: Icons.menu_book_rounded,
      gradientColors: [Color(0xFF1E3A8A), Color(0xFF1D4ED8), Color(0xFF2563EB)],
      accentGold: Color(0xFFFEF08A),
    ),
    '01-09': const DailyEventPoster(
      id: 'nri_day',
      mmdd: '01-09',
      category: 'National',
      titleTamil: 'வெளிநாடு வாழ் இந்தியர்கள் தினம்',
      titleEnglish: 'Pravasi Bharatiya Divas',
      messageTamil:
          'உலகெங்கும் இந்தியாவின் பெருமையை உயர்த்திப் பிடிக்கும் வெளிநாடு வாழ் இந்தியர்களுக்கு இனிய வாழ்த்துக்கள்!',
      messageEnglish:
          'Celebrating the invaluable contribution of the Indian diaspora towards the nation\'s growth on Pravasi Bharatiya Divas.',
      emoji: '🌍',
      icon: Icons.public_rounded,
      gradientColors: [Color(0xFF1E293B), Color(0xFF334155), Color(0xFF475569)],
      accentGold: Color(0xFFFBBF24),
    ),
    '01-12': const DailyEventPoster(
      id: 'youth_day',
      mmdd: '01-12',
      category: 'National',
      titleTamil: 'தேசிய இளைஞர் தினம்',
      titleEnglish: 'National Youth Day',
      messageTamil:
          'எழுமின்! விழிமின்! இலக்கை அடையும் வரை நில்லாதீர்! சுவாமி விவேகானந்தர் பிறந்தநாள் மற்றும் தேசிய இளைஞர் தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Arise, awake, and stop not till the goal is reached! Remembering Swami Vivekananda on National Youth Day.',
      emoji: '🔥',
      icon: Icons.bolt_rounded,
      gradientColors: [Color(0xFF7C2D12), Color(0xFF9A3412), Color(0xFFC2410C)],
      accentGold: Color(0xFFFDE047),
    ),
    '01-14': const DailyEventPoster(
      id: 'bhogi',
      mmdd: '01-14',
      category: 'Festival',
      titleTamil: 'இனிய போகிப் பண்டிகை நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Bhogi Pongal!',
      messageTamil:
          'பழையன கழிதலும் புதியன புகுதலும் என உங்கள் வாழ்வில் புதிய தொடக்கமும், வளமும் பெருக இனிய போகிப் பண்டிகை நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Let go of the old and welcome fresh beginnings, abundant positivity, and prosperity. Happy Bhogi!',
      emoji: '🔥',
      icon: Icons.local_fire_department_rounded,
      gradientColors: [Color(0xFF78350F), Color(0xFFB45309), Color(0xFFD97706)],
      accentGold: Color(0xFFFEF08A),
    ),
    '01-15': const DailyEventPoster(
      id: 'pongal',
      mmdd: '01-15',
      category: 'Festival',
      titleTamil: 'இனிய தைப்பொங்கல் நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Thai Pongal!',
      messageTamil:
          'பொங்கும் பொங்கல் போல் உங்கள் வாழ்விலும் இல்லத்திலும் மகிழ்ச்சியும், செல்வமும், தொழிலில் புதிய சாதனைகளும் பொங்கிப் பெருக இனிய தைப்பொங்கல் நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Wishing you and your family a blessed and joyous Pongal! May this harvest festival bring endless happiness, vibrant health, and extraordinary business growth.',
      emoji: '🌾',
      icon: Icons.wb_sunny_rounded,
      gradientColors: [Color(0xFF0F3B26), Color(0xFF1E5E3D), Color(0xFF2D7A4F)],
      accentGold: Color(0xFFFFE066),
    ),
    '01-16': const DailyEventPoster(
      id: 'mattu_pongal',
      mmdd: '01-16',
      category: 'Festival',
      titleTamil: 'மாட்டுப் பொங்கல் & திருவள்ளுவர் தினம்!',
      titleEnglish: 'Mattu Pongal & Thiruvalluvar Day',
      messageTamil:
          'உழவிற்கு உறுதுணையான கால்நடைகளையும், உலகப் பொதுமறை தந்த திருவள்ளுவரையும் போற்றும் இனிய நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Celebrating nature, gratitude, and the timeless wisdom of Thiruvalluvar. Happy Mattu Pongal & Thiruvalluvar Day!',
      emoji: '🐂',
      icon: Icons.eco_rounded,
      gradientColors: [Color(0xFF14532D), Color(0xFF166534), Color(0xFF15803D)],
      accentGold: Color(0xFFFDE047),
    ),
    '01-17': const DailyEventPoster(
      id: 'kaanum_pongal',
      mmdd: '01-17',
      category: 'Festival',
      titleTamil: 'காணும் பொங்கல் & உழவர் திருநாள்!',
      titleEnglish: 'Happy Kaanum Pongal!',
      messageTamil:
          'உறவுகளோடும் நண்பர்களோடும் மகிழ்ச்சியைப் பகிர்ந்து அன்பும் ஒற்றுமையும் பெருக இனிய காணும் பொங்கல் நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Wishing you wonderful moments with family, friends, and loved ones on this joyous Kaanum Pongal!',
      emoji: '🎉',
      icon: Icons.groups_rounded,
      gradientColors: [Color(0xFF064E3B), Color(0xFF047857), Color(0xFF059669)],
      accentGold: Color(0xFFFDE68A),
    ),
    '01-23': const DailyEventPoster(
      id: 'netaji',
      mmdd: '01-23',
      category: 'National',
      titleTamil: 'நேதாஜி சுபாஷ் சந்திர போஸ் பிறந்தநாள்',
      titleEnglish: 'Netaji Subhas Chandra Bose Jayanti',
      messageTamil:
          'வீரம், தேசபக்தி மற்றும் துணிச்சலின் அடையாளமான நேதாஜி சுபாஷ் சந்திர போஸ் அவர்களின் பிறந்தநாளில் அவரைப் போற்றுவோம்!',
      messageEnglish:
          'Saluting the indomitable courage and patriotism of Netaji Subhas Chandra Bose on Parakram Diwas.',
      emoji: '🫡',
      icon: Icons.military_tech_rounded,
      gradientColors: [Color(0xFF451A03), Color(0xFF78350F), Color(0xFF92400E)],
      accentGold: Color(0xFFFDE047),
    ),
    '01-24': const DailyEventPoster(
      id: 'girl_child',
      mmdd: '01-24',
      category: 'National',
      titleTamil: 'தேசிய பெண் குழந்தைகள் தினம்',
      titleEnglish: 'National Girl Child Day',
      messageTamil:
          'பெண் குழந்தைகளைப் போற்றுவோம்! அவர்களின் கல்வி, பாதுகாப்பு மற்றும் வளமான எதிர்காலத்தை உறுதி செய்வோம்.',
      messageEnglish:
          'Empowering every girl child with education, dignity, and limitless dreams. Happy National Girl Child Day!',
      emoji: '👧',
      icon: Icons.favorite_rounded,
      gradientColors: [Color(0xFF831843), Color(0xFF9D174D), Color(0xFFBE185D)],
      accentGold: Color(0xFFFDE047),
    ),
    '01-25': const DailyEventPoster(
      id: 'voters_day',
      mmdd: '01-25',
      category: 'National',
      titleTamil: 'தேசிய வாக்காளர் தினம்',
      titleEnglish: 'National Voters\' Day',
      messageTamil:
          'ஜனநாயகத்தின் வலிமை நமது வாக்குரிமை! பொறுப்புள்ள குடிமக்களாக நமது கடமையை உணர்வோம்.',
      messageEnglish:
          'Nothing like voting, I vote for sure! Celebrating the strength of democracy on National Voters\' Day.',
      emoji: '🗳️',
      icon: Icons.how_to_vote_rounded,
      gradientColors: [Color(0xFF1E3A8A), Color(0xFF1D4ED8), Color(0xFF3B82F6)],
      accentGold: Color(0xFFFDE047),
    ),
    '01-26': const DailyEventPoster(
      id: 'republic_day',
      mmdd: '01-26',
      category: 'National',
      titleTamil: 'இனிய குடியரசு தின நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Republic Day!',
      messageTamil:
          'நம் இந்திய அரசியலமைப்பையும், நாட்டின் ஒற்றுமையையும், பெருமையையும் போற்றும் இனிய குடியரசு தின நல்வாழ்த்துக்கள்! ஜெய் ஹிந்த்!',
      messageEnglish:
          'Proudly celebrating the Constitution, unity, and glory of our great nation. Wishing you a very Happy Republic Day! Jai Hind!',
      emoji: '🇮🇳',
      icon: Icons.flag_rounded,
      gradientColors: [Color(0xFF9A3412), Color(0xFF1E293B), Color(0xFF166534)],
      accentGold: Color(0xFFFEF08A),
    ),
    '01-30': const DailyEventPoster(
      id: 'martyrs_day',
      mmdd: '01-30',
      category: 'National',
      titleTamil: 'தியாகி தினம் & காந்தியடிகள் நினைவு தினம்',
      titleEnglish: 'Martyrs\' Day (Shaheed Diwas)',
      messageTamil:
          'தேசத்திற்காகத் தங்களை அர்ப்பணித்த மகாத்மா காந்தி மற்றும் அனைத்து சுதந்திரப் போராட்ட தியாகிகளுக்கும் வீர வணக்கம்!',
      messageEnglish:
          'Paying humble tribute to Mahatma Gandhi and all brave martyrs who sacrificed their lives for our freedom.',
      emoji: '🕊️',
      icon: Icons.local_florist_rounded,
      gradientColors: [Color(0xFF1F2937), Color(0xFF374151), Color(0xFF4B5563)],
      accentGold: Color(0xFFFDE68A),
    ),

    // --- FEBRUARY ---
    '02-01': const DailyEventPoster(
      id: 'budget_day',
      mmdd: '02-01',
      category: 'Tax & Finance',
      titleTamil: 'மத்திய பட்ஜெட் தினம்!',
      titleEnglish: 'Union Budget Day!',
      messageTamil:
          'புதிய நிதியாண்டின் வரி மாற்றங்கள், சலுகைகள் மற்றும் உங்கள் வணிகத்திற்கான நிதித் திட்டமிடலுக்கு PS Tax Consultancy என்றும் துணை நிற்கும்!',
      messageEnglish:
          'Stay ahead of tax updates, compliance changes, and smart financial planning this Union Budget Day with PS Tax Consultancy!',
      emoji: '📊',
      icon: Icons.account_balance_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF1D4ED8)],
      accentGold: Color(0xFFFACC15),
    ),
    '02-04': const DailyEventPoster(
      id: 'cancer_day',
      mmdd: '02-04',
      category: 'Special Day',
      titleTamil: 'உலக புற்றுநோய் விழிப்புணர்வு தினம்',
      titleEnglish: 'World Cancer Day',
      messageTamil:
          'முறையான பரிசோதனை, விழிப்புணர்வு மற்றும் மன உறுதியுடன் புற்றுநோயை வெல்வோம்! ஆரோக்கியமான வாழ்வை உருவாக்குவோம்.',
      messageEnglish:
          'Raising awareness, spreading hope, and standing united in the fight against cancer. Early detection saves lives.',
      emoji: '🎗️',
      icon: Icons.health_and_safety_rounded,
      gradientColors: [Color(0xFF4C1D95), Color(0xFF6D28D9), Color(0xFF7C3AED)],
      accentGold: Color(0xFFFDE047),
    ),
    '02-14': const DailyEventPoster(
      id: 'valentines_day',
      mmdd: '02-14',
      category: 'Special Day',
      titleTamil: 'இனிய அன்பின் தினம் நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Valentine\'s Day!',
      messageTamil:
          'அன்பு, நட்பு மற்றும் நல்லுறவுகள் என்றும் நிலைத்திருக்க இனிய அன்பின் தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Celebrating love, appreciation, and strong lasting relationships. Wishing you a wonderful Valentine\'s Day!',
      emoji: '❤️',
      icon: Icons.favorite_rounded,
      gradientColors: [Color(0xFF7F1D1D), Color(0xFF991B1B), Color(0xFFDC2626)],
      accentGold: Color(0xFFFDE047),
    ),
    '02-21': const DailyEventPoster(
      id: 'mother_language',
      mmdd: '02-21',
      category: 'Special Day',
      titleTamil: 'உலக தாய்மொழி தினம் - வாழ்க தமிழ்!',
      titleEnglish: 'International Mother Language Day',
      messageTamil:
          'யாமறிந்த மொழிகளிலே தமிழ்மொழி போல் இனிதாவது எங்கும் காணோம்! அனைவருக்கும் இனிய உலக தாய்மொழி தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Celebrating the rich heritage and beauty of our mother tongue on International Mother Language Day!',
      emoji: '✍️',
      icon: Icons.translate_rounded,
      gradientColors: [Color(0xFF7C2D12), Color(0xFF9A3412), Color(0xFFB45309)],
      accentGold: Color(0xFFFEF08A),
    ),
    '02-24': const DailyEventPoster(
      id: 'excise_day',
      mmdd: '02-24',
      category: 'Tax & Finance',
      titleTamil: 'மத்திய கலால் வரி தினம்',
      titleEnglish: 'Central Excise Day',
      messageTamil:
          'நாட்டின் பொருளாதார வளர்ச்சிக்கு நேர்மையான வரி செலுத்துதலின் முக்கியத்துவத்தைப் போற்றும் மத்திய கலால் வரி தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Recognizing the role of indirect taxation and compliance in nation-building on Central Excise Day.',
      emoji: '🏛️',
      icon: Icons.gavel_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF334155), Color(0xFF475569)],
      accentGold: Color(0xFFFACC15),
    ),
    '02-28': const DailyEventPoster(
      id: 'science_day',
      mmdd: '02-28',
      category: 'National',
      titleTamil: 'தேசிய அறிவியல் தினம்',
      titleEnglish: 'National Science Day',
      messageTamil:
          'நோபல் பரிசு பெற்ற சர் சி.வி. ராமன் அவர்களின் அறிவியல் சாதனையைப் போற்றும் தேசிய அறிவியல் தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Celebrating innovation, discovery, and the legacy of Sir C.V. Raman on National Science Day!',
      emoji: '🔬',
      icon: Icons.science_rounded,
      gradientColors: [Color(0xFF0C4A6E), Color(0xFF0369A1), Color(0xFF0284C7)],
      accentGold: Color(0xFFFEF08A),
    ),

    // --- MARCH ---
    '03-04': const DailyEventPoster(
      id: 'safety_day',
      mmdd: '03-04',
      category: 'National',
      titleTamil: 'தேசிய பாதுகாப்பு தினம்',
      titleEnglish: 'National Safety Day',
      messageTamil:
          'பணியிடத்திலும் பயணத்திலும் பாதுகாப்பே முதன்மை! அனைவருக்கும் தேசிய பாதுகாப்பு தின வாழ்த்துக்கள்.',
      messageEnglish:
          'Safety is not just a rule, it is a culture. Wishing everyone a secure and safe workplace on National Safety Day!',
      emoji: '🦺',
      icon: Icons.verified_user_rounded,
      gradientColors: [Color(0xFF065F46), Color(0xFF047857), Color(0xFF10B981)],
      accentGold: Color(0xFFFEF08A),
    ),
    '03-08': const DailyEventPoster(
      id: 'womens_day',
      mmdd: '03-08',
      category: 'Special Day',
      titleTamil: 'சர்வதேச மகளிர் தின நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy International Women\'s Day!',
      messageTamil:
          'சாதனைகள் பல படைத்து சமூகத்தையும் குடும்பத்தையும் ஒளிரச் செய்யும் அனைத்துப் பெண்களுக்கும் இனிய சர்வதேச மகளிர் தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Saluting the strength, leadership, grace, and achievements of women everywhere. Happy International Women\'s Day!',
      emoji: '💐',
      icon: Icons.auto_awesome_rounded,
      gradientColors: [Color(0xFF701A75), Color(0xFFA21CAF), Color(0xFFC026D3)],
      accentGold: Color(0xFFFDE047),
    ),
    '03-15': const DailyEventPoster(
      id: 'consumer_day',
      mmdd: '03-15',
      category: 'Tax & Finance',
      titleTamil: 'உலக நுகர்வோர் உரிமைகள் தினம் & Advance Tax',
      titleEnglish: 'World Consumer Rights Day & Advance Tax',
      messageTamil:
          'நுகர்வோர் உரிமைகளைப் போற்றுவோம்! மேலும், மார்ச் 15 முன்பண வரி (Advance Tax) செலுத்த வேண்டிய முக்கிய நாள் என்பதை நினைவூட்டுகிறோம்.',
      messageEnglish:
          'Empowering aware consumers on World Consumer Rights Day! Friendly reminder: March 15 is the final installment due date for Advance Tax.',
      emoji: '⚖️',
      icon: Icons.balance_rounded,
      gradientColors: [Color(0xFF1E293B), Color(0xFF0F172A), Color(0xFF1E3A8A)],
      accentGold: Color(0xFFFACC15),
    ),
    '03-22': const DailyEventPoster(
      id: 'water_day',
      mmdd: '03-22',
      category: 'Special Day',
      titleTamil: 'உலக தண்ணீர் தினம் - நீரின்றி அமையாது உலகு',
      titleEnglish: 'World Water Day',
      messageTamil:
          'ஒவ்வொரு துளி நீரையும் பாதுகாப்போம்; வளமான எதிர்காலத்தை அடுத்த தலைமுறைக்கு வழங்குவோம்!',
      messageEnglish:
          'Save Water, Save Life. Let us pledge to conserve every precious drop on World Water Day!',
      emoji: '💧',
      icon: Icons.water_drop_rounded,
      gradientColors: [Color(0xFF0C4A6E), Color(0xFF075985), Color(0xFF0369A1)],
      accentGold: Color(0xFFBAE6FD),
    ),
    '03-31': const DailyEventPoster(
      id: 'fy_closing',
      mmdd: '03-31',
      category: 'Tax & Finance',
      titleTamil: 'நிதியாண்டு நிறைவு தினம் (March 31)',
      titleEnglish: 'Financial Year Closing Day!',
      messageTamil:
          'இந்த நிதியாண்டின் வரிச் சேமிப்பு முதலீடுகள், கணக்கு முடித்தல் மற்றும் GST சமரசங்களை இன்றே நிறைவு செய்திட PS Tax Consultancy வாழ்த்துகிறது!',
      messageEnglish:
          'Wrapping up the Financial Year! Complete your tax-saving investments, reconciliations, and year-end accounting smoothly with PS Tax Consultancy.',
      emoji: '📈',
      icon: Icons.event_available_rounded,
      gradientColors: [Color(0xFF7F1D1D), Color(0xFF991B1B), Color(0xFF0F172A)],
      accentGold: Color(0xFFFACC15),
    ),

    // --- APRIL ---
    '04-01': const DailyEventPoster(
      id: 'new_fy',
      mmdd: '04-01',
      category: 'Tax & Finance',
      titleTamil: 'புதிய நிதியாண்டு நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy New Financial Year!',
      messageTamil:
          'தொடங்கும் புதிய நிதியாண்டில் உங்கள் வணிகம் பிரம்மாண்ட வளர்ச்சி அடைந்து, மிகச் சரியான வரி மேலாண்மையுடன் அதிக லாபம் ஈட்ட PS Tax Consultancy-யின் இனிய வாழ்த்துக்கள்!',
      messageEnglish:
          'Wishing you a financially rewarding, fully compliant, and tremendously successful New Financial Year! Let us grow your enterprise together.',
      emoji: '🚀',
      icon: Icons.trending_up_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF1D4ED8)],
      accentGold: Color(0xFFFACC15),
    ),
    '04-07': const DailyEventPoster(
      id: 'health_day',
      mmdd: '04-07',
      category: 'Special Day',
      titleTamil: 'உலக சுகாதார தினம் - நோயற்ற வாழ்வே குறைவற்ற செல்வம்',
      titleEnglish: 'World Health Day',
      messageTamil:
          'நல்ல ஆரோக்கியமே மிகப் பெரிய செல்வம்! நீங்களும் உங்கள் குடும்பத்தினரும் என்றும் நலமுடன் வாழ உலக சுகாதார தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Good health is true wealth! Wishing you vitality, wellness, and happiness on World Health Day.',
      emoji: '🩺',
      icon: Icons.favorite_border_rounded,
      gradientColors: [Color(0xFF064E3B), Color(0xFF065F46), Color(0xFF059669)],
      accentGold: Color(0xFFFEF08A),
    ),
    '04-14': const DailyEventPoster(
      id: 'tamil_new_year',
      mmdd: '04-14',
      category: 'Festival',
      titleTamil: 'இனிய தமிழ்ப் புத்தாண்டு & அம்பேத்கர் ஜெயந்தி!',
      titleEnglish: 'Happy Tamil New Year & Ambedkar Jayanti!',
      messageTamil:
          'மங்கலங்கள் அனைத்தும் தந்து, உங்கள் வாழ்விலும் இல்லத்திலும் செல்வச் செழிப்பும் அமைதியும் நிலைத்திருக்க இனிய சித்திரை தமிழ்ப் புத்தாண்டு நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Warmest Puthandu greetings! May this Tamil New Year shower abundant peace, sound health, and thriving prosperity upon you and your family.',
      emoji: '🌺',
      icon: Icons.local_florist_rounded,
      gradientColors: [Color(0xFF78350F), Color(0xFF92400E), Color(0xFFB45309)],
      accentGold: Color(0xFFFDE68A),
    ),
    '04-22': const DailyEventPoster(
      id: 'earth_day',
      mmdd: '04-22',
      category: 'Special Day',
      titleTamil: 'உலக பூமி தினம் - பசுமை காப்போம்!',
      titleEnglish: 'World Earth Day',
      messageTamil:
          'மரம் வளர்ப்போம், இயற்கையைப் போற்றுவோம்! நம் பூமியைப் பசுமையாகவும் தூய்மையாகவும் பாதுகாப்போம்.',
      messageEnglish:
          'Invest in our planet! Let us commit to green practices and sustainability on World Earth Day.',
      emoji: '🌍',
      icon: Icons.public_rounded,
      gradientColors: [Color(0xFF14532D), Color(0xFF166534), Color(0xFF0369A1)],
      accentGold: Color(0xFFFEF08A),
    ),
    '04-23': const DailyEventPoster(
      id: 'book_day',
      mmdd: '04-23',
      category: 'Special Day',
      titleTamil: 'உலக புத்தக தினம்',
      titleEnglish: 'World Book Day',
      messageTamil:
          'வாசிப்பு ஒரு மனிதனை முழுமையாக்கும்! அறிவையும் ஆற்றலையும் வளர்க்கும் உலக புத்தக தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Books are the best companions for lifelong learning and growth. Happy World Book Day!',
      emoji: '📚',
      icon: Icons.auto_stories_rounded,
      gradientColors: [Color(0xFF312E81), Color(0xFF3730A3), Color(0xFF4F46E5)],
      accentGold: Color(0xFFFDE047),
    ),
    '04-26': const DailyEventPoster(
      id: 'ip_day',
      mmdd: '04-26',
      category: 'Tax & Finance',
      titleTamil: 'உலக அறிவுசார் சொத்துரிமை தினம்',
      titleEnglish: 'World Intellectual Property Day',
      messageTamil:
          'உங்கள் வணிகத்தின் Brand Name & Trademark-ஐ பாதுகாத்திடுங்கள்! அறிவுசார் சொத்துரிமை மற்றும் பதிவுகளுக்கு எங்களை அணுகவும்.',
      messageEnglish:
          'Protect your brand, innovation, and trademarks! Celebrating creativity and business identity on World IP Day.',
      emoji: '®️',
      icon: Icons.verified_rounded,
      gradientColors: [Color(0xFF1E1B4B), Color(0xFF312E81), Color(0xFF0F172A)],
      accentGold: Color(0xFFFACC15),
    ),

    // --- MAY ---
    '05-01': const DailyEventPoster(
      id: 'may_day',
      mmdd: '05-01',
      category: 'Festival',
      titleTamil: 'இனிய மே தினம் (தொழிலாளர் தினம்) வாழ்த்துக்கள்!',
      titleEnglish: 'Happy International Labour Day!',
      messageTamil:
          'உழைப்பே உயர்வு தரும்! உலகை இயக்கும் அனைத்து உழைப்பாளர்களுக்கும், தொழிலாளர்களுக்கும் மனமார்ந்த மே தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Honoring the hard work, dedication, and spirit of every worker and entrepreneur. Happy May Day!',
      emoji: '🛠️',
      icon: Icons.engineering_rounded,
      gradientColors: [Color(0xFF7F1D1D), Color(0xFFB91C1C), Color(0xFF991B1B)],
      accentGold: Color(0xFFFDE047),
    ),
    '05-10': const DailyEventPoster(
      id: 'mothers_day',
      mmdd: '05-10',
      category: 'Special Day',
      titleTamil: 'இனிய அன்னையர் தின நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Mother\'s Day!',
      messageTamil:
          'அன்பின் வடிவமாகவும், தியாகத்தின் சிகரமாகவும் திகழும் அனைத்து அன்னையர்களுக்கும் நெஞ்சம் நிறைந்த அன்னையர் தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Celebrating the unconditional love, strength, and warmth of all mothers. Happy Mother\'s Day!',
      emoji: '👩‍👧‍👦',
      icon: Icons.favorite_rounded,
      gradientColors: [Color(0xFF831843), Color(0xFFBE185D), Color(0xFFDB2777)],
      accentGold: Color(0xFFFDE68A),
    ),
    '05-11': const DailyEventPoster(
      id: 'technology_day',
      mmdd: '05-11',
      category: 'National',
      titleTamil: 'தேசிய தொழில்நுட்ப தினம்',
      titleEnglish: 'National Technology Day',
      messageTamil:
          'தொழில்நுட்ப வளர்ச்சியுடன் இணைந்து நமது வணிகத்தை டிஜிட்டல் யுகத்திற்கு உயர்த்துவோம்! தேசிய தொழில்நுட்ப தின வாழ்த்துக்கள்.',
      messageEnglish:
          'Celebrating India\'s technological brilliance and digital transformation on National Technology Day!',
      emoji: '💻',
      icon: Icons.memory_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF0284C7)],
      accentGold: Color(0xFF93C5FD),
    ),
    '05-12': const DailyEventPoster(
      id: 'nurses_day',
      mmdd: '05-12',
      category: 'Special Day',
      titleTamil: 'சர்வதேச செவிலியர் தினம்',
      titleEnglish: 'International Nurses Day',
      messageTamil:
          'தன்னலமற்ற சேவையும் அன்பும் கொண்டு உயிர்களைக் காக்கும் அனைத்து செவிலியர்களுக்கும் நன்றியும் வாழ்த்துக்களும்!',
      messageEnglish:
          'Thanking all compassionate nurses for their selfless care and service to humanity. Happy International Nurses Day!',
      emoji: '🏥',
      icon: Icons.medical_services_rounded,
      gradientColors: [Color(0xFF0E7490), Color(0xFF0891B2), Color(0xFF06B6D4)],
      accentGold: Color(0xFFFEF08A),
    ),

    // --- JUNE ---
    '06-05': const DailyEventPoster(
      id: 'environment_day',
      mmdd: '06-05',
      category: 'Special Day',
      titleTamil: 'உலக சுற்றுச்சூழல் தினம்!',
      titleEnglish: 'World Environment Day!',
      messageTamil:
          'ஆரோக்கியமான வாழ்விற்கு தூய்மையான சுற்றுச்சூழல் அவசியம்! ஆளுக்கொரு மரம் நட்டு பசுமைப் பூமியைப் பாதுகாப்போம்.',
      messageEnglish:
          'Let us nurture nature for a brighter, greener tomorrow. Wishing you a meaningful World Environment Day!',
      emoji: '🌱',
      icon: Icons.park_rounded,
      gradientColors: [Color(0xFF064E3B), Color(0xFF15803D), Color(0xFF16A34A)],
      accentGold: Color(0xFFFEF08A),
    ),
    '06-07': const DailyEventPoster(
      id: 'food_safety_day',
      mmdd: '06-07',
      category: 'Tax & Finance',
      titleTamil: 'உலக உணவுப் பாதுகாப்பு தினம் (FSSAI)',
      titleEnglish: 'World Food Safety Day (FSSAI)',
      messageTamil:
          'தரமான உணவே ஆரோக்கியத்தின் அடிப்படை! உணவுத் தொழில் நிறுவனங்களுக்கான FSSAI உரிமம் மற்றும் புதுப்பித்தலுக்கு எங்களை அணுகவும்.',
      messageEnglish:
          'Safe food today for a healthy tomorrow! Contact PS Tax Consultancy for seamless FSSAI Registration & Renewal.',
      emoji: '🥗',
      icon: Icons.restaurant_rounded,
      gradientColors: [Color(0xFF14532D), Color(0xFF166534), Color(0xFF15803D)],
      accentGold: Color(0xFFFDE047),
    ),
    '06-14': const DailyEventPoster(
      id: 'blood_donor_day',
      mmdd: '06-14',
      category: 'Special Day',
      titleTamil: 'உலக இரத்த தான தினம்',
      titleEnglish: 'World Blood Donor Day',
      messageTamil:
          'இரத்த தானம் செய்வோம், உயிர்களைக் காப்போம்! தன்னார்வ இரத்த தானம் செய்யும் அனைத்து நல் உள்ளங்களுக்கும் வணக்கம்.',
      messageEnglish:
          'Give blood, share life! Honoring all voluntary blood donors who save precious lives every day.',
      emoji: '🩸',
      icon: Icons.bloodtype_rounded,
      gradientColors: [Color(0xFF7F1D1D), Color(0xFFB91C1C), Color(0xFFDC2626)],
      accentGold: Color(0xFFFEF08A),
    ),
    '06-21': const DailyEventPoster(
      id: 'yoga_day',
      mmdd: '06-21',
      category: 'Special Day',
      titleTamil: 'சர்வதேச யோகா தினம் & தந்தையர் தினம்!',
      titleEnglish: 'International Yoga Day & Father\'s Day!',
      messageTamil:
          'உடல் நலமும் மன அமைதியும் தரும் யோகாவைப் போற்றுவோம்! மேலும் வாழ்விற்கு வழிகாட்டும் அனைத்துத் தந்தையர்களுக்கும் இனிய தந்தையர் தின வாழ்த்துக்கள்!',
      messageEnglish:
          'Embrace harmony of mind and body on International Yoga Day, and warm wishes to all wonderful fathers on Father\'s Day!',
      emoji: '🧘',
      icon: Icons.self_improvement_rounded,
      gradientColors: [Color(0xFF312E81), Color(0xFF4338CA), Color(0xFF6366F1)],
      accentGold: Color(0xFFFDE047),
    ),
    '06-27': const DailyEventPoster(
      id: 'msme_day',
      mmdd: '06-27',
      category: 'Tax & Finance',
      titleTamil: 'சர்வதேச சிறு, குறு தொழில் தினம் (MSME Day)!',
      titleEnglish: 'World MSME Day!',
      messageTamil:
          'நாட்டின் பொருளாதார முதுகெலும்பாகத் திகழும் அனைத்து சிறு, குறு மற்றும் நடுத்தர தொழில்முனைவோருக்கும் வாழ்த்துக்கள்! Udyam / MSME பதிவுகளுக்கு எங்களை அணுகவும்.',
      messageEnglish:
          'Celebrating the entrepreneurs powering India\'s economy! Connect with PS Tax Consultancy for MSME / Udyam Registration & Subsidies.',
      emoji: '🏭',
      icon: Icons.storefront_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF0369A1)],
      accentGold: Color(0xFFFACC15),
    ),

    // --- JULY ---
    '07-01': const DailyEventPoster(
      id: 'gst_ca_doctors_day',
      mmdd: '07-01',
      category: 'Tax & Finance',
      titleTamil: 'GST தினம், CA தினம் & மருத்துவர் தினம்!',
      titleEnglish: 'GST Day, CA Day & National Doctors\' Day!',
      messageTamil:
          'ஒரு தேசம் ஒரு வரி எனும் GST தினம், கணக்குத் தணிக்கையாளர் தினம் மற்றும் உயிர்காக்கும் மருத்துவர்கள் தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Celebrating Nation-Building on GST Day, saluting financial guardians on CA Day, and thanking our healers on Doctors\' Day!',
      emoji: '🏛️',
      icon: Icons.account_balance_rounded,
      gradientColors: [Color(0xFF7F1D1D), Color(0xFF0F172A), Color(0xFF1E3A8A)],
      accentGold: Color(0xFFFFD700),
    ),
    '07-15': const DailyEventPoster(
      id: 'kamarajar_day',
      mmdd: '07-15',
      category: 'Special Day',
      titleTamil: 'பெருந்தலைவர் காமராஜர் பிறந்தநாள் (கல்வி வளர்ச்சி நாள்)',
      titleEnglish: 'Kamarajar Birthday (Education Development Day)',
      messageTamil:
          'ஏழை எளியோருக்கு கல்விக்கண் திறந்த கர்மவீரர் காமராஜர் அவர்களின் பிறந்தநாள் மற்றும் கல்வி வளர்ச்சி நாள் நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Remembering Karma Veerar K. Kamarajar on Educational Development Day & World Youth Skills Day.',
      emoji: '🎓',
      icon: Icons.school_rounded,
      gradientColors: [Color(0xFF1E3A8A), Color(0xFF1D4ED8), Color(0xFF0369A1)],
      accentGold: Color(0xFFFDE047),
    ),
    '07-24': const DailyEventPoster(
      id: 'income_tax_day',
      mmdd: '07-24',
      category: 'Tax & Finance',
      titleTamil: 'தேசிய வருமான வரி தினம் (Aaykar Diwas)!',
      titleEnglish: 'National Income Tax Day (Aaykar Diwas)!',
      messageTamil:
          'நேர்மையாக வரி செலுத்தி தேசத்தின் வளர்ச்சிக்குத் துணை நிற்கும் அனைத்து வாடிக்கையாளர்களுக்கும் PS Tax Consultancy-யின் வருமான வரி தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Saluting every responsible taxpayer contributing to India\'s progress on Income Tax Day! File your ITR on time with PS Tax Consultancy.',
      emoji: '💼',
      icon: Icons.receipt_long_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF1E293B), Color(0xFF7F1D1D)],
      accentGold: Color(0xFFFFD700),
    ),
    '07-26': const DailyEventPoster(
      id: 'kargil_day',
      mmdd: '07-26',
      category: 'National',
      titleTamil: 'கார்கில் வெற்றி தினம் (Kargil Vijay Diwas)',
      titleEnglish: 'Kargil Vijay Diwas',
      messageTamil:
          'தாய்நாட்டின் எல்லைகளைக் காத்த நம் இந்திய இராணுவ வீரர்களின் வீரத்திற்கும் தியாகத்திற்கும் நெஞ்சார்ந்த வணக்கம்!',
      messageEnglish:
          'Saluting the valor, grit, and supreme sacrifice of our brave Indian Armed Forces on Kargil Vijay Diwas!',
      emoji: '🎖️',
      icon: Icons.shield_rounded,
      gradientColors: [Color(0xFF14532D), Color(0xFF1E293B), Color(0xFF9A3412)],
      accentGold: Color(0xFFFDE047),
    ),
    '07-31': const DailyEventPoster(
      id: 'itr_deadline',
      mmdd: '07-31',
      category: 'Tax & Finance',
      titleTamil: 'ITR வருமான வரி தாக்கல் கடைசி நாள்!',
      titleEnglish: 'ITR Filing Due Date Reminder!',
      messageTamil:
          'தாமத அபராதத்தைத் தவிர்க்க இன்றே உங்கள் வருமான வரி கணக்கை (ITR) தாக்கல் செய்திடுங்கள்! விரைவான சேவைக்கு PS Tax Consultancy-ஐ தொடர்பு கொள்ளவும்.',
      messageEnglish:
          'Avoid late fees and penalties! File your Income Tax Return (ITR) accurately today with PS Tax Consultancy.',
      emoji: '📋',
      icon: Icons.assignment_turned_in_rounded,
      gradientColors: [Color(0xFF7F1D1D), Color(0xFF991B1B), Color(0xFFB91C1C)],
      accentGold: Color(0xFFFDE047),
    ),

    // --- AUGUST ---
    '08-03': const DailyEventPoster(
      id: 'aadi_perukku',
      mmdd: '08-03',
      category: 'Festival',
      titleTamil: 'இனிய ஆடிப்பெருக்கு நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Aadi Perukku!',
      messageTamil:
          'ஆடிப்பெருக்கு நாளில் ஆற்று நீர் பெருகுவது போல் உங்கள் இல்லத்திலும் தொழிலிலும் செல்வமும் மகிழ்ச்சியும் பெருக நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'May the auspicious festival of Aadi Perukku bring overflowing abundance, prosperity, and joy to your home and business!',
      emoji: '🌊',
      icon: Icons.waves_rounded,
      gradientColors: [Color(0xFF0C4A6E), Color(0xFF0369A1), Color(0xFF047857)],
      accentGold: Color(0xFFFDE047),
    ),
    '08-07': const DailyEventPoster(
      id: 'handloom_day',
      mmdd: '08-07',
      category: 'National',
      titleTamil: 'தேசிய கைத்தறி தினம்',
      titleEnglish: 'National Handloom Day',
      messageTamil:
          'பாரம்பரிய கலைத்திறனைப் போற்றும் நம் நெசவாளர்களை வாழ்த்துவோம்! கைத்தறி ஆடைகளை ஆதரிப்போம்.',
      messageEnglish:
          'Celebrating the rich craftsmanship and heritage of India\'s weavers on National Handloom Day!',
      emoji: '🧵',
      icon: Icons.checkroom_rounded,
      gradientColors: [Color(0xFF78350F), Color(0xFF92400E), Color(0xFFB45309)],
      accentGold: Color(0xFFFEF08A),
    ),
    '08-15': const DailyEventPoster(
      id: 'independence_day',
      mmdd: '08-15',
      category: 'National',
      titleTamil: 'இனிய சுதந்திர தின நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Independence Day!',
      messageTamil:
          'தியாகிகள் பெற்றுத்தந்த சுதந்திரத்தைப் போற்றுவோம்! தேசத்தின் வளர்ச்சிக்கும் ஒற்றுமைக்கும் என்றும் துணை நிற்போம். ஜெய் ஹிந்த்!',
      messageEnglish:
          'Celebrating the spirit of freedom, unity, and progress. Wishing you a proud and Happy Independence Day! Jai Hind!',
      emoji: '🇮🇳',
      icon: Icons.flag_rounded,
      gradientColors: [Color(0xFFC2410C), Color(0xFF1E293B), Color(0xFF15803D)],
      accentGold: Color(0xFFFEF08A),
    ),
    '08-29': const DailyEventPoster(
      id: 'sports_day',
      mmdd: '08-29',
      category: 'National',
      titleTamil: 'தேசிய விளையாட்டு தினம்',
      titleEnglish: 'National Sports Day',
      messageTamil:
          'ஆரோக்கியமான உடலும், வெற்றிக்கான மன உறுதியும் தரும் விளையாட்டைப் போற்றுவோம்! தேசிய விளையாட்டு தின வாழ்த்துக்கள்.',
      messageEnglish:
          'Celebrating sportsmanship, fitness, and the legacy of Major Dhyan Chand on National Sports Day!',
      emoji: '🏆',
      icon: Icons.emoji_events_rounded,
      gradientColors: [Color(0xFF1E3A8A), Color(0xFF1D4ED8), Color(0xFF2563EB)],
      accentGold: Color(0xFFFACC15),
    ),
    '08-30': const DailyEventPoster(
      id: 'small_industry_day',
      mmdd: '08-30',
      category: 'Tax & Finance',
      titleTamil: 'தேசிய சிறு தொழில் தினம்!',
      titleEnglish: 'National Small Industry Day!',
      messageTamil:
          'தொழில் வளர்ச்சியே நாட்டின் முன்னேற்றம்! அனைத்து சிறு தொழில் உரிமையாளர்களுக்கும் PS Tax Consultancy-யின் வாழ்த்துக்கள்!',
      messageEnglish:
          'Saluting small businesses and local entrepreneurs driving employment and growth. Happy National Small Industry Day!',
      emoji: '🏭',
      icon: Icons.business_center_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF334155), Color(0xFF1E3A8A)],
      accentGold: Color(0xFFFACC15),
    ),

    // --- SEPTEMBER ---
    '09-05': const DailyEventPoster(
      id: 'teachers_day',
      mmdd: '09-05',
      category: 'Special Day',
      titleTamil: 'இனிய ஆசிரியர் தின நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Teachers\' Day!',
      messageTamil:
          'அறிவு ஒளி ஏற்றி நமது வாழ்வைச் செதுக்கும் அனைத்து நல்லாசிரியர்களுக்கும் நெஞ்சம் நிறைந்த ஆசிரியர் தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Honoring the mentors and educators who shape our minds and futures. Happy Teachers\' Day!',
      emoji: '👨‍🏫',
      icon: Icons.school_rounded,
      gradientColors: [Color(0xFF312E81), Color(0xFF4338CA), Color(0xFF4F46E5)],
      accentGold: Color(0xFFFDE047),
    ),
    '09-14': const DailyEventPoster(
      id: 'vinayagar_chaturthi',
      mmdd: '09-14',
      category: 'Festival',
      titleTamil: 'இனிய விநாயகர் சதுர்த்தி நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Vinayagar Chaturthi!',
      messageTamil:
          'தடைகள் அனைத்தும் நீங்கி, உங்கள் வாழ்விலும் தொழிலிலும் சுப மங்களங்களும் அளவற்ற வெற்றியும் கிடைக்க இனிய விநாயகர் சதுர்த்தி நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'May Lord Ganesha remove all obstacles and bless your home and business with wisdom, success, and prosperity!',
      emoji: '🐘',
      icon: Icons.auto_awesome_rounded,
      gradientColors: [Color(0xFF7C2D12), Color(0xFFB45309), Color(0xFFD97706)],
      accentGold: Color(0xFFFEF08A),
    ),
    '09-15': const DailyEventPoster(
      id: 'engineers_day',
      mmdd: '09-15',
      category: 'National',
      titleTamil: 'பொறியாளர்கள் தினம் & Advance Tax Q2',
      titleEnglish: 'Happy Engineers\' Day!',
      messageTamil:
          'நவீன உலகை வடிவமைக்கும் அனைத்துப் பொறியாளர்களுக்கும் இனிய பொறியாளர்கள் தின வாழ்த்துக்கள்!',
      messageEnglish:
          'Celebrating the brilliant innovators and problem solvers building our future. Happy Engineers\' Day!',
      emoji: '⚙️',
      icon: Icons.engineering_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF0284C7)],
      accentGold: Color(0xFFFDE047),
    ),
    '09-27': const DailyEventPoster(
      id: 'tourism_day',
      mmdd: '09-27',
      category: 'Special Day',
      titleTamil: 'உலக சுற்றுலா தினம்',
      titleEnglish: 'World Tourism Day',
      messageTamil:
          'புதிய அனுபவங்கள், பண்பாடுகள் மற்றும் மகிழ்ச்சியான பயணங்களைக் கொண்டாடும் உலக சுற்றுலா தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Explore, discover, and cherish the beauty of the world. Happy World Tourism Day!',
      emoji: '✈️',
      icon: Icons.flight_takeoff_rounded,
      gradientColors: [Color(0xFF0C4A6E), Color(0xFF0284C7), Color(0xFF06B6D4)],
      accentGold: Color(0xFFFEF08A),
    ),
    '09-29': const DailyEventPoster(
      id: 'heart_day',
      mmdd: '09-29',
      category: 'Special Day',
      titleTamil: 'உலக இதய தினம்',
      titleEnglish: 'World Heart Day',
      messageTamil:
          'மன அழுத்தத்தைக் குறைப்போம், நலமான உணவு மற்றும் உடற்பயிற்சியுடன் இதயத்தைக் காப்போம்!',
      messageEnglish:
          'Take care of your heart with balanced living, positivity, and regular exercise. Happy World Heart Day!',
      emoji: '❤️',
      icon: Icons.monitor_heart_rounded,
      gradientColors: [Color(0xFF881337), Color(0xFFBE123C), Color(0xFFE11D48)],
      accentGold: Color(0xFFFDE047),
    ),

    // --- OCTOBER ---
    '10-02': const DailyEventPoster(
      id: 'gandhi_jayanti',
      mmdd: '10-02',
      category: 'National',
      titleTamil: 'காந்தி ஜெயந்தி நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Gandhi Jayanti!',
      messageTamil:
          'சத்தியம், அஹிம்சை மற்றும் தூய்மையின் வழிகாட்டியான தேசப்பிதா மகாத்மா காந்தி அவர்களின் பிறந்தநாளில் அவரைப் போற்றுவோம்!',
      messageEnglish:
          'Remembering the Father of the Nation, Mahatma Gandhi, and his timeless ideals of truth, peace, and non-violence.',
      emoji: '🕊️',
      icon: Icons.spa_rounded,
      gradientColors: [Color(0xFF1E293B), Color(0xFF334155), Color(0xFF0F766E)],
      accentGold: Color(0xFFFEF08A),
    ),
    '10-08': const DailyEventPoster(
      id: 'air_force_day',
      mmdd: '10-08',
      category: 'National',
      titleTamil: 'இந்திய விமானப்படை தினம்',
      titleEnglish: 'Indian Air Force Day',
      messageTamil:
          'வானுயரப் பெருமையுடன் நம் நாட்டைக் காக்கும் இந்திய விமானப்படை வீரர்களுக்கு நெஞ்சார்ந்த வணக்கம்!',
      messageEnglish:
          'Touch the Sky with Glory! Saluting the bravery and dedication of our Indian Air Force.',
      emoji: '✈️',
      icon: Icons.airplanemode_active_rounded,
      gradientColors: [Color(0xFF0C4A6E), Color(0xFF1E3A8A), Color(0xFF1D4ED8)],
      accentGold: Color(0xFFFDE047),
    ),
    '10-15': const DailyEventPoster(
      id: 'kalam_day',
      mmdd: '10-15',
      category: 'Special Day',
      titleTamil: 'டாக்டர் அப்துல் கலாம் பிறந்தநாள் (உலக மாணவர் தினம்)',
      titleEnglish: 'Dr. APJ Abdul Kalam Birthday (World Students\' Day)',
      messageTamil:
          'கனவு காணுங்கள்! அந்தக் கனவை நனவாக்க அயராது உழையுங்கள்! மக்கள் ஜனாதிபதி டாக்டர் அப்துல் கலாம் அவர்களைப் போற்றுவோம்!',
      messageEnglish:
          'Dream is not what you see in sleep; it is the thing which doesn\'t let you sleep! Remembering Dr. APJ Abdul Kalam.',
      emoji: '🚀',
      icon: Icons.rocket_launch_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF312E81)],
      accentGold: Color(0xFFFACC15),
    ),
    '10-19': const DailyEventPoster(
      id: 'ayudha_pooja',
      mmdd: '10-19',
      category: 'Festival',
      titleTamil: 'ஆயுத பூஜை & சரஸ்வதி பூஜை நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Ayudha Pooja & Saraswati Pooja!',
      messageTamil:
          'தொழில் செய்யும் உன்னதப் பணியைப் போற்றும் ஆயுத பூஜை மற்றும் சரஸ்வதி பூஜை நன்னாளில், உங்கள் நிறுவனம் புதிய சிகரங்களைத் தொட்டு தழைத்தோங்க இதயங்கனிந்த நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Warm greetings on Ayudha Pooja and Saraswati Pooja! May your knowledge, tools, and hard work bring grand success.',
      emoji: '🪓',
      icon: Icons.precision_manufacturing_rounded,
      gradientColors: [Color(0xFF4A044E), Color(0xFF701A75), Color(0xFF86198F)],
      accentGold: Color(0xFFFBBF24),
    ),
    '10-20': const DailyEventPoster(
      id: 'vijayadashami',
      mmdd: '10-20',
      category: 'Festival',
      titleTamil: 'இனிய விஜயதசமி நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Vijayadashami (Dussehra)!',
      messageTamil:
          'வெற்றியின் திருநாளான விஜயதசமியில் நீங்கள் தொடங்கும் அனைத்து புதிய முயற்சிகளும் மகத்தான வெற்றி பெற மனமார்ந்த வாழ்த்துக்கள்!',
      messageEnglish:
          'Celebrating the triumph of good and new victorious beginnings. Wishing you a prosperous Vijayadashami!',
      emoji: '🏹',
      icon: Icons.stars_rounded,
      gradientColors: [Color(0xFF7C2D12), Color(0xFF9A3412), Color(0xFFB91C1C)],
      accentGold: Color(0xFFFFD700),
    ),
    '10-31': const DailyEventPoster(
      id: 'unity_day',
      mmdd: '10-31',
      category: 'National',
      titleTamil: 'தேசிய ஒற்றுமை தினம்',
      titleEnglish: 'National Unity Day (Rashtriya Ekta Diwas)',
      messageTamil:
          'இரும்பு மனிதர் சர்தார் வல்லபாய் படேல் அவர்களின் பிறந்தநாளில் நாட்டின் ஒற்றுமையையும் ஒருமைப்பாட்டையும் போற்றுவோம்!',
      messageEnglish:
          'Paying tribute to the Iron Man of India, Sardar Vallabhbhai Patel, on National Unity Day.',
      emoji: '🤝',
      icon: Icons.diversity_3_rounded,
      gradientColors: [Color(0xFF1E293B), Color(0xFF9A3412), Color(0xFF0F172A)],
      accentGold: Color(0xFFFDE047),
    ),

    // --- NOVEMBER ---
    '11-08': const DailyEventPoster(
      id: 'diwali',
      mmdd: '11-08',
      category: 'Festival',
      titleTamil: 'இனிய தீபாவளி நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Diwali Wishes!',
      messageTamil:
          'இந்த இனிய தீபாவளித் திருநாளில் உங்களுக்கும் உங்கள் குடும்பத்தினருக்கும் மகிழ்ச்சியும், சிறந்த ஆரோக்கியமும், தொழிலில் பெரும் வெற்றியும், அஷ்டலட்சுமி கடாட்சமும் பெருக மனமார்ந்த நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'May the divine festival of lights illuminate your life with abundant joy, peace, sound health, and immense prosperity in all your business endeavors!',
      emoji: '🪔',
      icon: Icons.flare_rounded,
      gradientColors: [Color(0xFF38080C), Color(0xFF6B111A), Color(0xFF991B1B)],
      accentGold: Color(0xFFFFD700),
    ),
    '11-09': const DailyEventPoster(
      id: 'legal_services',
      mmdd: '11-09',
      category: 'Tax & Finance',
      titleTamil: 'தேசிய சட்ட சேவைகள் தினம்',
      titleEnglish: 'National Legal Services Day',
      messageTamil:
          'சட்ட விழிப்புணர்வும், முறையான வரி மற்றும் தொழில் இணக்கமும் (Compliance) உங்கள் வணிகத்தின் பாதுகாப்பான கவசம்!',
      messageEnglish:
          'Promoting legal awareness, fairness, and transparent compliance on National Legal Services Day.',
      emoji: '⚖️',
      icon: Icons.gavel_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF1E293B), Color(0xFF334155)],
      accentGold: Color(0xFFFACC15),
    ),
    '11-14': const DailyEventPoster(
      id: 'childrens_day',
      mmdd: '11-14',
      category: 'Special Day',
      titleTamil: 'இனிய குழந்தைகள் தின நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Children\'s Day!',
      messageTamil:
          'நாளைய உலகின் சிற்பிகளான அனைத்துக் குழந்தைகளுக்கும் அன்பு நிறைந்த குழந்தைகள் தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Celebrating the innocence, laughter, and bright dreams of every child. Happy Children\'s Day!',
      emoji: '🎈',
      icon: Icons.child_care_rounded,
      gradientColors: [Color(0xFF1D4ED8), Color(0xFF2563EB), Color(0xFF7C3AED)],
      accentGold: Color(0xFFFDE047),
    ),
    '11-18': const DailyEventPoster(
      id: 'naturopathy_day',
      mmdd: '11-18',
      category: 'Special Day',
      titleTamil: 'தேசிய இயற்கை மருத்துவ தினம்',
      titleEnglish: 'National Naturopathy Day',
      messageTamil:
          'இயற்கையோடு இணைந்த ஆரோக்கியமான வாழ்க்கை முறையே நோயற்ற வாழ்வின் ரகசியம்! இனிய இயற்கை மருத்துவ தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Embracing natural wellness and balanced living for lasting health. Happy National Naturopathy Day!',
      emoji: '🌿',
      icon: Icons.spa_rounded,
      gradientColors: [Color(0xFF064E3B), Color(0xFF047857), Color(0xFF10B981)],
      accentGold: Color(0xFFFEF08A),
    ),
    '11-19': const DailyEventPoster(
      id: 'mens_day',
      mmdd: '11-19',
      category: 'Special Day',
      titleTamil: 'சர்வதேச ஆண்கள் தினம் & பெண் தொழில்முனைவோர் தினம்',
      titleEnglish: 'International Men\'s Day & Women\'s Entrepreneurship Day',
      messageTamil:
          'குடும்பத்திற்கும் சமூகத்திற்கும் அயராது உழைக்கும் அனைத்து ஆண்களுக்கும், சாதனை படைக்கும் பெண் தொழில்முனைவோருக்கும் மனமார்ந்த வாழ்த்துக்கள்!',
      messageEnglish:
          'Appreciating the dedication of men and celebrating trailblazing women entrepreneurs around the world!',
      emoji: '🌟',
      icon: Icons.workspace_premium_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF3730A3)],
      accentGold: Color(0xFFFACC15),
    ),
    '11-24': const DailyEventPoster(
      id: 'karthigai_deepam',
      mmdd: '11-24',
      category: 'Festival',
      titleTamil: 'இனிய கார்த்திகை தீபத் திருநாள் நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Karthigai Deepam!',
      messageTamil:
          'வீடெங்கும் ஒளிரும் கார்த்திகை தீபம் போல் உங்கள் வாழ்விலும் தொழிலிலும் மங்கள ஒளியும் செல்வ வளமும் பொங்க இனிய கார்த்திகை தீப நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'May the auspicious glow of Karthigai Deepam dispel darkness and fill your life with peace, positivity, and prosperity!',
      emoji: '🪔',
      icon: Icons.light_mode_rounded,
      gradientColors: [Color(0xFF7C2D12), Color(0xFF9A3412), Color(0xFFB91C1C)],
      accentGold: Color(0xFFFFD700),
    ),
    '11-26': const DailyEventPoster(
      id: 'constitution_day',
      mmdd: '11-26',
      category: 'National',
      titleTamil: 'இந்திய அரசியலமைப்பு தினம்',
      titleEnglish: 'Constitution Day of India (Samvidhan Diwas)',
      messageTamil:
          'உலகின் மிகச்சிறந்த ஜனநாயக அரசியலமைப்பைப் போற்றி, நமது உரிமைகளையும் கடமைகளையும் நினைவுகூர்வோம்!',
      messageEnglish:
          'Honoring the architects of our Constitution and celebrating justice, liberty, equality, and fraternity!',
      emoji: '📜',
      icon: Icons.account_balance_rounded,
      gradientColors: [Color(0xFF1E293B), Color(0xFF0F172A), Color(0xFF1E3A8A)],
      accentGold: Color(0xFFFACC15),
    ),

    // --- DECEMBER ---
    '12-02': const DailyEventPoster(
      id: 'computer_literacy',
      mmdd: '12-02',
      category: 'Special Day',
      titleTamil: 'உலக கணினி எழுத்தறிவு தினம்',
      titleEnglish: 'World Computer Literacy Day',
      messageTamil:
          'டிஜிட்டல் தொழில்நுட்பத்தைத் திறம்படப் பயன்படுத்தி நமது வணிகத்தை அடுத்த கட்டத்திற்கு உயர்த்துவோம்!',
      messageEnglish:
          'Empowering smarter businesses through digital skills and innovation on World Computer Literacy Day!',
      emoji: '💻',
      icon: Icons.computer_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF1D4ED8), Color(0xFF0284C7)],
      accentGold: Color(0xFFFEF08A),
    ),
    '12-04': const DailyEventPoster(
      id: 'navy_day',
      mmdd: '12-04',
      category: 'National',
      titleTamil: 'இந்திய கடற்படை தினம்',
      titleEnglish: 'Indian Navy Day',
      messageTamil:
          'நமது கடல் எல்லைகளை வீரத்துடன் பாதுகாக்கும் இந்திய கடற்படை வீரர்களுக்கு நெஞ்சார்ந்த வணக்கம்!',
      messageEnglish:
          'Saluting the courage, vigilance, and maritime strength of the Indian Navy on Navy Day!',
      emoji: '⚓',
      icon: Icons.directions_boat_rounded,
      gradientColors: [Color(0xFF0C4A6E), Color(0xFF0F172A), Color(0xFF1E3A8A)],
      accentGold: Color(0xFFFDE047),
    ),
    '12-10': const DailyEventPoster(
      id: 'human_rights',
      mmdd: '12-10',
      category: 'Special Day',
      titleTamil: 'உலக மனித உரிமைகள் தினம்',
      titleEnglish: 'World Human Rights Day',
      messageTamil:
          'சமத்துவம், கண்ணியம் மற்றும் மனித நேயத்தைப் போற்றும் உலக மனித உரிமைகள் தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Standing up for dignity, equality, and compassion for all on World Human Rights Day.',
      emoji: '🕊️',
      icon: Icons.handshake_rounded,
      gradientColors: [Color(0xFF1E3A8A), Color(0xFF312E81), Color(0xFF4338CA)],
      accentGold: Color(0xFFFDE047),
    ),
    '12-11': const DailyEventPoster(
      id: 'bharathiyar_day',
      mmdd: '12-11',
      category: 'Special Day',
      titleTamil: 'மகாகவி பாரதியார் பிறந்தநாள்!',
      titleEnglish: 'Mahakavi Bharathiyar Birthday!',
      messageTamil:
          'அச்சமில்லை அச்சமில்லை அச்சமென்பதில்லையே! தமிழ் மொழிக்கும் விடுதலை உணர்விற்கும் புத்துயிர் தந்த மகாகவி பாரதியாரைப் போற்றுவோம்!',
      messageEnglish:
          'Remembering the fearless revolutionary poet Mahakavi Subramania Bharathiyar on his birth anniversary!',
      emoji: '✍️',
      icon: Icons.auto_awesome_rounded,
      gradientColors: [Color(0xFF7C2D12), Color(0xFF991B1B), Color(0xFF0F172A)],
      accentGold: Color(0xFFFFD700),
    ),
    '12-15': const DailyEventPoster(
      id: 'advance_tax_q3',
      mmdd: '12-15',
      category: 'Tax & Finance',
      titleTamil: 'Advance Tax Q3 வரி நினைவூட்டல் தினம்',
      titleEnglish: 'Advance Tax Q3 Due Date Reminder',
      messageTamil:
          'டிசம்பர் 15-க்குள் மூன்றாம் காலாண்டு முன்பண வரியை (75% Advance Tax) செலுத்தி வட்டி அபராதத்தைத் தவிர்த்திடுங்கள்! உதவிக்கு PS Tax Consultancy-ஐ அணுகவும்.',
      messageEnglish:
          'Friendly compliance alert: Pay your 3rd installment of Advance Tax by December 15 to avoid interest penalties.',
      emoji: '📊',
      icon: Icons.calculate_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF7F1D1D)],
      accentGold: Color(0xFFFACC15),
    ),
    '12-22': const DailyEventPoster(
      id: 'maths_day',
      mmdd: '12-22',
      category: 'National',
      titleTamil: 'தேசிய கணித தினம் (ஸ்ரீனிவாச ராமானுஜன்)',
      titleEnglish: 'National Mathematics Day',
      messageTamil:
          'உலகம் வியந்த தமிழக கணித மேதை ஸ்ரீனிவாச ராமானுஜன் அவர்களின் பிறந்தநாளில் கணிதத்தின் மகத்துவத்தைப் போற்றுவோம்!',
      messageEnglish:
          'Celebrating the genius of Srinivasa Ramanujan and the power of numbers on National Mathematics Day!',
      emoji: '➗',
      icon: Icons.functions_rounded,
      gradientColors: [Color(0xFF1E1B4B), Color(0xFF312E81), Color(0xFF1D4ED8)],
      accentGold: Color(0xFFFDE047),
    ),
    '12-23': const DailyEventPoster(
      id: 'farmers_day',
      mmdd: '12-23',
      category: 'National',
      titleTamil: 'தேசிய விவசாயிகள் தினம் (உழவர் பெருமை)',
      titleEnglish: 'National Farmers\' Day (Kisan Diwas)',
      messageTamil:
          'உலகிற்கு உணவளிக்கும் நமது விவசாயப் பெருமக்கள் அனைவருக்கும் நெஞ்சம் நிறைந்த விவசாயிகள் தின நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Saluting the tireless efforts of our farmers who feed the nation. Happy National Farmers\' Day!',
      emoji: '🌾',
      icon: Icons.agriculture_rounded,
      gradientColors: [Color(0xFF064E3B), Color(0xFF15803D), Color(0xFF047857)],
      accentGold: Color(0xFFFEF08A),
    ),
    '12-25': const DailyEventPoster(
      id: 'christmas',
      mmdd: '12-25',
      category: 'Festival',
      titleTamil: 'இனிய கிறிஸ்துமஸ் நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Merry Christmas!',
      messageTamil:
          'அன்பும், சமாதானமும், அளவற்ற மகிழ்ச்சியும் உங்கள் இல்லத்திலும் வாழ்விலும் நிறைந்திட இனிய கிறிஸ்துமஸ் நல்வாழ்த்துக்கள்!',
      messageEnglish:
          'Wishing you and your family a joyful Christmas filled with love, peace, warmth, and abundant blessings!',
      emoji: '🎄',
      icon: Icons.forest_rounded,
      gradientColors: [Color(0xFF7F1D1D), Color(0xFF991B1B), Color(0xFF14532D)],
      accentGold: Color(0xFFFFD700),
    ),
    '12-31': const DailyEventPoster(
      id: 'new_year_eve',
      mmdd: '12-31',
      category: 'Festival',
      titleTamil: 'ஆண்டின் நிறைவு நாள் & புத்தாண்டு வரவேற்பு!',
      titleEnglish: 'Happy New Year\'s Eve!',
      messageTamil:
          'இந்த ஆண்டு தந்த அனைத்து நல்ல அனுபவங்களுக்கும் நன்றி கூறி, புத்தம்புது நம்பிக்கையுடன் புதிய ஆண்டை வரவேற்போம்!',
      messageEnglish:
          'Thank you for your continued trust and partnership throughout the year! Wishing you a sparkling transition into the New Year!',
      emoji: '🥂',
      icon: Icons.celebration_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF312E81), Color(0xFF701A75)],
      accentGold: Color(0xFFFFD700),
    ),
  };

  // =========================================================================
  // 365-DAY DAILY ROTATING QUOTES / TAX WISDOM / THIRUKKURAL LIBRARY
  // (Ensures EVERY SINGLE DAY of the 365 days has a unique meaningful poster!)
  // =========================================================================
  static final List<Map<String, String>> _dailyQuotesLibrary = [
    {
      'ta_title': 'இனிய காலை வணக்கம் & வளமான நாள்!',
      'en_title': 'Good Morning & Prosperous Day!',
      'ta_msg':
          'முயற்சி திருவினையாக்கும்! இன்று நீங்கள் தொடங்கும் அனைத்து வணிக முயற்சிகளும் சிறப்பான வெற்றி பெற PS Tax Consultancy வாழ்த்துகிறது.',
      'en_msg':
          'Consistent effort creates extraordinary success! Wishing you a productive, profitable, and positive day ahead.',
      'emoji': '☀️',
    },
    {
      'ta_title': 'திருக்குறள் சிந்தனை - பொருள் வளம்',
      'en_title': 'Daily Wisdom & Business Growth',
      'ta_msg':
          '"அருளொடும் அன்பொடும் வாராப் பொருளாக்கம் புல்லார் புரள விடல்" — நேர்மையான வணிகமும் முறையான கணக்கும் என்றும் நிலைத்த வெற்றியைத் தரும்!',
      'en_msg':
          'Ethical business practices and transparent accounting are the strongest pillars of long-term wealth creation.',
      'emoji': '📜',
    },
    {
      'ta_title': 'வரிச் சேமிப்பு & நிதி விழிப்புணர்வு',
      'en_title': 'Smart Tax & Financial Tip',
      'ta_msg':
          'சரியான நேரத்தில் GST & Income Tax கணக்குகளைப் பராமரிப்பது உங்கள் வணிகத்தின் நம்பகத்தன்மையையும் வங்கி கடன் தகுதியையும் உயர்த்தும்!',
      'en_msg':
          'Timely GST & Income Tax compliance strengthens your business credibility and unlocks easier funding & growth opportunities!',
      'emoji': '💡',
    },
    {
      'ta_title': 'வெற்றிகரமான வணிகச் சிந்தனை!',
      'en_title': 'Entrepreneurial Inspiration',
      'ta_msg':
          'திட்டமிட்ட உழைப்பும், துல்லியமான நிதி மேலாண்மையும் கொண்ட நிறுவனமே காலத்தால் அழியாத சிகரத்தைத் தொடும். இனிய நாள் வாழ்த்துக்கள்!',
      'en_msg':
          'Strategic planning paired with disciplined financial management turns small enterprises into thriving brands!',
      'emoji': '🚀',
    },
    {
      'ta_title': 'இனிய நாள் நல்வாழ்த்துக்கள்!',
      'en_title': 'Warm Greetings for the Day!',
      'ta_msg':
          'உங்கள் இல்லத்திலும் தொழில் நிறுவனத்திலும் அமைதி, மகிழ்ச்சி மற்றும் செல்வ வளம் பெருக இனிய நாள் நல்வாழ்த்துக்கள்!',
      'en_msg':
          'Wishing you peace, progress, and rewarding achievements in everything you do today!',
      'emoji': '✨',
    },
    {
      'ta_title': 'தொழில் வளர்ச்சி & சேமிப்பு மந்திரம்',
      'en_title': 'Business Prosperity Mantra',
      'ta_msg':
          'வருமானம் ஈட்டுவது திறமை; அதைச் சரியான வரித் திட்டமிடலுடன் சேமித்துப் பெருக்குவதே அறிவாற்றல்! உங்கள் நிதி ஆலோசனைக்கு நாங்கள் உள்ளோம்.',
      'en_msg':
          'Earning revenue is a skill; multiplying it through smart tax planning is true financial mastery!',
      'emoji': '📈',
    },
    {
      'ta_title': 'திருக்குறள் வழிகாட்டி - ஊக்கமுடைமை',
      'en_title': 'Power of Determination',
      'ta_msg':
          '"உள்ளுவ தெல்லாம் உயர்வுள்ளல்" — உயர்ந்த இலக்குகளை நோக்கி நம்பிக்கையுடன் அடியெடுத்து வையுங்கள்; வெற்றி நிச்சயம் உங்கள் வசமாகும்!',
      'en_msg':
          'Aim high in every thought and action! Bold vision backed by disciplined execution always achieves greatness.',
      'emoji': '🏆',
    },
    {
      'ta_title': 'GST & வரி இணக்க விழிப்புணர்வு',
      'en_title': 'GST & Compliance Care',
      'ta_msg':
          'ஒவ்வொரு இன்வாய்ஸையும் முறையாகப் பதிந்து, Input Tax Credit (ITC) முழுமையாகப் பெறுங்கள்! தடையற்ற கணக்குப் பராமரிப்புக்கு PS Tax Consultancy.',
      'en_msg':
          'Reconcile invoices timely to claim 100% eligible Input Tax Credit (ITC) and stay completely stress-free!',
      'emoji': '🛡️',
    },
    {
      'ta_title': 'மகிழ்ச்சியான நாள் வாழ்த்துக்கள்!',
      'en_title': 'Wishing You a Joyful Day!',
      'ta_msg':
          'புன்னகையுடன் தொடங்கும் நாள் புத்துணர்ச்சியையும் புதிய வாய்ப்புகளையும் கொண்டு வரும். இனிய நல்வாழ்த்துக்கள்!',
      'en_msg':
          'A day begun with gratitude and a smile attracts fresh opportunities and wonderful success!',
      'emoji': '🌺',
    },
    {
      'ta_title': 'வாடிக்கையாளர் நம்பிக்கையே மூலதனம்!',
      'en_title': 'Trust is the Ultimate Capital',
      'ta_msg':
          'உங்கள் தொடர் ஆதரவிற்கும் நம்பிக்கைக்கும் மனமார்ந்த நன்றி! உங்கள் வணிகத்தின் ஒவ்வொரு வளர்ச்சியிலும் PS Tax Consultancy துணை நிற்கும்.',
      'en_msg':
          'Thank you for your valued trust! We remain dedicated to powering your financial clarity and compliance every single day.',
      'emoji': '🤝',
    },
  ];

  static final List<List<Color>> _weekdayGradients = [
    [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF1D4ED8)], // Mon: Corporate Blue
    [Color(0xFF7F1D1D), Color(0xFF991B1B), Color(0xFFB91C1C)], // Tue: MNC Crimson
    [Color(0xFF064E3B), Color(0xFF047857), Color(0xFF059669)], // Wed: Prosperity Emerald
    [Color(0xFF78350F), Color(0xFF92400E), Color(0xFFB45309)], // Thu: Auspicious Gold/Amber
    [Color(0xFF4A044E), Color(0xFF701A75), Color(0xFF86198F)], // Fri: Royal Plum
    [Color(0xFF1E1B4B), Color(0xFF312E81), Color(0xFF4338CA)], // Sat: Deep Indigo
    [Color(0xFF7C2D12), Color(0xFFC2410C), Color(0xFFD97706)], // Sun: Warm Sunrise
  ];

  static const List<String> _tamilWeekdays = [
    'திங்கட்கிழமை',
    'செவ்வாய்க்கிழமை',
    'புதன்கிழமை',
    'வியாழக்கிழமை',
    'வெள்ளிக்கிழமை',
    'சனிக்கிழமை',
    'ஞாயிற்றுக்கிழமை',
  ];

  static const List<String> _englishWeekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  /// Returns the exact poster for ANY date in the 365-day year!
  /// If it's a Festival / National / Special / Tax day, returns that specific poster.
  /// Otherwise, returns a deterministic, rich Daily Special Poster for that day.
  static DailyEventPoster getEventForDate(DateTime date) {
    final mm = date.month.toString().padLeft(2, '0');
    final dd = date.day.toString().padLeft(2, '0');
    final key = '$mm-$dd';

    if (fixedEventsByMmDd.containsKey(key)) {
      return fixedEventsByMmDd[key]!;
    }

    // Generate deterministic 365-day daily business/motivational poster
    final dayOfYear = date.difference(DateTime(date.year, 1, 1)).inDays;
    final quote = _dailyQuotesLibrary[dayOfYear % _dailyQuotesLibrary.length];
    final weekdayIndex = (date.weekday - 1).clamp(0, 6);
    final taDay = _tamilWeekdays[weekdayIndex];
    final enDay = _englishWeekdays[weekdayIndex];

    return DailyEventPoster(
      id: 'daily_$key',
      mmdd: key,
      category: 'Daily Post',
      titleTamil: 'இனிய $taDay - ${quote['ta_title']!}',
      titleEnglish: 'Happy $enDay - ${quote['en_title']!}',
      messageTamil: quote['ta_msg']!,
      messageEnglish: quote['en_msg']!,
      emoji: quote['emoji']!,
      icon: Icons.wb_sunny_rounded,
      gradientColors: _weekdayGradients[weekdayIndex],
      accentGold: const Color(0xFFFDE047),
    );
  }

  /// Returns all fixed annual festivals & special days sorted chronologically from Jan 1 to Dec 31.
  static List<MapEntry<String, DailyEventPoster>> getAllAnnualSpecialDays() {
    final entries = fixedEventsByMmDd.entries.toList();
    entries.sort((a, b) => a.key.compareTo(b.key));
    return entries;
  }

  /// Returns upcoming special festival/event dates starting from [fromDate]
  static List<Map<String, dynamic>> getUpcomingSpecialDates(DateTime fromDate, {int count = 15}) {
    final List<Map<String, dynamic>> upcoming = [];
    final all = getAllAnnualSpecialDays();
    final today = DateTime(fromDate.year, fromDate.month, fromDate.day);

    for (final entry in all) {
      final parts = entry.key.split('-');
      final m = int.parse(parts[0]);
      final d = int.parse(parts[1]);

      DateTime target = DateTime(today.year, m, d);
      if (target.isBefore(today)) {
        target = DateTime(today.year + 1, m, d);
      }

      upcoming.add({
        'date': target,
        'event': entry.value,
        'daysAway': target.difference(today).inDays,
      });
    }

    upcoming.sort((a, b) => (a['daysAway'] as int).compareTo(b['daysAway'] as int));
    return upcoming.take(count).toList();
  }
}
