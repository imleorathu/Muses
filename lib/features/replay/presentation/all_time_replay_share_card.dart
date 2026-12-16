import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:muses/features/replay/application/all_time_replay_provider.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/utils/text_direction.dart';
import 'package:muses/widgets/player_artwork.dart';

/// Logical 9:16 canvas captured at 3.0x = exact 1080 x 1920 PNG.
const Size replayShareCardLogicalSize = Size(360, 640);
const double replayShareCardPixelRatio = 3.0;

/// Visual layouts inspired by the uploaded Replay reference.
enum ReplayShareCardVariant {
  /// Centered square artwork with concentric rings inside the framed card.
  framedRings,

  /// Full-bleed artwork spotlight inside the framed card.
  spotlight,
}

/// Outer canvas background treatment.
enum ReplayShareBackgroundMode {
  /// Full-bleed blurred album artwork tinted with the artwork's own shades.
  blurredArtwork,

  /// Smooth multi-stop gradient derived strictly from the album art shades.
  artworkShades,

  /// Classic deep cinematic teal from the reference design.
  cinematicTeal,

  /// Deep monochrome midnight backdrop.
  midnight,
}

/// Frame appearance around the inner Replay card.
enum ReplayShareFrameStyle { white, dark, glass }

/// Primary stat emphasized at the bottom of the Replay share card.
enum ReplayShareMetricFocus { playCount, listeningTime }

/// Complete customization and finger-gesture state for [AllTimeReplayShareCard].
class ReplayShareStyle {
  const ReplayShareStyle({
    this.variant = ReplayShareCardVariant.framedRings,
    this.backgroundMode = ReplayShareBackgroundMode.blurredArtwork,
    this.frameStyle = ReplayShareFrameStyle.white,
    this.metricFocus = ReplayShareMetricFocus.playCount,
    this.backgroundBlur = 38.0,
    this.cardRadius = 28.0,
    this.showRings = true,
    this.showArtist = true,
    this.showDuration = true,
    this.showRank = true,
    this.cardScale = 1.0,
    this.cardOffsetX = 0.0,
    this.cardOffsetY = 0.0,
  });

  final ReplayShareCardVariant variant;
  final ReplayShareBackgroundMode backgroundMode;
  final ReplayShareFrameStyle frameStyle;
  final ReplayShareMetricFocus metricFocus;
  final double backgroundBlur;
  final double cardRadius;
  final bool showRings;
  final bool showArtist;
  final bool showDuration;
  final bool showRank;
  final double cardScale;
  final double cardOffsetX;
  final double cardOffsetY;

  bool get hasCustomTransform =>
      (cardScale - 1.0).abs() > 0.01 ||
      cardOffsetX.abs() > 0.01 ||
      cardOffsetY.abs() > 0.01;

  ReplayShareStyle resetTransform() =>
      copyWith(cardScale: 1.0, cardOffsetX: 0.0, cardOffsetY: 0.0);

  ReplayShareStyle copyWith({
    ReplayShareCardVariant? variant,
    ReplayShareBackgroundMode? backgroundMode,
    ReplayShareFrameStyle? frameStyle,
    ReplayShareMetricFocus? metricFocus,
    double? backgroundBlur,
    double? cardRadius,
    bool? showRings,
    bool? showArtist,
    bool? showDuration,
    bool? showRank,
    double? cardScale,
    double? cardOffsetX,
    double? cardOffsetY,
  }) => ReplayShareStyle(
    variant: variant ?? this.variant,
    backgroundMode: backgroundMode ?? this.backgroundMode,
    frameStyle: frameStyle ?? this.frameStyle,
    metricFocus: metricFocus ?? this.metricFocus,
    backgroundBlur: (backgroundBlur ?? this.backgroundBlur).clamp(0.0, 60.0),
    cardRadius: (cardRadius ?? this.cardRadius).clamp(8.0, 36.0),
    showRings: showRings ?? this.showRings,
    showArtist: showArtist ?? this.showArtist,
    showDuration: showDuration ?? this.showDuration,
    showRank: showRank ?? this.showRank,
    cardScale: (cardScale ?? this.cardScale).clamp(0.65, 1.25),
    cardOffsetX: (cardOffsetX ?? this.cardOffsetX).clamp(-0.85, 0.85),
    cardOffsetY: (cardOffsetY ?? this.cardOffsetY).clamp(-0.85, 0.85),
  );
}

/// Derives deep, mid, and glow shades from the album art's [coverColor].
({Color deep, Color mid, Color glow}) replayArtworkShades(
  Color? coverColor, {
  required ReplayShareBackgroundMode mode,
}) {
  if (mode == ReplayShareBackgroundMode.cinematicTeal) {
    return (
      deep: const Color(0xFF07131A),
      mid: const Color(0xFF102E3B),
      glow: const Color(0xFF1F586A),
    );
  }
  if (mode == ReplayShareBackgroundMode.midnight) {
    return (
      deep: const Color(0xFF09090D),
      mid: const Color(0xFF171720),
      glow: const Color(0xFF2B2B3A),
    );
  }
  if (coverColor == null) {
    return (
      deep: const Color(0xFF07131A),
      mid: const Color(0xFF102E3B),
      glow: const Color(0xFF1F586A),
    );
  }
  final hsl = HSLColor.fromColor(coverColor);
  final deep = hsl
      .withLightness((hsl.lightness * 0.42).clamp(0.08, 0.34))
      .toColor();
  final mid = hsl.withLightness(hsl.lightness.clamp(0.18, 0.56)).toColor();
  final glow = hsl
      .withLightness((hsl.lightness * 1.18).clamp(0.26, 0.68))
      .toColor();
  return (deep: deep, mid: mid, glow: glow);
}

/// Formats play count elegantly for the top-right `REPLAY <count>` badge.
String formatReplayBadgeCount(int plays) {
  if (plays >= 10000) {
    return '${(plays / 1000).toStringAsFixed(0)}K';
  }
  if (plays >= 1000) {
    return '${(plays / 1000).toStringAsFixed(1)}K';
  }
  return plays.toString();
}

/// Formats total listened duration cleanly for the secondary stat line.
String formatReplayDuration(int milliseconds) {
  final minutes = (milliseconds / 60000).round();
  if (minutes < 60) {
    final safe = math.max(1, minutes);
    return '$safe ${safe == 1 ? 'Minute' : 'Minutes'}';
  }
  final hours = milliseconds / 3600000.0;
  if (hours >= 10) {
    return '${hours.round()} Hours';
  }
  final formatted = hours.toStringAsFixed(1);
  return formatted.endsWith('.0')
      ? '${hours.round()} ${hours.round() == 1 ? 'Hour' : 'Hours'}'
      : '$formatted Hours';
}

/// 9:16 All-Time Replay share card with blurred album-art / shade-matched
/// backdrop, customizable framed card, and finger drag/pinch positioning.
class AllTimeReplayShareCard extends StatelessWidget {
  const AllTimeReplayShareCard({
    super.key,
    required this.song,
    this.style = const ReplayShareStyle(),
    this.coverColor,
    this.artworkOverride,
  });

  final AllTimeReplaySong song;
  final ReplayShareStyle style;
  final Color? coverColor;

  @visibleForTesting
  final Widget? artworkOverride;

  bool get _hasArtwork =>
      artworkOverride != null ||
      (song.resolvedArtUri != null && song.resolvedArtUri!.isNotEmpty) ||
      (song.playableSource != null && song.playableSource!.isNotEmpty);

  String get _rankDescriptor {
    if (!style.showRank) return 'All-Time Replay highlight';
    if (song.rank <= 1) return 'Your most played song of all time is';
    return 'Your #${song.rank} most played song of all time is';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final titleDir =
        strongTextDirection(song.title) ?? Directionality.of(context);
    final badgeCount = formatReplayBadgeCount(song.plays);
    final playsLabel = '${song.plays} ${song.plays == 1 ? 'Time' : 'Times'}';
    final durationLabel = formatReplayDuration(song.milliseconds);
    final hasDuration = song.milliseconds >= 60000;

    final primaryMetricLine =
        style.metricFocus == ReplayShareMetricFocus.listeningTime && hasDuration
        ? durationLabel
        : playsLabel;
    final primaryMetricPrompt =
        style.metricFocus == ReplayShareMetricFocus.listeningTime && hasDuration
        ? "You've listened to this song for"
        : "You've played this song";
    final secondaryFootnote = !style.showDuration
        ? null
        : style.metricFocus == ReplayShareMetricFocus.playCount && hasDuration
        ? '$durationLabel listened'
        : style.metricFocus == ReplayShareMetricFocus.listeningTime
        ? 'Played $playsLabel'
        : null;

    final shades = replayArtworkShades(coverColor, mode: style.backgroundMode);
    final outerRadius = style.cardRadius.clamp(8.0, 36.0);
    final innerRadius = (outerRadius - 8.0).clamp(4.0, 28.0);
    final isDarkFrame = style.frameStyle == ReplayShareFrameStyle.dark;
    final isGlassFrame = style.frameStyle == ReplayShareFrameStyle.glass;
    final headerTextColor = isDarkFrame || isGlassFrame
        ? Colors.white
        : const Color(0xFF111114);
    final headerReplayLabelColor = isDarkFrame || isGlassFrame
        ? Colors.white.withValues(alpha: 0.84)
        : const Color(0xFF232328);

    final frameDecoration = switch (style.frameStyle) {
      ReplayShareFrameStyle.white => BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(outerRadius),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.48),
            blurRadius: 36,
            spreadRadius: -2,
            offset: const Offset(0, 18),
          ),
        ],
      ),
      ReplayShareFrameStyle.dark => BoxDecoration(
        color: const Color(0xFF15171D),
        borderRadius: BorderRadius.circular(outerRadius),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.56),
            blurRadius: 38,
            offset: const Offset(0, 18),
          ),
        ],
      ),
      ReplayShareFrameStyle.glass => BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(outerRadius),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.34),
          width: 1.1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.36),
            blurRadius: 34,
            offset: const Offset(0, 16),
          ),
        ],
      ),
    };

    return MediaQuery.withNoTextScaling(
      child: SizedBox.fromSize(
        size: replayShareCardLogicalSize,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Outer background: blurred album art OR artwork-derived shades
            _ReplayOuterBackdrop(
              song: song,
              style: style,
              shades: shades,
              hasArtwork: _hasArtwork,
              scheme: scheme,
              artworkOverride: artworkOverride,
            ),
            // Movable & pinch-resizable framed Replay card
            Align(
              alignment: Alignment(
                style.cardOffsetX.clamp(-0.85, 0.85),
                style.cardOffsetY.clamp(-0.85, 0.85),
              ),
              child: Transform.scale(
                scale: style.cardScale.clamp(0.65, 1.25),
                child: Container(
                  width: 298,
                  height: 496,
                  decoration: frameDecoration,
                  padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Header band: Muses top-left, REPLAY <count> top-right
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Image.asset(
                              'assets/images/logo-transparent.png',
                              width: 17,
                              height: 17,
                              color: headerTextColor,
                              errorBuilder: (_, _, _) => Icon(
                                Icons.music_note_rounded,
                                size: 16,
                                color: headerTextColor,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              context.l10n.appName,
                              style: TextStyle(
                                color: headerTextColor,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.35,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              'REPLAY',
                              style: TextStyle(
                                color: headerReplayLabelColor,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w400,
                                letterSpacing: 0.8,
                              ),
                            ),
                            const SizedBox(width: 5),
                            ShaderMask(
                              blendMode: BlendMode.srcIn,
                              shaderCallback: (bounds) => const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Color(0xFFFF6B35),
                                  Color(0xFFFF2D78),
                                  Color(0xFF7B4DFF),
                                  Color(0xFF1CC8E8),
                                ],
                              ).createShader(bounds),
                              child: Text(
                                badgeCount,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 28,
                                  fontWeight: FontWeight.w900,
                                  height: 0.95,
                                  letterSpacing: -1.1,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Inner dark artwork-shaded rounded card
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(innerRadius),
                          child:
                              style.variant == ReplayShareCardVariant.spotlight
                              ? _SpotlightInnerCard(
                                  song: song,
                                  style: style,
                                  hasArtwork: _hasArtwork,
                                  scheme: scheme,
                                  shades: shades,
                                  titleDir: titleDir,
                                  rankDescriptor: _rankDescriptor,
                                  primaryMetricPrompt: primaryMetricPrompt,
                                  primaryMetricLine: primaryMetricLine,
                                  secondaryFootnote: secondaryFootnote,
                                  artworkOverride: artworkOverride,
                                )
                              : _FramedRingsInnerCard(
                                  song: song,
                                  style: style,
                                  hasArtwork: _hasArtwork,
                                  scheme: scheme,
                                  shades: shades,
                                  titleDir: titleDir,
                                  rankDescriptor: _rankDescriptor,
                                  primaryMetricPrompt: primaryMetricPrompt,
                                  primaryMetricLine: primaryMetricLine,
                                  secondaryFootnote: secondaryFootnote,
                                  artworkOverride: artworkOverride,
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReplayOuterBackdrop extends StatelessWidget {
  const _ReplayOuterBackdrop({
    required this.song,
    required this.style,
    required this.shades,
    required this.hasArtwork,
    required this.scheme,
    this.artworkOverride,
  });

  final AllTimeReplaySong song;
  final ReplayShareStyle style;
  final ({Color deep, Color mid, Color glow}) shades;
  final bool hasArtwork;
  final ColorScheme scheme;
  final Widget? artworkOverride;

  @override
  Widget build(BuildContext context) {
    final useBlurArt =
        style.backgroundMode == ReplayShareBackgroundMode.blurredArtwork &&
        hasArtwork;
    final sigma = style.backgroundBlur.clamp(0.0, 60.0);

    return ClipRect(
      child: useBlurArt
          ? (sigma > 0.5
                ? ImageFiltered(
                    imageFilter: ImageFilter.blur(
                      sigmaX: sigma,
                      sigmaY: sigma,
                      tileMode: TileMode.mirror,
                    ),
                    child: Transform.scale(
                      scale: 1.32,
                      child: _ReplayArtworkImage(
                        song: song,
                        hasArtwork: hasArtwork,
                        scheme: scheme,
                        accent: shades.glow,
                        artworkOverride: artworkOverride,
                      ),
                    ),
                  )
                : Transform.scale(
                    scale: 1.06,
                    child: _ReplayArtworkImage(
                      song: song,
                      hasArtwork: hasArtwork,
                      scheme: scheme,
                      accent: shades.glow,
                      artworkOverride: artworkOverride,
                    ),
                  ))
          : Stack(
              fit: StackFit.expand,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [shades.deep, shades.mid, shades.deep],
                      stops: const [0.0, 0.52, 1.0],
                    ),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        shades.mid.withValues(alpha: 0.25),
                        shades.deep.withValues(alpha: 0.55),
                      ],
                    ),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0.68, -0.22),
                      radius: 1.08,
                      colors: [
                        shades.glow.withValues(alpha: 0.72),
                        shades.mid.withValues(alpha: 0.20),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.52, 1.0],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _FramedRingsInnerCard extends StatelessWidget {
  const _FramedRingsInnerCard({
    required this.song,
    required this.style,
    required this.hasArtwork,
    required this.scheme,
    required this.shades,
    required this.titleDir,
    required this.rankDescriptor,
    required this.primaryMetricPrompt,
    required this.primaryMetricLine,
    required this.secondaryFootnote,
    this.artworkOverride,
  });

  final AllTimeReplaySong song;
  final ReplayShareStyle style;
  final bool hasArtwork;
  final ColorScheme scheme;
  final ({Color deep, Color mid, Color glow}) shades;
  final TextDirection titleDir;
  final String rankDescriptor;
  final String primaryMetricPrompt;
  final String primaryMetricLine;
  final String? secondaryFootnote;
  final Widget? artworkOverride;

  @override
  Widget build(BuildContext context) {
    final useRawBlur =
        style.backgroundMode == ReplayShareBackgroundMode.blurredArtwork &&
        hasArtwork;
    final sigma = style.backgroundBlur.clamp(0.0, 60.0);

    return Stack(
      fit: StackFit.expand,
      children: [
        if (useRawBlur)
          ClipRect(
            child: sigma > 0.5
                ? ImageFiltered(
                    imageFilter: ImageFilter.blur(
                      sigmaX: sigma,
                      sigmaY: sigma,
                      tileMode: TileMode.mirror,
                    ),
                    child: Transform.scale(
                      scale: 1.32,
                      child: _ReplayArtworkImage(
                        song: song,
                        hasArtwork: hasArtwork,
                        scheme: scheme,
                        accent: shades.glow,
                        artworkOverride: artworkOverride,
                      ),
                    ),
                  )
                : Transform.scale(
                    scale: 1.06,
                    child: _ReplayArtworkImage(
                      song: song,
                      hasArtwork: hasArtwork,
                      scheme: scheme,
                      accent: shades.glow,
                      artworkOverride: artworkOverride,
                    ),
                  ),
          )
        else
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [shades.glow, shades.mid, shades.deep],
                stops: const [0.0, 0.52, 1.0],
              ),
            ),
          ),
        if (style.showRings)
          CustomPaint(
            painter: _ConcentricRingsPainter(
              centerFraction: const Offset(0.5, 0.37),
              color: Colors.white.withValues(alpha: 0.14),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 28, 18, 22),
          child: Column(
            children: [
              Container(
                width: 174,
                height: 174,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.48),
                      blurRadius: 24,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: _ReplayArtworkImage(
                    song: song,
                    hasArtwork: hasArtwork,
                    scheme: scheme,
                    accent: shades.glow,
                    artworkOverride: artworkOverride,
                  ),
                ),
              ),
              const Spacer(),
              _ReplayStatTextBlock(
                song: song,
                showArtist: style.showArtist,
                titleDir: titleDir,
                rankDescriptor: rankDescriptor,
                primaryMetricPrompt: primaryMetricPrompt,
                primaryMetricLine: primaryMetricLine,
                secondaryFootnote: secondaryFootnote,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SpotlightInnerCard extends StatelessWidget {
  const _SpotlightInnerCard({
    required this.song,
    required this.style,
    required this.hasArtwork,
    required this.scheme,
    required this.shades,
    required this.titleDir,
    required this.rankDescriptor,
    required this.primaryMetricPrompt,
    required this.primaryMetricLine,
    required this.secondaryFootnote,
    this.artworkOverride,
  });

  final AllTimeReplaySong song;
  final ReplayShareStyle style;
  final bool hasArtwork;
  final ColorScheme scheme;
  final ({Color deep, Color mid, Color glow}) shades;
  final TextDirection titleDir;
  final String rankDescriptor;
  final String primaryMetricPrompt;
  final String primaryMetricLine;
  final String? secondaryFootnote;
  final Widget? artworkOverride;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        _ReplayArtworkImage(
          song: song,
          hasArtwork: hasArtwork,
          scheme: scheme,
          accent: shades.glow,
          artworkOverride: artworkOverride,
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                shades.deep.withValues(alpha: 0.30),
                shades.deep.withValues(alpha: 0.88),
                const Color(0xFF060B10),
              ],
              stops: const [0.0, 0.42, 0.72, 1.0],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 24, 18, 22),
          child: Column(
            children: [
              const Spacer(),
              _ReplayStatTextBlock(
                song: song,
                showArtist: style.showArtist,
                titleDir: titleDir,
                rankDescriptor: rankDescriptor,
                primaryMetricPrompt: primaryMetricPrompt,
                primaryMetricLine: primaryMetricLine,
                secondaryFootnote: secondaryFootnote,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ReplayStatTextBlock extends StatelessWidget {
  const _ReplayStatTextBlock({
    required this.song,
    required this.showArtist,
    required this.titleDir,
    required this.rankDescriptor,
    required this.primaryMetricPrompt,
    required this.primaryMetricLine,
    required this.secondaryFootnote,
  });

  final AllTimeReplaySong song;
  final bool showArtist;
  final TextDirection titleDir;
  final String rankDescriptor;
  final String primaryMetricPrompt;
  final String primaryMetricLine;
  final String? secondaryFootnote;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          rankDescriptor,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.78),
            fontSize: 11.5,
            fontWeight: FontWeight.w400,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          song.title,
          textAlign: TextAlign.center,
          textDirection: titleDir,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 21.5,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            height: 1.12,
          ),
        ),
        if (showArtist && song.artist.trim().isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            song.artist,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.80),
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
        const SizedBox(height: 14),
        Text(
          primaryMetricPrompt,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.74),
            fontSize: 11.5,
            fontWeight: FontWeight.w400,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          primaryMetricLine,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 23,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            height: 1.08,
          ),
        ),
        if (secondaryFootnote != null) ...[
          const SizedBox(height: 4),
          Text(
            secondaryFootnote!,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.64),
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ],
    );
  }
}

class _ReplayArtworkImage extends StatelessWidget {
  const _ReplayArtworkImage({
    required this.song,
    required this.hasArtwork,
    required this.scheme,
    required this.accent,
    this.artworkOverride,
  });

  final AllTimeReplaySong song;
  final bool hasArtwork;
  final ColorScheme scheme;
  final Color accent;
  final Widget? artworkOverride;

  @override
  Widget build(BuildContext context) {
    if (!hasArtwork) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [accent, const Color(0xFF0A1D26)],
          ),
        ),
        child: Center(
          child: Image.asset(
            'assets/images/logo-transparent.png',
            width: 56,
            height: 56,
            color: Colors.white.withValues(alpha: 0.88),
            errorBuilder: (_, _, _) => Icon(
              Icons.music_note_rounded,
              size: 52,
              color: Colors.white.withValues(alpha: 0.88),
            ),
          ),
        ),
      );
    }
    return artworkOverride ??
        PlayerArtwork(
          artUri: song.resolvedArtUri,
          songFile: song.playableSource,
          colorScheme: scheme,
          cacheWidth: 900,
          iconSize: 56,
        );
  }
}

class _ConcentricRingsPainter extends CustomPainter {
  const _ConcentricRingsPainter({
    required this.centerFraction,
    required this.color,
  });

  final Offset centerFraction;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(
      size.width * centerFraction.dx,
      size.height * centerFraction.dy,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85
      ..color = color;

    for (final radius in const [98.0, 118.0, 138.0, 158.0, 178.0]) {
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(_ConcentricRingsPainter oldDelegate) =>
      oldDelegate.centerFraction != centerFraction ||
      oldDelegate.color != color;
}
