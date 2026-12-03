import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/daily_calendar_events.dart';
import 'greeting_studio_screen.dart';

class FestivalsScreen extends StatefulWidget {
  final Map<String, dynamic>? initialCustomer;
  final DateTime? initialDate;

  const FestivalsScreen({
    super.key,
    this.initialCustomer,
    this.initialDate,
  });

  @override
  State<FestivalsScreen> createState() => _FestivalsScreenState();
}

class _FestivalsScreenState extends State<FestivalsScreen> {
  static const Color mncSlate = Color(0xFF0F172A);
  static const Color mncSlateLight = Color(0xFF1E293B);
  static const Color accentGold = Color(0xFFFFD700);
  static const Color emeraldAccent = Color(0xFF00897B);

  late DateTime _anchorDate;
  String _selectedCategory = 'All';
  String _searchQuery = '';
  bool _isSearchOpen = false;
  final TextEditingController _searchController = TextEditingController();

  late List<MapEntry<String, DailyEventPoster>> _allEvents;
  late List<DailyEventPoster> _todayEvents;

  @override
  void initState() {
    super.initState();
    _anchorDate = widget.initialDate ?? DateTime.now();
    _loadEvents();
  }

  void _loadEvents() {
    _allEvents = DailyCalendarEvents.getAllAnnualSpecialDays(
      year: _anchorDate.year,
      fromDate: _anchorDate,
    );
    _todayEvents = DailyCalendarEvents.getEventsForDate(_anchorDate)
        .where((e) => e.category != 'Daily Post')
        .toList();
    if (_todayEvents.isEmpty) {
      _todayEvents = DailyCalendarEvents.getEventsForDate(_anchorDate);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  static const List<String> _monthNames = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _formatMonthDay(String mmdd) {
    final parts = mmdd.split('-');
    if (parts.length < 2) return mmdd;
    final m = int.tryParse(parts[0]) ?? 1;
    final d = int.tryParse(parts[1]) ?? 1;
    final mStr = (m >= 1 && m <= 12) ? _monthNames[m - 1] : 'M$m';
    return '$mStr $d';
  }

  String _monthYearLabel(DateTime dt) {
    return '${_monthNames[dt.month - 1]} ${dt.year}';
  }

  DateTime _parseDateObj(String mmdd) {
    final parts = mmdd.split('-');
    final m = parts.length >= 2 ? (int.tryParse(parts[0]) ?? 1) : 1;
    final d = parts.length >= 2 ? (int.tryParse(parts[1]) ?? 1) : 1;
    var yr = _anchorDate.year;
    final candidate = DateTime(yr, m, d);
    final anchorDay = DateTime(_anchorDate.year, _anchorDate.month, _anchorDate.day);
    if (candidate.isBefore(anchorDay)) {
      yr += 1;
    }
    return DateTime(yr, m, d);
  }

  List<MapEntry<String, DailyEventPoster>> _getFilteredEvents() {
    final currentMonthPrefix = _anchorDate.month.toString().padLeft(2, '0');
    final nextMonthDate = DateTime(_anchorDate.year, _anchorDate.month + 1, 1);
    final nextMonthPrefix = nextMonthDate.month.toString().padLeft(2, '0');
    final currentMonthChip = _monthYearLabel(_anchorDate);
    final nextMonthChip = _monthYearLabel(nextMonthDate);

    return _allEvents.where((entry) {
      final evt = entry.value;
      final mmdd = entry.key;

      if (_selectedCategory == 'Today') {
        final anchorMmdd =
            '${_anchorDate.month.toString().padLeft(2, '0')}-${_anchorDate.day.toString().padLeft(2, '0')}';
        if (mmdd != anchorMmdd) return false;
      } else if (_selectedCategory == 'Upcoming 30d') {
        final eventDate = _parseDateObj(mmdd);
        final anchorDay = DateTime(_anchorDate.year, _anchorDate.month, _anchorDate.day);
        final diff = eventDate.difference(anchorDay).inDays;
        if (diff < 0 || diff > 30) return false;
      } else if (_selectedCategory == currentMonthChip) {
        if (!mmdd.startsWith('$currentMonthPrefix-')) return false;
      } else if (_selectedCategory == nextMonthChip) {
        if (!mmdd.startsWith('$nextMonthPrefix-')) return false;
      } else if (_selectedCategory != 'All' && evt.category != _selectedCategory) {
        return false;
      }

      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        final match = evt.titleEnglish.toLowerCase().contains(q) ||
            evt.subtitleEnglish.toLowerCase().contains(q) ||
            evt.badgeLabel.toLowerCase().contains(q) ||
            evt.category.toLowerCase().contains(q) ||
            mmdd.contains(q) ||
            _formatMonthDay(mmdd).toLowerCase().contains(q);
        if (!match) return false;
      }

      return true;
    }).toList();
  }

  Future<void> _pickCalendarDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _anchorDate,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime(2030, 12, 31),
      helpText: 'Select Festival or Observance Date',
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: mncSlate,
            onPrimary: Colors.white,
            surface: Colors.white,
            onSurface: mncSlate,
          ),
        ),
        child: child!,
      ),
    );

    if (picked != null && mounted) {
      setState(() {
        _anchorDate = picked;
        _selectedCategory = 'All';
        _loadEvents();
      });
    }
  }

  void _openBirthdayStudio() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GreetingStudioScreen(
          initialCustomer: widget.initialCustomer,
          initialOccasion: GreetingOccasion.birthday,
          initialDate: _anchorDate,
        ),
      ),
    );
  }

  void _showBrandedPosterDialog(DateTime dateObj, DailyEventPoster evt) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _BrandedPosterPreviewSheet(
        evt: evt,
        dateObj: dateObj,
        initialCustomer: widget.initialCustomer,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filteredEvents = _getFilteredEvents();
    final nextMonthDate = DateTime(_anchorDate.year, _anchorDate.month + 1, 1);

    final categories = [
      'All',
      'Today',
      'Upcoming 30d',
      _monthYearLabel(_anchorDate),
      _monthYearLabel(nextMonthDate),
      'Festival',
      'National',
      'Tax & Finance',
      'Tribute',
      'Health',
      'Special Day',
    ];

    final showSpotlight =
        !_isSearchOpen && _selectedCategory == 'All' && _todayEvents.isNotEmpty;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: mncSlate,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
          onPressed: () => Navigator.pop(context),
        ),
        title: _isSearchOpen
            ? TextField(
                controller: _searchController,
                autofocus: true,
                style: const TextStyle(color: Colors.white, fontSize: 15.5),
                decoration: const InputDecoration(
                  hintText: 'Search festivals, tax days, tributes...',
                  hintStyle: TextStyle(color: Colors.white60, fontSize: 13.5),
                  border: InputBorder.none,
                ),
                onChanged: (val) => setState(() => _searchQuery = val),
              )
            : const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Greetings & Wishes',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 18,
                      letterSpacing: -0.2,
                    ),
                  ),
                  Text(
                    '365-Day Executive Poster Suite',
                    style: TextStyle(
                      color: accentGold,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.4,
                    ),
                  ),
                ],
              ),
        actions: [
          IconButton(
            tooltip: 'Client Birthday Poster',
            icon: const Icon(Icons.cake_rounded, color: accentGold, size: 22),
            onPressed: _openBirthdayStudio,
          ),
          IconButton(
            tooltip: 'Select Calendar Date',
            icon: const Icon(Icons.calendar_month_rounded, size: 22),
            onPressed: _pickCalendarDate,
          ),
          IconButton(
            tooltip: 'Search Posters',
            icon: Icon(
              _isSearchOpen ? Icons.close_rounded : Icons.search_rounded,
              size: 22,
            ),
            onPressed: () {
              setState(() {
                if (_isSearchOpen) {
                  _isSearchOpen = false;
                  _searchQuery = '';
                  _searchController.clear();
                } else {
                  _isSearchOpen = true;
                }
              });
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // Filter Chips Horizontal Bar
          Container(
            color: Colors.white,
            height: 50,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              itemCount: categories.length,
              separatorBuilder: (_, _) => const SizedBox(width: 7),
              itemBuilder: (context, index) {
                final cat = categories[index];
                final isSelected = _selectedCategory == cat;
                return ChoiceChip(
                  label: Text(
                    cat,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                      color: isSelected ? accentGold : mncSlate,
                    ),
                  ),
                  selected: isSelected,
                  selectedColor: mncSlate,
                  backgroundColor: const Color(0xFFF1F5F9),
                  showCheckmark: false,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide(
                      color: isSelected ? accentGold : const Color(0xFFE2E8F0),
                      width: isSelected ? 1.1 : 1.0,
                    ),
                  ),
                  visualDensity: VisualDensity.compact,
                  onSelected: (selected) {
                    if (selected) {
                      setState(() => _selectedCategory = cat);
                    }
                  },
                );
              },
            ),
          ),

          // Today's Spotlight Strip
          if (showSpotlight)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [mncSlate, mncSlateLight],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.auto_awesome_rounded,
                          size: 14, color: accentGold),
                      const SizedBox(width: 6),
                      Text(
                        'TODAY\'S SPOTLIGHT • ${_monthNames[_anchorDate.month - 1].toUpperCase()} ${_anchorDate.day}',
                        style: const TextStyle(
                          color: accentGold,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.9,
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => GreetingStudioScreen(
                                initialCustomer: widget.initialCustomer,
                                initialDate: _anchorDate,
                              ),
                            ),
                          );
                        },
                        child: const Text(
                          'Open Studio →',
                          style: TextStyle(
                            color: Color(0xFF4ADE80),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 76,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _todayEvents.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (ctx, i) {
                        final evt = _todayEvents[i];
                        return InkWell(
                          onTap: () => _showBrandedPosterDialog(_anchorDate, evt),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            width: 245,
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: accentGold.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.asset(
                                    evt.backgroundAsset,
                                    width: 58,
                                    height: 58,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => Container(
                                      width: 58,
                                      height: 58,
                                      color: emeraldAccent,
                                      child: Icon(evt.icon, color: Colors.white),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        evt.category.toUpperCase(),
                                        style: const TextStyle(
                                          color: Color(0xFF4ADE80),
                                          fontSize: 9,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        evt.titleEnglish,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      const Text(
                                        'Tap for 1-Tap Branded Share',
                                        style: TextStyle(
                                          color: Colors.white70,
                                          fontSize: 10,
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
                ],
              ),
            ),

          // Summary Bar
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: const BoxDecoration(
              color: Color(0xFFF1F5F9),
              border: Border(
                bottom: BorderSide(color: Color(0xFFE2E8F0)),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${filteredEvents.length} Observances & Posters',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF475569),
                  ),
                ),
                const Text(
                  'Tap any card to preview & share',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: emeraldAccent,
                  ),
                ),
              ],
            ),
          ),

          // 3-Column HD Poster Grid
          Expanded(
            child: filteredEvents.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.search_off_rounded,
                            size: 48, color: Colors.grey.shade400),
                        const SizedBox(height: 12),
                        Text(
                          _searchQuery.isNotEmpty
                              ? 'No observances found for "$_searchQuery"'
                              : 'No observances in $_selectedCategory',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(10),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 12,
                      childAspectRatio: 0.68,
                    ),
                    itemCount: filteredEvents.length,
                    itemBuilder: (context, index) {
                      final entry = filteredEvents[index];
                      final mmdd = entry.key;
                      final evt = entry.value;
                      final dateStr = _formatMonthDay(mmdd);
                      final dateObj = _parseDateObj(mmdd);

                      return GestureDetector(
                        onTap: () => _showBrandedPosterDialog(dateObj, evt),
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                            boxShadow: [
                              BoxShadow(
                                color: mncSlate.withValues(alpha: 0.05),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: Stack(
                                  children: [
                                    ClipRRect(
                                      borderRadius: const BorderRadius.vertical(
                                        top: Radius.circular(13),
                                      ),
                                      child: SizedBox(
                                        width: double.infinity,
                                        height: double.infinity,
                                        child: Image.asset(
                                          evt.backgroundAsset,
                                          fit: BoxFit.cover,
                                          errorBuilder: (ctx, err, stack) =>
                                              Container(
                                            color: mncSlateLight,
                                            child: Icon(
                                              evt.icon,
                                              color: accentGold,
                                              size: 32,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    // Subtle bottom dark edge for date pill legibility
                                    Positioned(
                                      left: 0,
                                      right: 0,
                                      bottom: 0,
                                      height: 36,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                            colors: [
                                              Colors.transparent,
                                              Colors.black.withValues(alpha: 0.55),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    // Date Badge
                                    Positioned(
                                      bottom: 6,
                                      left: 6,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: mncSlate.withValues(alpha: 0.9),
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                            color: accentGold.withValues(alpha: 0.6),
                                            width: 0.7,
                                          ),
                                        ),
                                        child: Text(
                                          dateStr,
                                          style: const TextStyle(
                                            color: accentGold,
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(6, 6, 6, 7),
                                child: Text(
                                  evt.titleEnglish,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: mncSlate,
                                    height: 1.15,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// BRANDED POSTER PREVIEW MODAL SHEET (1-TAP WHATSAPP SHARE & HD SAVE)
// ============================================================================

enum BrandedFrameStyle {
  mncSlate,
  royalGold,
  emeraldEnterprise,
  corporateWhite,
}

class _BrandedPosterPreviewSheet extends StatefulWidget {
  final DailyEventPoster evt;
  final DateTime dateObj;
  final Map<String, dynamic>? initialCustomer;

  const _BrandedPosterPreviewSheet({
    required this.evt,
    required this.dateObj,
    this.initialCustomer,
  });

  @override
  State<_BrandedPosterPreviewSheet> createState() =>
      _BrandedPosterPreviewSheetState();
}

class _BrandedPosterPreviewSheetState
    extends State<_BrandedPosterPreviewSheet> {
  final GlobalKey _cardKey = GlobalKey();
  BrandedFrameStyle _selectedFrame = BrandedFrameStyle.mncSlate;
  bool _showTitleOverlay = true;
  bool _isExporting = false;

  String _businessName = 'PS TAX CONSULTANCY';
  String _tagline = 'Income Tax & GST Consultant • Accounting & Audit';
  String _mobile = '7339533148';
  String _address = 'V.V Complex, Udayarpalayam Main Rd, Sendurai - 621714';
  static const String logoAsset = 'assets/images/ps_tax_consultancy_logo.png';

  @override
  void initState() {
    super.initState();
    _loadBusinessProfile();
  }

  Future<void> _loadBusinessProfile() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final bName = (prefs.getString('business_name') ?? '').trim();
      final owner = (prefs.getString('owner_name') ?? '').trim();
      final mob = (prefs.getString('business_mobile') ??
              prefs.getString('business_whatsapp') ??
              '')
          .trim();
      final addr = (prefs.getString('business_address') ?? '').trim();

      setState(() {
        if (bName.isNotEmpty) _businessName = bName.toUpperCase();
        if (owner.isNotEmpty && owner != 'Tax Consultant') {
          _tagline = '$owner • Income Tax & GST Consultant';
        }
        if (mob.isNotEmpty) _mobile = mob;
        if (addr.isNotEmpty) _address = addr;
      });
    } catch (_) {}
  }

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
      debugPrint('Error capturing branded poster: $e');
      return null;
    }
  }

  Future<void> _shareToWhatsApp() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);

    try {
      final bytes = await _captureCardImage();
      if (bytes == null) throw Exception('Failed to generate high-res image');

      final tempDir = await getTemporaryDirectory();
      final fileName =
          'PS_TAX_${widget.evt.id}_${widget.dateObj.day}_${widget.dateObj.month}.png';
      final file = File('${tempDir.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);

      final caption =
          '📅 ${_formatDate(widget.dateObj)}\n'
          '*${widget.evt.titleEnglish}*\n\n'
          '${widget.evt.messageEnglish}\n\n'
          'Warm regards,\n'
          '*$_businessName*\n'
          '$_tagline\n'
          '📞 $_mobile\n'
          '📍 $_address';

      await SharePlus.instance.share(
        ShareParams(
          text: caption,
          subject: widget.evt.titleEnglish,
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
            content: Text('Failed to share: $e'),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _saveToDevice() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);

    try {
      final bytes = await _captureCardImage();
      if (bytes == null) throw Exception('Failed to generate image');

      final fileName =
          'PS_TAX_${widget.evt.id}_${widget.dateObj.day}_${widget.dateObj.month}.png';
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Save HD Poster',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: ['png'],
        bytes: bytes,
      );

      if (mounted && savedUri != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Row(
              children: [
                Icon(Icons.check_circle_rounded, color: Colors.white, size: 20),
                SizedBox(width: 8),
                Text(
                  'HD Poster saved successfully!',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            backgroundColor: const Color(0xFF00897B),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to save: $e'),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  void _openGreetingStudio() {
    Navigator.pop(context);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GreetingStudioScreen(
          initialCustomer: widget.initialCustomer,
          initialDate: widget.dateObj,
          initialEventId: widget.evt.id,
        ),
      ),
    );
  }

  String _formatDate(DateTime dt) {
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ];
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}';
  }

  String _shortDatePill(DateTime dt) {
    const months = [
      'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
      'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
    ];
    return '${dt.day.toString().padLeft(2, '0')} ${months[dt.month - 1]} ${dt.year}';
  }

  Widget _buildBrandedFooter() {
    Color bgColor;
    Color goldColor;
    Color subtextColor;
    Color borderColor;

    switch (_selectedFrame) {
      case BrandedFrameStyle.mncSlate:
        bgColor = const Color(0xFF0F172A);
        goldColor = const Color(0xFFFFD700);
        subtextColor = Colors.white70;
        borderColor = const Color(0xFFFFD700);
        break;
      case BrandedFrameStyle.royalGold:
        bgColor = const Color(0xFFFFFBEB);
        goldColor = const Color(0xFF92400E);
        subtextColor = const Color(0xFF78350F);
        borderColor = const Color(0xFFF59E0B);
        break;
      case BrandedFrameStyle.emeraldEnterprise:
        bgColor = const Color(0xFF004D40);
        goldColor = const Color(0xFF80CBC4);
        subtextColor = Colors.white70;
        borderColor = const Color(0xFF26A69A);
        break;
      case BrandedFrameStyle.corporateWhite:
        bgColor = Colors.white;
        goldColor = const Color(0xFF0F172A);
        subtextColor = const Color(0xFF64748B);
        borderColor = const Color(0xFFCBD5E1);
        break;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        border: Border(
          top: BorderSide(color: borderColor, width: 1.5),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: borderColor, width: 1.2),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.15),
                  blurRadius: 4,
                  offset: const Offset(0, 1.5),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.asset(
                logoAsset,
                fit: BoxFit.contain,
              ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _businessName,
                    style: TextStyle(
                      color: goldColor,
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  _tagline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: subtextColor,
                    fontSize: 8.2,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Icon(Icons.phone_rounded, size: 9, color: goldColor),
                    const SizedBox(width: 3),
                    Text(
                      _mobile,
                      style: TextStyle(
                        color: goldColor,
                        fontSize: 8.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(Icons.location_on_rounded, size: 9, color: subtextColor),
                    const SizedBox(width: 2),
                    Expanded(
                      child: Text(
                        _address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: subtextColor,
                          fontSize: 8.0,
                          fontWeight: FontWeight.w500,
                        ),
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

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 12,
        left: 16,
        right: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFCBD5E1),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.evt.badgeLabel.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF00897B),
                          letterSpacing: 0.8,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.evt.titleEnglish,
                        style: const TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      Text(
                        _formatDate(widget.dateObj),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Color(0xFF475569)),
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFFF1F5F9),
                  ),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Branded HD Poster Canvas
            Center(
              child: RepaintBoundary(
                key: _cardKey,
                child: Container(
                  width: 320,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.18),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AspectRatio(
                          aspectRatio: 1.0,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.asset(
                                widget.evt.backgroundAsset,
                                fit: BoxFit.cover,
                                errorBuilder: (ctx, err, stack) => Container(
                                  color: const Color(0xFF1E293B),
                                  child: Icon(
                                    widget.evt.icon,
                                    color: Colors.white,
                                    size: 54,
                                  ),
                                ),
                              ),
                              if (_showTitleOverlay) ...[
                                // Subtle top/bottom editorial gradient only
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.black.withValues(alpha: 0.35),
                                        Colors.transparent,
                                        Colors.black.withValues(alpha: 0.45),
                                        Colors.black.withValues(alpha: 0.88),
                                      ],
                                      stops: const [0.0, 0.28, 0.62, 1.0],
                                    ),
                                  ),
                                ),
                                // Top Date Badge
                                Positioned(
                                  top: 10,
                                  right: 10,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3.5),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF0F172A).withValues(alpha: 0.85),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: const Color(0xFFFFD700).withValues(alpha: 0.8),
                                        width: 0.8,
                                      ),
                                    ),
                                    child: Text(
                                      _shortDatePill(widget.dateObj),
                                      style: const TextStyle(
                                        color: Color(0xFFFFD700),
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.7,
                                      ),
                                    ),
                                  ),
                                ),
                                // Clean Lower-Third Editorial Headline
                                Positioned(
                                  left: 14,
                                  right: 14,
                                  bottom: 12,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        widget.evt.titleEnglish,
                                        textAlign: TextAlign.center,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 18,
                                          fontWeight: FontWeight.w900,
                                          height: 1.15,
                                          shadows: [
                                            Shadow(
                                              color: Colors.black,
                                              blurRadius: 10,
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        widget.evt.subtitleEnglish.toUpperCase(),
                                        textAlign: TextAlign.center,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Color(0xFFFFD700),
                                          fontSize: 8.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 1.1,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        _buildBrandedFooter(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Frame Style + Title Overlay Controls
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                _frameChip('MNC Slate', BrandedFrameStyle.mncSlate),
                _frameChip('Royal Gold', BrandedFrameStyle.royalGold),
                _frameChip('Emerald', BrandedFrameStyle.emeraldEnterprise),
                _frameChip('White', BrandedFrameStyle.corporateWhite),
                FilterChip(
                  label: const Text('Title Overlay', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                  selected: _showTitleOverlay,
                  selectedColor: const Color(0xFFECFDF5),
                  checkmarkColor: const Color(0xFF00897B),
                  side: BorderSide(
                    color: _showTitleOverlay ? const Color(0xFF00897B) : const Color(0xFFCBD5E1),
                  ),
                  visualDensity: VisualDensity.compact,
                  onSelected: (v) => setState(() => _showTitleOverlay = v),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // 1-Tap Action Buttons
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: SizedBox(
                    height: 50,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF00897B),
                        foregroundColor: Colors.white,
                        elevation: 2,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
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
                          : const Icon(Icons.share_rounded, size: 19),
                      label: Text(
                        _isExporting ? 'Preparing...' : 'Share WhatsApp',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      onPressed: _isExporting ? null : _shareToWhatsApp,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 50,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0F172A),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: const BorderSide(color: Color(0xFFFFD700), width: 0.9),
                        ),
                      ),
                      icon: const Icon(Icons.download_rounded, size: 19, color: Color(0xFFFFD700)),
                      label: const Text(
                        'Save HD',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      onPressed: _isExporting ? null : _saveToDevice,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            OutlinedButton.icon(
              icon: const Icon(Icons.auto_fix_high_rounded, size: 17, color: Color(0xFF0F172A)),
              label: const Text(
                'Personalize for Client & Edit in Studio',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFFCBD5E1)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                padding: const EdgeInsets.symmetric(vertical: 11),
              ),
              onPressed: _openGreetingStudio,
            ),
          ],
        ),
      ),
    );
  }

  Widget _frameChip(String label, BrandedFrameStyle style) {
    final isSelected = _selectedFrame == style;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          color: isSelected ? const Color(0xFFFFD700) : const Color(0xFF334155),
        ),
      ),
      selected: isSelected,
      selectedColor: const Color(0xFF0F172A),
      backgroundColor: const Color(0xFFF1F5F9),
      showCheckmark: false,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isSelected ? const Color(0xFFFFD700) : const Color(0xFFE2E8F0),
        ),
      ),
      visualDensity: VisualDensity.compact,
      onSelected: (val) {
        if (val) setState(() => _selectedFrame = style);
      },
    );
  }
}
