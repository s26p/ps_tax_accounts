import 'dart:io';
import 'dart:ui' as ui;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' as pw_pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/daily_calendar_events.dart';
import '../data/greeting_presets.dart';
import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../services/payment_reminder_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_lock_gate.dart';
import '../widgets/greeting_poster_canvas.dart';
import 'festivals_screen.dart';

export '../data/greeting_presets.dart';

class GreetingStudioScreen extends StatefulWidget {
  final Map<String, dynamic>? initialCustomer;
  final GreetingOccasion? initialOccasion;
  final DateTime? initialDate;
  final String? initialEventId;
  final GreetingLanguage? initialLanguage;

  const GreetingStudioScreen({
    super.key,
    this.initialCustomer,
    this.initialOccasion,
    this.initialDate,
    this.initialEventId,
    this.initialLanguage,
  });

  @override
  State<GreetingStudioScreen> createState() => _GreetingStudioScreenState();
}

class _GreetingStudioScreenState extends State<GreetingStudioScreen> {
  static const Color obsidian = Color(0xFF0F172A);
  static const Color charcoal = Color(0xFF1E293B);
  static const Color slateBorder = Color(0xFFE2E8F0);
  static const Color slateText = Color(0xFF475569);
  static const Color warmGold = Color(0xFFF5C84C);

  final GlobalKey _cardKey = GlobalKey();

  List<Map<String, dynamic>> _customers = [];
  List<CustomerBirthdayMatch> _upcomingBirthdays = [];
  Map<String, dynamic>? _selectedCustomer;
  String _customerSearch = '';

  late DateTime _selectedDate;
  late List<DailyEventPoster> _eventsForDate;
  late DailyEventPoster _currentEvent;
  late List<Map<String, dynamic>> _upcomingSpecialDays;
  bool _isBirthdayMode = false;

  late GreetingLanguage _language;
  PosterLayoutMode _layoutMode = PosterLayoutMode.splitEditorial;
  PosterFrameStyle _frameStyle = PosterFrameStyle.festivalPostApp;
  PosterAspectMode _aspectMode = PosterAspectMode.square1x1;

  String _activeCategoryFilter = 'Today';
  String _artworkCategoryFilter = 'All';
  String _selectedArtworkOverride = '';
  Uint8List? _customBackgroundBytes;

  bool _showTextOverlay = true;
  bool _showDateBadge = true;
  bool _showRecipientBanner = true;
  bool _showCompanyLogo = true;
  bool _showPhone = true;
  bool _showEmail = true;
  bool _showAddress = true;
  bool _showWebsite = false;
  bool _isExporting = false;
  double _posterFontScale = 1.0;
  Color? _accentColorOverride;

  int _activeEditorTab = 0; // 0: Client & Language, 1: Design & Art, 2: Edit Copy, 3: Brand

  BusinessBrandProfile _brandProfile = const BusinessBrandProfile();

  late TextEditingController _titleController;
  late TextEditingController _subtitleController;
  late TextEditingController _recipientNameController;
  late TextEditingController _customMessageController;
  late TextEditingController _customerSearchController;
  late TextEditingController _websiteController;

  @override
  void initState() {
    super.initState();
    _selectedCustomer = widget.initialCustomer;
    _selectedDate = widget.initialDate ?? DateTime.now();
    _language = widget.initialLanguage ?? GreetingLanguage.english;

    if (widget.initialOccasion == GreetingOccasion.birthday ||
        widget.initialEventId == DailyCalendarEvents.birthdayPoster.id ||
        widget.initialEventId == 'birthday_poster') {
      _isBirthdayMode = true;
      _activeCategoryFilter = 'Templates';
      _eventsForDate = DailyCalendarEvents.getEventsForDate(_selectedDate);
      _currentEvent = DailyCalendarEvents.birthdayPoster;
    } else if (widget.initialOccasion != null) {
      _selectedDate = _dateForOccasion(widget.initialOccasion!);
      _eventsForDate = DailyCalendarEvents.getEventsForDate(_selectedDate);
      _currentEvent = _eventsForDate.first;
    } else {
      _eventsForDate = DailyCalendarEvents.getEventsForDate(_selectedDate);
      if (widget.initialEventId != null) {
        final match = _eventsForDate.where((e) => e.id == widget.initialEventId);
        if (match.isNotEmpty) {
          _currentEvent = match.first;
        } else {
          final tmplMatch = GreetingPresets.clientCareTemplates
              .where((e) => e.id == widget.initialEventId);
          _currentEvent =
              tmplMatch.isNotEmpty ? tmplMatch.first : _eventsForDate.first;
        }
      } else {
        _currentEvent = _eventsForDate.first;
      }
    }

    _upcomingSpecialDays =
        DailyCalendarEvents.getUpcomingSpecialDates(DateTime.now(), count: 24);
    _showRecipientBanner = _selectedCustomer != null || _isBirthdayMode;

    final copy = GreetingPresets.localizedCopy(_currentEvent, _language);
    _recipientNameController =
        TextEditingController(text: _formatCustomerLabel(_selectedCustomer));
    _titleController = TextEditingController(text: copy.title);
    _subtitleController = TextEditingController(text: copy.subtitle);
    _customMessageController = TextEditingController(text: copy.message);
    _customerSearchController = TextEditingController();
    _websiteController = TextEditingController();

    _loadInitialData();
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted && !_isExporting) {
      _loadInitialData();
    }
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    _titleController.dispose();
    _subtitleController.dispose();
    _recipientNameController.dispose();
    _customMessageController.dispose();
    _customerSearchController.dispose();
    _websiteController.dispose();
    super.dispose();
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

  Future<void> _loadInitialData() async {
    try {
      final profile = await BusinessBrandProfile.loadFromPreferences();
      final customers = await DatabaseHelper.instance.getCustomers();
      final birthdays = GreetingPresets.findUpcomingBirthdays(
        customers,
        DateTime.now(),
        withinDays: 45,
      );

      if (!mounted) return;
      _websiteController.text = profile.website;
      setState(() {
        _brandProfile = profile;
        _customers = customers;
        _upcomingBirthdays = birthdays;
      });
    } catch (_) {
      // Safe fallback when running headless tests without SQLite database
      try {
        final profile = await BusinessBrandProfile.loadFromPreferences();
        if (!mounted) return;
        _websiteController.text = profile.website;
        setState(() => _brandProfile = profile);
      } catch (_) {}
    }
  }

  String _formatCustomerLabel(Map<String, dynamic>? cust) {
    if (cust == null) return 'Valued Clients & Friends';
    final name = (cust['name'] ?? cust['customer_name'] ?? '').toString().trim();
    final biz = (cust['business_name'] ?? '').toString().trim();
    if (name.isNotEmpty && biz.isNotEmpty) return '$name ($biz)';
    return name.isNotEmpty ? name : (biz.isNotEmpty ? biz : 'Valued Client');
  }

  void _syncLocalizedControllers(DailyEventPoster evt) {
    final copy = GreetingPresets.localizedCopy(evt, _language);
    _titleController.text = copy.title;
    _subtitleController.text = copy.subtitle;
    _customMessageController.text = copy.message;
  }

  void _applyLanguage(GreetingLanguage lang) {
    setState(() {
      _language = lang;
      _syncLocalizedControllers(_currentEvent);
    });
  }

  void _applyDate(DateTime newDate, {DailyEventPoster? specificEvent}) {
    final events = DailyCalendarEvents.getEventsForDate(newDate);
    var chosen = events.first;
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
      _syncLocalizedControllers(chosen);
    });
  }

  bool _isBirthdayEvent(DailyEventPoster evt) =>
      evt.id == DailyCalendarEvents.birthdayPoster.id ||
      evt.id == 'birthday_poster';

  DateTime _safeMonthDay(int year, int month, int day) {
    final m = month.clamp(1, 12);
    final maxDay = DateTime(year, m + 1, 0).day;
    return DateTime(year, m, day.clamp(1, maxDay));
  }

  void _selectEventPoster(DailyEventPoster evt, {bool isBirthday = false}) {
    setState(() {
      _isBirthdayMode = isBirthday || _isBirthdayEvent(evt);
      if (_isBirthdayMode) {
        _showRecipientBanner = true;
      }
      _currentEvent = evt;
      _selectedArtworkOverride = '';
      _customBackgroundBytes = null;
      _syncLocalizedControllers(evt);
    });
  }

  void _selectCustomer(Map<String, dynamic>? cust, {bool birthdayWish = false}) {
    setState(() {
      _selectedCustomer = cust;
      if (cust != null) {
        _showRecipientBanner = true;
        _recipientNameController.text = _formatCustomerLabel(cust);
      } else {
        _showRecipientBanner = birthdayWish;
        _recipientNameController.text = 'Valued Clients & Friends';
      }
      if (birthdayWish) {
        _isBirthdayMode = true;
        _currentEvent = DailyCalendarEvents.birthdayPoster;
        _selectedArtworkOverride = '';
        _customBackgroundBytes = null;
        _syncLocalizedControllers(_currentEvent);
      }
    });
  }

  List<Map<String, dynamic>> _getActiveCarouselItems() {
    if (_activeCategoryFilter == 'Templates') {
      return GreetingPresets.clientCareTemplates
          .map((e) => {'date': _selectedDate, 'event': e})
          .toList();
    }
    if (_activeCategoryFilter == 'Today') {
      return _eventsForDate
          .map((e) => {'date': _selectedDate, 'event': e})
          .toList();
    }
    if (_activeCategoryFilter == 'Upcoming') {
      return _upcomingSpecialDays;
    }

    final now = DateTime.now();
    final anchorDay = DateTime(now.year, now.month, now.day);
    final all = DailyCalendarEvents.getAllAnnualSpecialDays(
      year: now.year,
      fromDate: anchorDay,
    );
    final filtered = <Map<String, dynamic>>[];
    for (final entry in all) {
      final evt = entry.value;
      final matches = switch (_activeCategoryFilter) {
        'Festivals' => evt.category == 'Festival',
        'National' => evt.category == 'National',
        'Tax & Finance' => evt.category == 'Tax & Finance',
        'Health' => evt.category == 'Health' || evt.category == 'Awareness',
        _ => false,
      };
      if (!matches) continue;

      final parts = entry.key.split('-');
      final m = parts.length >= 2 ? (int.tryParse(parts[0]) ?? 1) : 1;
      final d = parts.length >= 2 ? (int.tryParse(parts[1]) ?? 1) : 1;
      var yr = now.year;
      final candidate = _safeMonthDay(yr, m, d);
      if (candidate.isBefore(anchorDay)) yr += 1;
      filtered.add({'date': _safeMonthDay(yr, m, d), 'event': evt});
    }
    return filtered.isNotEmpty
        ? filtered
        : _eventsForDate.map((e) => {'date': _selectedDate, 'event': e}).toList();
  }

  Future<void> _pickAnyCalendarDate() async {
    final safeInitial = _selectedDate.isBefore(DateTime(2024, 1, 1))
        ? DateTime(2024, 1, 1)
        : (_selectedDate.isAfter(DateTime(2030, 12, 31))
            ? DateTime(2030, 12, 31)
            : _selectedDate);
    final picked = await showDatePicker(
      context: context,
      initialDate: safeInitial,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime(2030, 12, 31),
      helpText: 'Select Date (365-Day Observances)',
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
      setState(() => _activeCategoryFilter = 'Today');
      _applyDate(picked);
    }
  }

  Future<void> _pickCustomBackgroundPhoto() async {
    try {
      final picked = await AppLockGate.runWithoutLock(
        () => FilePicker.pickFile(type: FileType.image),
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _customBackgroundBytes = bytes;
        _selectedArtworkOverride = '__custom__';
      });
    } catch (e) {
      _showToast('Could not load image: $e', isError: true);
    }
  }

  Future<void> _openFestivalsExplorer() async {
    final selection = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => FestivalsScreen(
          initialCustomer: _selectedCustomer,
          initialDate: _selectedDate,
          initialLanguage: _language,
          selectMode: true,
        ),
      ),
    );
    if (selection != null && mounted) {
      final dt = selection['date'] as DateTime? ?? _selectedDate;
      final evt = selection['event'] as DailyEventPoster?;
      final occ = selection['occasion'] as GreetingOccasion?;
      final cust = selection['customer'] as Map<String, dynamic>?;
      final lang = selection['language'] as GreetingLanguage?;
      if (lang != null) _language = lang;
      if (cust != null) {
        _selectCustomer(cust, birthdayWish: occ == GreetingOccasion.birthday);
        if (evt != null && occ != GreetingOccasion.birthday) {
          _applyDate(dt, specificEvent: evt);
        } else if (lang != null && occ != GreetingOccasion.birthday) {
          _applyLanguage(lang);
        }
      } else if (occ == GreetingOccasion.birthday) {
        _selectEventPoster(DailyCalendarEvents.birthdayPoster, isBirthday: true);
      } else if (evt != null) {
        if (evt.id.startsWith('template_') || _isBirthdayEvent(evt)) {
          _selectEventPoster(evt, isBirthday: _isBirthdayEvent(evt));
        } else {
          _applyDate(dt, specificEvent: evt);
        }
      } else if (dt != _selectedDate) {
        _applyDate(dt);
      } else if (lang != null) {
        _applyLanguage(lang);
      }
    }
  }

  Future<Uint8List?> _capturePosterPng() async {
    try {
      final boundary =
          _cardKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return null;
      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      return byteData?.buffer.asUint8List();
    } catch (e) {
      debugPrint('Poster capture error: $e');
      return null;
    }
  }

  String _makePosterFileName({String ext = 'png'}) {
    final tag =
        '${_selectedDate.day.toString().padLeft(2, '0')}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.year}';
    final cleanId = _currentEvent.id.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '');
    return 'PS_TAX_GREETING_${tag}_$cleanId.$ext';
  }

  String _buildCurrentCaption() {
    return GreetingPresets.formatWhatsAppCaption(
      event: _currentEvent,
      date: _selectedDate,
      title: _titleController.text,
      message: _customMessageController.text,
      recipientName: _recipientNameController.text,
      showDateBadge: _showDateBadge && !_isBirthdayMode,
      showRecipientBanner: _showRecipientBanner,
      profile: _brandProfile,
      language: _language,
    );
  }

  Future<void> _copyCaptionToClipboard() async {
    final caption = _buildCurrentCaption();
    await Clipboard.setData(ClipboardData(text: caption));
    if (!mounted) return;
    _showToast('Greeting caption copied! Paste directly in WhatsApp.');
  }

  Future<void> _shareGreeting({bool directWhatsApp = false}) async {
    if (_isExporting) return;
    setState(() => _isExporting = true);
    try {
      final bytes = await _capturePosterPng();
      if (bytes == null) throw Exception('Could not render HD poster');

      final fileName = _makePosterFileName();
      final caption = _buildCurrentCaption();
      final recipientPhone = _selectedCustomer?['mobile']?.toString().trim() ?? '';

      if (directWhatsApp && recipientPhone.isNotEmpty) {
        final cleanPhone = PaymentReminderService.formatPhoneForWhatsApp(recipientPhone);
        if (cleanPhone.isNotEmpty) {
          final waUri = Uri.parse(
            'https://wa.me/$cleanPhone?text=${Uri.encodeComponent(caption)}',
          );
          final launched = await AppLockGate.runWithoutLock(() async {
            if (await canLaunchUrl(waUri)) {
              await Clipboard.setData(ClipboardData(text: caption));
              return await launchUrl(waUri, mode: LaunchMode.externalApplication);
            }
            return false;
          });
          if (launched) {
            if (mounted) {
              _showToast('Opened WhatsApp chat! Use Share Poster to attach PNG.');
            }
            return;
          }
        }
      }

      try {
        late final ShareResult result;
        if (kIsWeb) {
          result = await AppLockGate.runWithoutLock(
            () => SharePlus.instance.share(
              ShareParams(
                text: caption,
                subject: _titleController.text.replaceAll('\n', ' '),
                files: [
                  XFile.fromData(
                    bytes,
                    name: fileName,
                    mimeType: 'image/png',
                  ),
                ],
                fileNameOverrides: [fileName],
              ),
            ),
          );
        } else {
          final tempDir = await getTemporaryDirectory();
          final file =
              File('${tempDir.path}${Platform.pathSeparator}$fileName');
          await file.writeAsBytes(bytes, flush: true);

          result = await AppLockGate.runWithoutLock(
            () => SharePlus.instance.share(
              ShareParams(
                text: caption,
                subject: _titleController.text.replaceAll('\n', ' '),
                files: [XFile(file.path, name: fileName, mimeType: 'image/png')],
                fileNameOverrides: [fileName],
              ),
            ),
          );
        }
        if (result.status == ShareResultStatus.unavailable &&
            !kIsWeb &&
            !Platform.isWindows &&
            mounted) {
          setState(() => _isExporting = false);
          await _savePosterPng();
        }
      } on UnimplementedError {
        if (mounted) {
          setState(() => _isExporting = false);
          await _savePosterPng();
        }
      } on MissingPluginException {
        if (mounted) {
          setState(() => _isExporting = false);
          await _savePosterPng();
        }
      } on PlatformException {
        if (mounted) {
          setState(() => _isExporting = false);
          await _savePosterPng();
        }
      }
    } catch (e) {
      if (mounted) _showToast('Share failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _savePosterPng() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);
    try {
      final bytes = await _capturePosterPng();
      if (bytes == null) throw Exception('Could not render HD poster');

      final savedUri = await AppLockGate.runWithoutLock(
        () => FilePicker.saveFile(
          dialogTitle: 'Save 3x HD Greeting Poster',
          fileName: _makePosterFileName(),
          type: FileType.custom,
          allowedExtensions: const ['png'],
          bytes: bytes,
        ),
      );
      if (savedUri != null || kIsWeb) {
        if (!kIsWeb &&
            savedUri != null &&
            (savedUri.scheme == 'file' || savedUri.scheme.isEmpty)) {
          final file = File(savedUri.toFilePath());
          await file.writeAsBytes(bytes, flush: true);
        }
        if (!mounted) return;
        _showToast('3x HD Poster saved cleanly!');
      }
    } catch (e) {
      if (mounted) _showToast('Save failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _exportPosterPdf() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);
    try {
      final pngBytes = await _capturePosterPng();
      if (pngBytes == null) throw Exception('Could not render poster image');

      pw.Font regularFont;
      pw.Font boldFont;
      try {
        regularFont =
            pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'));
        boldFont =
            pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
      } catch (_) {
        regularFont = pw.Font.helvetica();
        boldFont = pw.Font.helveticaBold();
      }

      final doc = pw.Document(
        theme: pw.ThemeData.withFont(
          base: regularFont,
          bold: boldFont,
        ),
      );
      final pwImage = pw.MemoryImage(pngBytes);
      doc.addPage(
        pw.Page(
          pageFormat: pw_pdf.PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(32),
          build: (ctx) => pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.center,
            children: [
              pw.Container(
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(
                    color: pw_pdf.PdfColors.grey300,
                    width: 1,
                  ),
                ),
                child: pw.Image(pwImage, width: 420),
              ),
              pw.SizedBox(height: 16),
              pw.Text(
                _brandProfile.businessName,
                style: pw.TextStyle(
                  fontSize: 12,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              if (_brandProfile.displayDesignation.isNotEmpty)
                pw.Text(
                  _brandProfile.displayDesignation,
                  style: const pw.TextStyle(
                    fontSize: 9,
                    color: pw_pdf.PdfColors.grey700,
                  ),
                ),
            ],
          ),
        ),
      );

      final pdfBytes = await doc.save();
      await AppLockGate.runWithoutLock(
        () => Printing.layoutPdf(
          name: _makePosterFileName(ext: 'pdf'),
          onLayout: (_) async => pdfBytes,
        ),
      );
    } catch (e) {
      if (mounted) _showToast('PDF export failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  void _showToast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            msg,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
          ),
          backgroundColor: isError ? const Color(0xFFB91C1C) : obsidian,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      );
  }

  String _formatPosterDate(DateTime d) {
    const months = [
      'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
      'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
    ];
    return '${d.day.toString().padLeft(2, '0')} ${months[d.month - 1]} ${d.year}';
  }

  String _formatShortDate(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${d.day.toString().padLeft(2, '0')} ${months[d.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.of(context).size.width;
    final isWideDesktop = screenWidth >= 900;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: obsidian,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Greetings & Wishes Studio',
              style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
            ),
            Text(
              '${_brandProfile.businessName} • Executive & Bilingual Posters',
              style: const TextStyle(fontSize: 10.5, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '365-Day Calendar Explorer',
            icon: const Icon(Icons.grid_view_rounded),
            onPressed: _openFestivalsExplorer,
          ),
          IconButton(
            tooltip: 'Pick Date',
            icon: const Icon(Icons.calendar_month_rounded),
            onPressed: _pickAnyCalendarDate,
          ),
        ],
      ),
      body: isWideDesktop ? _buildDesktopWorkspace() : _buildMobileWorkspace(),
    );
  }

  // ===========================================================================
  // DESKTOP SPLIT WORKSPACE (>= 900px)
  // ===========================================================================
  Widget _buildDesktopWorkspace() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Left Stage: Poster Preview + Aspect/Layout Bar + Actions
        Expanded(
          flex: 5,
          child: Container(
            color: isDark
                ? theme.cardColor.withValues(alpha: 0.45)
                : const Color(0xFFF1F5F9),
            padding: const EdgeInsets.all(20),
            child: SingleChildScrollView(
              child: Column(
                children: [
                  _buildDateNavigatorHero(),
                  const SizedBox(height: 14),
                  _buildStageControlBar(),
                  const SizedBox(height: 14),
                  _buildPosterPreviewContainer(),
                  const SizedBox(height: 16),
                  _buildExportActionBar(),
                ],
              ),
            ),
          ),
        ),
        VerticalDivider(width: 1, color: theme.dividerColor),
        // Right Workbench: Occasions + Tabbed Inspector
        Expanded(
          flex: 6,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_upcomingBirthdays.isNotEmpty) ...[
                  _buildBirthdayRadarStrip(),
                  const SizedBox(height: 14),
                ],
                _buildCategoryFilterWrap(),
                const SizedBox(height: 12),
                _buildObservancesCarousel(),
                const SizedBox(height: 18),
                _buildTabbedEditorCard(),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // MOBILE WORKSPACE (< 900px)
  // Note: Category strip uses Wrap (non-scrolling) so Scrollable.at(1) stays
  // directly on the horizontal Observances carousel.
  // ===========================================================================
  Widget _buildMobileWorkspace() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildDateNavigatorHero(),
          const SizedBox(height: 12),
          if (_upcomingBirthdays.isNotEmpty) ...[
            _buildBirthdayRadarStrip(),
            const SizedBox(height: 12),
          ],
          _buildCategoryFilterWrap(),
          const SizedBox(height: 10),
          _buildObservancesCarousel(),
          const SizedBox(height: 16),
          _buildStageControlBar(),
          const SizedBox(height: 10),
          _buildPosterPreviewContainer(),
          const SizedBox(height: 14),
          _buildExportActionBar(),
          const SizedBox(height: 16),
          _buildTabbedEditorCard(),
        ],
      ),
    );
  }

  Widget _buildDateNavigatorHero() {
    return Container(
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
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Previous Day',
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.10),
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.chevron_left_rounded),
                onPressed: () =>
                    _applyDate(_selectedDate.subtract(const Duration(days: 1))),
              ),
              Expanded(
                child: InkWell(
                  onTap: _pickAnyCalendarDate,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.calendar_today_rounded,
                              size: 13.5,
                              color: warmGold,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _isBirthdayMode
                                  ? 'Birthday Special'
                                  : _formatPosterDate(_selectedDate),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${_eventsForDate.length} Observance${_eventsForDate.length > 1 ? 's' : ''} • Tap to jump date',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Next Day',
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.10),
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.chevron_right_rounded),
                onPressed: () =>
                    _applyDate(_selectedDate.add(const Duration(days: 1))),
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
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
                    padding: const EdgeInsets.symmetric(vertical: 7),
                  ),
                  icon: const Icon(Icons.today_rounded, size: 14),
                  label: const Text('Today', style: TextStyle(fontSize: 11.5)),
                  onPressed: () {
                    setState(() => _activeCategoryFilter = 'Today');
                    _applyDate(DateTime.now());
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
                    padding: const EdgeInsets.symmetric(vertical: 7),
                  ),
                  icon: const Icon(Icons.grid_view_rounded, size: 14),
                  label: const Text('365 Explorer', style: TextStyle(fontSize: 11.5)),
                  onPressed: _openFestivalsExplorer,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    backgroundColor: _isBirthdayMode
                        ? Colors.white.withValues(alpha: 0.16)
                        : Colors.transparent,
                    foregroundColor: warmGold,
                    side: const BorderSide(color: warmGold),
                    padding: const EdgeInsets.symmetric(vertical: 7),
                  ),
                  icon: const Icon(Icons.cake_rounded, size: 14),
                  label: const Text('Birthday', style: TextStyle(fontSize: 11.5)),
                  onPressed: () {
                    setState(() => _activeCategoryFilter = 'Templates');
                    _selectEventPoster(
                      DailyCalendarEvents.birthdayPoster,
                      isBirthday: true,
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBirthdayRadarStrip() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final selBg = isDark ? AppColors.sapphire : obsidian;
    return Container(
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
              Expanded(
                child: Text(
                  'Client Birthday Radar',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: onSurface,
                  ),
                ),
              ),
              Text(
                '${_upcomingBirthdays.length} upcoming',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppColors.amber,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: _upcomingBirthdays.take(6).map((match) {
              final cName = _formatCustomerLabel(match.customer);
              final dayTag = match.isToday
                  ? 'TODAY'
                  : match.daysUntil == 1
                      ? 'Tomorrow'
                      : _formatShortDate(match.nextBirthday);
              final isSelected = _isBirthdayMode &&
                  _selectedCustomer?['id'] == match.customer['id'];
              return ActionChip(
                avatar: Icon(
                  Icons.celebration_outlined,
                  size: 14,
                  color: isSelected ? Colors.white : onSurface,
                ),
                label: Text(
                  '$cName • $dayTag',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isSelected ? Colors.white : onSurface,
                  ),
                ),
                backgroundColor: isSelected ? selBg : theme.cardColor,
                side: BorderSide(color: isSelected ? selBg : theme.dividerColor),
                onPressed: () =>
                    _selectCustomer(match.customer, birthdayWish: true),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryFilterWrap() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final selBg = isDark ? AppColors.sapphire : obsidian;
    const categories = [
      ('Today', Icons.today_rounded, 'Today'),
      ('Templates', Icons.workspace_premium_rounded, 'Client & Tax'),
      ('Upcoming', Icons.auto_awesome_rounded, 'Upcoming'),
      ('Festivals', Icons.celebration_rounded, 'Festivals'),
      ('National', Icons.flag_rounded, 'National'),
      ('Tax & Finance', Icons.account_balance_rounded, 'Tax & Finance'),
      ('Health', Icons.favorite_border_rounded, 'Health'),
    ];

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: categories.map((entry) {
        final (id, icon, label) = entry;
        final isSelected = _activeCategoryFilter == id;
        return ChoiceChip(
          avatar: Icon(
            icon,
            size: 13.5,
            color: isSelected ? Colors.white : muted,
          ),
          label: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: isSelected ? Colors.white : onSurface,
            ),
          ),
          selected: isSelected,
          selectedColor: selBg,
          backgroundColor: theme.cardColor,
          showCheckmark: false,
          visualDensity: VisualDensity.compact,
          side: BorderSide(color: isSelected ? selBg : theme.dividerColor),
          onSelected: (selected) {
            if (!selected) return;
            setState(() {
              _activeCategoryFilter = id;
            });
            if (id == 'Templates') {
              _selectEventPoster(
                GreetingPresets.clientCareTemplates.first,
                isBirthday: true,
              );
            }
          },
        );
      }).toList(),
    );
  }

  Widget _buildObservancesCarousel() {
    final activeItems = _getActiveCarouselItems();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _activeCategoryFilter == 'Today'
                    ? 'Observances for ${_formatShortDate(_selectedDate)}'
                    : '$_activeCategoryFilter Collection',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: obsidian,
                ),
              ),
            ),
            Text(
              '${activeItems.length} Posters',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: slateText,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 120,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: activeItems.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (ctx, idx) {
              final item = activeItems[idx];
              final evt = item['event'] as DailyEventPoster;
              final itemDate = item['date'] as DateTime? ?? _selectedDate;
              final isSelected = _currentEvent.id == evt.id;
              final previewCopy = GreetingPresets.localizedCopy(evt, _language);

              return GestureDetector(
                onTap: () {
                  if (evt.id.startsWith('template_') || _isBirthdayEvent(evt)) {
                    _selectEventPoster(evt, isBirthday: _isBirthdayEvent(evt));
                  } else if (itemDate.year == _selectedDate.year &&
                      itemDate.month == _selectedDate.month &&
                      itemDate.day == _selectedDate.day) {
                    _selectEventPoster(evt);
                  } else {
                    _applyDate(itemDate, specificEvent: evt);
                  }
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 168,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isSelected ? obsidian : slateBorder,
                      width: isSelected ? 2.4 : 1.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: obsidian.withValues(alpha: isSelected ? 0.16 : 0.05),
                        blurRadius: isSelected ? 8 : 4,
                        offset: const Offset(0, 2),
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
                          errorBuilder: (_, _, _) => Container(color: charcoal),
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.black.withValues(alpha: 0.2),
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
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: obsidian.withValues(alpha: 0.85),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: Colors.white24,
                                        width: 0.7,
                                      ),
                                    ),
                                    child: Text(
                                      evt.category.toUpperCase(),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 8,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  if (isSelected)
                                    const CircleAvatar(
                                      radius: 9,
                                      backgroundColor: Colors.white,
                                      child: Icon(
                                        Icons.check_rounded,
                                        size: 12,
                                        color: obsidian,
                                      ),
                                    )
                                  else if (_activeCategoryFilter != 'Today')
                                    Text(
                                      _formatShortDate(itemDate),
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 9,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                ],
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    previewCopy.title.replaceAll('\n', ' • '),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.2,
                                      fontWeight: FontWeight.w800,
                                      height: 1.18,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    evt.subtitleEnglish,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: warmGold,
                                      fontSize: 8.8,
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
          ),
        ),
      ],
    );
  }

  Widget _buildStageControlBar() {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Text(
                  'Style:',
                  style: TextStyle(
                    fontSize: 11.2,
                    fontWeight: FontWeight.w800,
                    color: onSurface,
                  ),
                ),
                const SizedBox(width: 8),
                _segmentedPill(
                  label: 'Split',
                  selected: _layoutMode == PosterLayoutMode.splitEditorial,
                  expanded: false,
                  onTap: () => setState(
                    () => _layoutMode = PosterLayoutMode.splitEditorial,
                  ),
                ),
                const SizedBox(width: 6),
                _segmentedPill(
                  label: 'Canva Card',
                  selected: _layoutMode == PosterLayoutMode.canvaShowcase,
                  expanded: false,
                  onTap: () => setState(
                    () => _layoutMode = PosterLayoutMode.canvaShowcase,
                  ),
                ),
                const SizedBox(width: 6),
                _segmentedPill(
                  label: 'Full Bleed',
                  selected: _layoutMode == PosterLayoutMode.fullBleedOverlay,
                  expanded: false,
                  onTap: () => setState(
                    () => _layoutMode = PosterLayoutMode.fullBleedOverlay,
                  ),
                ),
                const SizedBox(width: 6),
                _segmentedPill(
                  label: 'Framed',
                  selected: _layoutMode == PosterLayoutMode.framedExecutive,
                  expanded: false,
                  onTap: () => setState(
                    () => _layoutMode = PosterLayoutMode.framedExecutive,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                'Format:',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: onSurface,
                ),
              ),
              const SizedBox(width: 8),
              _segmentedPill(
                label: '1:1 Square',
                selected: _aspectMode == PosterAspectMode.square1x1,
                onTap: () => setState(() => _aspectMode = PosterAspectMode.square1x1),
              ),
              const SizedBox(width: 6),
              _segmentedPill(
                label: '4:5 Post',
                selected: _aspectMode == PosterAspectMode.portrait4x5,
                onTap: () =>
                    setState(() => _aspectMode = PosterAspectMode.portrait4x5),
              ),
              const SizedBox(width: 6),
              _segmentedPill(
                label: '9:16 Story',
                selected: _aspectMode == PosterAspectMode.story9x16,
                onTap: () => setState(() => _aspectMode = PosterAspectMode.story9x16),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _segmentedPill({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    bool expanded = true,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final selBg = isDark ? AppColors.sapphire : obsidian;
    final pill = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: EdgeInsets.symmetric(
          vertical: 6,
          horizontal: expanded ? 6 : 12,
        ),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? selBg : theme.scaffoldBackgroundColor,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: selected ? selBg : theme.dividerColor),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10.8,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : onSurface,
          ),
        ),
      ),
    );
    return expanded ? Expanded(child: pill) : pill;
  }

  Widget _buildPosterPreviewContainer() {
    return Center(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final poster = RepaintBoundary(
            key: _cardKey,
            child: GreetingPosterCanvas(
              event: _currentEvent,
              selectedDate: _selectedDate,
              title: _titleController.text,
              subtitle: _subtitleController.text,
              message: _customMessageController.text,
              recipientName: _recipientNameController.text,
              brandProfile: _brandProfile,
              aspectMode: _aspectMode,
              layoutMode: _layoutMode,
              frameStyle: _frameStyle,
              artworkOverride: _selectedArtworkOverride,
              customBackgroundBytes: _customBackgroundBytes,
              isBirthdayMode: _isBirthdayMode,
              showTextOverlay: _showTextOverlay,
              showDateBadge: _showDateBadge,
              showRecipientBanner: _showRecipientBanner,
              showCompanyLogo: _showCompanyLogo,
              showPhone: _showPhone,
              showEmail: _showEmail,
              showAddress: _showAddress,
              showWebsite: _showWebsite,
              fontScale: _posterFontScale,
              language: _language,
              accentColorOverride: _accentColorOverride,
            ),
          );
          if (constraints.maxWidth < 360) {
            return FittedBox(fit: BoxFit.scaleDown, child: poster);
          }
          return poster;
        },
      ),
    );
  }

  Widget _buildExportActionBar() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final accent = isDark ? AppColors.sapphireBright : obsidian;
    final btnBg = isDark ? AppColors.sapphire : obsidian;
    final hasMobile = _selectedCustomer?['mobile'] != null &&
        _selectedCustomer!['mobile'].toString().trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              flex: 2,
              child: SizedBox(
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: btnBg,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: _isExporting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.share_rounded, size: 18),
                  label: Text(
                    _isExporting ? 'Preparing HD...' : 'Share Poster',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onPressed:
                      _isExporting ? null : () => _shareGreeting(directWhatsApp: false),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SizedBox(
                height: 48,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: accent,
                    backgroundColor: theme.cardColor,
                    side: BorderSide(color: accent, width: 1.2),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text(
                    'Save PNG',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                  onPressed: _isExporting ? null : _savePosterPng,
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
                style: OutlinedButton.styleFrom(
                  foregroundColor: onSurface,
                  backgroundColor: theme.cardColor,
                  side: BorderSide(color: theme.dividerColor),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Copy Caption',
                    maxLines: 1,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
                onPressed: _copyCaptionToClipboard,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: onSurface,
                  backgroundColor: theme.cardColor,
                  side: BorderSide(color: theme.dividerColor),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                label: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'PDF / Print',
                    maxLines: 1,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
                onPressed: _isExporting ? null : _exportPosterPdf,
              ),
            ),
            if (hasMobile) ...[
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: isDark
                        ? AppColors.emeraldBright
                        : const Color(0xFF047857),
                    backgroundColor: isDark
                        ? AppColors.emerald.withValues(alpha: 0.16)
                        : const Color(0xFFECFDF5),
                    side: const BorderSide(color: Color(0xFF10B981)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  icon: const Icon(Icons.chat_rounded, size: 16),
                  label: const Text(
                    'WhatsApp',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  onPressed: _isExporting
                      ? null
                      : () => _shareGreeting(directWhatsApp: true),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  // ===========================================================================
  // TABBED EDITOR WORKBENCH
  // ===========================================================================
  Widget _buildTabbedEditorCard() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final selBg = isDark ? AppColors.sapphire : obsidian;
    const tabs = [
      (0, Icons.translate_rounded, 'Client & தமிழ்'),
      (1, Icons.palette_outlined, 'Frame & Art'),
      (2, Icons.edit_note_rounded, 'Edit Text'),
      (3, Icons.business_center_outlined, 'Brand'),
    ];

    return Material(
      color: theme.cardColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: theme.dividerColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: tabs.map((tab) {
                final (index, icon, label) = tab;
                final selected = _activeEditorTab == index;
                return Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _activeEditorTab = index),
                    child: Container(
                      margin: EdgeInsets.only(right: index < 3 ? 6 : 0),
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                      decoration: BoxDecoration(
                        color: selected ? selBg : theme.scaffoldBackgroundColor,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: selected ? selBg : theme.dividerColor,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            icon,
                            size: 16,
                            color: selected ? Colors.white : muted,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: selected ? Colors.white : onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          Divider(height: 1, color: theme.dividerColor),
          Padding(
            padding: const EdgeInsets.all(14),
            child: switch (_activeEditorTab) {
              0 => _buildClientAndLanguageTab(),
              1 => _buildDesignAndArtworkTab(),
              2 => _buildEditCopyTab(),
              _ => _buildBrandIdentityTab(),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildClientAndLanguageTab() {
    final q = _customerSearch.trim().toLowerCase();
    final filteredCustomers = q.isEmpty
        ? _customers
        : _customers.where((c) {
            final name = (c['name'] ?? '').toString().toLowerCase();
            final biz = (c['business_name'] ?? '').toString().toLowerCase();
            final mob = (c['mobile'] ?? '').toString().toLowerCase();
            return name.contains(q) || biz.contains(q) || mob.contains(q);
          }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Poster Language Mode',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            _segmentedPill(
              label: 'English',
              selected: _language == GreetingLanguage.english,
              onTap: () => _applyLanguage(GreetingLanguage.english),
            ),
            const SizedBox(width: 8),
            _segmentedPill(
              label: 'தமிழ் (Tamil)',
              selected: _language == GreetingLanguage.tamil,
              onTap: () => _applyLanguage(GreetingLanguage.tamil),
            ),
            const SizedBox(width: 8),
            _segmentedPill(
              label: 'Both (EN + தமிழ்)',
              selected: _language == GreetingLanguage.bilingual,
              onTap: () => _applyLanguage(GreetingLanguage.bilingual),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'Recipient / Client Personalization',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _customerSearchController,
          decoration: InputDecoration(
            hintText: 'Search client by name, business, or mobile...',
            prefixIcon: const Icon(Icons.search_rounded, size: 19),
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
          onChanged: (v) => setState(() => _customerSearch = v),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<Map<String, dynamic>?>(
          key: ValueKey('${_selectedCustomer?['id'] ?? 'none'}_${filteredCustomers.length}'),
          initialValue: _selectedCustomer != null &&
                  filteredCustomers.any((c) => c['id'] == _selectedCustomer!['id'])
              ? filteredCustomers.firstWhere((c) => c['id'] == _selectedCustomer!['id'])
              : (_selectedCustomer == null ? null : null),
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Target Recipient',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
          items: [
            const DropdownMenuItem<Map<String, dynamic>?>(
              value: null,
              child: Text('General Broadcast / WhatsApp Status'),
            ),
            ...filteredCustomers.map((c) {
              return DropdownMenuItem<Map<String, dynamic>?>(
                value: c,
                child: Text(
                  _formatCustomerLabel(c),
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }),
          ],
          onChanged: (val) => _selectCustomer(val),
        ),
        const SizedBox(height: 10),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text(
            'Show Recipient Name Ribbon on Poster',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
          value: _showRecipientBanner,
          activeTrackColor: obsidian,
          onChanged: (v) => setState(() => _showRecipientBanner = v),
        ),
        if (_showRecipientBanner) ...[
          const SizedBox(height: 6),
          TextField(
            controller: _recipientNameController,
            decoration: InputDecoration(
              labelText: 'Custom Recipient Display Name',
              isDense: true,
              prefixIcon: const Icon(Icons.person_outline_rounded, size: 19),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ],
    );
  }

  Widget _buildDesignAndArtworkTab() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final selBg = isDark ? AppColors.sapphire : obsidian;
    final accent = isDark ? AppColors.sapphireBright : obsidian;
    const frames = [
      (PosterFrameStyle.festivalPostApp, 'Executive Obsidian', 'Deep Slate & Platinum', Color(0xFF0F172A)),
      (PosterFrameStyle.modernMinimalist, 'Platinum Pearl', 'Clean White Editorial', Color(0xFFF1F5F9)),
      (PosterFrameStyle.royalGold, 'Royal Gold', 'Ornate Gold Double Trim', Color(0xFFD97706)),
      (PosterFrameStyle.corporatePro, 'Corporate Slate', 'Charcoal MNC Banner', Color(0xFF1E293B)),
      (PosterFrameStyle.headerRibbon, 'Dual Header Bar', 'Top & Bottom Brand Strips', Color(0xFF334155)),
      (PosterFrameStyle.frostedGlass, 'Smoked Slate', 'Refined Frosted Strip', Color(0xFF475569)),
      (PosterFrameStyle.adBanaoWave, 'Crimson Wave', 'Festive Crimson & Slate', Color(0xFF991B1B)),
      (PosterFrameStyle.festiveMandala, 'Festive Arch', 'Warm Festive Celebration', Color(0xFF7C2D12)),
      (PosterFrameStyle.transparentWatermark, 'Certified Seal', 'Advisor Stamp Badge', Color(0xFF0F172A)),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Frame & Brand Styling',
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: onSurface),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 82,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: frames.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (ctx, i) {
              final (style, title, sub, swatch) = frames[i];
              final selected = _frameStyle == style;
              return GestureDetector(
                onTap: () => setState(() => _frameStyle = style),
                child: Container(
                  width: 142,
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: selected ? selBg : theme.scaffoldBackgroundColor,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: selected ? selBg : theme.dividerColor,
                      width: selected ? 2 : 1,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              color: swatch,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white54),
                            ),
                          ),
                          if (selected)
                            const Icon(Icons.check_circle, size: 15, color: warmGold),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: selected ? Colors.white : onSurface,
                        ),
                      ),
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 9.5,
                          color: selected ? Colors.white70 : muted,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Accent Highlight Color',
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: onSurface),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            (null, 'Auto'),
            (const Color(0xFFF5C84C), 'Royal Gold'),
            (const Color(0xFFEF4444), 'Festive Crimson'),
            (const Color(0xFF10B981), 'Emerald'),
            (const Color(0xFF38BDF8), 'Sky Sapphire'),
            (const Color(0xFFF97316), 'Saffron'),
            (const Color(0xFFE2E8F0), 'Platinum'),
          ].map((entry) {
            final (col, name) = entry;
            final isSel = _accentColorOverride?.toARGB32() == col?.toARGB32();
            return Tooltip(
              message: name,
              child: InkWell(
                onTap: () => setState(() => _accentColorOverride = col),
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: col ?? theme.scaffoldBackgroundColor,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSel ? accent : theme.dividerColor,
                      width: isSel ? 2.4 : 1.2,
                    ),
                  ),
                  child: col == null
                      ? Center(
                          child: Text(
                            'A',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                              color: isSel ? accent : muted,
                            ),
                          ),
                        )
                      : (isSel
                          ? const Icon(Icons.check_rounded,
                              size: 16, color: Colors.white)
                          : null),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Poster Artwork Theme',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: onSurface),
            ),
            TextButton.icon(
              onPressed: _pickCustomBackgroundPhoto,
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 16),
              label: const Text('Custom Photo', style: TextStyle(fontSize: 11.5)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final cat in const [
                'All',
                'Festivals',
                'National',
                'Tax & Biz',
                'Nature & Sci',
                'Health & Peace',
                'Tributes',
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(
                      cat,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: _artworkCategoryFilter == cat
                            ? Colors.white
                            : onSurface,
                      ),
                    ),
                    selected: _artworkCategoryFilter == cat,
                    selectedColor: selBg,
                    backgroundColor: theme.scaffoldBackgroundColor,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    side: BorderSide(
                      color: _artworkCategoryFilter == cat
                          ? selBg
                          : theme.dividerColor,
                    ),
                    onSelected: (sel) {
                      if (sel) setState(() => _artworkCategoryFilter = cat);
                    },
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Builder(
          builder: (context) {
            final filteredGallery = PosterAssets.gallery.where((item) {
              if (_artworkCategoryFilter == 'All') return true;
              final label = (item['label'] ?? '').toLowerCase();
              final asset = (item['asset'] ?? '').toLowerCase();
              if (asset.isEmpty) return true;
              return switch (_artworkCategoryFilter) {
                'Festivals' => label.contains('festiv') ||
                    label.contains('diwali') ||
                    label.contains('deepavali') ||
                    label.contains('pongal') ||
                    label.contains('christmas') ||
                    label.contains('ramzan') ||
                    label.contains('eid') ||
                    label.contains('navaratri') ||
                    label.contains('ayudha') ||
                    label.contains('vinayagar') ||
                    label.contains('karthigai') ||
                    label.contains('new year') ||
                    label.contains('birthday') ||
                    label.contains('wedding') ||
                    label.contains('housewarming') ||
                    label.contains('family') ||
                    label.contains('childrens') ||
                    label.contains('mandala'),
                'National' => label.contains('republic') ||
                    label.contains('patriotic') ||
                    label.contains('army') ||
                    label.contains('navy') ||
                    label.contains('bsf') ||
                    label.contains('armed') ||
                    label.contains('voters') ||
                    label.contains('constitution') ||
                    label.contains('goa') ||
                    label.contains('vijay') ||
                    label.contains('freedom') ||
                    label.contains('national') ||
                    label.contains('nri') ||
                    label.contains('hindi') ||
                    label.contains('heritage'),
                'Tax & Biz' => label.contains('tax') ||
                    label.contains('corporate') ||
                    label.contains('business') ||
                    label.contains('financial') ||
                    label.contains('morning') ||
                    label.contains('black friday') ||
                    label.contains('consumer') ||
                    label.contains('transport') ||
                    label.contains('aviation') ||
                    label.contains('computer') ||
                    label.contains('television'),
                'Nature & Sci' => label.contains('nature') ||
                    label.contains('wildlife') ||
                    label.contains('soil') ||
                    label.contains('energy') ||
                    label.contains('pollution') ||
                    label.contains('winter') ||
                    label.contains('mars') ||
                    label.contains('ramanujan') ||
                    label.contains('bose') ||
                    label.contains('education') ||
                    label.contains('teachers') ||
                    label.contains('milk') ||
                    label.contains('farmers'),
                'Health & Peace' => label.contains('health') ||
                    label.contains('copd') ||
                    label.contains('yoga') ||
                    label.contains('aids') ||
                    label.contains('human rights') ||
                    label.contains('peace') ||
                    label.contains('disabilities') ||
                    label.contains('volunteer') ||
                    label.contains('minorities') ||
                    label.contains('anti-corruption') ||
                    label.contains('braille') ||
                    label.contains('unicef') ||
                    label.contains('violence'),
                'Tributes' => label.contains('bharathiyar') ||
                    label.contains('ambedkar') ||
                    label.contains('thiruvalluvar') ||
                    label.contains('vivekananda') ||
                    label.contains('netaji') ||
                    label.contains('patel') ||
                    label.contains('vajpayee') ||
                    label.contains('shastri') ||
                    label.contains('martyrs') ||
                    label.contains('lajpat') ||
                    label.contains('phule') ||
                    label.contains('tata') ||
                    label.contains('maratha') ||
                    label.contains('bhopal') ||
                    label.contains('mumbai') ||
                    label.contains('veer baal') ||
                    label.contains('inc'),
                _ => true,
              };
            }).toList();

            return SizedBox(
              height: 92,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: filteredGallery.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (ctx, i) {
                  final item = filteredGallery[i];
                  final label = item['label']!;
                  final asset = item['asset']!;
                  final previewAsset =
                      asset.isEmpty ? _currentEvent.backgroundAsset : asset;
                  final selected = _selectedArtworkOverride == asset;
                  return GestureDetector(
                    onTap: () {
                      setState(() {
                        _selectedArtworkOverride = asset;
                        _customBackgroundBytes = null;
                      });
                    },
                    child: Container(
                      width: 80,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: selected ? warmGold : slateBorder,
                          width: selected ? 2.4 : 1,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.asset(previewAsset, fit: BoxFit.cover),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.transparent,
                                    Colors.black.withValues(alpha: 0.82),
                                  ],
                                ),
                              ),
                            ),
                            if (selected)
                              const Positioned(
                                top: 4,
                                right: 4,
                                child: CircleAvatar(
                                  radius: 8,
                                  backgroundColor: warmGold,
                                  child: Icon(
                                    Icons.check_rounded,
                                    size: 11,
                                    color: obsidian,
                                  ),
                                ),
                              ),
                            Positioned(
                              left: 4,
                              right: 4,
                              bottom: 4,
                              child: Text(
                                label,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.w700,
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
            );
          },
        ),
      ],
    );
  }

  Widget _buildEditCopyTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Builder(
          builder: (context) {
            final theme = Theme.of(context);
            final isDark = theme.brightness == Brightness.dark;
            final onSurface = theme.colorScheme.onSurface;
            final selBg = isDark ? AppColors.sapphire : obsidian;
            return Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilterChip(
                  label: const Text('Poster Text'),
                  selected: _showTextOverlay,
                  selectedColor: selBg,
                  backgroundColor: theme.scaffoldBackgroundColor,
                  labelStyle: TextStyle(
                    color: _showTextOverlay ? Colors.white : onSurface,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                  checkmarkColor: Colors.white,
                  onSelected: (v) => setState(() => _showTextOverlay = v),
                ),
                FilterChip(
                  label: const Text('Date Pill'),
                  selected: _showDateBadge,
                  selectedColor: selBg,
                  backgroundColor: theme.scaffoldBackgroundColor,
                  labelStyle: TextStyle(
                    color: _showDateBadge ? Colors.white : onSurface,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                  checkmarkColor: Colors.white,
                  onSelected: (v) => setState(() => _showDateBadge = v),
                ),
                FilterChip(
                  label: const Text('Client Banner'),
                  selected: _showRecipientBanner,
                  selectedColor: selBg,
                  backgroundColor: theme.scaffoldBackgroundColor,
                  labelStyle: TextStyle(
                    color: _showRecipientBanner ? Colors.white : onSurface,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                  checkmarkColor: Colors.white,
                  onSelected: (v) => setState(() => _showRecipientBanner = v),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Text(
              'Text Size:',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
            const SizedBox(width: 8),
            _segmentedPill(
              label: 'Compact (S)',
              selected: _posterFontScale < 0.95,
              onTap: () => setState(() => _posterFontScale = 0.88),
            ),
            const SizedBox(width: 6),
            _segmentedPill(
              label: 'Balanced (M)',
              selected: _posterFontScale >= 0.95 && _posterFontScale <= 1.05,
              onTap: () => setState(() => _posterFontScale = 1.0),
            ),
            const SizedBox(width: 6),
            _segmentedPill(
              label: 'Bold (L)',
              selected: _posterFontScale > 1.05,
              onTap: () => setState(() => _posterFontScale = 1.14),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          'Canva / Festival Wordings (1-Tap):',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 6),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: GreetingPresets.copyVariationsFor(_currentEvent, _language)
                .map((v) {
              final theme = Theme.of(context);
              final isDark = theme.brightness == Brightness.dark;
              final onSurface = theme.colorScheme.onSurface;
              final accent = isDark ? AppColors.sapphireBright : obsidian;
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ActionChip(
                  avatar: Icon(Icons.auto_awesome_rounded,
                      size: 13, color: accent),
                  label: Text(
                    v.label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: onSurface,
                    ),
                  ),
                  backgroundColor: theme.scaffoldBackgroundColor,
                  side: BorderSide(color: theme.dividerColor),
                  onPressed: () {
                    setState(() {
                      _titleController.text = v.title;
                      _subtitleController.text = v.subtitle;
                      _customMessageController.text = v.message;
                    });
                  },
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _titleController,
          maxLines: 2,
          decoration: InputDecoration(
            labelText: 'Poster Headline',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _subtitleController,
          decoration: InputDecoration(
            labelText: 'Subtitle / Tagline',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _customMessageController,
          maxLines: 3,
          decoration: InputDecoration(
            labelText: 'Greeting Message (Tamil / English)',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            ActionChip(
              avatar: const Icon(Icons.add_rounded, size: 14, color: obsidian),
              label: const Text('+ GST & Tax Filing Help', style: TextStyle(fontSize: 10.5)),
              onPressed: () {
                setState(() {
                  _customMessageController.text = _language == GreetingLanguage.tamil
                      ? '${_customMessageController.text.trim()} ஜிஎஸ்டி & வருமான வரி சேவைகளுக்கு தொடர்பு கொள்ளவும்.'
                      : '${_customMessageController.text.trim()} Reach out for seamless GST & Income Tax advisory.';
                });
              },
            ),
            ActionChip(
              avatar: const Icon(Icons.business_rounded, size: 14, color: obsidian),
              label: const Text('+ Warm Regards CTA', style: TextStyle(fontSize: 10.5)),
              onPressed: () {
                setState(() {
                  _customMessageController.text = _language == GreetingLanguage.tamil
                      ? '${_customMessageController.text.trim()} — அன்புடன் ${_brandProfile.businessName}.'
                      : '${_customMessageController.text.trim()} — Warm regards, ${_brandProfile.businessName}.';
                });
              },
            ),
          ],
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => setState(() => _syncLocalizedControllers(_currentEvent)),
            icon: const Icon(Icons.restart_alt_rounded, size: 16),
            label: const Text('Reset Default Copy', style: TextStyle(fontSize: 12)),
          ),
        ),
      ],
    );
  }

  Widget _buildBrandIdentityTab() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.65);
    final btnBg = isDark ? AppColors.sapphire : obsidian;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: theme.scaffoldBackgroundColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: theme.dividerColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _brandProfile.businessName,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _brandProfile.displayDesignation,
                style: TextStyle(fontSize: 11.5, color: muted),
              ),
              const SizedBox(height: 4),
              Text(
                'Synced automatically from Business Profile Settings.',
                style: TextStyle(fontSize: 10.5, color: muted),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Footer Fields Visibility',
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: onSurface),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _toggleChip('Logo', _showCompanyLogo, (v) => _showCompanyLogo = v),
            _toggleChip('Phone', _showPhone, (v) => _showPhone = v),
            _toggleChip('Email', _showEmail, (v) => _showEmail = v),
            _toggleChip('Address', _showAddress, (v) => _showAddress = v),
            _toggleChip('Website', _showWebsite, (v) => _showWebsite = v),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _websiteController,
                decoration: InputDecoration(
                  labelText: 'Website / Tagline URL',
                  hintText: 'e.g. www.pstaxconsultancy.in',
                  isDense: true,
                  prefixIcon: const Icon(Icons.language_rounded, size: 18),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onChanged: (val) {
                  setState(() {
                    _brandProfile = BusinessBrandProfile(
                      businessName: _brandProfile.businessName,
                      ownerName: _brandProfile.ownerName,
                      mobile: _brandProfile.mobile,
                      email: _brandProfile.email,
                      address: _brandProfile.address,
                      website: val.trim(),
                      gstin: _brandProfile.gstin,
                    );
                  });
                },
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: btnBg,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () async {
                final cleanWeb = _websiteController.text.trim();
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('business_website', cleanWeb);
                await prefs.setBool('business_profile_dirty', true);
                final user = Firebase.apps.isNotEmpty
                    ? FirebaseAuth.instance.currentUser
                    : null;
                if (user != null) {
                  try {
                    await FirebaseFirestore.instance
                        .collection('pstc_company_profile')
                        .doc('business_profile')
                        .set({
                      'business_website': cleanWeb,
                      'updated_at': DateTime.now().toIso8601String(),
                      'updated_by': user.email ?? user.phoneNumber ?? user.uid,
                    }, SetOptions(merge: true));
                    await prefs.setBool('business_profile_dirty', false);
                  } catch (_) {}
                }
                if (!mounted) return;
                setState(() => _showWebsite = cleanWeb.isNotEmpty);
                _showToast('Website updated for posters & bills!');
              },
              child: const Text(
                'Save',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _toggleChip(
    String label,
    bool value,
    void Function(bool) updater,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final selBg = isDark ? AppColors.sapphire : obsidian;
    return FilterChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: value ? Colors.white : onSurface,
        ),
      ),
      selected: value,
      selectedColor: selBg,
      backgroundColor: theme.scaffoldBackgroundColor,
      checkmarkColor: Colors.white,
      onSelected: (v) => setState(() => updater(v)),
    );
  }
}
