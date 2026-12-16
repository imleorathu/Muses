import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:muses/features/song_share/data/social_story_share_channel.dart';
import 'package:muses/features/song_share/data/song_share_metadata_service.dart';
import 'package:muses/features/song_share/presentation/song_share_style.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/utils/text_direction.dart';
import 'package:muses/widgets/player_artwork.dart';

/// Logical 9:16 portrait canvas captured at [songShareCardPixelRatio] (3.0)
/// to produce an exact 1080 x 1920 PNG for Instagram Stories and other social
/// media apps.
const Size songShareCardLogicalSize = Size(360, 640);
const double songShareCardPixelRatio = 3.0;

/// Derives two luminous pastel gradient stops from [coverColor] so the blurred
/// artwork background blends naturally with the album cover.
(Color, Color) songSharePastelColors(
  Color? coverColor, {
  SongShareGradientPreset preset = SongShareGradientPreset.pastel,
}) {
  if (preset == SongShareGradientPreset.monochrome) {
    return (const Color(0xFF2B2B31), const Color(0xFF121216));
  }
  if (preset == SongShareGradientPreset.sunset) {
    return (const Color(0xFFF39C7B), const Color(0xFF9C519C));
  }
  if (preset == SongShareGradientPreset.mesh && coverColor != null) {
    final hsl = HSLColor.fromColor(coverColor);
    final top = hsl
        .withHue((hsl.hue - 38 + 360) % 360)
        .withSaturation(hsl.saturation.clamp(0.45, 0.80))
        .withLightness(0.56)
        .toColor();
    final bottom = hsl
        .withHue((hsl.hue + 48) % 360)
        .withSaturation(hsl.saturation.clamp(0.40, 0.76))
        .withLightness(0.38)
        .toColor();
    return (top, bottom);
  }
  if (coverColor == null) {
    return switch (preset) {
      SongShareGradientPreset.vivid || SongShareGradientPreset.mesh => (
        const Color(0xFFD888B5),
        const Color(0xFF7D93D6),
      ),
      _ => (const Color(0xFFE7C7B8), const Color(0xFFD7B6D9)),
    };
  }
  final hsl = HSLColor.fromColor(coverColor);
  final saturation = switch (preset) {
    SongShareGradientPreset.vivid => hsl.saturation.clamp(0.42, 0.78),
    SongShareGradientPreset.auto => hsl.saturation.clamp(0.24, 0.58),
    _ => hsl.saturation < 0.08 ? 0.08 : hsl.saturation.clamp(0.28, 0.56),
  };
  final (topL, bottomL) = switch (preset) {
    SongShareGradientPreset.vivid => (
      hsl.lightness.clamp(0.46, 0.64),
      hsl.lightness.clamp(0.32, 0.52),
    ),
    SongShareGradientPreset.auto => (
      hsl.lightness.clamp(0.40, 0.68),
      hsl.lightness.clamp(0.28, 0.56),
    ),
    _ => (hsl.lightness.clamp(0.64, 0.78), hsl.lightness.clamp(0.56, 0.72)),
  };
  final top = hsl
      .withHue((hsl.hue - 14 + 360) % 360)
      .withSaturation(saturation)
      .withLightness(topL)
      .toColor();
  final bottom = hsl
      .withHue((hsl.hue + 18) % 360)
      .withSaturation((saturation * 0.92).clamp(0.08, 0.72))
      .withLightness(bottomL)
      .toColor();
  return (top, bottom);
}

/// Portrait 9:16 social sharing card. With the default [SongShareStyle] this
/// renders the Apple Music-inspired white rounded card over a heavily blurred
/// pastel artwork background with Muses branding, and supports full template
/// and style customization.
class SongShareCard extends StatelessWidget {
  const SongShareCard({
    super.key,
    required this.data,
    this.metadata,
    this.style = const SongShareStyle(),
    this.coverColor,
    this.artworkOverride,
  });

  final SongShareData data;
  final SongMetadataDetails? metadata;
  final SongShareStyle style;

  /// Extracted cover color used to tint the backdrop gradient and accent text.
  final Color? coverColor;

  /// Optional widget override for testing square, rectangular, or missing art.
  @visibleForTesting
  final Widget? artworkOverride;

  bool get _hasArtSource =>
      artworkOverride != null ||
      (data.artUri != null && data.artUri!.trim().isNotEmpty) ||
      (data.songFile != null && data.songFile!.trim().isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final (topTone, bottomTone) = songSharePastelColors(
      coverColor,
      preset: style.backgroundGradient,
    );
    final resolvedTitle = (metadata?.title ?? data.title).trim();
    final titleText = resolvedTitle.isEmpty
        ? context.l10n.appName
        : resolvedTitle;
    final artistText = (metadata?.artist ?? data.artist).trim();
    final albumText = (metadata?.album ?? data.album ?? '').trim();
    final yearText = (metadata?.releaseYear ?? data.releaseYear ?? '').trim();
    final textDirection =
        strongTextDirection(titleText) ?? Directionality.of(context);

    final baseY = switch (style.cardPosition) {
      SongShareCardPosition.top => -0.45,
      SongShareCardPosition.center => 0.0,
      SongShareCardPosition.bottom => 0.45,
    };
    final alignment = Alignment(
      style.cardOffsetX.clamp(-0.85, 0.85),
      (baseY + style.cardOffsetY).clamp(-0.92, 0.92),
    );

    return MediaQuery.withNoTextScaling(
      child: SizedBox.fromSize(
        size: songShareCardLogicalSize,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _CustomizableBackdrop(
              data: data,
              style: style,
              topTone: topTone,
              bottomTone: bottomTone,
              hasArtSource: _hasArtSource,
              artworkOverride: artworkOverride,
            ),
            Align(
              alignment: alignment,
              child: Transform.scale(
                scale: style.cardScale.clamp(0.65, 1.30),
                child: _FloatingSongCard(
                  data: data,
                  metadata: metadata,
                  style: style,
                  title: titleText,
                  artist: artistText,
                  album: albumText,
                  year: yearText,
                  topTone: topTone,
                  bottomTone: bottomTone,
                  coverColor: coverColor,
                  textDirection: textDirection,
                  artworkOverride: artworkOverride,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CustomizableBackdrop extends StatelessWidget {
  const _CustomizableBackdrop({
    required this.data,
    required this.style,
    required this.topTone,
    required this.bottomTone,
    required this.hasArtSource,
    this.artworkOverride,
  });

  final SongShareData data;
  final SongShareStyle style;
  final Color topTone;
  final Color bottomTone;
  final bool hasArtSource;
  final Widget? artworkOverride;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final blurSigma = style.backgroundBlur.clamp(0.0, 60.0);
    final showGradientOverlay =
        style.backgroundGradient != SongShareGradientPreset.none;
    final isDarkPreset =
        style.backgroundGradient == SongShareGradientPreset.monochrome;

    return RepaintBoundary(
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [topTone, bottomTone],
                ),
              ),
            ),
            if (style.useBackgroundArtwork && hasArtSource)
              blurSigma > 0.5
                  ? ImageFiltered(
                      imageFilter: ImageFilter.blur(
                        sigmaX: blurSigma,
                        sigmaY: blurSigma,
                        tileMode: TileMode.mirror,
                      ),
                      child: Transform.scale(
                        scale: 1.38,
                        child:
                            artworkOverride ??
                            PlayerArtwork(
                              artUri: data.artUri,
                              songFile: data.songFile,
                              colorScheme: scheme,
                              cacheWidth: 360,
                              iconSize: 64,
                            ),
                      ),
                    )
                  : Transform.scale(
                      scale: 1.05,
                      child:
                          artworkOverride ??
                          PlayerArtwork(
                            artUri: data.artUri,
                            songFile: data.songFile,
                            colorScheme: scheme,
                            cacheWidth: 540,
                            iconSize: 64,
                          ),
                    ),
            if (showGradientOverlay)
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isDarkPreset
                        ? [
                            const Color(0x73000000),
                            const Color(0x55000000),
                            const Color(0x8A000000),
                          ]
                        : [
                            topTone.withValues(alpha: 0.34),
                            Colors.white.withValues(alpha: 0.14),
                            bottomTone.withValues(alpha: 0.36),
                          ],
                    stops: const [0.0, 0.48, 1.0],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FloatingSongCard extends StatelessWidget {
  const _FloatingSongCard({
    required this.data,
    required this.metadata,
    required this.style,
    required this.title,
    required this.artist,
    required this.album,
    required this.year,
    required this.topTone,
    required this.bottomTone,
    required this.coverColor,
    required this.textDirection,
    this.artworkOverride,
  });

  final SongShareData data;
  final SongMetadataDetails? metadata;
  final SongShareStyle style;
  final String title;
  final String artist;
  final String album;
  final String year;
  final Color topTone;
  final Color bottomTone;
  final Color? coverColor;
  final TextDirection textDirection;
  final Widget? artworkOverride;

  static const _cardWidth = 246.0;

  (Color, Color, Color) _resolveTextColors() {
    final darkCard =
        style.cardAppearance == SongShareCardAppearance.dark ||
        style.cardAppearance == SongShareCardAppearance.frosted ||
        style.cardAppearance == SongShareCardAppearance.transparent;

    switch (style.textColor) {
      case SongShareTextColor.dark:
        return (
          const Color(0xFF111113),
          const Color(0xFF2C2C2E),
          const Color(0xFF8E8E93),
        );
      case SongShareTextColor.light:
        return (
          Colors.white,
          Colors.white.withValues(alpha: 0.84),
          Colors.white.withValues(alpha: 0.64),
        );
      case SongShareTextColor.accent:
        final base = coverColor ?? topTone;
        final hsl = HSLColor.fromColor(base);
        final primary = hsl
            .withSaturation(hsl.saturation.clamp(0.45, 0.85))
            .withLightness(darkCard ? 0.82 : 0.28)
            .toColor();
        return (
          primary,
          primary.withValues(alpha: 0.8),
          primary.withValues(alpha: 0.62),
        );
      case SongShareTextColor.auto:
        if (darkCard) {
          return (
            Colors.white,
            Colors.white.withValues(alpha: 0.82),
            Colors.white.withValues(alpha: 0.62),
          );
        }
        return (
          const Color(0xFF111113),
          const Color(0xFF2C2C2E),
          const Color(0xFF98989F),
        );
    }
  }

  TextStyle _titleStyle(Color color) => switch (style.typography) {
    SongShareTypography.modern => TextStyle(
      color: color,
      fontSize: 15.5,
      fontWeight: FontWeight.w700,
      height: 1.18,
      letterSpacing: -0.25,
    ),
    SongShareTypography.editorial => TextStyle(
      color: color,
      fontFamily: 'serif',
      fontSize: 16.5,
      fontWeight: FontWeight.w600,
      height: 1.2,
      letterSpacing: -0.1,
    ),
    SongShareTypography.bold => TextStyle(
      color: color,
      fontSize: 17.0,
      fontWeight: FontWeight.w800,
      height: 1.14,
      letterSpacing: -0.35,
    ),
    SongShareTypography.mono => TextStyle(
      color: color,
      fontFamily: 'monospace',
      fontSize: 14.0,
      fontWeight: FontWeight.w700,
      height: 1.24,
      letterSpacing: -0.2,
    ),
  };

  TextStyle _subtitleStyle(Color color) => switch (style.typography) {
    SongShareTypography.editorial => TextStyle(
      color: color,
      fontFamily: 'serif',
      fontSize: 13.5,
      fontWeight: FontWeight.w400,
      height: 1.22,
    ),
    SongShareTypography.mono => TextStyle(
      color: color,
      fontFamily: 'monospace',
      fontSize: 12.0,
      fontWeight: FontWeight.w400,
      height: 1.25,
    ),
    _ => TextStyle(
      color: color,
      fontSize: 13.5,
      fontWeight: FontWeight.w400,
      height: 1.22,
      letterSpacing: -0.1,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasArt =
        artworkOverride != null ||
        (data.artUri != null && data.artUri!.trim().isNotEmpty) ||
        (data.songFile != null && data.songFile!.trim().isNotEmpty);
    final (primaryText, secondaryText, mutedText) = _resolveTextColors();

    final albumLineParts = <String>[
      if (style.showAlbum && album.isNotEmpty) album,
      if (style.showYear && year.isNotEmpty) year,
    ];
    final albumLine = albumLineParts.join(' · ');

    final technicalLine = style.showTechnicalIds && metadata?.isrc != null
        ? 'ISRC ${metadata!.isrc}'
        : '';

    final crossAlign = switch (style.textAlign) {
      TextAlign.center => CrossAxisAlignment.center,
      TextAlign.end || TextAlign.right => CrossAxisAlignment.end,
      _ => CrossAxisAlignment.start,
    };

    final radius = style.cardRadius.clamp(0.0, 32.0);
    final shadowAlpha = (style.cardShadow.clamp(0.0, 1.0) * 0.28);
    final isCompact = style.cardLayout == SongShareLayout.compact;
    final isVinyl = style.cardLayout == SongShareLayout.vinyl;
    final cardWidth = isCompact ? 304.0 : _cardWidth;
    final innerArtWidth = isCompact
        ? 86.0 * style.artworkScale.clamp(0.78, 1.0)
        : (cardWidth - 28) * style.artworkScale.clamp(0.78, 1.0);
    final artBorderRadius = switch (style.artworkShape) {
      SongShareArtworkShape.sharp => 2.0,
      SongShareArtworkShape.circle => innerArtWidth / 2,
      SongShareArtworkShape.rounded => isVinyl ? innerArtWidth / 2 : 8.0,
    };

    final BoxDecoration decoration = switch (style.cardAppearance) {
      SongShareCardAppearance.white => BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: shadowAlpha <= 0.01
            ? const []
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: shadowAlpha),
                  blurRadius: 34,
                  spreadRadius: -2,
                  offset: const Offset(0, 14),
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: shadowAlpha * 0.45),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
      ),
      SongShareCardAppearance.frosted => BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.34),
          width: 1.1,
        ),
        boxShadow: shadowAlpha <= 0.01
            ? const []
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: shadowAlpha),
                  blurRadius: 30,
                  offset: const Offset(0, 14),
                ),
              ],
      ),
      SongShareCardAppearance.dark => BoxDecoration(
        color: const Color(0xFF16161B),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.08),
          width: 1,
        ),
        boxShadow: shadowAlpha <= 0.01
            ? const []
            : [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: (shadowAlpha * 1.4).clamp(0.0, 0.55),
                  ),
                  blurRadius: 34,
                  offset: const Offset(0, 16),
                ),
              ],
      ),
      SongShareCardAppearance.transparent => const BoxDecoration(),
    };

    final artworkBox = SizedBox.square(
      dimension: innerArtWidth,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(artBorderRadius),
          border: isVinyl
              ? Border.all(
                  color: Colors.black.withValues(alpha: 0.45),
                  width: 4,
                )
              : null,
          boxShadow: shadowAlpha <= 0.01
              ? const []
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: shadowAlpha * 0.8),
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(artBorderRadius),
          child: Stack(
            fit: StackFit.expand,
            children: [
              AspectRatio(
                aspectRatio: 1,
                child: hasArt
                    ? FittedBox(
                        fit: BoxFit.cover,
                        clipBehavior: Clip.hardEdge,
                        child: SizedBox.square(
                          dimension: innerArtWidth,
                          child:
                              artworkOverride ??
                              PlayerArtwork(
                                artUri: data.artUri,
                                songFile: data.songFile,
                                colorScheme: scheme,
                                cacheWidth: 900,
                                iconSize: 64,
                              ),
                        ),
                      )
                    : _MusesArtworkPlaceholder(
                        topPastel: topTone,
                        bottomPastel: bottomTone,
                      ),
              ),
              if (isVinyl)
                Center(
                  child: Container(
                    width: innerArtWidth * 0.16,
                    height: innerArtWidth * 0.16,
                    decoration: BoxDecoration(
                      color: const Color(0xFF141418),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.45),
                        width: 2,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    final textWidgets = <Widget>[
      if (style.showTitle)
        Text(
          title,
          textAlign: style.textAlign,
          textDirection: textDirection,
          maxLines: isCompact ? 2 : 3,
          overflow: TextOverflow.ellipsis,
          style: _titleStyle(primaryText),
        ),
      if (style.showArtist && artist.isNotEmpty) ...[
        const SizedBox(height: 3),
        Text(
          artist,
          textAlign: style.textAlign,
          textDirection: strongTextDirection(artist) ?? textDirection,
          maxLines: isCompact ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          style: _subtitleStyle(secondaryText),
        ),
      ],
      if (albumLine.isNotEmpty) ...[
        const SizedBox(height: 3),
        Text(
          albumLine,
          textAlign: style.textAlign,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: mutedText,
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            height: 1.2,
          ),
        ),
      ],
      if (technicalLine.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(
          technicalLine,
          textAlign: style.textAlign,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: mutedText,
            fontFamily: 'monospace',
            fontSize: 9.5,
            letterSpacing: 0.3,
          ),
        ),
      ],
      if (style.showBranding) ...[
        SizedBox(height: isCompact ? 8 : 11),
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Image.asset(
              'assets/images/logo-transparent.png',
              width: 15,
              height: 15,
              color: mutedText,
              errorBuilder: (_, _, _) =>
                  Icon(Icons.music_note_rounded, size: 14, color: mutedText),
            ),
            const SizedBox(width: 5),
            Text(
              context.l10n.appName,
              style: TextStyle(
                color: mutedText,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.15,
              ),
            ),
          ],
        ),
      ],
    ];

    final bottomPadding = style.template == SongShareTemplate.polaroid
        ? 24.0
        : 15.0;

    return Container(
      width: cardWidth,
      padding: EdgeInsets.fromLTRB(14, 14, 14, bottomPadding),
      decoration: decoration,
      child: isCompact
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                artworkBox,
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: crossAlign,
                    children: textWidgets,
                  ),
                ),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: crossAlign,
              children: [
                Center(child: artworkBox),
                if (style.showTitle) const SizedBox(height: 14),
                ...textWidgets,
              ],
            ),
    );
  }
}

class _MusesArtworkPlaceholder extends StatelessWidget {
  const _MusesArtworkPlaceholder({
    required this.topPastel,
    required this.bottomPastel,
  });

  final Color topPastel;
  final Color bottomPastel;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [topPastel, bottomPastel],
      ),
    ),
    child: Center(
      child: Image.asset(
        'assets/images/logo-transparent.png',
        width: 72,
        height: 72,
        color: Colors.white.withValues(alpha: 0.9),
        errorBuilder: (_, _, _) => Icon(
          Icons.music_note_rounded,
          size: 64,
          color: Colors.white.withValues(alpha: 0.9),
        ),
      ),
    ),
  );
}
