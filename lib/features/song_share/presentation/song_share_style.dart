import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Pre-designed visual templates for the 9:16 Song Share card.
/// [classic] preserves the default Apple Music-inspired white rounded card.
enum SongShareTemplate {
  classic,
  frostedGlass,
  midnight,
  minimalPoster,
  vinyl,
  polaroid,
}

enum SongShareGradientPreset {
  auto,
  pastel,
  vivid,
  sunset,
  mesh,
  monochrome,
  none,
}

enum SongShareCardAppearance { white, frosted, dark, transparent }

enum SongShareCardPosition { top, center, bottom }

enum SongShareLayout { vertical, compact, vinyl }

enum SongShareArtworkShape { rounded, sharp, circle }

enum SongShareTypography { modern, editorial, bold, mono }

enum SongShareTextColor { auto, dark, light, accent }

/// Complete persisted customization settings for [SongShareCard].
class SongShareStyle {
  const SongShareStyle({
    this.template = SongShareTemplate.classic,
    this.useBackgroundArtwork = true,
    this.backgroundBlur = 46.0,
    this.backgroundGradient = SongShareGradientPreset.pastel,
    this.cardAppearance = SongShareCardAppearance.white,
    this.cardLayout = SongShareLayout.vertical,
    this.artworkShape = SongShareArtworkShape.rounded,
    this.artworkScale = 1.0,
    this.cardScale = 1.0,
    this.cardOffsetX = 0.0,
    this.cardOffsetY = 0.0,
    this.cardRadius = 18.0,
    this.cardShadow = 0.7,
    this.cardPosition = SongShareCardPosition.center,
    this.textAlign = TextAlign.start,
    this.showTitle = true,
    this.showArtist = true,
    this.showAlbum = false,
    this.showYear = false,
    this.showBranding = true,
    this.showTechnicalIds = false,
    this.typography = SongShareTypography.modern,
    this.textColor = SongShareTextColor.auto,
  });

  final SongShareTemplate template;
  final bool useBackgroundArtwork;
  final double backgroundBlur;
  final SongShareGradientPreset backgroundGradient;
  final SongShareCardAppearance cardAppearance;
  final SongShareLayout cardLayout;
  final SongShareArtworkShape artworkShape;
  final double artworkScale;

  /// Interactive pinch-to-resize card scale (0.65 - 1.30).
  final double cardScale;

  /// Interactive drag horizontal offset normalized to canvas (-0.85 - 0.85).
  final double cardOffsetX;

  /// Interactive drag vertical offset normalized to canvas (-0.85 - 0.85).
  final double cardOffsetY;

  /// Corner radius of the floating card (0 - 32).
  final double cardRadius;

  /// Shadow intensity of the floating card (0.0 - 1.0).
  final double cardShadow;

  final SongShareCardPosition cardPosition;
  final TextAlign textAlign;
  final bool showTitle;
  final bool showArtist;
  final bool showAlbum;
  final bool showYear;
  final bool showBranding;
  final bool showTechnicalIds;
  final SongShareTypography typography;
  final SongShareTextColor textColor;

  bool get hasCustomTransform =>
      (cardScale - 1.0).abs() > 0.01 ||
      cardOffsetX.abs() > 0.01 ||
      cardOffsetY.abs() > 0.01;

  static const _prefsKey = 'muses_song_share_style_v1';

  /// Resets finger drag/pinch transform back to default centered size.
  SongShareStyle resetTransform() => copyWith(
    cardScale: 1.0,
    cardOffsetX: 0.0,
    cardOffsetY: 0.0,
    cardPosition: SongShareCardPosition.center,
  );

  /// Returns the signature look for a [template] while keeping metadata toggles.
  SongShareStyle applyTemplate(SongShareTemplate next) {
    return switch (next) {
      SongShareTemplate.classic => copyWith(
        template: SongShareTemplate.classic,
        useBackgroundArtwork: true,
        backgroundBlur: 46.0,
        backgroundGradient: SongShareGradientPreset.pastel,
        cardAppearance: SongShareCardAppearance.white,
        cardLayout: SongShareLayout.vertical,
        artworkShape: SongShareArtworkShape.rounded,
        artworkScale: 1.0,
        cardRadius: 18.0,
        cardShadow: 0.7,
        cardPosition: SongShareCardPosition.center,
        textAlign: TextAlign.start,
        typography: SongShareTypography.modern,
        textColor: SongShareTextColor.auto,
      ),
      SongShareTemplate.frostedGlass => copyWith(
        template: SongShareTemplate.frostedGlass,
        useBackgroundArtwork: true,
        backgroundBlur: 38.0,
        backgroundGradient: SongShareGradientPreset.mesh,
        cardAppearance: SongShareCardAppearance.frosted,
        cardLayout: SongShareLayout.vertical,
        artworkShape: SongShareArtworkShape.rounded,
        artworkScale: 1.0,
        cardRadius: 24.0,
        cardShadow: 0.65,
        cardPosition: SongShareCardPosition.center,
        textAlign: TextAlign.start,
        typography: SongShareTypography.modern,
        textColor: SongShareTextColor.light,
      ),
      SongShareTemplate.midnight => copyWith(
        template: SongShareTemplate.midnight,
        useBackgroundArtwork: true,
        backgroundBlur: 52.0,
        backgroundGradient: SongShareGradientPreset.monochrome,
        cardAppearance: SongShareCardAppearance.dark,
        cardLayout: SongShareLayout.vertical,
        artworkShape: SongShareArtworkShape.rounded,
        artworkScale: 1.0,
        cardRadius: 20.0,
        cardShadow: 0.85,
        cardPosition: SongShareCardPosition.center,
        textAlign: TextAlign.start,
        typography: SongShareTypography.bold,
        textColor: SongShareTextColor.light,
      ),
      SongShareTemplate.minimalPoster => copyWith(
        template: SongShareTemplate.minimalPoster,
        useBackgroundArtwork: true,
        backgroundBlur: 42.0,
        backgroundGradient: SongShareGradientPreset.vivid,
        cardAppearance: SongShareCardAppearance.transparent,
        cardLayout: SongShareLayout.vertical,
        artworkShape: SongShareArtworkShape.rounded,
        artworkScale: 1.0,
        cardRadius: 16.0,
        cardShadow: 0.5,
        cardPosition: SongShareCardPosition.center,
        textAlign: TextAlign.center,
        typography: SongShareTypography.editorial,
        textColor: SongShareTextColor.light,
      ),
      SongShareTemplate.vinyl => copyWith(
        template: SongShareTemplate.vinyl,
        useBackgroundArtwork: true,
        backgroundBlur: 48.0,
        backgroundGradient: SongShareGradientPreset.sunset,
        cardAppearance: SongShareCardAppearance.frosted,
        cardLayout: SongShareLayout.vinyl,
        artworkShape: SongShareArtworkShape.circle,
        artworkScale: 1.0,
        cardRadius: 28.0,
        cardShadow: 0.8,
        cardPosition: SongShareCardPosition.center,
        textAlign: TextAlign.center,
        typography: SongShareTypography.editorial,
        textColor: SongShareTextColor.light,
      ),
      SongShareTemplate.polaroid => copyWith(
        template: SongShareTemplate.polaroid,
        useBackgroundArtwork: true,
        backgroundBlur: 40.0,
        backgroundGradient: SongShareGradientPreset.pastel,
        cardAppearance: SongShareCardAppearance.white,
        cardLayout: SongShareLayout.vertical,
        artworkShape: SongShareArtworkShape.sharp,
        artworkScale: 1.0,
        cardRadius: 6.0,
        cardShadow: 0.9,
        cardPosition: SongShareCardPosition.center,
        textAlign: TextAlign.center,
        typography: SongShareTypography.editorial,
        textColor: SongShareTextColor.dark,
      ),
    };
  }

  SongShareStyle copyWith({
    SongShareTemplate? template,
    bool? useBackgroundArtwork,
    double? backgroundBlur,
    SongShareGradientPreset? backgroundGradient,
    SongShareCardAppearance? cardAppearance,
    SongShareLayout? cardLayout,
    SongShareArtworkShape? artworkShape,
    double? artworkScale,
    double? cardScale,
    double? cardOffsetX,
    double? cardOffsetY,
    double? cardRadius,
    double? cardShadow,
    SongShareCardPosition? cardPosition,
    TextAlign? textAlign,
    bool? showTitle,
    bool? showArtist,
    bool? showAlbum,
    bool? showYear,
    bool? showBranding,
    bool? showTechnicalIds,
    SongShareTypography? typography,
    SongShareTextColor? textColor,
  }) => SongShareStyle(
    template: template ?? this.template,
    useBackgroundArtwork: useBackgroundArtwork ?? this.useBackgroundArtwork,
    backgroundBlur: backgroundBlur ?? this.backgroundBlur,
    backgroundGradient: backgroundGradient ?? this.backgroundGradient,
    cardAppearance: cardAppearance ?? this.cardAppearance,
    cardLayout: cardLayout ?? this.cardLayout,
    artworkShape: artworkShape ?? this.artworkShape,
    artworkScale: artworkScale ?? this.artworkScale,
    cardScale: (cardScale ?? this.cardScale).clamp(0.65, 1.30),
    cardOffsetX: (cardOffsetX ?? this.cardOffsetX).clamp(-0.85, 0.85),
    cardOffsetY: (cardOffsetY ?? this.cardOffsetY).clamp(-0.85, 0.85),
    cardRadius: (cardRadius ?? this.cardRadius).clamp(0.0, 32.0),
    cardShadow: (cardShadow ?? this.cardShadow).clamp(0.0, 1.0),
    cardPosition: cardPosition ?? this.cardPosition,
    textAlign: textAlign ?? this.textAlign,
    showTitle: showTitle ?? this.showTitle,
    showArtist: showArtist ?? this.showArtist,
    showAlbum: showAlbum ?? this.showAlbum,
    showYear: showYear ?? this.showYear,
    showBranding: showBranding ?? this.showBranding,
    showTechnicalIds: showTechnicalIds ?? this.showTechnicalIds,
    typography: typography ?? this.typography,
    textColor: textColor ?? this.textColor,
  );

  Map<String, Object?> toJson() => {
    'template': template.name,
    'useBackgroundArtwork': useBackgroundArtwork,
    'backgroundBlur': backgroundBlur,
    'backgroundGradient': backgroundGradient.name,
    'cardAppearance': cardAppearance.name,
    'cardLayout': cardLayout.name,
    'artworkShape': artworkShape.name,
    'artworkScale': artworkScale,
    'cardScale': cardScale,
    'cardOffsetX': cardOffsetX,
    'cardOffsetY': cardOffsetY,
    'cardRadius': cardRadius,
    'cardShadow': cardShadow,
    'cardPosition': cardPosition.name,
    'textAlign': textAlign.name,
    'showTitle': showTitle,
    'showArtist': showArtist,
    'showAlbum': showAlbum,
    'showYear': showYear,
    'showBranding': showBranding,
    'showTechnicalIds': showTechnicalIds,
    'typography': typography.name,
    'textColor': textColor.name,
  };

  factory SongShareStyle.fromJson(Map<String, dynamic> map) {
    const d = SongShareStyle();
    return SongShareStyle(
      template:
          SongShareTemplate.values.asNameMap()[map['template']] ?? d.template,
      useBackgroundArtwork:
          map['useBackgroundArtwork'] as bool? ?? d.useBackgroundArtwork,
      backgroundBlur:
          ((map['backgroundBlur'] as num?)?.toDouble() ?? d.backgroundBlur)
              .clamp(0.0, 60.0),
      backgroundGradient:
          SongShareGradientPreset.values
              .asNameMap()[map['backgroundGradient']] ??
          d.backgroundGradient,
      cardAppearance:
          SongShareCardAppearance.values.asNameMap()[map['cardAppearance']] ??
          d.cardAppearance,
      cardLayout:
          SongShareLayout.values.asNameMap()[map['cardLayout']] ?? d.cardLayout,
      artworkShape:
          SongShareArtworkShape.values.asNameMap()[map['artworkShape']] ??
          d.artworkShape,
      artworkScale:
          ((map['artworkScale'] as num?)?.toDouble() ?? d.artworkScale).clamp(
            0.78,
            1.0,
          ),
      cardScale: ((map['cardScale'] as num?)?.toDouble() ?? d.cardScale).clamp(
        0.65,
        1.30,
      ),
      cardOffsetX: ((map['cardOffsetX'] as num?)?.toDouble() ?? d.cardOffsetX)
          .clamp(-0.85, 0.85),
      cardOffsetY: ((map['cardOffsetY'] as num?)?.toDouble() ?? d.cardOffsetY)
          .clamp(-0.85, 0.85),
      cardRadius: ((map['cardRadius'] as num?)?.toDouble() ?? d.cardRadius)
          .clamp(0.0, 32.0),
      cardShadow: ((map['cardShadow'] as num?)?.toDouble() ?? d.cardShadow)
          .clamp(0.0, 1.0),
      cardPosition:
          SongShareCardPosition.values.asNameMap()[map['cardPosition']] ??
          d.cardPosition,
      textAlign: TextAlign.values.asNameMap()[map['textAlign']] ?? d.textAlign,
      showTitle: map['showTitle'] as bool? ?? d.showTitle,
      showArtist: map['showArtist'] as bool? ?? d.showArtist,
      showAlbum: map['showAlbum'] as bool? ?? d.showAlbum,
      showYear: map['showYear'] as bool? ?? d.showYear,
      showBranding: map['showBranding'] as bool? ?? d.showBranding,
      showTechnicalIds: map['showTechnicalIds'] as bool? ?? d.showTechnicalIds,
      typography:
          SongShareTypography.values.asNameMap()[map['typography']] ??
          d.typography,
      textColor:
          SongShareTextColor.values.asNameMap()[map['textColor']] ??
          d.textColor,
    );
  }

  static Future<SongShareStyle> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return const SongShareStyle();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return SongShareStyle.fromJson(decoded);
      }
      return const SongShareStyle();
    } catch (_) {
      return const SongShareStyle();
    }
  }

  Future<void> save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(toJson()));
    } catch (_) {}
  }
}
