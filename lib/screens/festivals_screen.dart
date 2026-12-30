import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/daily_calendar_events.dart';
import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_lock_gate.dart';
import '../widgets/greeting_poster_canvas.dart';
import 'greeting_studio_screen.dart';

class FestivalsScreen extends StatefulWidget {
  final Map<String, dynamic>? initialCustomer;
  final DateTime? initialDate;
  final GreetingLanguage? initialLanguage;
  final bool selectMode;

  const FestivalsScreen({
    super.key,
    this.initialCustomer,
    this.initialDate,
    this.initialLanguage,
    this.selectMode = false,
  });

  @override
  State<FestivalsScreen> createState() => _FestivalsScreenState();
}

class _FestivalsScreenState extends State<FestivalsScreen> {
  static const Color obsidian = Color(0xFF0F172A);
  static const Color charcoal = Color(0xFF1E293B);
  static const Color slateBg = Color(0xFFF8FAFC);
  static const Color slateBorder = Color(0xFFE2E8F0);
  static const Color slateText = Color(0xFF475569);
  static const Color warmGold = Color(0xFFF5C84C);

  late DateTime _anchorDate;
  late GreetingLanguage _language;
  String _selectedCategory = 'Upcoming 30d';
  String _searchQuery = '';
  bool _isSearchOpen = false;
  final TextEditingController _searchController = TextEditingController();

  late List<MapEntry<String, DailyEventPoster>> _allEvents;
  late List<DailyEventPoster> _todayEvents;
  List<CustomerBirthdayMatch> _upcomingBirthdays = [];

  static const List<String> _monthNames = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  @override
  void initState() {
    super.initState();
    _anchorDate = widget.initialDate ?? DateTime.now();
    _language = widget.initialLanguage ?? GreetingLanguage.english;
    _loadEvents();
    _loadBirthdays();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted) {
      _loadBirthdays();
    }
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    _searchController.dispose();
    super.dispose();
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

  Future<void> _loadBirthdays() async {
    try {
      final customers = await DatabaseHelper.instance.getCustomers();
      final matches = GreetingPresets.findUpcomingBirthdays(
        customers,
        _anchorDate,
        withinDays: 30,
      );
      if (!mounted) return;
      setState(() => _upcomingBirthdays = matches);
    } catch (_) {}
  }

  String _formatMonthDay(String mmdd) {
    final parts = mmdd.split('-');
    if (parts.length < 2) return mmdd;
    final m = int.tryParse(parts[0]) ?? 1;
    final d = int.tryParse(parts[1]) ?? 1;
    final mStr = (m >= 1 && m <= 12) ? _monthNames[m - 1] : 'M$m';
    return '$mStr $d';
  }

  String _monthYearLabel(DateTime dt) => '${_monthNames[dt.month - 1]} ${dt.year}';

  DateTime _safeMonthDay(int year, int month, int day) {
    final m = month.clamp(1, 12);
    final maxDay = DateTime(year, m + 1, 0).day;
    return DateTime(year, m, day.clamp(1, maxDay));
  }

  DateTime _parseDateObj(String mmdd) {
    final parts = mmdd.split('-');
    final m = parts.length >= 2 ? (int.tryParse(parts[0]) ?? 1) : 1;
    final d = parts.length >= 2 ? (int.tryParse(parts[1]) ?? 1) : 1;
    var yr = _anchorDate.year;
    final candidate = _safeMonthDay(yr, m, d);
    final anchorDay = DateTime(_anchorDate.year, _anchorDate.month, _anchorDate.day);
    if (candidate.isBefore(anchorDay)) yr += 1;
    return _safeMonthDay(yr, m, d);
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
            evt.titleTamil.toLowerCase().contains(q) ||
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
    final safeInitial = _anchorDate.isBefore(DateTime(2024, 1, 1))
        ? DateTime(2024, 1, 1)
        : (_anchorDate.isAfter(DateTime(2030, 12, 31))
            ? DateTime(2030, 12, 31)
            : _anchorDate);
    final picked = await showDatePicker(
      context: context,
      initialDate: safeInitial,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime(2030, 12, 31),
      helpText: 'Select Festival or Observance Date',
      builder: (context, child) {
        final theme = Theme.of(context);
        final isDark = theme.brightness == Brightness.dark;
        return Theme(
          data: theme.copyWith(
            colorScheme: isDark
                ? ColorScheme.dark(
                    primary: AppColors.sapphireBright,
                    onPrimary: Colors.white,
                    surface: theme.cardColor,
                    onSurface: theme.colorScheme.onSurface,
                  )
                : const ColorScheme.light(
                    primary: obsidian,
                    onPrimary: Colors.white,
                    surface: Colors.white,
                    onSurface: obsidian,
                  ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null && mounted) {
      setState(() {
        _anchorDate = picked;
        _selectedCategory = 'Upcoming 30d';
        _loadEvents();
      });
      _loadBirthdays();
    }
  }

  void _openStudio({
    DateTime? date,
    DailyEventPoster? event,
    GreetingOccasion? occasion,
    Map<String, dynamic>? customer,
  }) {
    if (widget.selectMode) {
      Navigator.pop(context, <String, dynamic>{
        'date': date ?? _anchorDate,
        'event': event,
        'occasion': occasion,
        'customer': customer,
        'language': _language,
      });
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GreetingStudioScreen(
          initialCustomer: customer ?? widget.initialCustomer,
          initialOccasion: occasion,
          initialDate: date ?? _anchorDate,
          initialEventId: event?.id,
          initialLanguage: _language,
        ),
      ),
    );
  }

  Future<void> _showQuickPosterPreview(
    DateTime dateObj,
    DailyEventPoster evt,
  ) async {
    final res = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _QuickBrandedPosterSheet(
        evt: evt,
        dateObj: dateObj,
        initialLanguage: _language,
        initialCustomer: widget.initialCustomer,
      ),
    );
    if (res == null || !mounted) return;
    if (widget.selectMode) {
      Navigator.pop(context, res);
    } else {
      final selectedDate = res['date'] as DateTime? ?? dateObj;
      final selectedEvt = res['event'] as DailyEventPoster? ?? evt;
      final selectedLang = res['language'] as GreetingLanguage? ?? _language;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => GreetingStudioScreen(
            initialCustomer: widget.initialCustomer,
            initialDate: selectedDate,
            initialEventId: selectedEvt.id,
            initialLanguage: selectedLang,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final filteredEvents = _getFilteredEvents();
    final nextMonthDate = DateTime(_anchorDate.year, _anchorDate.month + 1, 1);

    final categories = [
      'Upcoming 30d',
      'Today',
      'All',
      _monthYearLabel(_anchorDate),
      _monthYearLabel(nextMonthDate),
      'Festival',
      'National',
      'Tax & Finance',
      'Tribute',
      'Health',
      'Special Day',
    ];

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final chipSelBg = isDark ? AppColors.sapphire : obsidian;
    final showSpotlight = !_isSearchOpen && _todayEvents.isNotEmpty;
    final screenWidth = MediaQuery.of(context).size.width;
    final gridCols = screenWidth >= 1000
        ? 4
        : screenWidth >= 680
            ? 3
            : 2;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: obsidian,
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
                style: const TextStyle(color: Colors.white, fontSize: 15),
                decoration: const InputDecoration(
                  hintText: 'Search festivals, tax days, தமிழ் / English...',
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
                      fontSize: 17.5,
                    ),
                  ),
                  Text(
                    'Executive Bilingual Posters & 365-Day Calendar',
                    style: TextStyle(color: Colors.white70, fontSize: 10.5),
                  ),
                ],
              ),
        actions: [
          IconButton(
            tooltip: 'Open Full Studio',
            icon: const Icon(Icons.auto_fix_high_rounded, size: 21),
            onPressed: () => _openStudio(date: _anchorDate),
          ),
          IconButton(
            tooltip: 'Client Birthday Poster',
            icon: const Icon(Icons.cake_rounded, color: warmGold, size: 21),
            onPressed: () => _openStudio(occasion: GreetingOccasion.birthday),
          ),
          IconButton(
            tooltip: 'Select Calendar Date',
            icon: const Icon(Icons.calendar_month_rounded, size: 21),
            onPressed: _pickCalendarDate,
          ),
          IconButton(
            tooltip: 'Search Posters',
            icon: Icon(
              _isSearchOpen ? Icons.close_rounded : Icons.search_rounded,
              size: 21,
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
      body: CustomScrollView(
        slivers: [
          // Filter & Language Bar
          SliverToBoxAdapter(
            child: Container(
              color: theme.cardColor,
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Language:',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: onSurface,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            _langChip('English', GreetingLanguage.english),
                            _langChip('தமிழ்', GreetingLanguage.tamil),
                            _langChip('Both', GreetingLanguage.bilingual),
                          ],
                        ),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => _openStudio(date: _anchorDate),
                        icon: const Icon(Icons.tune_rounded, size: 15, color: obsidian),
                        label: const Text(
                          'Studio',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: obsidian,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: categories.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (context, index) {
                        final cat = categories[index];
                        final isSelected = _selectedCategory == cat;
                        return ChoiceChip(
                          label: Text(
                            cat,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: isSelected ? Colors.white : onSurface,
                            ),
                          ),
                          selected: isSelected,
                          selectedColor: chipSelBg,
                          backgroundColor: theme.scaffoldBackgroundColor,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          side: BorderSide(
                            color: isSelected ? chipSelBg : theme.dividerColor,
                          ),
                          onSelected: (selected) {
                            if (selected) setState(() => _selectedCategory = cat);
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Client Birthday Radar & Executive Templates
          if (!_isSearchOpen)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_upcomingBirthdays.isNotEmpty) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: AppColors.amberSoft,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.amberBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.cake_outlined, size: 16, color: AppColors.amber),
                                const SizedBox(width: 6),
                                Text(
                                  'Client Birthdays (Next 30 Days)',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: onSurface,
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  '${_upcomingBirthdays.length} Found',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppColors.amber,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: _upcomingBirthdays.take(6).map((m) {
                                final name = (m.customer['name'] ?? 'Client').toString();
                                final badge = m.isToday
                                    ? 'TODAY'
                                    : '${_monthNames[m.nextBirthday.month - 1]} ${m.nextBirthday.day}';
                                return ActionChip(
                                  label: Text(
                                    '$name • $badge',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: obsidian,
                                    ),
                                  ),
                                  backgroundColor: slateBg,
                                  side: const BorderSide(color: slateBorder),
                                  onPressed: () => _openStudio(
                                    occasion: GreetingOccasion.birthday,
                                    customer: m.customer,
                                  ),
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],

                    // Quick Client Care & Tax Advisory Templates
                    SizedBox(
                      height: 44,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: GreetingPresets.clientCareTemplates.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, idx) {
                          final tpl = GreetingPresets.clientCareTemplates[idx];
                          final copy = GreetingPresets.localizedCopy(tpl, _language);
                          return OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              backgroundColor: theme.cardColor,
                              foregroundColor: onSurface,
                              side: BorderSide(color: theme.dividerColor),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: Icon(tpl.icon, size: 15),
                            label: Text(
                              copy.title.split('\n').first,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            onPressed: () => _showQuickPosterPreview(_anchorDate, tpl),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Today's Spotlight Hero Strip
          if (showSpotlight)
            SliverToBoxAdapter(
              child: Container(
                margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [obsidian, charcoal],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFF334155)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.auto_awesome_rounded, size: 14, color: warmGold),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'SPOTLIGHT • ${_monthNames[_anchorDate.month - 1].toUpperCase()} ${_anchorDate.day}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: warmGold,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        InkWell(
                          onTap: () => _openStudio(date: _anchorDate),
                          child: const Text(
                            'Open Studio →',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 82,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _todayEvents.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 10),
                        itemBuilder: (_, i) {
                          final evt = _todayEvents[i];
                          final copy = GreetingPresets.localizedCopy(evt, _language);
                          return InkWell(
                            onTap: () => _showQuickPosterPreview(_anchorDate, evt),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              width: 250,
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.16),
                                ),
                              ),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.asset(
                                      evt.backgroundAsset,
                                      width: 54,
                                      height: 54,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => Container(
                                        width: 54,
                                        height: 54,
                                        color: charcoal,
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
                                            color: warmGold,
                                            fontSize: 8.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          copy.title.replaceAll('\n', ' • '),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const Text(
                                          'Tap for preview & bilingual share',
                                          style: TextStyle(
                                            color: Colors.white70,
                                            fontSize: 9.5,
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
            ),

          // Count Bar
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${filteredEvents.length} Observances & Posters',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: obsidian,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'Tap to preview',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: slateText,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Clean Multi-Column Grid
          if (filteredEvents.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.event_busy_rounded, size: 46, color: Colors.grey.shade400),
                    const SizedBox(height: 10),
                    Text(
                      _searchQuery.isNotEmpty
                          ? 'No observances found for "$_searchQuery"'
                          : 'No observances in $_selectedCategory',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: muted,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: gridCols,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  childAspectRatio: 0.78,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final entry = filteredEvents[index];
                    final mmdd = entry.key;
                    final evt = entry.value;
                    final dateStr = _formatMonthDay(mmdd);
                    final dateObj = _parseDateObj(mmdd);
                    final copy = GreetingPresets.localizedCopy(evt, _language);

                    return InkWell(
                      onTap: () => _showQuickPosterPreview(dateObj, evt),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        decoration: BoxDecoration(
                          color: theme.cardColor,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: theme.dividerColor),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.05),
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
                                    child: SizedBox.expand(
                                      child: Image.asset(
                                        evt.backgroundAsset,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => Container(
                                          color: charcoal,
                                          child: Icon(evt.icon, color: Colors.white70),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: 8,
                                    left: 8,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: obsidian.withValues(alpha: 0.88),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        dateStr,
                                        style: const TextStyle(
                                          color: Colors.white,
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
                              padding: const EdgeInsets.fromLTRB(9, 8, 9, 9),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    evt.category.toUpperCase(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w800,
                                      color: muted,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    copy.title.replaceAll('\n', ' • '),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: onSurface,
                                      height: 1.2,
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
                  childCount: filteredEvents.length,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _langChip(String label, GreetingLanguage lang) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final selBg = isDark ? AppColors.sapphire : obsidian;
    final selected = _language == lang;
    return GestureDetector(
      onTap: () => setState(() => _language = lang),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? selBg : theme.scaffoldBackgroundColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: selected ? selBg : theme.dividerColor),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : onSurface,
          ),
        ),
      ),
    );
  }
}

class _QuickBrandedPosterSheet extends StatefulWidget {
  final DailyEventPoster evt;
  final DateTime dateObj;
  final GreetingLanguage initialLanguage;
  final Map<String, dynamic>? initialCustomer;

  const _QuickBrandedPosterSheet({
    required this.evt,
    required this.dateObj,
    required this.initialLanguage,
    this.initialCustomer,
  });

  @override
  State<_QuickBrandedPosterSheet> createState() =>
      _QuickBrandedPosterSheetState();
}

class _QuickBrandedPosterSheetState extends State<_QuickBrandedPosterSheet> {
  static const Color obsidian = Color(0xFF0F172A);

  final GlobalKey _cardKey = GlobalKey();
  late GreetingLanguage _language;
  PosterFrameStyle _frameStyle = PosterFrameStyle.festivalPostApp;
  PosterLayoutMode _layoutMode = PosterLayoutMode.splitEditorial;
  BusinessBrandProfile _brandProfile = const BusinessBrandProfile();
  bool _isExporting = false;

  @override
  void initState() {
    super.initState();
    _language = widget.initialLanguage;
    BusinessBrandProfile.loadFromPreferences().then((p) {
      if (mounted) setState(() => _brandProfile = p);
    });
  }

  Future<Uint8List?> _capturePng() async {
    try {
      final boundary =
          _cardKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return null;
      final img = await boundary.toImage(pixelRatio: 3.0);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  String _caption(LocalizedPosterCopy copy) {
    final isBday = widget.evt.id == DailyCalendarEvents.birthdayPoster.id ||
        widget.evt.id == 'birthday_poster';
    return GreetingPresets.formatWhatsAppCaption(
      event: widget.evt,
      date: widget.dateObj,
      title: copy.title,
      message: copy.message,
      recipientName: widget.initialCustomer?['name']?.toString() ?? '',
      showDateBadge: !isBday,
      showRecipientBanner: widget.initialCustomer != null || isBday,
      profile: _brandProfile,
      language: _language,
    );
  }

  Future<void> _sharePoster() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);
    try {
      final bytes = await _capturePng();
      if (bytes == null) throw Exception('Poster render failed');
      final name =
          'PS_TAX_${widget.evt.id}_${widget.dateObj.day}_${widget.dateObj.month}.png';
      final copy = GreetingPresets.localizedCopy(widget.evt, _language);

      try {
        late final ShareResult result;
        if (kIsWeb) {
          result = await AppLockGate.runWithoutLock(
            () => SharePlus.instance.share(
              ShareParams(
                text: _caption(copy),
                subject: copy.title.replaceAll('\n', ' '),
                files: [XFile.fromData(bytes, name: name, mimeType: 'image/png')],
                fileNameOverrides: [name],
              ),
            ),
          );
        } else {
          final dir = await getTemporaryDirectory();
          final file = File('${dir.path}${Platform.pathSeparator}$name');
          await file.writeAsBytes(bytes, flush: true);

          result = await AppLockGate.runWithoutLock(
            () => SharePlus.instance.share(
              ShareParams(
                text: _caption(copy),
                subject: copy.title.replaceAll('\n', ' '),
                files: [XFile(file.path, name: name, mimeType: 'image/png')],
                fileNameOverrides: [name],
              ),
            ),
          );
        }
        if (result.status == ShareResultStatus.unavailable &&
            !kIsWeb &&
            !Platform.isWindows &&
            mounted) {
          setState(() => _isExporting = false);
          await _savePng();
        }
      } on UnimplementedError {
        if (mounted) {
          setState(() => _isExporting = false);
          await _savePng();
        }
      } on MissingPluginException {
        if (mounted) {
          setState(() => _isExporting = false);
          await _savePng();
        }
      } on PlatformException {
        if (mounted) {
          setState(() => _isExporting = false);
          await _savePng();
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Share failed: $e'),
            backgroundColor: const Color(0xFFB91C1C),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _savePng() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);
    try {
      final bytes = await _capturePng();
      if (bytes == null) throw Exception('Poster render failed');
      final saved = await AppLockGate.runWithoutLock(
        () => FilePicker.saveFile(
          dialogTitle: 'Save HD Greeting Poster',
          fileName: 'PS_TAX_${widget.evt.id}.png',
          type: FileType.custom,
          allowedExtensions: const ['png'],
          bytes: bytes,
        ),
      );
      if (saved != null || kIsWeb) {
        if (!kIsWeb &&
            saved != null &&
            (saved.scheme == 'file' || saved.scheme.isEmpty)) {
          final file = File(saved.toFilePath());
          await file.writeAsBytes(bytes, flush: true);
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('3x HD Poster saved cleanly!'),
            backgroundColor: obsidian,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Save failed: $e'),
            backgroundColor: const Color(0xFFB91C1C),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final accent = isDark ? AppColors.sapphireBright : obsidian;
    final btnBg = isDark ? AppColors.sapphire : obsidian;
    final copy = GreetingPresets.localizedCopy(widget.evt, _language);
    return Container(
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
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
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.dividerColor,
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
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: muted,
                        ),
                      ),
                      Text(
                        copy.title.replaceAll('\n', ' • '),
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, color: onSurface),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Center(
              child: LayoutBuilder(
                builder: (_, c) {
                  final canvas = RepaintBoundary(
                    key: _cardKey,
                    child: GreetingPosterCanvas(
                      event: widget.evt,
                      selectedDate: widget.dateObj,
                      title: copy.title,
                      subtitle: copy.subtitle,
                      message: copy.message,
                      recipientName:
                          widget.initialCustomer?['name']?.toString() ?? '',
                      brandProfile: _brandProfile,
                      frameStyle: _frameStyle,
                      layoutMode: _layoutMode,
                      showDateBadge: widget.evt.id != DailyCalendarEvents.birthdayPoster.id &&
                          widget.evt.id != 'birthday_poster',
                      isBirthdayMode: widget.evt.id == DailyCalendarEvents.birthdayPoster.id ||
                          widget.evt.id == 'birthday_poster',
                      showRecipientBanner: widget.initialCustomer != null ||
                          widget.evt.id == DailyCalendarEvents.birthdayPoster.id ||
                          widget.evt.id == 'birthday_poster',
                      width: 330,
                      language: _language,
                    ),
                  );
                  return c.maxWidth < 330
                      ? FittedBox(fit: BoxFit.scaleDown, child: canvas)
                      : canvas;
                },
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                _chip(
                  'EN',
                  _language == GreetingLanguage.english,
                  () => setState(() => _language = GreetingLanguage.english),
                ),
                _chip(
                  'தமிழ்',
                  _language == GreetingLanguage.tamil,
                  () => setState(() => _language = GreetingLanguage.tamil),
                ),
                _chip(
                  'Both',
                  _language == GreetingLanguage.bilingual,
                  () => setState(() => _language = GreetingLanguage.bilingual),
                ),
                _chip(
                  'Split',
                  _layoutMode == PosterLayoutMode.splitEditorial,
                  () => setState(() => _layoutMode = PosterLayoutMode.splitEditorial),
                ),
                _chip(
                  'Canva',
                  _layoutMode == PosterLayoutMode.canvaShowcase,
                  () => setState(() => _layoutMode = PosterLayoutMode.canvaShowcase),
                ),
                _chip(
                  'Full',
                  _layoutMode == PosterLayoutMode.fullBleedOverlay,
                  () => setState(() => _layoutMode = PosterLayoutMode.fullBleedOverlay),
                ),
                _chip(
                  'Obsidian',
                  _frameStyle == PosterFrameStyle.festivalPostApp,
                  () => setState(() => _frameStyle = PosterFrameStyle.festivalPostApp),
                ),
                _chip(
                  'Pearl',
                  _frameStyle == PosterFrameStyle.modernMinimalist,
                  () => setState(() => _frameStyle = PosterFrameStyle.modernMinimalist),
                ),
                _chip(
                  'Gold',
                  _frameStyle == PosterFrameStyle.royalGold,
                  () => setState(() => _frameStyle = PosterFrameStyle.royalGold),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 46,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: btnBg,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.share_rounded, size: 18),
                      label: Text(_isExporting ? 'Preparing...' : 'Share Poster'),
                      onPressed: _isExporting ? null : _sharePoster,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 46,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: accent,
                        side: BorderSide(color: accent),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text('Save PNG'),
                      onPressed: _isExporting ? null : _savePng,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: _caption(copy)));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Greeting caption copied!'),
                          backgroundColor: obsidian,
                        ),
                      );
                    },
                    icon: Icon(Icons.copy_rounded, size: 16, color: accent),
                    label: Text(
                      'Copy Text',
                      style: TextStyle(color: accent, fontWeight: FontWeight.w700),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: theme.dividerColor),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(context, <String, dynamic>{
                        'date': widget.dateObj,
                        'event': widget.evt,
                        'language': _language,
                      });
                    },
                    icon: Icon(Icons.auto_fix_high_rounded, size: 16, color: accent),
                    label: Text(
                      'Customize in Full Studio',
                      style: TextStyle(color: accent, fontWeight: FontWeight.w700),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: accent),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final selBg = isDark ? AppColors.sapphire : obsidian;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: selected ? Colors.white : onSurface,
        ),
      ),
      selected: selected,
      selectedColor: selBg,
      backgroundColor: theme.scaffoldBackgroundColor,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      side: BorderSide(color: selected ? selBg : theme.dividerColor),
      onSelected: (_) => onTap(),
    );
  }
}
