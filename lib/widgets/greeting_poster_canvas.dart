import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/daily_calendar_events.dart';
import '../data/greeting_presets.dart';

class _FrameThemeSpec {
  final Color surfaceBg;
  final Color secondaryBg;
  final Color titleColor;
  final Color accentColor;
  final Color bodyColor;
  final Color mutedColor;
  final Color borderColor;
  final bool isLightSurface;
  final bool hasTopHeaderStrip;
  final bool hasOrnateInnerBorder;
  final bool hasCertifiedSeal;
  final bool circularLogo;

  const _FrameThemeSpec({
    required this.surfaceBg,
    required this.secondaryBg,
    required this.titleColor,
    required this.accentColor,
    required this.bodyColor,
    required this.mutedColor,
    required this.borderColor,
    this.isLightSurface = false,
    this.hasTopHeaderStrip = false,
    this.hasOrnateInnerBorder = false,
    this.hasCertifiedSeal = false,
    this.circularLogo = false,
  });

  static _FrameThemeSpec resolve(
    PosterFrameStyle style, {
    Color? accentOverride,
  }) {
    final base = _resolveBase(style);
    if (accentOverride == null) return base;
    return _FrameThemeSpec(
      surfaceBg: base.surfaceBg,
      secondaryBg: base.secondaryBg,
      titleColor: base.titleColor,
      accentColor: accentOverride,
      bodyColor: base.bodyColor,
      mutedColor: base.mutedColor,
      borderColor: accentOverride,
      isLightSurface: base.isLightSurface,
      hasTopHeaderStrip: base.hasTopHeaderStrip,
      hasOrnateInnerBorder: base.hasOrnateInnerBorder,
      hasCertifiedSeal: base.hasCertifiedSeal,
      circularLogo: base.circularLogo,
    );
  }

  static _FrameThemeSpec _resolveBase(PosterFrameStyle style) {
    switch (style) {
      case PosterFrameStyle.modernMinimalist:
        return const _FrameThemeSpec(
          surfaceBg: Color(0xFFFFFFFF),
          secondaryBg: Color(0xFFF8FAFC),
          titleColor: Color(0xFF0F172A),
          accentColor: Color(0xFF0F172A),
          bodyColor: Color(0xFF334155),
          mutedColor: Color(0xFF64748B),
          borderColor: Color(0xFFCBD5E1),
          isLightSurface: true,
        );
      case PosterFrameStyle.corporatePro:
        return const _FrameThemeSpec(
          surfaceBg: Color(0xFF1E293B),
          secondaryBg: Color(0xFF0F172A),
          titleColor: Colors.white,
          accentColor: Color(0xFFE2E8F0),
          bodyColor: Color(0xFFF1F5F9),
          mutedColor: Color(0xFF94A3B8),
          borderColor: Color(0xFF475569),
        );
      case PosterFrameStyle.royalGold:
        return const _FrameThemeSpec(
          surfaceBg: Color(0xFF0F172A),
          secondaryBg: Color(0xFF020617),
          titleColor: Colors.white,
          accentColor: Color(0xFFF5C84C),
          bodyColor: Color(0xFFF8FAFC),
          mutedColor: Color(0xFFCBD5E1),
          borderColor: Color(0xFFF5C84C),
          hasOrnateInnerBorder: true,
        );
      case PosterFrameStyle.headerRibbon:
        return const _FrameThemeSpec(
          surfaceBg: Color(0xFF0F172A),
          secondaryBg: Color(0xFF1E293B),
          titleColor: Colors.white,
          accentColor: Color(0xFFF5C84C),
          bodyColor: Color(0xFFF1F5F9),
          mutedColor: Color(0xFFCBD5E1),
          borderColor: Color(0xFF334155),
          hasTopHeaderStrip: true,
        );
      case PosterFrameStyle.frostedGlass:
        return const _FrameThemeSpec(
          surfaceBg: Color(0xFF0F172A),
          secondaryBg: Color(0xFF1E293B),
          titleColor: Colors.white,
          accentColor: Color(0xFFCBD5E1),
          bodyColor: Color(0xFFF8FAFC),
          mutedColor: Color(0xFF94A3B8),
          borderColor: Color(0xFF64748B),
        );
      case PosterFrameStyle.adBanaoWave:
      case PosterFrameStyle.dualToneCrimson:
        return const _FrameThemeSpec(
          surfaceBg: Color(0xFF7F1D1D),
          secondaryBg: Color(0xFF0F172A),
          titleColor: Colors.white,
          accentColor: Color(0xFFF5C84C),
          bodyColor: Color(0xFFF8FAFC),
          mutedColor: Color(0xFFE2E8F0),
          borderColor: Color(0xFFF5C84C),
          circularLogo: true,
        );
      case PosterFrameStyle.festiveMandala:
        return const _FrameThemeSpec(
          surfaceBg: Color(0xFF450A0A),
          secondaryBg: Color(0xFF1C1917),
          titleColor: Colors.white,
          accentColor: Color(0xFFFCD34D),
          bodyColor: Color(0xFFFEF3C7),
          mutedColor: Color(0xFFD6D3D1),
          borderColor: Color(0xFFF59E0B),
          hasOrnateInnerBorder: true,
        );
      case PosterFrameStyle.transparentWatermark:
        return const _FrameThemeSpec(
          surfaceBg: Color(0xFF090D16),
          secondaryBg: Color(0xFF0F172A),
          titleColor: Colors.white,
          accentColor: Color(0xFFF5C84C),
          bodyColor: Color(0xFFF1F5F9),
          mutedColor: Color(0xFFCBD5E1),
          borderColor: Color(0xFF475569),
          hasCertifiedSeal: true,
        );
      case PosterFrameStyle.festivalPostApp:
        return const _FrameThemeSpec(
          surfaceBg: Color(0xFF0F172A),
          secondaryBg: Color(0xFF020617),
          titleColor: Colors.white,
          accentColor: Color(0xFFE2E8F0),
          bodyColor: Color(0xFFF1F5F9),
          mutedColor: Color(0xFF94A3B8),
          borderColor: Color(0xFF334155),
        );
    }
  }
}

class GreetingPosterCanvas extends StatelessWidget {
  final DailyEventPoster event;
  final DateTime selectedDate;
  final String title;
  final String subtitle;
  final String message;
  final String recipientName;
  final BusinessBrandProfile brandProfile;

  final PosterAspectMode aspectMode;
  final PosterLayoutMode layoutMode;
  final PosterFrameStyle frameStyle;
  final String artworkOverride;
  final Uint8List? customBackgroundBytes;

  final bool isBirthdayMode;
  final bool showTextOverlay;
  final bool showDateBadge;
  final bool showRecipientBanner;
  final bool showCompanyLogo;
  final bool showPhone;
  final bool showEmail;
  final bool showAddress;
  final bool showWebsite;
  final double width;
  final double fontScale;
  final GreetingLanguage language;
  final Color? accentColorOverride;

  static const String logoAsset = 'assets/images/ps_tax_consultancy_logo.png';
  static const String wreathLeftAsset = 'assets/images/posters/golden_wreath_left.png';
  static const String wreathRightAsset = 'assets/images/posters/golden_wreath_right.png';

  const GreetingPosterCanvas({
    super.key,
    required this.event,
    required this.selectedDate,
    required this.title,
    required this.subtitle,
    required this.message,
    required this.recipientName,
    required this.brandProfile,
    this.aspectMode = PosterAspectMode.square1x1,
    this.layoutMode = PosterLayoutMode.splitEditorial,
    this.frameStyle = PosterFrameStyle.festivalPostApp,
    this.artworkOverride = '',
    this.customBackgroundBytes,
    this.isBirthdayMode = false,
    this.showTextOverlay = true,
    this.showDateBadge = true,
    this.showRecipientBanner = false,
    this.showCompanyLogo = true,
    this.showPhone = true,
    this.showEmail = true,
    this.showAddress = true,
    this.showWebsite = true,
    this.width = 360,
    this.fontScale = 1.0,
    this.language = GreetingLanguage.english,
    this.accentColorOverride,
  });

  String _formatPosterDate(DateTime d) {
    const months = [
      'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
      'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
    ];
    return '${d.day.toString().padLeft(2, '0')} ${months[d.month - 1]} ${d.year}';
  }

  double get _canvasMinHeight {
    switch (aspectMode) {
      case PosterAspectMode.square1x1:
        return width;
      case PosterAspectMode.portrait4x5:
        return width * 1.25;
      case PosterAspectMode.story9x16:
        return width * 1.56;
    }
  }

  double get _splitArtworkHeight {
    switch (aspectMode) {
      case PosterAspectMode.square1x1:
        return showTextOverlay ? 236 : 300;
      case PosterAspectMode.portrait4x5:
        return showTextOverlay ? 292 : 378;
      case PosterAspectMode.story9x16:
        return showTextOverlay ? 380 : 490;
    }
  }

  Alignment get _artworkAlignment {
    final asset = _effectiveArtworkAsset.toLowerCase();
    final isPortrait = event.category == 'Tribute' ||
        asset.contains('bharathiyar') ||
        asset.contains('ambedkar') ||
        asset.contains('vivekananda') ||
        asset.contains('netaji') ||
        asset.contains('thiruvalluvar') ||
        asset.contains('shastri') ||
        asset.contains('patel') ||
        asset.contains('vajpayee') ||
        asset.contains('ramanujan') ||
        asset.contains('lajpat') ||
        asset.contains('martyrs') ||
        asset.contains('phule') ||
        asset.contains('sardar') ||
        asset.contains('tata') ||
        asset.contains('girl_child');
    return isPortrait ? const Alignment(0, -0.35) : Alignment.center;
  }

  String get _effectiveArtworkAsset {
    if (artworkOverride.isNotEmpty && artworkOverride != '__custom__') {
      return artworkOverride;
    }
    return event.backgroundAsset;
  }

  Widget _buildArtworkImage() {
    if (customBackgroundBytes != null) {
      return Image.memory(
        customBackgroundBytes!,
        fit: BoxFit.cover,
        alignment: Alignment.center,
        errorBuilder: (_, _, _) => Container(
          color: const Color(0xFF1E293B),
          alignment: Alignment.center,
          child: Icon(event.icon, color: Colors.white70, size: 48),
        ),
      );
    }
    return Image.asset(
      _effectiveArtworkAsset,
      fit: BoxFit.cover,
      alignment: _artworkAlignment,
      errorBuilder: (_, _, _) => Container(
        color: const Color(0xFF1E293B),
        alignment: Alignment.center,
        child: Icon(event.icon, color: Colors.white70, size: 48),
      ),
    );
  }

  Widget _buildLogoImage(Color fallbackColor, double fallbackSize) {
    return Image.asset(
      logoAsset,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => Icon(
        Icons.account_balance_rounded,
        size: fallbackSize,
        color: fallbackColor,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final spec = _FrameThemeSpec.resolve(
      frameStyle,
      accentOverride: accentColorOverride,
    );

    Widget content;
    switch (layoutMode) {
      case PosterLayoutMode.splitEditorial:
        content = _buildSplitEditorial(spec);
        break;
      case PosterLayoutMode.canvaShowcase:
        content = _buildCanvaShowcase(spec);
        break;
      case PosterLayoutMode.fullBleedOverlay:
        content = _buildFullBleedOverlay(spec);
        break;
      case PosterLayoutMode.framedExecutive:
        content = _buildFramedExecutive(spec);
        break;
    }

    return Container(
      width: width,
      constraints: BoxConstraints(minHeight: _canvasMinHeight),
      decoration: BoxDecoration(
        color: spec.surfaceBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: spec.isLightSurface
              ? const Color(0xFFCBD5E1)
              : spec.borderColor.withValues(alpha: 0.75),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.22),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: Stack(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: _canvasMinHeight),
              child: content,
            ),
            if (spec.hasOrnateInnerBorder) ...[
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    margin: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: spec.accentColor.withValues(alpha: 0.78),
                        width: 1.4,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 10,
                left: 10,
                child: IgnorePointer(
                  child: Opacity(
                    opacity: 0.78,
                    child: Image.asset(
                      wreathLeftAsset,
                      width: 30,
                      height: 30,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 10,
                right: 10,
                child: IgnorePointer(
                  child: Opacity(
                    opacity: 0.78,
                    child: Image.asset(
                      wreathRightAsset,
                      width: 30,
                      height: 30,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSplitEditorial(_FrameThemeSpec spec) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (spec.hasTopHeaderStrip) _buildTopHeaderBar(spec),
        SizedBox(
          height: _splitArtworkHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _buildArtworkImage(),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.36),
                      Colors.transparent,
                      spec.surfaceBg.withValues(alpha: 0.28),
                    ],
                    stops: const [0.0, 0.4, 1.0],
                  ),
                ),
              ),
              if (!spec.hasTopHeaderStrip)
                Positioned(
                  top: 10,
                  left: 10,
                  right: 10,
                  child: _buildBadgeRow(spec),
                ),
            ],
          ),
        ),
        if (showTextOverlay)
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [spec.surfaceBg, spec.secondaryBg],
              ),
            ),
            child: _buildTypographyBlock(spec, forceDarkContrast: !spec.isLightSurface),
          ),
        _buildBusinessFooter(spec),
      ],
    );
  }

  Widget _buildFramedExecutive(_FrameThemeSpec spec) {
    final outerBg = spec.isLightSurface ? const Color(0xFFFFFFFF) : const Color(0xFF0F172A);
    final artHeight = aspectMode == PosterAspectMode.square1x1
        ? 168.0
        : aspectMode == PosterAspectMode.portrait4x5
            ? 228.0
            : 300.0;

    return Container(
      color: outerBg,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          if (spec.hasTopHeaderStrip) _buildTopHeaderBar(spec),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!spec.hasTopHeaderStrip) ...[
                  _buildBadgeRow(spec, compactLight: spec.isLightSurface),
                  const SizedBox(height: 8),
                ],
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    height: showTextOverlay ? artHeight : artHeight + 70,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      border: Border.all(color: spec.borderColor, width: 1.0),
                    ),
                    child: _buildArtworkImage(),
                  ),
                ),
                if (showTextOverlay) ...[
                  const SizedBox(height: 10),
                  _buildTypographyBlock(spec, forceDarkContrast: !spec.isLightSurface),
                  const SizedBox(height: 6),
                ],
              ],
            ),
          ),
          _buildBusinessFooter(spec),
        ],
      ),
    );
  }

  Widget _buildCanvaShowcase(_FrameThemeSpec spec) {
    final contentMinHeight = _canvasMinHeight;
    final cardSurface = spec.isLightSurface
        ? Colors.white.withValues(alpha: 0.92)
        : spec.surfaceBg.withValues(alpha: 0.89);
    final topGap = !showTextOverlay
        ? 16.0
        : (aspectMode == PosterAspectMode.square1x1
            ? 44.0
            : aspectMode == PosterAspectMode.portrait4x5
                ? 96.0
                : 170.0);

    return Stack(
      children: [
        Positioned.fill(child: _buildArtworkImage()),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.38),
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.30),
                ],
                stops: const [0.0, 0.35, 1.0],
              ),
            ),
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: contentMinHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (spec.hasTopHeaderStrip)
                _buildTopHeaderBar(spec)
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  child: _buildBadgeRow(spec),
                ),
              SizedBox(height: topGap),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showTextOverlay)
                    Container(
                      margin: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                      decoration: BoxDecoration(
                        color: cardSurface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: spec.isLightSurface
                              ? const Color(0xFFCBD5E1)
                              : spec.accentColor.withValues(alpha: 0.45),
                          width: 1.1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.24),
                            blurRadius: 14,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: _buildTypographyBlock(
                        spec,
                        forceDarkContrast: !spec.isLightSurface,
                      ),
                    ),
                  _buildBusinessFooter(spec),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFullBleedOverlay(_FrameThemeSpec spec) {
    final contentMinHeight = _canvasMinHeight;
    return Stack(
      children: [
        Positioned.fill(child: _buildArtworkImage()),
        // Always ensure deep dark contrast behind bottom typography even on light images
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.42),
                  Colors.black.withValues(alpha: 0.08),
                  const Color(0xFF020617).withValues(alpha: 0.72),
                  const Color(0xFF020617).withValues(alpha: 0.94),
                ],
                stops: const [0.0, 0.28, 0.56, 1.0],
              ),
            ),
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: contentMinHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (spec.hasTopHeaderStrip)
                _buildTopHeaderBar(spec)
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  child: _buildBadgeRow(spec),
                ),
              SizedBox(
                height: !showTextOverlay
                    ? 16
                    : (aspectMode == PosterAspectMode.square1x1
                        ? 48
                        : aspectMode == PosterAspectMode.portrait4x5
                            ? 105
                            : 185),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showTextOverlay)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: _buildTypographyBlock(
                        spec,
                        forceDarkContrast: true,
                      ),
                    ),
                  _buildBusinessFooter(spec),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTopHeaderBar(_FrameThemeSpec spec) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: spec.secondaryBg,
        border: Border(
          bottom: BorderSide(color: spec.borderColor.withValues(alpha: 0.7), width: 1.0),
        ),
      ),
      child: Row(
        children: [
          if (showCompanyLogo) ...[
            Container(
              width: 24,
              height: 24,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(5),
              ),
              child: _buildLogoImage(spec.accentColor, 14),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              brandProfile.businessName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: spec.accentColor,
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.7,
              ),
            ),
          ),
          if (showDateBadge && !isBirthdayMode)
            Text(
              _formatPosterDate(selectedDate),
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBadgeRow(_FrameThemeSpec spec, {bool compactLight = false}) {
    final pillBg = compactLight
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A).withValues(alpha: 0.82);
    final pillFg = compactLight ? const Color(0xFF0F172A) : Colors.white;
    final pillBorder = compactLight
        ? const Color(0xFFCBD5E1)
        : spec.accentColor.withValues(alpha: 0.65);

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: pillBg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: pillBorder, width: 0.9),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  event.icon,
                  size: 11.5,
                  color: compactLight ? const Color(0xFF0F172A) : spec.accentColor,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    event.badgeLabel.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: pillFg,
                      fontSize: 8.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.9,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (showDateBadge && !isBirthdayMode) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A).withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.28),
                width: 0.8,
              ),
            ),
            child: Text(
              _formatPosterDate(selectedDate),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 8.8,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.7,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTypographyBlock(
    _FrameThemeSpec spec, {
    required bool forceDarkContrast,
  }) {
    final headlineColor = forceDarkContrast ? Colors.white : spec.titleColor;
    final subColor = forceDarkContrast ? const Color(0xFFFDE68A) : const Color(0xFF475569);
    final msgColor = forceDarkContrast ? const Color(0xFFE2E8F0) : spec.bodyColor;
    final dividerColor = forceDarkContrast ? const Color(0xFFE2E8F0) : spec.borderColor;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Refined hairline accent divider
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 26,
              height: 1.0,
              color: dividerColor.withValues(alpha: 0.55),
            ),
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 7),
              width: 5,
              height: 5,
              decoration: BoxDecoration(
                color: forceDarkContrast ? spec.accentColor : const Color(0xFF0F172A),
                shape: BoxShape.circle,
              ),
            ),
            Container(
              width: 26,
              height: 1.0,
              color: dividerColor.withValues(alpha: 0.55),
            ),
          ],
        ),
        const SizedBox(height: 6),

        if (title.trim().isNotEmpty)
          Text(
            title.trim(),
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: headlineColor,
              fontSize: (title.contains('\n') ? 15.0 : 17.0) * fontScale,
              fontWeight: FontWeight.w800,
              height: 1.2,
              letterSpacing: -0.1,
              shadows: forceDarkContrast
                  ? const [
                      Shadow(
                        color: Colors.black54,
                        blurRadius: 8,
                        offset: Offset(0, 1),
                      ),
                    ]
                  : null,
            ),
          ),

        if (subtitle.trim().isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            subtitle.trim().toUpperCase(),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: subColor,
              fontSize: 8.6 * fontScale,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
            ),
          ),
        ],

        if (message.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            message.trim(),
            textAlign: TextAlign.center,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: msgColor,
              fontSize: 10.2 * fontScale,
              height: 1.38,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],

        if (showRecipientBanner && recipientName.trim().isNotEmpty) ...[
          const SizedBox(height: 7),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
            decoration: BoxDecoration(
              color: forceDarkContrast
                  ? Colors.white.withValues(alpha: 0.12)
                  : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: forceDarkContrast
                    ? Colors.white.withValues(alpha: 0.3)
                    : const Color(0xFFCBD5E1),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.person_pin_rounded,
                  size: 12,
                  color: forceDarkContrast ? spec.accentColor : const Color(0xFF0F172A),
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    language == GreetingLanguage.tamil
                        ? '${recipientName.trim()} அவர்களுக்கு நல்வாழ்த்துகள்'
                        : (language == GreetingLanguage.bilingual
                            ? 'Warm wishes • ${recipientName.trim()}'
                            : 'Warm wishes to ${recipientName.trim()}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: forceDarkContrast ? Colors.white : const Color(0xFF0F172A),
                      fontSize: 9.8,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildBusinessFooter(_FrameThemeSpec spec) {
    final contactWidgets = <Widget>[];
    if (showPhone && brandProfile.mobile.isNotEmpty) {
      contactWidgets.add(
        _contactItem(
          Icons.phone_rounded,
          brandProfile.mobile,
          spec.isLightSurface ? const Color(0xFF0F172A) : Colors.white,
        ),
      );
    }
    if (showWebsite && brandProfile.website.isNotEmpty) {
      contactWidgets.add(
        _contactItem(
          Icons.language_rounded,
          brandProfile.website
              .replaceFirst('https://', '')
              .replaceFirst('http://', ''),
          spec.isLightSurface ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
        ),
      );
    }
    if (showEmail && brandProfile.email.isNotEmpty) {
      contactWidgets.add(
        _contactItem(
          Icons.email_outlined,
          brandProfile.email,
          spec.isLightSurface ? const Color(0xFF475569) : const Color(0xFFCBD5E1),
        ),
      );
    }
    if (showAddress && brandProfile.address.isNotEmpty) {
      contactWidgets.add(
        _contactItem(
          Icons.location_on_outlined,
          brandProfile.address,
          spec.mutedColor,
          maxWidth: 220,
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [spec.surfaceBg, spec.secondaryBg],
        ),
        border: Border(
          top: BorderSide(
            color: (frameStyle == PosterFrameStyle.adBanaoWave ||
                    frameStyle == PosterFrameStyle.dualToneCrimson)
                ? spec.accentColor
                : spec.borderColor.withValues(alpha: 0.85),
            width: (frameStyle == PosterFrameStyle.adBanaoWave ||
                    frameStyle == PosterFrameStyle.dualToneCrimson)
                ? 2.4
                : 1.2,
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (showCompanyLogo) ...[
            Container(
              width: 38,
              height: 38,
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                color: Colors.white,
                shape: spec.circularLogo ? BoxShape.circle : BoxShape.rectangle,
                borderRadius: spec.circularLogo ? null : BorderRadius.circular(8),
                border: Border.all(
                  color: spec.isLightSurface
                      ? const Color(0xFFCBD5E1)
                      : spec.accentColor.withValues(alpha: 0.75),
                  width: 1.1,
                ),
              ),
              child: spec.circularLogo
                  ? ClipOval(child: _buildLogoImage(spec.accentColor, 18))
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: _buildLogoImage(spec.accentColor, 18),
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
                    brandProfile.businessName,
                    style: TextStyle(
                      color: spec.accentColor,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.7,
                    ),
                  ),
                ),
                Text(
                  language == GreetingLanguage.tamil &&
                          brandProfile.displayDesignation ==
                              'Income Tax, GST & Accounting Advisory'
                      ? 'வருமான வரி & ஜிஎஸ்டி ஆலோசனை'
                      : brandProfile.displayDesignation,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: spec.bodyColor.withValues(alpha: 0.85),
                    fontSize: 8.3,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (contactWidgets.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    children: contactWidgets,
                  ),
                ],
              ],
            ),
          ),
          if (spec.hasCertifiedSeal) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              decoration: BoxDecoration(
                border: Border.all(color: spec.accentColor, width: 1.0),
                borderRadius: BorderRadius.circular(14),
                color: Colors.black.withValues(alpha: 0.25),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.verified_rounded, size: 11, color: spec.accentColor),
                  const SizedBox(width: 3),
                  Text(
                    'VERIFIED',
                    style: TextStyle(
                      color: spec.accentColor,
                      fontSize: 7.2,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _contactItem(
    IconData icon,
    String text,
    Color color, {
    double maxWidth = 140,
  }) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 8.8, color: color.withValues(alpha: 0.9)),
          const SizedBox(width: 2.5),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 7.7,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
