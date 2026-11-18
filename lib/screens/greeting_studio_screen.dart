import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/daily_calendar_events.dart';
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

enum PosterFrameStyle {
  eventDefault,
  corporateCrimson,
  royalNavy,
  emeraldGold,
  classicIvory,
}

class GreetingStudioScreen extends StatefulWidget {
  final Map<String, dynamic>? initialCustomer;
  final GreetingOccasion? initialOccasion;
  final DateTime? initialDate;

  const GreetingStudioScreen({
    super.key,
    this.initialCustomer,
    this.initialOccasion,
    this.initialDate,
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

  late DateTime _selectedDate;
  late DailyEventPoster _currentEvent;
  bool _isBirthdayMode = false;

  late TextEditingController _titleController;
  late TextEditingController _recipientNameController;
  late TextEditingController _customMessageController;

  bool _isTamilLanguage = true;
  bool _showDateBadge = true;
  bool _showRecipientBanner = true;
  PosterFrameStyle _frameStyle = PosterFrameStyle.eventDefault;
  bool _isExporting = false;

  // Company profile details for footer
  String _businessName = 'PS TAX CONSULTANCY';
  String _ownerName = 'வரி ஆலோசகர்';
  String _businessMobile = '';
  String _businessEmail = '';
  String _businessAddress = '';

  late List<Map<String, dynamic>> _upcomingSpecialDays;

  @override
  void initState() {
    super.initState();

    _selectedCustomer = widget.initialCustomer;
    _selectedDate = widget.initialDate ?? DateTime.now();

    // Map initialOccasion if explicitly passed (e.g. from Birthday Banner)
    if (widget.initialOccasion == GreetingOccasion.birthday) {
      _isBirthdayMode = true;
      _currentEvent = DailyCalendarEvents.birthdayPoster;
    } else if (widget.initialOccasion != null) {
      _selectedDate = _dateForOccasion(widget.initialOccasion!);
      _currentEvent = DailyCalendarEvents.getEventForDate(_selectedDate);
    } else {
      _currentEvent = DailyCalendarEvents.getEventForDate(_selectedDate);
    }

    _upcomingSpecialDays =
        DailyCalendarEvents.getUpcomingSpecialDates(DateTime.now(), count: 18);

    _showRecipientBanner = _selectedCustomer != null || _isBirthdayMode;
    _recipientNameController =
        TextEditingController(text: _getInitialRecipientName());
    _titleController = TextEditingController(
      text: _isTamilLanguage
          ? _currentEvent.titleTamil
          : _currentEvent.titleEnglish,
    );
    _customMessageController = TextEditingController(
      text: _isTamilLanguage
          ? _currentEvent.messageTamil
          : _currentEvent.messageEnglish,
    );

    _loadData();
  }

  DateTime _dateForOccasion(GreetingOccasion occ) {
    final y = DateTime.now().year;
    switch (occ) {
      case GreetingOccasion.diwali:
        return DateTime(y, 11, 8);
      case GreetingOccasion.pongal:
        return DateTime(y, 1, 15);
      case GreetingOccasion.newYear:
        return DateTime(y, 1, 1);
      case GreetingOccasion.tamilNewYear:
        return DateTime(y, 4, 14);
      case GreetingOccasion.ayudhaPooja:
        return DateTime(y, 10, 19);
      case GreetingOccasion.nationalDay:
        return DateTime(y, 8, 15);
      case GreetingOccasion.financialYear:
        return DateTime(y, 4, 1);
      case GreetingOccasion.birthday:
        return DateTime.now();
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _recipientNameController.dispose();
    _customMessageController.dispose();
    super.dispose();
  }

  String _formatDateSlash(DateTime d) {
    final dd = d.day.toString().padLeft(2, '0');
    final mm = d.month.toString().padLeft(2, '0');
    return '$dd/$mm/${d.year}';
  }

  String _formatShortDate(DateTime d) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${d.day.toString().padLeft(2, '0')} ${months[d.month - 1]}';
  }

  String _getInitialRecipientName() {
    if (_selectedCustomer != null) {
      final name = (_selectedCustomer!['name'] ??
              _selectedCustomer!['customer_name'] ??
              '')
          .toString()
          .trim();
      final business =
          (_selectedCustomer!['business_name'] ?? '').toString().trim();
      if (business.isNotEmpty && name.isNotEmpty) {
        return '$name ($business)';
      }
      return name.isNotEmpty ? name : business;
    }
    return _isTamilLanguage
        ? 'அன்பார்ந்த வாடிக்கையாளர்கள் & நண்பர்கள் அனைவருக்கும்'
        : 'Valued Clients & Friends';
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

  void _applyDate(DateTime newDate) {
    setState(() {
      _isBirthdayMode = false;
      _selectedDate = newDate;
      _currentEvent = DailyCalendarEvents.getEventForDate(newDate);
      _titleController.text = _isTamilLanguage
          ? _currentEvent.titleTamil
          : _currentEvent.titleEnglish;
      _customMessageController.text = _isTamilLanguage
          ? _currentEvent.messageTamil
          : _currentEvent.messageEnglish;
    });
  }

  void _activateBirthdayMode() {
    setState(() {
      _isBirthdayMode = true;
      _showRecipientBanner = true;
      _currentEvent = DailyCalendarEvents.birthdayPoster;
      _titleController.text = _isTamilLanguage
          ? _currentEvent.titleTamil
          : _currentEvent.titleEnglish;
      _customMessageController.text = _isTamilLanguage
          ? _currentEvent.messageTamil
          : _currentEvent.messageEnglish;
    });
  }

  void _onLanguageToggled(bool isTamil) {
    setState(() {
      _isTamilLanguage = isTamil;
      _titleController.text = isTamil
          ? _currentEvent.titleTamil
          : _currentEvent.titleEnglish;
      _customMessageController.text = isTamil
          ? _currentEvent.messageTamil
          : _currentEvent.messageEnglish;
      if (_selectedCustomer == null) {
        _recipientNameController.text = isTamil
            ? 'அன்பார்ந்த வாடிக்கையாளர்கள் & நண்பர்கள் அனைவருக்கும்'
            : 'Valued Clients & Friends';
      }
    });
  }

  void _selectCustomer(Map<String, dynamic>? cust) {
    setState(() {
      _selectedCustomer = cust;
      if (cust != null) {
        _showRecipientBanner = true;
        final name =
            (cust['name'] ?? cust['customer_name'] ?? '').toString().trim();
        final business = (cust['business_name'] ?? '').toString().trim();
        if (business.isNotEmpty && name.isNotEmpty) {
          _recipientNameController.text = '$name ($business)';
        } else if (name.isNotEmpty) {
          _recipientNameController.text = name;
        } else {
          _recipientNameController.text = business;
        }
      } else {
        _showRecipientBanner = false;
        _recipientNameController.text = _isTamilLanguage
            ? 'அன்பார்ந்த வாடிக்கையாளர்கள் & நண்பர்கள் அனைவருக்கும்'
            : 'Valued Clients & Friends';
      }
    });
  }

  Future<void> _pickAnyCalendarDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime(2030, 12, 31),
      helpText: 'Select Any Date (365-Day Festival Poster)',
    );
    if (picked != null && mounted) {
      _applyDate(picked);
    }
  }

  // ============================================================
  // 365-DAY ANNUAL FESTIVAL DIRECTORY MODAL
  // ============================================================

  Future<void> _openAllFestivalsSheet() async {
    final allDays = DailyCalendarEvents.getAllAnnualSpecialDays();
    String searchQuery = '';

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final filtered = allDays.where((entry) {
              if (searchQuery.isEmpty) return true;
              final q = searchQuery.toLowerCase();
              final e = entry.value;
              return e.titleTamil.toLowerCase().contains(q) ||
                  e.titleEnglish.toLowerCase().contains(q) ||
                  e.category.toLowerCase().contains(q) ||
                  entry.key.contains(q);
            }).toList();

            return DraggableScrollableSheet(
              initialChildSize: 0.78,
              minChildSize: 0.5,
              maxChildSize: 0.94,
              expand: false,
              builder: (_, scrollController) {
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 16, 12, 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '365-Day Festival & Special Days',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.bold,
                                  color: darkBlack,
                                ),
                              ),
                              Text(
                                'ஜனவரி முதல் டிசம்பர் வரை அனைத்து தினங்களும்',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey,
                                ),
                              ),
                            ],
                          ),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      child: TextField(
                        decoration: InputDecoration(
                          hintText: 'Search (e.g. Christmas, Pongal, GST, 12-25)...',
                          prefixIcon: const Icon(Icons.search, size: 20),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onChanged: (v) => setModalState(() => searchQuery = v),
                      ),
                    ),
                    Expanded(
                      child: ListView.separated(
                        controller: scrollController,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        itemCount: filtered.length,
                        separatorBuilder: (context, index) =>
                            const Divider(height: 1),
                        itemBuilder: (context, idx) {
                          final entry = filtered[idx];
                          final parts = entry.key.split('-');
                          final m = int.parse(parts[0]);
                          final d = int.parse(parts[1]);
                          final dateObj = DateTime(_selectedDate.year, m, d);
                          final evt = entry.value;

                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            leading: Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: evt.gradientColors,
                                ),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Center(
                                child: Text(
                                  evt.emoji,
                                  style: const TextStyle(fontSize: 22),
                                ),
                              ),
                            ),
                            title: Text(
                              _isTamilLanguage
                                  ? evt.titleTamil
                                  : evt.titleEnglish,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                            subtitle: Text(
                              '${_formatDateSlash(dateObj)} • ${evt.category}',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade700,
                              ),
                            ),
                            trailing: const Icon(
                              Icons.arrow_forward_ios_rounded,
                              size: 14,
                            ),
                            onTap: () {
                              Navigator.pop(ctx);
                              _applyDate(dateObj);
                            },
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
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
      debugPrint('Error capturing festival poster: $e');
      return null;
    }
  }

  String _makePosterFileName() {
    final dateTag =
        '${_selectedDate.day.toString().padLeft(2, '0')}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.year}';
    final cleanId = _currentEvent.id.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '');
    return 'PS_TAX_POSTER_${dateTag}_$cleanId.png';
  }

  // ============================================================
  // SHARE VIA WHATSAPP / SHARE SHEET
  // ============================================================

  Future<void> _shareGreeting({bool directWhatsApp = false}) async {
    if (_isExporting) return;
    setState(() => _isExporting = true);

    try {
      final bytes = await _captureCardImage();
      if (bytes == null) {
        throw Exception('Could not generate poster image');
      }

      final fileName = _makePosterFileName();
      final tempDir = await getTemporaryDirectory();
      final file = File('${tempDir.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);

      final title = _titleController.text.trim();
      final recipient = _recipientNameController.text.trim();
      final message = _customMessageController.text.trim();
      final dateHeader =
          _showDateBadge ? '📅 ${_formatDateSlash(_selectedDate)}\n' : '';

      final caption = '$dateHeader*${_currentEvent.emoji} $title*\n\n'
          '${_showRecipientBanner && recipient.isNotEmpty ? 'அன்பார்ந்த *$recipient*,\n\n' : ''}'
          '$message\n\n'
          'வாழ்த்துகளுடன்:\n'
          '*$_businessName*\n'
          '${_ownerName.isNotEmpty ? '$_ownerName\n' : ''}'
          '${_businessMobile.isNotEmpty ? '📞 $_businessMobile\n' : ''}'
          '${_businessEmail.isNotEmpty ? '✉️ $_businessEmail' : ''}';

      final recipientPhone =
          _selectedCustomer?['mobile']?.toString().trim() ?? '';

      if (directWhatsApp && recipientPhone.isNotEmpty) {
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

      await SharePlus.instance.share(
        ShareParams(
          text: caption,
          subject: title,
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
            content: Text('Failed to share poster: $e'),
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
  // SAVE POSTER TO DEVICE STORAGE / GALLERY
  // ============================================================

  Future<void> _savePosterToDevice() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);

    try {
      final bytes = await _captureCardImage();
      if (bytes == null) {
        throw Exception('Could not generate poster image');
      }

      final fileName = _makePosterFileName();
      final savedPath = await FilePicker.saveFile(
        dialogTitle: 'Save Daily Festival Poster',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: ['png'],
        bytes: bytes,
      );

      if (!mounted) return;
      if (savedPath != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('HD Poster saved successfully!'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Unable to save poster: $e'),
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
  // FRAME STYLE HELPERS
  // ============================================================

  List<Color> _activeGradientColors() {
    switch (_frameStyle) {
      case PosterFrameStyle.eventDefault:
        return _currentEvent.gradientColors;
      case PosterFrameStyle.corporateCrimson:
        return const [Color(0xFF450A0A), Color(0xFF991B1B), Color(0xFFB91C1C)];
      case PosterFrameStyle.royalNavy:
        return const [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF1E293B)];
      case PosterFrameStyle.emeraldGold:
        return const [Color(0xFF064E3B), Color(0xFF047857), Color(0xFF065F46)];
      case PosterFrameStyle.classicIvory:
        return const [Color(0xFFFFFBF2), Color(0xFFFEF3C7), Color(0xFFFFF7ED)];
    }
  }

  bool get _isLightTheme => _frameStyle == PosterFrameStyle.classicIvory;

  Color _activeAccentColor() {
    if (_isLightTheme) return primaryRed;
    if (_frameStyle == PosterFrameStyle.eventDefault) {
      return _currentEvent.accentGold;
    }
    return const Color(0xFFFFD700);
  }

  // ============================================================
  // BUILD SCREEN
  // ============================================================

  @override
  Widget build(BuildContext context) {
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
              '365-Day Festival Poster Studio',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            Text(
              'தினசரி பண்டிகை & வாழ்த்து போஸ்டர்கள் • PS Tax Consultancy',
              style: TextStyle(fontSize: 10, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'All 365-Day Festivals',
            icon: const Icon(Icons.event_note_rounded),
            onPressed: _openAllFestivalsSheet,
          ),
          IconButton(
            tooltip: 'Pick Any Date',
            icon: const Icon(Icons.calendar_month_rounded),
            onPressed: _pickAnyCalendarDate,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // =====================================================
            // 1. 365-DAY DATE NAVIGATOR CARD
            // =====================================================
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Previous Day',
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.1),
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.chevron_left_rounded),
                        onPressed: () => _applyDate(
                          _selectedDate.subtract(const Duration(days: 1)),
                        ),
                      ),
                      Expanded(
                        child: InkWell(
                          onTap: _pickAnyCalendarDate,
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(
                                    Icons.calendar_today_rounded,
                                    size: 14,
                                    color: Color(0xFFFACC15),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    _isBirthdayMode
                                        ? 'Birthday Special Card 🎂'
                                        : _formatDateSlash(_selectedDate),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: primaryRed,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  '${_currentEvent.emoji} ${_currentEvent.category}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Next Day',
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.1),
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.chevron_right_rounded),
                        onPressed: () => _applyDate(
                          _selectedDate.add(const Duration(days: 1)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: BorderSide(
                              color: Colors.white.withValues(alpha: 0.3),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                          ),
                          icon: const Icon(Icons.today_rounded, size: 16),
                          label: const Text(
                            'Today',
                            style: TextStyle(fontSize: 12),
                          ),
                          onPressed: () => _applyDate(DateTime.now()),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFFDE047),
                            side: const BorderSide(
                              color: Color(0xFFFDE047),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                          ),
                          icon: const Icon(Icons.calendar_month, size: 16),
                          label: const Text(
                            '365 Days List',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          onPressed: _openAllFestivalsSheet,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            backgroundColor: _isBirthdayMode
                                ? Colors.pink.shade700
                                : Colors.transparent,
                            foregroundColor: Colors.white,
                            side: BorderSide(
                              color: _isBirthdayMode
                                  ? Colors.pink.shade300
                                  : Colors.white.withValues(alpha: 0.3),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                          ),
                          icon: const Icon(Icons.cake_rounded, size: 16),
                          label: const Text(
                            'Birthday',
                            style: TextStyle(fontSize: 12),
                          ),
                          onPressed: _activateBirthdayMode,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),

            // =====================================================
            // 2. UPCOMING FESTIVALS & SPECIAL DAYS STRIP
            // =====================================================
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Upcoming Festivals (வரவிருக்கும் தினங்கள்):',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: darkBlack,
                  ),
                ),
                InkWell(
                  onTap: _openAllFestivalsSheet,
                  child: const Text(
                    'View All',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: primaryRed,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 54,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _upcomingSpecialDays.length,
                separatorBuilder: (context, index) => const SizedBox(width: 8),
                itemBuilder: (ctx, i) {
                  final item = _upcomingSpecialDays[i];
                  final dt = item['date'] as DateTime;
                  final evt = item['event'] as DailyEventPoster;
                  final isSelected = !_isBirthdayMode &&
                      _selectedDate.month == dt.month &&
                      _selectedDate.day == dt.day;

                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _applyDate(dt),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected ? primaryRed : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isSelected ? primaryRed : Colors.grey.shade300,
                        ),
                      ),
                      child: Row(
                        children: [
                          Text(evt.emoji, style: const TextStyle(fontSize: 18)),
                          const SizedBox(width: 8),
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _formatShortDate(dt),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: isSelected
                                      ? Colors.white70
                                      : primaryRed,
                                ),
                              ),
                              Text(
                                (_isTamilLanguage
                                        ? evt.titleTamil
                                        : evt.titleEnglish)
                                    .split('!')
                                    .first,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: isSelected ? Colors.white : darkBlack,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),

            const SizedBox(height: 18),

            // =====================================================
            // 3. LIVE HD POSTER PREVIEW (REPAINT BOUNDARY)
            // =====================================================
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Live Poster Preview (நேரலை போஸ்டர்):',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: darkBlack,
                  ),
                ),
                // Language Toggle
                Row(
                  children: [
                    GestureDetector(
                      onTap: () => _onLanguageToggled(true),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: _isTamilLanguage
                              ? primaryRed
                              : Colors.grey.shade200,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'தமிழ்',
                          style: TextStyle(
                            color: _isTamilLanguage
                                ? Colors.white
                                : Colors.black87,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: () => _onLanguageToggled(false),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: !_isTamilLanguage
                              ? primaryRed
                              : Colors.grey.shade200,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'English',
                          style: TextStyle(
                            color: !_isTamilLanguage
                                ? Colors.white
                                : Colors.black87,
                            fontSize: 11,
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

            Center(
              child: RepaintBoundary(
                key: _cardKey,
                child: _buildPosterCanvasWidget(),
              ),
            ),

            const SizedBox(height: 14),

            // =====================================================
            // 4. POSTER FRAME / COLOR STYLE SELECTOR
            // =====================================================
            const Text(
              'Poster Color Theme (வண்ண வடிவமைப்பு):',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: darkBlack,
              ),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _frameStyleChip(
                    PosterFrameStyle.eventDefault,
                    'Auto Festival',
                    _currentEvent.gradientColors.first,
                  ),
                  const SizedBox(width: 8),
                  _frameStyleChip(
                    PosterFrameStyle.corporateCrimson,
                    'MNC Crimson',
                    const Color(0xFFB91C1C),
                  ),
                  const SizedBox(width: 8),
                  _frameStyleChip(
                    PosterFrameStyle.royalNavy,
                    'Royal Navy',
                    const Color(0xFF1E3A8A),
                  ),
                  const SizedBox(width: 8),
                  _frameStyleChip(
                    PosterFrameStyle.emeraldGold,
                    'Emerald Gold',
                    const Color(0xFF047857),
                  ),
                  const SizedBox(width: 8),
                  _frameStyleChip(
                    PosterFrameStyle.classicIvory,
                    'Classic Ivory',
                    const Color(0xFFD97706),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // =====================================================
            // 5. ACTION BUTTONS (SHARE WHATSAPP & SAVE HD)
            // =====================================================
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: SizedBox(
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
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.share_rounded, size: 20),
                      label: Text(
                        _isExporting ? 'Creating HD...' : 'Share WhatsApp',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      onPressed: _isExporting
                          ? null
                          : () => _shareGreeting(directWhatsApp: false),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 1,
                  child: SizedBox(
                    height: 52,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: darkBlack,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        elevation: 2,
                      ),
                      icon: const Icon(Icons.download_rounded, size: 20),
                      label: const Text(
                        'Save',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      onPressed: _isExporting ? null : _savePosterToDevice,
                    ),
                  ),
                ),
              ],
            ),

            if (_selectedCustomer?['mobile'] != null &&
                _selectedCustomer!['mobile'].toString().trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(
                      color: Color(0xFF25D366),
                      width: 1.5,
                    ),
                    foregroundColor: const Color(0xFF1E7E34),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
                  label: Text(
                    'Direct WhatsApp Chat to ${_selectedCustomer!['name']}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  onPressed: _isExporting
                      ? null
                      : () => _shareGreeting(directWhatsApp: true),
                ),
              ),
            ],

            const SizedBox(height: 18),

            // =====================================================
            // 6. CUSTOMIZE POSTER CONTENT & RECIPIENT PANEL
            // =====================================================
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
                  const Text(
                    'Customize Poster Details (விவரங்களை மாற்ற):',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Date Badge',
                            style: TextStyle(fontSize: 12),
                          ),
                          value: _showDateBadge,
                          activeThumbColor: primaryRed,
                          onChanged: (v) => setState(() => _showDateBadge = v),
                        ),
                      ),
                      Expanded(
                        child: SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Client Name',
                            style: TextStyle(fontSize: 12),
                          ),
                          value: _showRecipientBanner,
                          activeThumbColor: primaryRed,
                          onChanged: (v) =>
                              setState(() => _showRecipientBanner = v),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<Map<String, dynamic>?>(
                    key: ValueKey(_selectedCustomer?['id'] ?? 'none'),
                    initialValue: _selectedCustomer,
                    decoration: InputDecoration(
                      labelText: 'Select Customer (or General Status Poster)',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    items: [
                      const DropdownMenuItem<Map<String, dynamic>?>(
                        value: null,
                        child: Text('General Broadcast / WhatsApp Status'),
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
                  if (_showRecipientBanner) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: _recipientNameController,
                      decoration: InputDecoration(
                        labelText: 'Client Name on Poster / வாடிக்கையாளர் பெயர்',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        prefixIcon: const Icon(Icons.person_outline, size: 20),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: _titleController,
                    decoration: InputDecoration(
                      labelText: 'Poster Headline / தலைப்பு',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      prefixIcon: const Icon(Icons.title_rounded, size: 20),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _customMessageController,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: 'Wishes Message / வாழ்த்துச் செய்தி',
                      isDense: true,
                      contentPadding: const EdgeInsets.all(12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 30),
          ],
        ),
      ),
    );
  }

  Widget _frameStyleChip(
    PosterFrameStyle style,
    String label,
    Color dotColor,
  ) {
    final selected = _frameStyle == style;
    return ChoiceChip(
      avatar: CircleAvatar(backgroundColor: dotColor, radius: 7),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: selected ? FontWeight.bold : FontWeight.w500,
          color: selected ? Colors.white : darkBlack,
        ),
      ),
      selected: selected,
      selectedColor: darkBlack,
      backgroundColor: Colors.white,
      side: BorderSide(
        color: selected ? darkBlack : Colors.grey.shade300,
      ),
      onSelected: (v) {
        if (v) setState(() => _frameStyle = style);
      },
    );
  }

  // ============================================================
  // COMMERCIAL FESTIVAL POSTER CANVAS (3x HD RENDER)
  // ============================================================

  Widget _buildPosterCanvasWidget() {
    final gradient = _activeGradientColors();
    final accent = _activeAccentColor();
    final isLight = _isLightTheme;

    final mainTextColor = isLight ? darkBlack : Colors.white;
    final subTextColor = isLight ? Colors.black87 : Colors.white70;
    final title = _titleController.text.trim();
    final message = _customMessageController.text.trim();
    final recipient = _recipientNameController.text.trim();

    return Container(
      width: 360,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: gradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: gradient.first.withValues(alpha: 0.35),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
        border: Border.all(
          color: accent.withValues(alpha: isLight ? 0.8 : 0.55),
          width: 2.5,
        ),
      ),
      child: Stack(
        children: [
          // Decorative corner background motifs
          Positioned(
            top: -22,
            right: -22,
            child: Icon(
              Icons.flare_rounded,
              size: 120,
              color: accent.withValues(alpha: isLight ? 0.12 : 0.12),
            ),
          ),
          Positioned(
            bottom: 50,
            left: -28,
            child: Icon(
              Icons.stars_rounded,
              size: 110,
              color: accent.withValues(alpha: isLight ? 0.08 : 0.10),
            ),
          ),

          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // INNER POSTER BODY
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Top Row: Brand Pill + Date Badge
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: isLight
                                ? primaryRed.withValues(alpha: 0.1)
                                : Colors.black.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: accent.withValues(alpha: 0.5),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.star_rounded, size: 12, color: accent),
                              const SizedBox(width: 4),
                              Text(
                                _businessName.toUpperCase(),
                                style: TextStyle(
                                  color: accent,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1.0,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_showDateBadge && !_isBirthdayMode)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: accent,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              _formatDateSlash(_selectedDate),
                              style: TextStyle(
                                color: isLight ? Colors.white : darkBlack,
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                      ],
                    ),

                    const SizedBox(height: 18),

                    // Occasion Medal Icon
                    Container(
                      width: 78,
                      height: 78,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            accent.withValues(alpha: isLight ? 0.25 : 0.4),
                            (isLight ? Colors.white : Colors.black)
                                .withValues(alpha: 0.2),
                          ],
                        ),
                        border: Border.all(color: accent, width: 2.2),
                        boxShadow: [
                          BoxShadow(
                            color: accent.withValues(alpha: 0.3),
                            blurRadius: 14,
                          ),
                        ],
                      ),
                      child: Center(
                        child: Text(
                          _currentEvent.emoji,
                          style: const TextStyle(fontSize: 38),
                        ),
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Poster Headline
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: accent,
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        height: 1.25,
                        shadows: isLight
                            ? null
                            : [
                                Shadow(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  blurRadius: 6,
                                  offset: const Offset(1, 2),
                                ),
                              ],
                      ),
                    ),

                    // Optional Recipient Banner
                    if (_showRecipientBanner && recipient.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: isLight
                              ? primaryRed.withValues(alpha: 0.08)
                              : Colors.white.withValues(alpha: 0.13),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isLight
                                ? primaryRed.withValues(alpha: 0.25)
                                : Colors.white.withValues(alpha: 0.28),
                          ),
                        ),
                        child: Column(
                          children: [
                            Text(
                              _isTamilLanguage
                                  ? 'அன்பார்ந்த'
                                  : 'Warm Wishes To',
                              style: TextStyle(
                                color: subTextColor,
                                fontSize: 10,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              recipient,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: mainTextColor,
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 14),

                    // Heartfelt Message
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: mainTextColor,
                        fontSize: 13,
                        height: 1.55,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),

              // ========================================================
              // COMMERCIAL BUSINESS BRANDING FOOTER BAR
              // ========================================================
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: isLight
                      ? darkBlack
                      : Colors.black.withValues(alpha: 0.42),
                  borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(20),
                  ),
                  border: Border(
                    top: BorderSide(
                      color: accent.withValues(alpha: 0.45),
                      width: 1.2,
                    ),
                  ),
                ),
                child: Column(
                  children: [
                    Text(
                      _businessName.toUpperCase(),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFFFFD700),
                        fontSize: 14,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _ownerName.isNotEmpty
                          ? '$_ownerName • GST | Income Tax | Accounting'
                          : 'GST | Income Tax | Audit & Business Consultancy',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (_businessMobile.isNotEmpty ||
                        _businessEmail.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 10,
                        runSpacing: 2,
                        children: [
                          if (_businessMobile.isNotEmpty)
                            Text(
                              '📞 $_businessMobile',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          if (_businessEmail.isNotEmpty)
                            Text(
                              '✉️ $_businessEmail',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 10,
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (_businessAddress.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        _businessAddress,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 9,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
