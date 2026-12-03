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
import 'festivals_screen.dart';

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

class GreetingStudioScreen extends StatefulWidget {
  final Map<String, dynamic>? initialCustomer;
  final GreetingOccasion? initialOccasion;
  final DateTime? initialDate;
  final String? initialEventId;

  const GreetingStudioScreen({
    super.key,
    this.initialCustomer,
    this.initialOccasion,
    this.initialDate,
    this.initialEventId,
  });

  @override
  State<GreetingStudioScreen> createState() => _GreetingStudioScreenState();
}

class _GreetingStudioScreenState extends State<GreetingStudioScreen> {
  final GlobalKey _cardKey = GlobalKey();

  static const Color primaryRed = Color(0xFFB91C1C);
  static const Color darkBlack = Color(0xFF0F172A);
  static const Color goldAccent = Color(0xFFF5C84C);

  List<Map<String, dynamic>> _customers = [];
  Map<String, dynamic>? _selectedCustomer;

  late DateTime _selectedDate;
  late List<DailyEventPoster> _eventsForDate;
  late DailyEventPoster _currentEvent;
  bool _isBirthdayMode = false;

  late TextEditingController _titleController;
  late TextEditingController _subtitleController;
  late TextEditingController _recipientNameController;
  late TextEditingController _customMessageController;

  bool _showTextOverlay = true;
  bool _showDateBadge = true;
  bool _showRecipientBanner = true;
  bool _showCompanyLogo = true;

  PosterFrameStyle _frameStyle = PosterFrameStyle.festivalPostApp;
  PosterAspectMode _aspectMode = PosterAspectMode.square1x1;

  String _selectedArtworkOverride = '';
  Uint8List? _customBackgroundBytes;

  bool _isExporting = false;

  // Company profile details for business frame
  String _businessName = 'PS TAX CONSULTANCY';
  String _ownerName = 'Tax Consultant';
  String _businessMobile = '';
  String _businessEmail = '';
  String _businessAddress = '';
  String _businessWebsite = '';

  String get _effectiveMobile =>
      _businessMobile.trim().isNotEmpty ? _businessMobile.trim() : '7339533148';
  String get _effectiveWebsite =>
      _businessWebsite.trim().isNotEmpty ? _businessWebsite.trim() : 'www.pstaxconsultancy.org';
  String get _effectiveEmail =>
      _businessEmail.trim().isNotEmpty ? _businessEmail.trim() : 'pstaxconsultancyoffice@gmail.com';
  String get _effectiveAddress =>
      _businessAddress.trim().isNotEmpty
          ? _businessAddress.trim()
          : 'V.V complex udayarpalayam main road, Sendurai 621714';

  late List<Map<String, dynamic>> _upcomingSpecialDays;

  @override
  void initState() {
    super.initState();

    _selectedCustomer = widget.initialCustomer;
    _selectedDate = widget.initialDate ?? DateTime.now();

    if (widget.initialOccasion == GreetingOccasion.birthday) {
      _isBirthdayMode = true;
      _eventsForDate = DailyCalendarEvents.getEventsForDate(_selectedDate);
      _currentEvent = DailyCalendarEvents.birthdayPoster;
    } else if (widget.initialOccasion != null) {
      _selectedDate = _dateForOccasion(widget.initialOccasion!);
      _eventsForDate = DailyCalendarEvents.getEventsForDate(_selectedDate);
      _currentEvent = _eventsForDate.first;
    } else {
      _eventsForDate = DailyCalendarEvents.getEventsForDate(_selectedDate);
      if (widget.initialEventId != null) {
        final matches = _eventsForDate.where((e) => e.id == widget.initialEventId);
        _currentEvent = matches.isNotEmpty ? matches.first : _eventsForDate.first;
      } else {
        _currentEvent = _eventsForDate.first;
      }
    }

    _upcomingSpecialDays =
        DailyCalendarEvents.getUpcomingSpecialDates(DateTime.now(), count: 24);

    _showRecipientBanner = _selectedCustomer != null || _isBirthdayMode;
    _recipientNameController =
        TextEditingController(text: _getInitialRecipientName());
    _titleController = TextEditingController(
      text: _currentEvent.titleEnglish,
    );
    _subtitleController = TextEditingController(
      text: _currentEvent.subtitleEnglish,
    );
    _customMessageController = TextEditingController(
      text: _currentEvent.messageEnglish,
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
    _subtitleController.dispose();
    _recipientNameController.dispose();
    _customMessageController.dispose();
    super.dispose();
  }

  String _formatDateSlash(DateTime d) {
    final dd = d.day.toString().padLeft(2, '0');
    final mm = d.month.toString().padLeft(2, '0');
    return '$dd/$mm/${d.year}';
  }

  String _formatPosterDate(DateTime d) {
    const months = [
      'JAN',
      'FEB',
      'MAR',
      'APR',
      'MAY',
      'JUN',
      'JUL',
      'AUG',
      'SEP',
      'OCT',
      'NOV',
      'DEC',
    ];
    return '${d.day.toString().padLeft(2, '0')} ${months[d.month - 1]} ${d.year}';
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
    return 'Valued Clients & Friends';
  }

  Future<void> _loadData() async {
    try {
      final custs = await DatabaseHelper.instance.getCustomers();
      final prefs = await SharedPreferences.getInstance();

      if (!mounted) return;
      setState(() {
        _customers = custs;
        _businessName = prefs.getString('business_name') ?? 'PS TAX CONSULTANCY';
        _ownerName = prefs.getString('owner_name') ?? 'Tax Consultant';
        _businessMobile = prefs.getString('business_mobile') ??
            prefs.getString('business_whatsapp') ??
            '';
        _businessEmail = prefs.getString('business_email') ?? '';
        _businessAddress = prefs.getString('business_address') ?? '';
        _businessWebsite = prefs.getString('business_website') ?? '';
      });
    } catch (_) {}
  }

  void _syncControllersForEvent(DailyEventPoster evt) {
    _titleController.text = evt.titleEnglish;
    _subtitleController.text = evt.subtitleEnglish;
    _customMessageController.text = evt.messageEnglish;
  }

  void _applyDate(DateTime newDate, {DailyEventPoster? specificEvent}) {
    final events = DailyCalendarEvents.getEventsForDate(newDate);
    DailyEventPoster chosen = events.first;
    if (specificEvent != null) {
      final idx = events.indexWhere((e) => e.id == specificEvent.id);
      chosen = idx >= 0 ? events[idx] : specificEvent;
    }

    setState(() {
      _isBirthdayMode = false;
      _selectedDate = newDate;
      _eventsForDate = events;
      _currentEvent = chosen;
      _selectedArtworkOverride = '';
      _customBackgroundBytes = null;
      _syncControllersForEvent(chosen);
    });
  }

  void _selectEventPoster(DailyEventPoster evt) {
    setState(() {
      _isBirthdayMode = false;
      _currentEvent = evt;
      _selectedArtworkOverride = '';
      _customBackgroundBytes = null;
      _syncControllersForEvent(evt);
    });
  }

  void _activateBirthdayMode() {
    setState(() {
      _isBirthdayMode = true;
      _showRecipientBanner = true;
      _currentEvent = DailyCalendarEvents.birthdayPoster;
      _selectedArtworkOverride = '';
      _customBackgroundBytes = null;
      _syncControllersForEvent(_currentEvent);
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
        _recipientNameController.text = 'Valued Clients & Friends';
      }
    });
  }

  Future<void> _pickAnyCalendarDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime(2030, 12, 31),
      helpText: 'Select Any Date (365-Day Observances)',
    );
    if (picked != null && mounted) {
      _applyDate(picked);
    }
  }

  Future<void> _pickCustomBackgroundPhoto() async {
    try {
      final picked = await FilePicker.pickFile(type: FileType.image);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _customBackgroundBytes = bytes;
        _selectedArtworkOverride = '__custom__';
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not load custom image: $e'),
            backgroundColor: primaryRed,
          ),
        );
      }
    }
  }

  void _openFestivalsGallery() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => FestivalsScreen(
          initialCustomer: _selectedCustomer,
          initialDate: _selectedDate,
        ),
      ),
    );
  }

  // ============================================================
  // CAPTURE WIDGET TO ULTRA-SHARP 3x HD PNG (1080px+)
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
          '${_showRecipientBanner && recipient.isNotEmpty ? 'Warm Wishes to *$recipient*,\n\n' : ''}'
          '$message\n\n'
          'With warm regards:\n'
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
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Save HD Festival Poster',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: ['png'],
        bytes: bytes,
      );

      if (!mounted) return;
      if (savedUri != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('HD Festival Poster saved successfully!'),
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
  // ARTWORK & THEME HELPERS
  // ============================================================

  String _activeArtworkAsset() {
    if (_selectedArtworkOverride.isNotEmpty &&
        _selectedArtworkOverride != '__custom__') {
      return _selectedArtworkOverride;
    }
    return _currentEvent.backgroundAsset;
  }

  bool get _isActiveArtworkLight {
    if (_customBackgroundBytes != null) return false;
    final asset = _activeArtworkAsset();
    final lightAssets = {
      PosterAssets.bsfSoldier,
      PosterAssets.karthigaiDeepam,
      PosterAssets.milkDay,
      PosterAssets.christmas,
      PosterAssets.pongal,
      PosterAssets.farmersDay,
      PosterAssets.vinayagar,
      PosterAssets.ayudhaPooja,
      PosterAssets.yogaDay,
      PosterAssets.teachersDay,
      PosterAssets.tamilNewYear,
      PosterAssets.patrioticIndia,
      PosterAssets.heritage,
    };
    if (_selectedArtworkOverride.isNotEmpty) {
      return lightAssets.contains(asset);
    }
    return _currentEvent.isLightArtwork || lightAssets.contains(asset);
  }

  double _heroTopSpacing() {
    if (_aspectMode == PosterAspectMode.square1x1) return 46;
    if (_aspectMode == PosterAspectMode.story9x16) return 140;
    if (_customBackgroundBytes != null) return 86;
    final asset = _activeArtworkAsset();
    switch (asset) {
      case PosterAssets.copdHealth:
      case PosterAssets.marathaHeritage:
      case PosterAssets.freedomTribute:
      case PosterAssets.birthdayLuxury:
        return 118;
      case PosterAssets.heritage:
      case PosterAssets.natureWellness:
      case PosterAssets.festival:
      case PosterAssets.karthigaiDeepam:
      case PosterAssets.milkDay:
      case PosterAssets.christmas:
      case PosterAssets.pongal:
      case PosterAssets.farmersDay:
      case PosterAssets.vinayagar:
      case PosterAssets.ayudhaPooja:
      case PosterAssets.yogaDay:
      case PosterAssets.teachersDay:
      case PosterAssets.tamilNewYear:
      case PosterAssets.patrioticIndia:
        return 100;
      default:
        return 74;
    }
  }

  Color _activeAccentColor() {
    if (_frameStyle == PosterFrameStyle.royalGold) {
      return const Color(0xFFFFD700);
    }
    if (_isActiveArtworkLight) {
      return const Color(0xFF9A3412);
    }
    return _currentEvent.accentGold;
  }

  Color _categoryColor(String category) {
    switch (category) {
      case 'Health':
        return const Color(0xFF0E7490);
      case 'Tribute':
        return const Color(0xFF9A3412);
      case 'Festival':
        return const Color(0xFFB91C1C);
      case 'National':
        return const Color(0xFF15803D);
      case 'Tax & Finance':
        return const Color(0xFF1D4ED8);
      case 'Birthday':
        return const Color(0xFFBE185D);
      default:
        return const Color(0xFF334155);
    }
  }

  // ============================================================
  // FESTIVAL POST APP DYNAMIC CATEGORIES & CAROUSEL ENGINE
  // ============================================================

  String _activeCategoryFilter = 'Today';

  List<Map<String, dynamic>> _getActivePosterItems() {
    if (_activeCategoryFilter == 'Birthdays') {
      return [
        {
          'date': _selectedDate,
          'event': DailyCalendarEvents.birthdayPoster,
        }
      ];
    }
    if (_activeCategoryFilter == 'Today') {
      return _eventsForDate.map((e) => {
        'date': _selectedDate,
        'event': e,
      }).toList();
    }
    if (_activeCategoryFilter == 'Upcoming') {
      return _upcomingSpecialDays;
    }

    // Filter all annual days by category (ordered starting from selected date onwards)
    final all = DailyCalendarEvents.getAllAnnualSpecialDays(
      year: _selectedDate.year,
      fromDate: _selectedDate,
    );
    final List<Map<String, dynamic>> filtered = [];
    for (final entry in all) {
      final evt = entry.value;
      bool matches = false;
      if (_activeCategoryFilter == 'Festivals' && evt.category == 'Festival') {
        matches = true;
      } else if (_activeCategoryFilter == 'National' && evt.category == 'National') {
        matches = true;
      } else if (_activeCategoryFilter == 'Tax & Finance' && evt.category == 'Tax & Finance') {
        matches = true;
      } else if (_activeCategoryFilter == 'Health' &&
          (evt.category == 'Health' || evt.category == 'Awareness')) {
        matches = true;
      }
      if (matches) {
        final parts = entry.key.split('-');
        final m = parts.length >= 2 ? (int.tryParse(parts[0]) ?? 1) : 1;
        final d = parts.length >= 2 ? (int.tryParse(parts[1]) ?? 1) : 1;
        var yr = _selectedDate.year;
        final candidate = DateTime(yr, m, d);
        if (candidate.isBefore(DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day))) {
          yr += 1;
        }
        filtered.add({
          'date': DateTime(yr, m, d),
          'event': evt,
        });
      }
    }
    return filtered.isNotEmpty
        ? filtered
        : _eventsForDate.map((e) => {'date': _selectedDate, 'event': e}).toList();
  }

  void _selectCarouselItem(Map<String, dynamic> item) {
    final DateTime itemDate = item['date'] as DateTime? ?? _selectedDate;
    final DailyEventPoster evt = item['event'] as DailyEventPoster;

    if (evt.id == 'birthday_poster') {
      _activateBirthdayMode();
      return;
    }

    if (itemDate.year == _selectedDate.year &&
        itemDate.month == _selectedDate.month &&
        itemDate.day == _selectedDate.day) {
      _selectEventPoster(evt);
    } else {
      _applyDate(itemDate, specificEvent: evt);
    }
  }

  Widget _studioCategoryChip(String id, IconData icon, String label) {
    final isSelected = _activeCategoryFilter == id;
    return GestureDetector(
      onTap: () {
        setState(() {
          _activeCategoryFilter = id;
          if (id == 'Birthdays') {
            _activateBirthdayMode();
          }
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
        decoration: BoxDecoration(
          color: isSelected ? primaryRed : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? primaryRed : const Color(0xFFCBD5E1),
            width: isSelected ? 1.5 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: (isSelected ? primaryRed : Colors.black)
                  .withValues(alpha: isSelected ? 0.22 : 0.04),
              blurRadius: isSelected ? 6 : 3,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 13.5,
              color: isSelected ? Colors.white : darkBlack,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? Colors.white : darkBlack,
                fontSize: 11,
                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // BUILD SCREEN
  // ============================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      appBar: AppBar(
        backgroundColor: darkBlack,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Festival & Daily Post Studio',
              style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
            ),
            Text(
              'Festival, Memorial & Business Poster App • PS Tax Consultancy',
              style: TextStyle(fontSize: 10, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Festivals Gallery (All Days)',
            icon: const Icon(Icons.grid_view_rounded),
            onPressed: _openFestivalsGallery,
          ),
          IconButton(
            tooltip: 'Pick Any Date',
            icon: const Icon(Icons.calendar_month_rounded),
            onPressed: _pickAnyCalendarDate,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // =====================================================
            // 1. DATE PICKER & CALENDAR SELECTOR
            // =====================================================
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: darkBlack.withValues(alpha: 0.16),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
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
                          borderRadius: BorderRadius.circular(12),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(
                                    Icons.calendar_today_rounded,
                                    size: 14,
                                    color: goldAccent,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    _isBirthdayMode
                                        ? 'Birthday Special Poster 🎂'
                                        : _formatPosterDate(_selectedDate),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.4,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${_eventsForDate.length} Observance${_eventsForDate.length > 1 ? 's' : ''} on this date',
                                style: const TextStyle(
                                  color: Color(0xFFFDE047),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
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
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: BorderSide(
                              color: Colors.white.withValues(alpha: 0.3),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 6),
                          ),
                          icon: const Icon(Icons.today_rounded, size: 14),
                          label: const Text(
                            'Today',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          onPressed: () => _applyDate(DateTime.now()),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: goldAccent,
                            side: const BorderSide(color: goldAccent),
                            padding: const EdgeInsets.symmetric(vertical: 6),
                          ),
                          icon: const Icon(Icons.grid_view_rounded, size: 14),
                          label: const Text(
                            'Festivals Gallery',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          onPressed: _openFestivalsGallery,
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
                            padding: const EdgeInsets.symmetric(vertical: 6),
                          ),
                          icon: const Icon(Icons.cake_rounded, size: 14),
                          label: const Text(
                            'Birthday',
                            style: TextStyle(fontSize: 11.5),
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
            // 2. FESTIVAL POST APP CATEGORY FILTERS & CAROUSEL
            // =====================================================
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _studioCategoryChip('Today', Icons.today_rounded, 'Today\'s Observances'),
                  const SizedBox(width: 7),
                  _studioCategoryChip('Upcoming', Icons.auto_awesome_rounded, 'Upcoming Special Days'),
                  const SizedBox(width: 7),
                  _studioCategoryChip('Festivals', Icons.celebration_rounded, 'Indian Festivals'),
                  const SizedBox(width: 7),
                  _studioCategoryChip('National', Icons.flag_rounded, 'National Days'),
                  const SizedBox(width: 7),
                  _studioCategoryChip('Tax & Finance', Icons.account_balance_wallet_rounded, 'Tax & Accounts'),
                  const SizedBox(width: 7),
                  _studioCategoryChip('Health', Icons.favorite_rounded, 'Health & Awareness'),
                  const SizedBox(width: 7),
                  _studioCategoryChip('Birthdays', Icons.cake_rounded, 'Client Birthdays'),
                ],
              ),
            ),

            const SizedBox(height: 12),

            Row(
              children: [
                Expanded(
                  child: Text(
                    _activeCategoryFilter == 'Today'
                        ? 'Today\'s Observances (${_formatShortDate(_selectedDate)}):'
                        : '$_activeCategoryFilter Posters:',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: darkBlack,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${_getActivePosterItems().length} Posters',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: primaryRed,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 126,
              child: Builder(
                builder: (context) {
                  final activeItems = _getActivePosterItems();
                  return ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: activeItems.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (ctx, idx) {
                      final item = activeItems[idx];
                      final evt = item['event'] as DailyEventPoster;
                      final itemDate = item['date'] as DateTime? ?? _selectedDate;
                      final isSelected =
                          !_isBirthdayMode && _currentEvent.id == evt.id;
                      final catColor = _categoryColor(evt.category);

                      return GestureDetector(
                        onTap: () => _selectCarouselItem(item),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: 164,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isSelected ? primaryRed : Colors.grey.shade300,
                              width: isSelected ? 2.5 : 1.0,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: (isSelected ? primaryRed : Colors.black)
                                    .withValues(alpha: isSelected ? 0.22 : 0.06),
                                blurRadius: isSelected ? 10 : 5,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.asset(
                                  evt.backgroundAsset,
                                  fit: BoxFit.cover,
                                  alignment: Alignment.center,
                                ),
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.black.withValues(alpha: 0.15),
                                        Colors.black.withValues(alpha: 0.88),
                                      ],
                                      stops: const [0.15, 0.92],
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2.5,
                                            ),
                                            decoration: BoxDecoration(
                                              color: catColor.withValues(
                                                alpha: 0.95,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              evt.category.toUpperCase(),
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 8.5,
                                                fontWeight: FontWeight.w800,
                                                letterSpacing: 0.5,
                                              ),
                                            ),
                                          ),
                                          if (isSelected)
                                            Container(
                                              padding: const EdgeInsets.all(2),
                                              decoration: const BoxDecoration(
                                                color: goldAccent,
                                                shape: BoxShape.circle,
                                              ),
                                              child: const Icon(
                                                Icons.check_rounded,
                                                size: 13,
                                                color: darkBlack,
                                              ),
                                            )
                                          else if (_activeCategoryFilter != 'Today')
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 5,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: Colors.black.withValues(alpha: 0.65),
                                                borderRadius: BorderRadius.circular(4),
                                                border: Border.all(
                                                  color: Colors.white24,
                                                  width: 0.6,
                                                ),
                                              ),
                                              child: Text(
                                                _formatShortDate(itemDate),
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 8.5,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            evt.titleEnglish,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w800,
                                              height: 1.2,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            evt.subtitleEnglish,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: goldAccent.withValues(
                                                alpha: 0.95,
                                              ),
                                              fontSize: 9.0,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),

            const SizedBox(height: 16),

            // =====================================================
            // 3. LIVE FESTIVAL POST PREVIEW (WITH CONTROLS)
            // =====================================================
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Festival Post Preview:',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: darkBlack,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: const Color(0xFFFFD700).withValues(alpha: 0.6),
                      width: 1.0,
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.hd_rounded,
                        size: 13,
                        color: Color(0xFFFFD700),
                      ),
                      SizedBox(width: 4),
                      Text(
                        '3x HD Studio',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _aspectChip(PosterAspectMode.square1x1, '1:1 Square'),
                const SizedBox(width: 8),
                _aspectChip(PosterAspectMode.portrait4x5, '4:5 Portrait'),
                const SizedBox(width: 8),
                _aspectChip(PosterAspectMode.story9x16, '9:16 Story'),
              ],
            ),

            const SizedBox(height: 10),

            Center(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final poster = RepaintBoundary(
                    key: _cardKey,
                    child: _buildPosterCanvasWidget(),
                  );
                  if (constraints.maxWidth < 360) {
                    return FittedBox(fit: BoxFit.scaleDown, child: poster);
                  }
                  return poster;
                },
              ),
            ),

            const SizedBox(height: 14),

            // =====================================================
            // 4. ACTION BUTTONS (SHARE WHATSAPP & SAVE 3x HD PNG)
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
                        _isExporting ? 'Creating HD...' : 'Share to WhatsApp',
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
                        'Save HD',
                        style: TextStyle(
                          fontSize: 13.5,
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
                    'Direct WhatsApp to ${_selectedCustomer!['name']}',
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
            // 5. FESTIVAL POST BUSINESS FRAMES (5 PROFESSIONAL FRAMES)
            // =====================================================
            const Text(
              'Business Frame Styles:',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                color: darkBlack,
              ),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _frameSelectorCard(
                    style: PosterFrameStyle.festivalPostApp,
                    title: 'Brand365 Classic',
                    subtitle: 'Full Festive Visual & Brand Card',
                    badgeColor: const Color(0xFF0F172A),
                  ),
                  const SizedBox(width: 8),
                  _frameSelectorCard(
                    style: PosterFrameStyle.adBanaoWave,
                    title: 'AdBanao Wave',
                    subtitle: 'Dual Crimson & Navy Wave',
                    badgeColor: const Color(0xFFB91C1C),
                  ),
                  const SizedBox(width: 8),
                  _frameSelectorCard(
                    style: PosterFrameStyle.royalGold,
                    title: 'Royal Gold',
                    subtitle: 'Ornate Gold Double Border',
                    badgeColor: const Color(0xFFD97706),
                  ),
                  const SizedBox(width: 8),
                  _frameSelectorCard(
                    style: PosterFrameStyle.frostedGlass,
                    title: 'Floating Glass',
                    subtitle: 'Translucent iOS Frosted Pill',
                    badgeColor: const Color(0xFF047857),
                  ),
                  const SizedBox(width: 8),
                  _frameSelectorCard(
                    style: PosterFrameStyle.modernMinimalist,
                    title: 'Minimal White',
                    subtitle: 'Clean Card & WhatsApp Button',
                    badgeColor: const Color(0xFF2563EB),
                  ),
                  const SizedBox(width: 8),
                  _frameSelectorCard(
                    style: PosterFrameStyle.headerRibbon,
                    title: 'Dual Header/Footer',
                    subtitle: 'Top Brand Strip + Bottom Bar',
                    badgeColor: const Color(0xFF1E3A8A),
                  ),
                  const SizedBox(width: 8),
                  _frameSelectorCard(
                    style: PosterFrameStyle.dualToneCrimson,
                    title: 'Split Crimson',
                    subtitle: 'Two-Tone Brand Bar',
                    badgeColor: const Color(0xFFB91C1C),
                  ),
                  const SizedBox(width: 8),
                  _frameSelectorCard(
                    style: PosterFrameStyle.festiveMandala,
                    title: 'Festive Arch',
                    subtitle: 'Traditional Diya & Rangoli Arch',
                    badgeColor: const Color(0xFF991B1B),
                  ),
                  const SizedBox(width: 8),
                  _frameSelectorCard(
                    style: PosterFrameStyle.transparentWatermark,
                    title: 'Consultant Seal',
                    subtitle: 'Photo Overlay with Circular Stamp',
                    badgeColor: const Color(0xFF334155),
                  ),
                  const SizedBox(width: 8),
                  _frameSelectorCard(
                    style: PosterFrameStyle.corporatePro,
                    title: 'Corporate Pro',
                    subtitle: 'Full Bottom Executive Card',
                    badgeColor: const Color(0xFF0A0F1D),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // =====================================================
            // 6. BACKGROUND ARTWORK GALLERY
            // =====================================================
            const Text(
              'Poster Artwork Theme:',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                color: darkBlack,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 88,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: PosterAssets.gallery.length + 1,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (ctx, i) {
                  if (i == PosterAssets.gallery.length) {
                    final isCustom = _selectedArtworkOverride == '__custom__' &&
                        _customBackgroundBytes != null;
                    return GestureDetector(
                      onTap: _pickCustomBackgroundPhoto,
                      child: Container(
                        width: 76,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isCustom ? primaryRed : Colors.grey.shade300,
                            width: isCustom ? 2.2 : 1.0,
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.add_photo_alternate_rounded,
                              color: isCustom ? primaryRed : darkBlack,
                              size: 24,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Custom\nPhoto',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                                color: isCustom ? primaryRed : darkBlack,
                                height: 1.15,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  final item = PosterAssets.gallery[i];
                  final label = item['label']!;
                  final asset = item['asset']!;
                  final previewAsset =
                      asset.isEmpty ? _currentEvent.backgroundAsset : asset;
                  final isSelected = _selectedArtworkOverride == asset;

                  return GestureDetector(
                    onTap: () {
                      setState(() {
                        _selectedArtworkOverride = asset;
                        _customBackgroundBytes = null;
                      });
                    },
                    child: Container(
                      width: 76,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isSelected ? primaryRed : Colors.grey.shade300,
                          width: isSelected ? 2.5 : 1.0,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.asset(
                              previewAsset,
                              fit: BoxFit.cover,
                              alignment: Alignment.center,
                            ),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.transparent,
                                    Colors.black.withValues(alpha: 0.8),
                                  ],
                                  stops: const [0.4, 1.0],
                                ),
                              ),
                            ),
                            if (isSelected)
                              const Positioned(
                                top: 4,
                                right: 4,
                                child: CircleAvatar(
                                  radius: 8,
                                  backgroundColor: goldAccent,
                                  child: Icon(
                                    Icons.check,
                                    size: 11,
                                    color: darkBlack,
                                  ),
                                ),
                              ),
                            Positioned(
                              left: 4,
                              right: 4,
                              bottom: 5,
                              child: Text(
                                label,
                                maxLines: 2,
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w700,
                                  height: 1.1,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

            const SizedBox(height: 18),

            // =====================================================
            // 7. UPCOMING SPECIAL DAYS
            // =====================================================
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Upcoming Festivals & Days:',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: darkBlack,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: _openFestivalsGallery,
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
              height: 64,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _upcomingSpecialDays.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (ctx, i) {
                  final item = _upcomingSpecialDays[i];
                  final dt = item['date'] as DateTime;
                  final evt = item['event'] as DailyEventPoster;
                  final isSelected = !_isBirthdayMode &&
                      _selectedDate.month == dt.month &&
                      _selectedDate.day == dt.day &&
                      _currentEvent.id == evt.id;

                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _applyDate(dt, specificEvent: evt),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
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
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: SizedBox(
                              width: 32,
                              height: 38,
                              child: Image.asset(
                                evt.backgroundAsset,
                                fit: BoxFit.cover,
                                alignment: Alignment.center,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 165),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${_formatShortDate(dt)} • ${evt.category}',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold,
                                    color: isSelected
                                        ? Colors.white70
                                        : primaryRed,
                                  ),
                                ),
                                Text(
                                  evt.titleEnglish.split('!').first,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color:
                                        isSelected ? Colors.white : darkBlack,
                                  ),
                                ),
                              ],
                            ),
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
            // 8. CUSTOMIZE POSTER CONTENT PANEL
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
                    'Customize Poster Details:',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      FilterChip(
                        avatar: _showTextOverlay
                            ? const Icon(
                                Icons.check_circle_rounded,
                                size: 15,
                                color: Color(0xFF047857),
                              )
                            : const Icon(
                                Icons.title_rounded,
                                size: 14,
                                color: Color(0xFF64748B),
                              ),
                        label: const Text(
                          'Poster Text',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        selected: _showTextOverlay,
                        backgroundColor: const Color(0xFFF8FAFC),
                        selectedColor: const Color(0xFFECFDF5),
                        side: BorderSide(
                          color: _showTextOverlay
                              ? const Color(0xFF10B981)
                              : const Color(0xFFE2E8F0),
                          width: 1.2,
                        ),
                        showCheckmark: false,
                        labelStyle: TextStyle(
                          color: _showTextOverlay
                              ? const Color(0xFF047857)
                              : const Color(0xFF475569),
                          fontWeight: FontWeight.w700,
                        ),
                        onSelected: (v) => setState(() => _showTextOverlay = v),
                      ),
                      FilterChip(
                        avatar: _showDateBadge
                            ? const Icon(
                                Icons.check_circle_rounded,
                                size: 15,
                                color: Color(0xFF047857),
                              )
                            : const Icon(
                                Icons.calendar_today_outlined,
                                size: 14,
                                color: Color(0xFF64748B),
                              ),
                        label: const Text(
                          'Date Badge',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        selected: _showDateBadge,
                        backgroundColor: const Color(0xFFF8FAFC),
                        selectedColor: const Color(0xFFECFDF5),
                        side: BorderSide(
                          color: _showDateBadge
                              ? const Color(0xFF10B981)
                              : const Color(0xFFE2E8F0),
                          width: 1.2,
                        ),
                        showCheckmark: false,
                        labelStyle: TextStyle(
                          color: _showDateBadge
                              ? const Color(0xFF047857)
                              : const Color(0xFF475569),
                          fontWeight: FontWeight.w700,
                        ),
                        onSelected: (v) => setState(() => _showDateBadge = v),
                      ),
                      FilterChip(
                        avatar: _showRecipientBanner
                            ? const Icon(
                                Icons.check_circle_rounded,
                                size: 15,
                                color: Color(0xFF047857),
                              )
                            : const Icon(
                                Icons.person_outline_rounded,
                                size: 14,
                                color: Color(0xFF64748B),
                              ),
                        label: const Text(
                          'Client Name',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        selected: _showRecipientBanner,
                        backgroundColor: const Color(0xFFF8FAFC),
                        selectedColor: const Color(0xFFECFDF5),
                        side: BorderSide(
                          color: _showRecipientBanner
                              ? const Color(0xFF10B981)
                              : const Color(0xFFE2E8F0),
                          width: 1.2,
                        ),
                        showCheckmark: false,
                        labelStyle: TextStyle(
                          color: _showRecipientBanner
                              ? const Color(0xFF047857)
                              : const Color(0xFF475569),
                          fontWeight: FontWeight.w700,
                        ),
                        onSelected: (v) =>
                            setState(() => _showRecipientBanner = v),
                      ),
                      FilterChip(
                        avatar: _showCompanyLogo
                            ? const Icon(
                                Icons.check_circle_rounded,
                                size: 15,
                                color: Color(0xFF047857),
                              )
                            : const Icon(
                                Icons.business_outlined,
                                size: 14,
                                color: Color(0xFF64748B),
                              ),
                        label: const Text(
                          'Company Logo',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        selected: _showCompanyLogo,
                        backgroundColor: const Color(0xFFF8FAFC),
                        selectedColor: const Color(0xFFECFDF5),
                        side: BorderSide(
                          color: _showCompanyLogo
                              ? const Color(0xFF10B981)
                              : const Color(0xFFE2E8F0),
                          width: 1.2,
                        ),
                        showCheckmark: false,
                        labelStyle: TextStyle(
                          color: _showCompanyLogo
                              ? const Color(0xFF047857)
                              : const Color(0xFF475569),
                          fontWeight: FontWeight.w700,
                        ),
                        onSelected: (v) => setState(() => _showCompanyLogo = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<Map<String, dynamic>?>(
                    key: ValueKey(_selectedCustomer?['id'] ?? 'none'),
                    initialValue: _selectedCustomer,
                    isExpanded: true,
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
                        child: Text(
                          'General Broadcast / WhatsApp Status',
                          overflow: TextOverflow.ellipsis,
                        ),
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
                        labelText: 'Client Name on Poster',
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
                      labelText: 'Poster Headline',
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
                    controller: _subtitleController,
                    decoration: InputDecoration(
                      labelText: 'Editorial Subtitle',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      prefixIcon: const Icon(Icons.subtitles_outlined, size: 20),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _customMessageController,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: 'Wishes Message',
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

  Widget _aspectChip(PosterAspectMode mode, String label) {
    final isSelected = _aspectMode == mode;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _aspectMode = mode),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: isSelected ? primaryRed : Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected ? primaryRed : Colors.grey.shade300,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.bold,
              color: isSelected ? Colors.white : darkBlack,
            ),
          ),
        ),
      ),
    );
  }

  Widget _frameSelectorCard({
    required PosterFrameStyle style,
    required String title,
    required String subtitle,
    required Color badgeColor,
  }) {
    final selected = _frameStyle == style;
    return GestureDetector(
      onTap: () => setState(() => _frameStyle = style),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 130,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? darkBlack : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? primaryRed : Colors.grey.shade300,
            width: selected ? 2.2 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: selected ? 0.18 : 0.04),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                CircleAvatar(backgroundColor: badgeColor, radius: 5),
                if (selected)
                  const Icon(
                    Icons.check_circle_rounded,
                    size: 14,
                    color: goldAccent,
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: selected ? Colors.white : darkBlack,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 9.5,
                color: selected ? Colors.white70 : Colors.grey.shade600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // FESTIVAL POST CANVAS ENGINE (3x HD 1080px+)
  // ============================================================

  Widget _buildPosterCanvasWidget() {
    return _buildFestivalPostAppCanvas();
  }

  Widget _buildTopHeaderRibbon(Color accent) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF1E3A8A)],
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                if (_showCompanyLogo) ...[
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Image.asset('assets/images/ps_tax_consultancy_logo.png'),
                  ),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _businessName.toUpperCase(),
                      style: const TextStyle(
                        color: goldAccent,
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_showDateBadge && !_isBirthdayMode) ...[
            const SizedBox(width: 8),
            Text(
              _formatPosterDate(_selectedDate),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 9.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ============================================================
  // BRANDED BUSINESS FRAMES (10 COMMERCIAL APP STYLES)
  // ============================================================

  Widget _buildSelectedBusinessFrame(Color accent) {
    switch (_frameStyle) {
      case PosterFrameStyle.festivalPostApp:
        return _buildFestivalAppBusinessFooter();
      case PosterFrameStyle.adBanaoWave:
        return _buildAdbanaoWaveFrame(accent);
      case PosterFrameStyle.corporatePro:
        return _buildCorporateProFrame(accent);
      case PosterFrameStyle.royalGold:
        return _buildRoyalGoldFrame(accent);
      case PosterFrameStyle.headerRibbon:
        return _buildHeaderRibbonBottomStrip(accent);
      case PosterFrameStyle.frostedGlass:
        return _buildFrostedGlassFrame(accent);
      case PosterFrameStyle.dualToneCrimson:
        return _buildDualToneCrimsonFrame(accent);
      case PosterFrameStyle.modernMinimalist:
        return _buildModernMinimalistFrame(accent);
      case PosterFrameStyle.festiveMandala:
        return _buildFestiveMandalaFrame(accent);
      case PosterFrameStyle.transparentWatermark:
        return _buildTransparentWatermarkFrame(accent);
    }
  }

  // 1. ADBANAO WAVE (DUAL CRIMSON & NAVY WAVE)
  Widget _buildAdbanaoWaveFrame(Color accent) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF991B1B),
            Color(0xFF0F172A),
          ],
        ),
        border: Border(
          top: BorderSide(color: Color(0xFFFFD700), width: 2.0),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
      child: Row(
        children: [
          if (_showCompanyLogo) ...[
            Container(
              width: 44,
              height: 44,
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFFFFD700), width: 1.8),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.4),
                    blurRadius: 5,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: ClipOval(
                child: Image.asset(
                  'assets/images/ps_tax_consultancy_logo.png',
                  fit: BoxFit.contain,
                ),
              ),
            ),
            const SizedBox(width: 9),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _businessName.toUpperCase(),
                    style: const TextStyle(
                      color: Color(0xFFFFD700),
                      fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  _ownerName.isNotEmpty && _ownerName != 'Tax Consultant'
                      ? '$_ownerName • Govt. Approved Tax & Accounts Consultant'
                      : 'Govt. Approved Tax & Accounts Consultant',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 8.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.call_rounded, size: 9, color: Color(0xFF4ADE80)),
                        const SizedBox(width: 2.5),
                        Text(
                          _effectiveMobile,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 8.2,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.public_rounded, size: 9, color: Color(0xFF60A5FA)),
                        const SizedBox(width: 2.5),
                        Text(
                          _effectiveWebsite.replaceFirst('https://', '').replaceFirst('http://', ''),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 8.2,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.place_rounded, size: 9, color: Color(0xFFF87171)),
                        const SizedBox(width: 2.5),
                        Text(
                          _effectiveAddress.split(',').last.trim(),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 8.0,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 2. CORPORATE PRO
  Widget _buildCorporateProFrame(Color accent) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: 2.2,
          width: double.infinity,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [
                Color(0xFFB91C1C),
                Color(0xFFFFD700),
                Color(0xFFB91C1C),
              ],
            ),
          ),
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
          decoration: BoxDecoration(
            color: const Color(0xFF0A0F1D).withValues(alpha: 0.95),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (_showCompanyLogo) ...[
                Container(
                  width: 44,
                  height: 44,
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: goldAccent, width: 1.3),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.asset(
                      'assets/images/ps_tax_consultancy_logo.png',
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                const SizedBox(width: 11),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _businessName.toUpperCase(),
                        style: const TextStyle(
                          color: Color(0xFFFFD700),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.9,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _ownerName.isNotEmpty && _ownerName != 'Tax Consultant'
                          ? '$_ownerName • GST | Income Tax | Accounting'
                          : 'GST • Income Tax • Audit • Accounting',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9.2,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 10,
                      runSpacing: 2,
                      children: [
                        Text(
                          '📞 $_effectiveMobile',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 9.0,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '✉️ $_effectiveEmail',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 8.8,
                          ),
                        ),
                      ],
                    ),
                    if (_effectiveAddress.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        _effectiveAddress,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 8.2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // 3. ROYAL GOLD FRAME
  Widget _buildRoyalGoldFrame(Color accent) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFFF59E0B), Color(0xFFFBBF24), Color(0xFFD97706)],
        ),
      ),
      child: Row(
        children: [
          if (_showCompanyLogo) ...[
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF78350F), width: 1.5),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.asset(
                  'assets/images/ps_tax_consultancy_logo.png',
                  fit: BoxFit.contain,
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _businessName.toUpperCase(),
                    style: const TextStyle(
                      color: Color(0xFF451A03),
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
                Text(
                  _ownerName.isNotEmpty && _ownerName != 'Tax Consultant'
                      ? '$_ownerName • GST & Tax Consultant'
                      : 'GST & Tax Consultant • Accounting',
                  style: const TextStyle(
                    color: Color(0xFF78350F),
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  '📞 $_effectiveMobile • ✉️ $_effectiveEmail',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF451A03),
                    fontSize: 9.0,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 4. HEADER RIBBON BOTTOM STRIP
  Widget _buildHeaderRibbonBottomStrip(Color accent) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      color: Colors.black.withValues(alpha: 0.88),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              const Icon(Icons.verified_rounded, size: 14, color: goldAccent),
              const SizedBox(width: 5),
              Text(
                _ownerName.isNotEmpty && _ownerName != 'Tax Consultant'
                    ? _ownerName
                    : 'PS Tax Consultancy',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFF25D366),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '📞 $_effectiveMobile',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 9.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // 5. FROSTED GLASS FRAME
  Widget _buildFrostedGlassFrame(Color accent) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.28),
            width: 1.0,
          ),
        ),
        child: Row(
          children: [
            if (_showCompanyLogo) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(2),
                  width: 38,
                  height: 38,
                  child: Image.asset(
                    'assets/images/ps_tax_consultancy_logo.png',
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _businessName.toUpperCase(),
                      style: const TextStyle(
                        color: goldAccent,
                        fontSize: 12.0,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Text(
                    '📞 $_effectiveMobile  •  ✉️ $_effectiveEmail',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 8.8,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // 6. DUAL TONE CRIMSON & SLATE
  Widget _buildDualToneCrimsonFrame(Color accent) {
    return Container(
      width: double.infinity,
      color: const Color(0xFF0F172A),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            color: primaryRed,
            child: Row(
              children: [
                if (_showCompanyLogo) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      color: Colors.white,
                      width: 28,
                      height: 28,
                      child: Image.asset(
                        'assets/images/ps_tax_consultancy_logo.png',
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                const Text(
                  'PS TAX',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _businessName.toUpperCase(),
                      style: const TextStyle(
                        color: Color(0xFFFFD700),
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Text(
                    '📞 $_effectiveMobile  •  ${_effectiveWebsite.replaceFirst("https://", "").replaceFirst("http://", "")}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 8.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // 7. MODERN MINIMALIST (EXECUTIVE CLEAN WHITE CARD)
  Widget _buildModernMinimalistFrame(Color accent) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          top: BorderSide(color: Color(0xFFE2E8F0), width: 1.0),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (_showCompanyLogo) ...[
            Container(
              width: 42,
              height: 42,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.grey.shade300, width: 1.0),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.asset(
                  'assets/images/ps_tax_consultancy_logo.png',
                  fit: BoxFit.contain,
                ),
              ),
            ),
            const SizedBox(width: 9),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _businessName.toUpperCase(),
                    style: const TextStyle(
                      color: Color(0xFF0F172A),
                      fontSize: 13.0,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                const SizedBox(height: 1),
                const Text(
                  'Income Tax • GST • Accounting • Sendurai 621714',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Color(0xFFB91C1C),
                    fontSize: 8.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2.5),
                Text(
                  _effectiveWebsite.replaceFirst('https://', '').replaceFirst('http://', ''),
                  maxLines: 1,
                  style: const TextStyle(
                    color: Color(0xFF475569),
                    fontSize: 8.0,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFF10B981),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.call_rounded, size: 10, color: Colors.white),
                const SizedBox(width: 3),
                Text(
                  _effectiveMobile,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9.0,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 8. FESTIVE MANDALA (TRADITIONAL DIYA & ARCH)
  Widget _buildFestiveMandalaFrame(Color accent) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF7F1D1D),
            Color(0xFF450A0A),
          ],
        ),
        border: Border(
          top: BorderSide(color: Color(0xFFFFD700), width: 1.8),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (_showCompanyLogo) ...[
            Container(
              width: 44,
              height: 44,
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFFD700), width: 1.5),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: Image.asset(
                  'assets/images/ps_tax_consultancy_logo.png',
                  fit: BoxFit.contain,
                ),
              ),
            ),
            const SizedBox(width: 9),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(Icons.flare_rounded, size: 12, color: Color(0xFFFFD700)),
                    const SizedBox(width: 4),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _businessName.toUpperCase(),
                          style: const TextStyle(
                            color: Color(0xFFFFD700),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 1.5),
                const Text(
                  'Trusted Tax, GST & Accounting Advisor • Sendurai 621714',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Color(0xFFFDE68A),
                    fontSize: 8.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Text(
                      '📞 $_effectiveMobile',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 8.2,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '🌐 ${_effectiveWebsite.replaceFirst("https://", "").replaceFirst("http://", "")}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 8.0,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 9. TRANSPARENT WATERMARK (PHOTO OVERLAY WITH CIRCULAR STAMP)
  Widget _buildTransparentWatermarkFrame(Color accent) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.black.withValues(alpha: 0.1),
            Colors.black.withValues(alpha: 0.75),
            Colors.black.withValues(alpha: 0.95),
          ],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _businessName.toUpperCase(),
                    style: const TextStyle(
                      color: Color(0xFFFFD700),
                      fontSize: 13.0,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.9,
                    ),
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  'Tax & Financial Consultant • Sendurai 621714',
                  maxLines: 1,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 8.2,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2.5),
                Row(
                  children: [
                    Text(
                      '📞 $_effectiveMobile',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 8.2,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '🌐 ${_effectiveWebsite.replaceFirst("https://", "").replaceFirst("http://", "")}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 8.0,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFFFFD700), width: 1.2),
              borderRadius: BorderRadius.circular(20),
              color: Colors.black.withValues(alpha: 0.4),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: const [
                Icon(Icons.verified_rounded, size: 12, color: Color(0xFFFFD700)),
                SizedBox(width: 4),
                Text(
                  'CERTIFIED ADVISOR',
                  style: TextStyle(
                    color: Color(0xFFFFD700),
                    fontSize: 7.8,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.6,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  LinearGradient _buildStudioScrimGradient(bool isLight) {
    if (isLight) {
      return LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          const Color(0xFFFFF7E6).withValues(alpha: 0.08),
          const Color(0xFFFFF3D6).withValues(alpha: 0.35),
        ],
        stops: const [0.0, 0.60, 0.95],
      );
    }

    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Colors.black.withValues(alpha: 0.25),
        Colors.transparent,
        const Color(0xFF050A14).withValues(alpha: 0.45),
        const Color(0xFF050A14).withValues(alpha: 0.88),
      ],
      stops: const [0.0, 0.28, 0.62, 1.0],
    );
  }

  // ============================================================
  // FESTIVAL POST APP (MODERN FULL-BLEED POSTER + BRAND FOOTER)
  // ============================================================

  Widget _buildFestivalPostAppCanvas() {
    double minHeight;
    switch (_aspectMode) {
      case PosterAspectMode.square1x1:
        minHeight = 360.0;
        break;
      case PosterAspectMode.portrait4x5:
        minHeight = 450.0;
        break;
      case PosterAspectMode.story9x16:
        minHeight = 580.0;
        break;
    }

    final asset = _activeArtworkAsset();
    final accent = _activeAccentColor();
    final title = _titleController.text.trim();
    final subtitle = _subtitleController.text.trim();
    final message = _customMessageController.text.trim();
    final recipient = _recipientNameController.text.trim();
    final highlightPill = _currentEvent.displayHighlightPill;

    return Container(
      width: 360,
      constraints: BoxConstraints(minHeight: minHeight),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          children: [
            // 1. FULL-BLEED HIGH RESOLUTION FESTIVE ARTWORK
            Positioned.fill(
              child: _customBackgroundBytes != null
                  ? Image.memory(
                      _customBackgroundBytes!,
                      fit: BoxFit.cover,
                      alignment: Alignment.center,
                    )
                  : Image.asset(
                      asset,
                      fit: BoxFit.cover,
                      alignment: Alignment.center,
                    ),
            ),

            // 2. PROFESSIONAL FESTIVAL POST SCRIM GRADIENT
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: _buildStudioScrimGradient(_isActiveArtworkLight),
                ),
              ),
            ),

            // 3. ROYAL GOLD ORNATE OUTER FILIGREE BORDER
            if (_frameStyle == PosterFrameStyle.royalGold)
              Positioned(
                top: 8,
                left: 8,
                right: 8,
                bottom: 8,
                child: IgnorePointer(
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFFFFD700).withValues(alpha: 0.85),
                        width: 1.6,
                      ),
                    ),
                  ),
                ),
              ),

            // 4. EDITORIAL FESTIVAL CONTENT + BOTTOM BUSINESS FRAME
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: minHeight),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // TOP BAR: Dual Header Ribbon OR Floating Date & Category Badges
                  if (_frameStyle == PosterFrameStyle.headerRibbon)
                    _buildTopHeaderRibbon(accent)
                  else
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
                      child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Festival / Special Day Badge
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4.5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: const Color(0xFFFFD700).withValues(alpha: 0.7),
                                width: 1.0,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _currentEvent.icon,
                                  size: 12,
                                  color: const Color(0xFFFFD700),
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    _currentEvent.badgeLabel.toUpperCase(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFFFD700),
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1.1,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        // Date Pill
                        if (_showDateBadge && !_isBirthdayMode) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4.5,
                            ),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFFB91C1C), Color(0xFFDC2626)],
                              ),
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.3),
                                  blurRadius: 6,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Text(
                              _formatPosterDate(_selectedDate),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  SizedBox(height: _heroTopSpacing() * 0.65),

                  // LOWER-THIRD EDITORIAL TYPOGRAPHY BLOCK + BRAND FOOTER
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_showTextOverlay)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Decorative Gold Diamond Divider
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Container(
                                    width: 32,
                                    height: 1.2,
                                    decoration: const BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [Colors.transparent, Color(0xFFFFD700)],
                                      ),
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 6),
                                    child: Transform.rotate(
                                      angle: 0.785398,
                                      child: Container(
                                        width: 5,
                                        height: 5,
                                        color: const Color(0xFFFFD700),
                                      ),
                                    ),
                                  ),
                                  Container(
                                    width: 32,
                                    height: 1.2,
                                    decoration: const BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [Color(0xFFFFD700), Colors.transparent],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),

                              // FESTIVAL HEADLINE
                              Text(
                                title,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 19.5,
                                  fontWeight: FontWeight.w900,
                                  height: 1.18,
                                  letterSpacing: 0.2,
                                  shadows: [
                                    Shadow(
                                      color: Colors.black,
                                      blurRadius: 12,
                                      offset: Offset(0, 2),
                                    ),
                                  ],
                                ),
                              ),

                              // SUBTITLE
                              if (subtitle.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  subtitle.toUpperCase(),
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFFFFD700),
                                    fontSize: 9.0,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.3,
                                    shadows: [
                                      Shadow(
                                        color: Colors.black,
                                        blurRadius: 8,
                                        offset: Offset(0, 1),
                                      ),
                                    ],
                                  ),
                                ),
                              ],

                              // HIGHLIGHT CAPSULE
                              if (highlightPill.isNotEmpty &&
                                  !title.contains(highlightPill)) ...[
                                const SizedBox(height: 5),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0F172A).withValues(alpha: 0.65),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: const Color(0xFFFFD700).withValues(alpha: 0.75),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Text(
                                    highlightPill,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFFFE082),
                                      fontSize: 9.8,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],

                              // CONCISE WISHES MESSAGE
                              if (message.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  message,
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFFF1F5F9),
                                    fontSize: 10.8,
                                    height: 1.38,
                                    fontWeight: FontWeight.w500,
                                    shadows: [
                                      Shadow(
                                        color: Colors.black,
                                        blurRadius: 8,
                                        offset: Offset(0, 1),
                                      ),
                                    ],
                                  ),
                                ),
                              ],

                              // PERSONALIZED RECIPIENT RIBBON
                              if (_showRecipientBanner && recipient.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 3.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0F172A).withValues(alpha: 0.72),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: const Color(0xFFFFD700).withValues(alpha: 0.65),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.card_giftcard_rounded,
                                        size: 12,
                                        color: Color(0xFFFFD700),
                                      ),
                                      const SizedBox(width: 5),
                                      Flexible(
                                        child: Text(
                                          'Warm wishes to: $recipient',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),

                      // DEDICATED BUSINESS FOOTER BAR
                      _buildSelectedBusinessFrame(accent),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFestivalAppBusinessFooter() {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF0F172A),
            Color(0xFF030712),
          ],
        ),
        border: Border(
          top: BorderSide(color: Color(0xFFFFD700), width: 1.8),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Logo Tile
          if (_showCompanyLogo) ...[
            Container(
              width: 44,
              height: 44,
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: const Color(0xFFFFD700), width: 1.3),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 4,
                    offset: const Offset(0, 1.5),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.asset(
                  'assets/images/ps_tax_consultancy_logo.png',
                  fit: BoxFit.contain,
                ),
              ),
            ),
            const SizedBox(width: 9),
          ],

          // Company Information
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // BRAND NAME: FittedBox guarantees zero truncation!
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _businessName.toUpperCase(),
                    style: const TextStyle(
                      color: Color(0xFFFFD700),
                      fontSize: 14.0,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.9,
                      shadows: [
                        Shadow(
                          color: Colors.black,
                          blurRadius: 4,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 1.5),

                // Designation
                Text(
                  _ownerName.isNotEmpty && _ownerName != 'Tax Consultant'
                      ? '$_ownerName • Income Tax & GST Consultant'
                      : 'Income Tax & GST Consultant • Accounting & Audit',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 8.8,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                  ),
                ),
                const SizedBox(height: 3.5),

                // Contact Details Wrap
                Wrap(
                  spacing: 9,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_effectiveMobile.isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.phone_rounded,
                              size: 9.5, color: Color(0xFF4ADE80)),
                          const SizedBox(width: 3),
                          Text(
                            _effectiveMobile,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 8.2,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    if (_effectiveWebsite.isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.language_rounded,
                              size: 9.5, color: Color(0xFF60A5FA)),
                          const SizedBox(width: 3),
                          Text(
                            _effectiveWebsite
                                .replaceFirst('https://', '')
                                .replaceFirst('http://', ''),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 8.2,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    if (_effectiveEmail.isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.email_rounded,
                              size: 9.5, color: Color(0xFFFBBF24)),
                          const SizedBox(width: 3),
                          Text(
                            _effectiveEmail,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 7.8,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    if (_effectiveAddress.isNotEmpty)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 260),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.location_on_rounded,
                                size: 9.5, color: Color(0xFFF87171)),
                            const SizedBox(width: 3),
                            Flexible(
                              child: Text(
                                _effectiveAddress,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 7.6,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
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

class FestivalRibbonBanner extends StatelessWidget {
  final String text;
  final Color ribbonColor;

  const FestivalRibbonBanner({
    super.key,
    required this.text,
    this.ribbonColor = const Color(0xFF3E5421),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      child: CustomPaint(
        painter: RibbonPainter(
          ribbonColor: ribbonColor,
          shadowColor: const Color(0xFF202C12),
        ),
        child: Container(
          padding: const EdgeInsets.fromLTRB(26, 4.0, 26, 6.5),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14.5,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.6,
              shadows: [
                Shadow(
                  color: Colors.black45,
                  blurRadius: 3,
                  offset: Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class RibbonPainter extends CustomPainter {
  final Color ribbonColor;
  final Color shadowColor;

  RibbonPainter({
    required this.ribbonColor,
    required this.shadowColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    const tailW = 20.0;
    const notchDepth = 7.0;
    const foldH = 4.5;

    final paintMain = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          ribbonColor.withValues(alpha: 0.95),
          ribbonColor,
          shadowColor,
        ],
        stops: const [0.0, 0.6, 1.0],
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    final paintTail = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          ribbonColor.withValues(alpha: 0.85),
          shadowColor,
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    final paintShadow = Paint()..color = shadowColor;

    // Left tail
    final pathLeftTail = Path()
      ..moveTo(0, foldH)
      ..lineTo(tailW, foldH)
      ..lineTo(tailW, h)
      ..lineTo(0, h)
      ..lineTo(notchDepth, (h + foldH) / 2)
      ..close();
    canvas.drawPath(pathLeftTail, paintTail);

    // Right tail
    final pathRightTail = Path()
      ..moveTo(w, foldH)
      ..lineTo(w - tailW, foldH)
      ..lineTo(w - tailW, h)
      ..lineTo(w, h)
      ..lineTo(w - notchDepth, (h + foldH) / 2)
      ..close();
    canvas.drawPath(pathRightTail, paintTail);

    // Left 3D fold shadow
    final pathLeftShadow = Path()
      ..moveTo(tailW, h - foldH)
      ..lineTo(tailW + 5, h)
      ..lineTo(tailW, h)
      ..close();
    canvas.drawPath(pathLeftShadow, paintShadow);

    // Right 3D fold shadow
    final pathRightShadow = Path()
      ..moveTo(w - tailW, h - foldH)
      ..lineTo(w - tailW - 5, h)
      ..lineTo(w - tailW, h)
      ..close();
    canvas.drawPath(pathRightShadow, paintShadow);

    // Main Center Banner
    final pathCenter = Path()
      ..moveTo(tailW, 0)
      ..lineTo(w - tailW, 0)
      ..lineTo(w - tailW + 3, h - foldH)
      ..lineTo(tailW - 3, h - foldH)
      ..close();
    canvas.drawPath(pathCenter, paintMain);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
