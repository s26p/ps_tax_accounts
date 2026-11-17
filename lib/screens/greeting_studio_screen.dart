import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../database/database_helper.dart';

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

class GreetingTemplate {
  final GreetingOccasion occasion;
  final String titleTamil;
  final String titleEnglish;
  final String defaultMessageTamil;
  final String defaultMessageEnglish;
  final IconData icon;
  final List<Color> gradientColors;
  final Color accentGold;
  final String emoji;

  const GreetingTemplate({
    required this.occasion,
    required this.titleTamil,
    required this.titleEnglish,
    required this.defaultMessageTamil,
    required this.defaultMessageEnglish,
    required this.icon,
    required this.gradientColors,
    required this.accentGold,
    required this.emoji,
  });
}

class GreetingStudioScreen extends StatefulWidget {
  final Map<String, dynamic>? initialCustomer;
  final GreetingOccasion? initialOccasion;

  const GreetingStudioScreen({
    super.key,
    this.initialCustomer,
    this.initialOccasion,
  });

  @override
  State<GreetingStudioScreen> createState() => _GreetingStudioScreenState();
}

class _GreetingStudioScreenState extends State<GreetingStudioScreen> {
  final GlobalKey _cardKey = GlobalKey();

  static const Color primaryRed = Color(0xFFB91C1C);
  static const Color darkBlack = Color(0xFF0F172A);

  List<Map<String, dynamic>> _customers = [];
  Map<String, dynamic>? _selectedCustomer;
  late TextEditingController _recipientNameController;
  late TextEditingController _customMessageController;

  late GreetingOccasion _selectedOccasion;
  bool _isTamilLanguage = true;
  bool _isExporting = false;

  // Company profile details for footer
  String _businessName = 'PS TAX CONSULTANCY';
  String _ownerName = 'வரி ஆலோசகர்';
  String _businessMobile = '';
  String _businessEmail = '';
  String _businessAddress = '';

  final List<GreetingTemplate> _templates = const [
    GreetingTemplate(
      occasion: GreetingOccasion.diwali,
      titleTamil: 'இனிய தீபாவளி நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Diwali Wishes!',
      defaultMessageTamil:
          'இந்த இனிய தீபாவளித் திருநாளில் உங்களுக்கும் உங்கள் குடும்பத்தினருக்கும் மகிழ்ச்சியும், சிறந்த ஆரோக்கியமும், தொழிலில் பெரும் வெற்றியும், அஷ்டலட்சுமி கடாட்சமும் பெருக மனமார்ந்த நல்வாழ்த்துக்கள்!',
      defaultMessageEnglish:
          'May the divine festival of lights illuminate your life with abundant joy, peace, sound health, and immense prosperity in all your business endeavors!',
      icon: Icons.flare_rounded,
      gradientColors: [Color(0xFF38080C), Color(0xFF6B111A), Color(0xFF991B1B)],
      accentGold: Color(0xFFFFD700),
      emoji: '🪔',
    ),
    GreetingTemplate(
      occasion: GreetingOccasion.pongal,
      titleTamil: 'இனிய தைப்பொங்கல் நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Pongal Wishes!',
      defaultMessageTamil:
          'பொங்கும் பொங்கல் போல் உங்கள் வாழ்விலும் இல்லத்திலும் மகிழ்ச்சியும், செல்வமும், தொழிலில் புதிய சாதனைகளும் பொங்கிப் பெருக இனிய உழவர் திருநாள் மற்றும் தைப்பொங்கல் நல்வாழ்த்துக்கள்!',
      defaultMessageEnglish:
          'Wishing you and your family a blessed and joyous Pongal! May this harvest festival bring endless happiness, vibrant health, and extraordinary business growth.',
      icon: Icons.wb_sunny_rounded,
      gradientColors: [Color(0xFF0F3B26), Color(0xFF1E5E3D), Color(0xFF2D7A4F)],
      accentGold: Color(0xFFFFE066),
      emoji: '🌾',
    ),
    GreetingTemplate(
      occasion: GreetingOccasion.birthday,
      titleTamil: 'இனிய பிறந்தநாள் நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Birthday!',
      defaultMessageTamil:
          'இனிய பிறந்தநாள் நல்வாழ்த்துக்கள்! உங்கள் வாழ்வில் அனைத்து நற்கனவுகளும் ஈடேறி, நீண்ட ஆயுள், நிறைந்த செல்வம், நல்வாழ்வு மற்றும் தொழிலில் மேன்மேலும் பல வெற்றிகள் பெற வாழ்த்துகிறோம்!',
      defaultMessageEnglish:
          'Wishing you a very Happy Birthday! May your special day and the year ahead be filled with great happiness, good health, continuous success, and prosperity.',
      icon: Icons.cake_rounded,
      gradientColors: [Color(0xFF1E1B4B), Color(0xFF312E81), Color(0xFF4338CA)],
      accentGold: Color(0xFFFDE047),
      emoji: '🎂',
    ),
    GreetingTemplate(
      occasion: GreetingOccasion.newYear,
      titleTamil: 'இனிய புத்தாண்டு நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy New Year Wishes!',
      defaultMessageTamil:
          'பிறக்கும் புத்தாண்டு உங்களுக்கு புதிய நம்பிக்கைகளையும், அளவற்ற மகிழ்ச்சியையும், நிதி மற்றும் தொழில் வளர்ச்சியையும் வாரி வழங்க மனமார்ந்த புத்தாண்டு வாழ்த்துக்கள்!',
      defaultMessageEnglish:
          'Wishing you and your loved ones a sparkling New Year! May it bring fresh opportunities, happiness, and outstanding growth to your business.',
      icon: Icons.celebration_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF1E293B), Color(0xFF334155)],
      accentGold: Color(0xFFFACC15),
      emoji: '✨',
    ),
    GreetingTemplate(
      occasion: GreetingOccasion.ayudhaPooja,
      titleTamil: 'ஆயுத பூஜை & விஜயதசமி வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Ayudha Pooja & Vijayadashami!',
      defaultMessageTamil:
          'தொழில் செய்யும் உன்னதப் பணியைப் போற்றும் ஆயுத பூஜை மற்றும் விஜயதசமி நன்னாளில், உங்கள் நிறுவனம் புதிய சிகரங்களைத் தொட்டு தழைத்தோங்க இதயங்கனிந்த நல்வாழ்த்துக்கள்!',
      defaultMessageEnglish:
          'Warm greetings on Ayudha Pooja and Vijayadashami! May your dedication, tools, and intellect usher in monumental growth and victory in business.',
      icon: Icons.precision_manufacturing_rounded,
      gradientColors: [Color(0xFF4A044E), Color(0xFF701A75), Color(0xFF86198F)],
      accentGold: Color(0xFFFBBF24),
      emoji: '🪓',
    ),
    GreetingTemplate(
      occasion: GreetingOccasion.tamilNewYear,
      titleTamil: 'இனிய தமிழ்ப் புத்தாண்டு வாழ்த்துக்கள்!',
      titleEnglish: 'Happy Tamil New Year!',
      defaultMessageTamil:
          'மங்கலங்கள் அனைத்தும் தந்து, உங்கள் வாழ்விலும் இல்லத்திலும் செல்வச் செழிப்பும் அமைதியும் நிலைத்திருக்க இனிய சித்திரை தமிழ்ப் புத்தாண்டு நல்வாழ்த்துக்கள்!',
      defaultMessageEnglish:
          'Warmest Puthandu greetings! May this Tamil New Year shower abundant peace, sound health, and thriving prosperity upon you and your enterprise.',
      icon: Icons.local_florist_rounded,
      gradientColors: [Color(0xFF78350F), Color(0xFF92400E), Color(0xFFB45309)],
      accentGold: Color(0xFFFDE68A),
      emoji: '🌺',
    ),
    GreetingTemplate(
      occasion: GreetingOccasion.financialYear,
      titleTamil: 'புதிய நிதியாண்டு நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Happy New Financial Year!',
      defaultMessageTamil:
          'தொடங்கும் புதிய நிதியாண்டில் உங்கள் வணிகம் பிரம்மாண்ட வளர்ச்சி அடைந்து, மிகச் சரியான வரி மேலாண்மையுடன் அதிக லாபம் ஈட்ட PS Tax Consultancy-யின் இனிய வாழ்த்துக்கள்!',
      defaultMessageEnglish:
          'Wishing you a financially rewarding, fully compliant, and tremendously successful New Financial Year! Let us partner for your continued financial growth.',
      icon: Icons.trending_up_rounded,
      gradientColors: [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF1D4ED8)],
      accentGold: Color(0xFF93C5FD),
      emoji: '📈',
    ),
    GreetingTemplate(
      occasion: GreetingOccasion.nationalDay,
      titleTamil: 'தேசிய தின நல்வாழ்த்துக்கள்!',
      titleEnglish: 'Independence & Republic Day Wishes!',
      defaultMessageTamil:
          'நம் நாட்டின் விடுதலை, இறையாண்மை மற்றும் பெருமையை போற்றும் இந்த நன்னாளில் அனைவருக்கும் இனிய தேசிய தின நல்வாழ்த்துக்கள்!',
      defaultMessageEnglish:
          'Proudly celebrating the spirit and glory of our great nation. Wishing you a joyous Independence / Republic Day!',
      icon: Icons.flag_rounded,
      gradientColors: [Color(0xFF9A3412), Color(0xFF1E293B), Color(0xFF166534)],
      accentGold: Color(0xFFFEF08A),
      emoji: '🇮🇳',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _selectedOccasion = widget.initialOccasion ?? GreetingOccasion.diwali;
    _selectedCustomer = widget.initialCustomer;

    final initialName = _getInitialRecipientName();
    _recipientNameController = TextEditingController(text: initialName);

    final currentTpl = _currentTemplate;
    _customMessageController = TextEditingController(
      text: _isTamilLanguage
          ? currentTpl.defaultMessageTamil
          : currentTpl.defaultMessageEnglish,
    );

    _loadData();
  }

  @override
  void dispose() {
    _recipientNameController.dispose();
    _customMessageController.dispose();
    super.dispose();
  }

  GreetingTemplate get _currentTemplate {
    return _templates.firstWhere(
      (t) => t.occasion == _selectedOccasion,
      orElse: () => _templates.first,
    );
  }

  String _getInitialRecipientName() {
    if (_selectedCustomer != null) {
      final name = (_selectedCustomer!['name'] ??
              _selectedCustomer!['customer_name'] ??
              '')
          .toString()
          .trim();
      final business = (_selectedCustomer!['business_name'] ?? '').toString().trim();
      if (business.isNotEmpty && name.isNotEmpty) {
        return '$name ($business)';
      }
      return name.isNotEmpty ? name : business;
    }
    return 'அனைத்து நல் உள்ளங்களுக்கும்';
  }

  Future<void> _loadData() async {
    try {
      final custs = await DatabaseHelper.instance.getCustomers();
      final prefs = await SharedPreferences.getInstance();

      if (!mounted) return;
      setState(() {
        _customers = custs;
        _businessName = prefs.getString('business_name') ?? 'PS TAX CONSULTANCY';
        _ownerName = prefs.getString('owner_name') ?? 'வரி ஆலோசகர்';
        _businessMobile = prefs.getString('business_mobile') ??
            prefs.getString('business_whatsapp') ??
            '';
        _businessEmail = prefs.getString('business_email') ?? '';
        _businessAddress = prefs.getString('business_address') ?? '';
      });
    } catch (_) {}
  }

  void _onOccasionChanged(GreetingOccasion occasion) {
    setState(() {
      _selectedOccasion = occasion;
      final tpl = _currentTemplate;
      _customMessageController.text = _isTamilLanguage
          ? tpl.defaultMessageTamil
          : tpl.defaultMessageEnglish;
    });
  }

  void _onLanguageToggled(bool isTamil) {
    setState(() {
      _isTamilLanguage = isTamil;
      final tpl = _currentTemplate;
      _customMessageController.text = isTamil
          ? tpl.defaultMessageTamil
          : tpl.defaultMessageEnglish;
    });
  }

  void _selectCustomer(Map<String, dynamic>? cust) {
    setState(() {
      _selectedCustomer = cust;
      if (cust != null) {
        final name = (cust['name'] ?? cust['customer_name'] ?? '').toString().trim();
        final business = (cust['business_name'] ?? '').toString().trim();
        if (business.isNotEmpty && name.isNotEmpty) {
          _recipientNameController.text = '$name ($business)';
        } else if (name.isNotEmpty) {
          _recipientNameController.text = name;
        } else {
          _recipientNameController.text = business;
        }
      } else {
        _recipientNameController.text = _isTamilLanguage
            ? 'அனைத்து நல் உள்ளங்களுக்கும்'
            : 'Valued Clients & Friends';
      }
    });
  }

  // ============================================================
  // CAPTURE WIDGET TO HIGH-RES PNG
  // ============================================================

  Future<Uint8List?> _captureCardImage() async {
    try {
      final boundary =
          _cardKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return null;

      final ui.Image image = await boundary.toImage(pixelRatio: 3.0);
      final ByteData? byteData =
          await image.toByteData(format: ui.ImageByteFormat.png);
      return byteData?.buffer.asUint8List();
    } catch (e) {
      debugPrint('Error capturing greeting card: $e');
      return null;
    }
  }

  // ============================================================
  // SHARE VIA WHATSAPP / SHAREPLUS
  // ============================================================

  Future<void> _shareGreeting({bool directWhatsApp = false}) async {
    if (_isExporting) return;
    setState(() => _isExporting = true);

    try {
      final bytes = await _captureCardImage();
      if (bytes == null) {
        throw Exception('Could not generate greeting image');
      }

      final tpl = _currentTemplate;
      final cleanTitle = (_isTamilLanguage ? tpl.titleTamil : tpl.titleEnglish)
          .replaceAll('!', '')
          .replaceAll(' ', '_');
      final fileName = 'PS_TAX_GREETING_${cleanTitle}_${DateTime.now().millisecondsSinceEpoch}.png';

      final tempDir = await getTemporaryDirectory();
      final file = File('${tempDir.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);

      final recipient = _recipientNameController.text.trim();
      final message = _customMessageController.text.trim();
      final caption = '*${_isTamilLanguage ? tpl.titleTamil : tpl.titleEnglish}*\n\n'
          'அன்பார்ந்த *$recipient*,\n\n'
          '$message\n\n'
          'இவண்:\n'
          '*$_businessName*\n'
          '${_ownerName.isNotEmpty ? '$_ownerName\n' : ''}'
          '${_businessMobile.isNotEmpty ? 'Ph: $_businessMobile\n' : ''}'
          '${_businessEmail.isNotEmpty ? 'Email: $_businessEmail' : ''}';

      final recipientPhone = _selectedCustomer?['mobile']?.toString().trim() ?? '';

      if (directWhatsApp && recipientPhone.isNotEmpty) {
        // Direct WhatsApp with text (and user can also attach the saved image)
        String cleanPhone = recipientPhone.replaceAll(RegExp(r'[^0-9]'), '');
        if (cleanPhone.length == 10) {
          cleanPhone = '91$cleanPhone';
        }
        final whatsappUri = Uri.parse(
          'https://wa.me/$cleanPhone?text=${Uri.encodeComponent(caption)}',
        );

        if (await canLaunchUrl(whatsappUri)) {
          await launchUrl(whatsappUri, mode: LaunchMode.externalApplication);
        }
      }

      // Open Android Share Sheet with image and caption so user can send via WhatsApp with image
      await SharePlus.instance.share(
        ShareParams(
          text: caption,
          subject: _isTamilLanguage ? tpl.titleTamil : tpl.titleEnglish,
          files: [
            XFile(file.path, name: fileName, mimeType: 'image/png'),
          ],
          fileNameOverrides: [fileName],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to share greeting: $e'),
            backgroundColor: primaryRed,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  // ============================================================
  // BUILD SCREEN
  // ============================================================

  @override
  Widget build(BuildContext context) {
    final tpl = _currentTemplate;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: darkBlack,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Festival & Greetings Studio',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Text(
              'வாழ்த்து அட்டை உருவாக்கம் • PS Tax Consultancy',
              style: TextStyle(fontSize: 10, color: Colors.white70),
            ),
          ],
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // OCCASION CAROUSEL
            const Text(
              'Choose Occasion / பண்டிகை வாழ்த்து:',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: darkBlack,
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 48,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _templates.length,
                separatorBuilder: (context, index) => const SizedBox(width: 8),
                itemBuilder: (ctx, i) {
                  final t = _templates[i];
                  final isSelected = t.occasion == _selectedOccasion;
                  return ChoiceChip(
                    avatar: Text(t.emoji, style: const TextStyle(fontSize: 16)),
                    label: Text(
                      _isTamilLanguage ? t.titleTamil.split(' ').first : t.titleEnglish.split(' ').first,
                      style: TextStyle(
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                        color: isSelected ? Colors.white : darkBlack,
                      ),
                    ),
                    selected: isSelected,
                    selectedColor: primaryRed,
                    backgroundColor: Colors.white,
                    side: BorderSide(
                      color: isSelected ? primaryRed : Colors.grey.shade300,
                    ),
                    onSelected: (selected) {
                      if (selected) {
                        _onOccasionChanged(t.occasion);
                      }
                    },
                  );
                },
              ),
            ),

            const SizedBox(height: 18),

            // CUSTOMER SELECTION & LANGUAGE BAR
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Recipient / வாடிக்கையாளர்:',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      // Language Toggle
                      Row(
                        children: [
                          GestureDetector(
                            onTap: () => _onLanguageToggled(true),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: _isTamilLanguage ? primaryRed : Colors.grey.shade100,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'தமிழ்',
                                style: TextStyle(
                                  color: _isTamilLanguage ? Colors.white : Colors.black87,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          GestureDetector(
                            onTap: () => _onLanguageToggled(false),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: !_isTamilLanguage ? primaryRed : Colors.grey.shade100,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'English',
                                style: TextStyle(
                                  color: !_isTamilLanguage ? Colors.white : Colors.black87,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<Map<String, dynamic>?>(
                    key: ValueKey(_selectedCustomer?['id'] ?? 'none'),
                    initialValue: _selectedCustomer,
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      hintText: 'Select registered customer (optional)',
                    ),
                    items: [
                      const DropdownMenuItem<Map<String, dynamic>?>(
                        value: null,
                        child: Text('All Clients / பொதுவான வாழ்த்து'),
                      ),
                      ..._customers.map((c) {
                        final name = c['name']?.toString() ?? 'Client';
                        final biz = c['business_name']?.toString() ?? '';
                        return DropdownMenuItem<Map<String, dynamic>?>(
                          value: c,
                          child: Text(
                            biz.isNotEmpty ? '$name ($biz)' : name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }),
                    ],
                    onChanged: (val) => _selectCustomer(val),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _recipientNameController,
                    decoration: InputDecoration(
                      labelText: 'Name on Greeting Card / பெயர்',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      prefixIcon: const Icon(Icons.person_outline, size: 20),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _customMessageController,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: 'Custom Wishes / வாழ்த்துச் செய்தி',
                      isDense: true,
                      contentPadding: const EdgeInsets.all(12),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 20),

            // LIVE CARD PREVIEW (REPAINT BOUNDARY)
            const Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Live Card Preview (நேரலைக் காட்சி):',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: darkBlack,
                  ),
                ),
                Text(
                  '3x HD Quality',
                  style: TextStyle(fontSize: 11, color: Colors.grey, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 10),

            Center(
              child: RepaintBoundary(
                key: _cardKey,
                child: _buildGreetingCardWidget(tpl),
              ),
            ),

            const SizedBox(height: 24),

            // ACTION BUTTONS
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF25D366),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  elevation: 2,
                ),
                icon: _isExporting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.share_rounded, size: 22),
                label: Text(
                  _isExporting ? 'Generating HD Image...' : 'Share Card Image on WhatsApp',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                onPressed: _isExporting ? null : () => _shareGreeting(directWhatsApp: false),
              ),
            ),

            if (_selectedCustomer?['mobile'] != null &&
                _selectedCustomer!['mobile'].toString().trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFF25D366), width: 1.5),
                    foregroundColor: const Color(0xFF1E7E34),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
                  label: Text(
                    'Direct WhatsApp Chat to ${_selectedCustomer!['name']}',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  onPressed: _isExporting ? null : () => _shareGreeting(directWhatsApp: true),
                ),
              ),
            ],

            const SizedBox(height: 30),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // CARD DESIGN WIDGET (CAPTURED AS HIGH-RES POSTER)
  // ============================================================

  Widget _buildGreetingCardWidget(GreetingTemplate tpl) {
    final title = _isTamilLanguage ? tpl.titleTamil : tpl.titleEnglish;
    final message = _customMessageController.text.trim();
    final recipient = _recipientNameController.text.trim();

    return Container(
      width: 360,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: tpl.gradientColors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: tpl.gradientColors.first.withValues(alpha: 0.4),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
        border: Border.all(
          color: tpl.accentGold.withValues(alpha: 0.5),
          width: 2,
        ),
      ),
      child: Stack(
        children: [
          // Subtle decorative corner patterns
          Positioned(
            top: -20,
            right: -20,
            child: Icon(
              Icons.flare_rounded,
              size: 110,
              color: tpl.accentGold.withValues(alpha: 0.12),
            ),
          ),
          Positioned(
            bottom: -25,
            left: -25,
            child: Icon(
              Icons.stars_rounded,
              size: 100,
              color: tpl.accentGold.withValues(alpha: 0.10),
            ),
          ),

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Top Brand Tag
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: tpl.accentGold.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.star_rounded, size: 14, color: tpl.accentGold),
                      const SizedBox(width: 6),
                      Text(
                        _businessName.toUpperCase(),
                        style: TextStyle(
                          color: tpl.accentGold,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.5,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.star_rounded, size: 14, color: tpl.accentGold),
                    ],
                  ),
                ),

                const SizedBox(height: 18),

                // Occasion Icon Avatar
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        tpl.accentGold.withValues(alpha: 0.4),
                        Colors.black.withValues(alpha: 0.2),
                      ],
                    ),
                    border: Border.all(color: tpl.accentGold, width: 2),
                    boxShadow: [
                      BoxShadow(
                        color: tpl.accentGold.withValues(alpha: 0.3),
                        blurRadius: 12,
                      ),
                    ],
                  ),
                  child: Center(
                    child: Text(
                      tpl.emoji,
                      style: const TextStyle(fontSize: 36),
                    ),
                  ),
                ),

                const SizedBox(height: 14),

                // Occasion Title
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: tpl.accentGold,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    shadows: [
                      Shadow(
                        color: Colors.black.withValues(alpha: 0.6),
                        blurRadius: 6,
                        offset: const Offset(1, 2),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // Recipient Name Pill
                if (recipient.isNotEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Column(
                      children: [
                        Text(
                          _isTamilLanguage ? 'அன்பார்ந்த' : 'Warm Wishes To',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.8),
                            fontSize: 11,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          recipient,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),

                const SizedBox(height: 16),

                // Heartfelt Message
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    height: 1.55,
                    fontWeight: FontWeight.w400,
                  ),
                ),

                const SizedBox(height: 20),

                // Decorative Divider
                Row(
                  children: [
                    Expanded(
                      child: Divider(
                        color: tpl.accentGold.withValues(alpha: 0.4),
                        thickness: 1,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Icon(
                        Icons.diamond_outlined,
                        size: 14,
                        color: tpl.accentGold,
                      ),
                    ),
                    Expanded(
                      child: Divider(
                        color: tpl.accentGold.withValues(alpha: 0.4),
                        thickness: 1,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 14),

                // Bottom Brand Footer
                Column(
                  children: [
                    Text(
                      _isTamilLanguage ? 'வாழ்த்துகளுடன்:' : 'Best Compliments & Wishes:',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                        fontSize: 10,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _businessName,
                      style: TextStyle(
                        color: tpl.accentGold,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                    if (_ownerName.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        _ownerName,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    if (_businessMobile.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Ph: $_businessMobile',
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 10,
                        ),
                      ),
                    ],
                    if (_businessAddress.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        _businessAddress,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 9,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
