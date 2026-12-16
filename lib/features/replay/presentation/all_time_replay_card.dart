import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/features/replay/application/all_time_replay_provider.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/widgets/muses_mix_banner.dart';

/// Vibrant Apple Music Replay-inspired "All Time" card integrated inside the
/// existing Top Picks for You horizontal carousel on Muses Home.
///
/// Watches [allTimeReplayProvider] locally so play-count updates refresh only
/// this card without rebuilding the rest of the Home page. Shares the shelf's
/// [drift] phase clock so its color field animates smoothly like existing
/// Top Picks cards and pauses automatically off-screen or under reduced motion.
class AllTimeReplayHomeCard extends ConsumerWidget {
  const AllTimeReplayHomeCard({super.key, required this.width, this.drift});

  final double width;
  final ValueListenable<double>? drift;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final replayAsync = ref.watch(allTimeReplayProvider);
    final state = replayAsync.value ?? const AllTimeReplayState();
    final artistsSummary = state.formattedArtistSummary(maxNames: 4);
    final height = width / MusesMixBanner.aspectRatio;
    final scale = (width / 260.0).clamp(0.85, 1.15);

    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Rich multi-stop vibrant Replay mesh gradient (pink, magenta,
          // orange, warm yellow, and cyan glow matching the reference) with
          // smooth color-field drift matching existing Top Picks cards.
          AllTimeReplayGradientCanvas(drift: drift),
          // Subtle glass sheen across top edge
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: 0.14),
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.18),
                ],
                stops: const [0.0, 0.45, 1.0],
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top bar: small Muses branding on top-right
              Padding(
                padding: EdgeInsets.fromLTRB(
                  16 * scale,
                  14 * scale,
                  14 * scale,
                  0,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Image.asset(
                      'assets/images/logo-transparent.png',
                      width: 14 * scale,
                      height: 14 * scale,
                      color: Colors.white.withValues(alpha: 0.94),
                      errorBuilder: (_, _, _) => Icon(
                        Icons.music_note_rounded,
                        size: 14 * scale,
                        color: Colors.white.withValues(alpha: 0.94),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      context.l10n.appName,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.94),
                        fontSize: 12.5 * scale,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              // Left-aligned bold Replay typography
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 16 * scale),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'YOUR REPLAY',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.92),
                        fontSize: 13 * scale,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                        height: 1.15,
                      ),
                    ),
                    SizedBox(height: 6 * scale),
                    Text(
                      'ALL\nTIME',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 40 * scale,
                        fontWeight: FontWeight.w800,
                        height: 0.94,
                        letterSpacing: -1.4,
                      ),
                    ),
                    SizedBox(height: 8 * scale),
                    Text(
                      'Your most played songs of all time.',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.88),
                        fontSize: 12 * scale,
                        fontWeight: FontWeight.w500,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: 14 * scale),
              // Translucent frosted crimson footer panel with dynamic top artists
              ClipRect(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: Container(
                    padding: EdgeInsets.fromLTRB(
                      16 * scale,
                      12 * scale,
                      16 * scale,
                      14 * scale,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF4B0C1C).withValues(alpha: 0.56),
                      border: Border(
                        top: BorderSide(
                          color: Colors.white.withValues(alpha: 0.16),
                          width: 0.6,
                        ),
                      ),
                    ),
                    child: Text(
                      artistsSummary.isNotEmpty
                          ? artistsSummary
                          : 'Listen to music to build your All-Time Replay.',
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.94),
                        fontSize: 12.5 * scale,
                        fontWeight: FontWeight.w500,
                        height: 1.32,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Shared vibrant pink, magenta, orange, yellow, and cyan Replay backdrop
/// used by both the Home card and the Replay All Time detail hero.
/// When [drift] is supplied, the color orbs and sheen flow smoothly along a
/// seamless loop identical to Muses's Top Picks banners.
class AllTimeReplayGradientCanvas extends StatelessWidget {
  const AllTimeReplayGradientCanvas({
    super.key,
    this.heroVariant = false,
    this.drift,
  });

  final bool heroVariant;
  final ValueListenable<double>? drift;

  Widget _buildAtPhase(double phase) {
    final theta = phase * math.pi * 2;
    final sinT = math.sin(theta);
    final cosT = math.cos(theta);
    final sin2T = math.sin(theta * 2);

    final cyanCenter = heroVariant
        ? Alignment(0.76 + 0.22 * cosT, 0.48 + 0.24 * sinT)
        : Alignment(0.82 + 0.22 * cosT, -0.72 + 0.24 * sinT);
    final goldCenter = heroVariant
        ? Alignment(0.46 + 0.28 * sinT, -0.76 + 0.20 * cosT)
        : Alignment(0.78 + 0.24 * sinT, 0.40 + 0.22 * cosT);
    final magentaCenter = heroVariant
        ? Alignment(-0.72 + 0.24 * cosT, 0.14 + 0.26 * sinT)
        : Alignment(-0.64 + 0.26 * cosT, 0.24 + 0.24 * sinT);
    final begin = Alignment(-1.0 + 0.18 * sinT, -1.0 + 0.14 * cosT);
    final end = Alignment(1.0 - 0.18 * sinT, 1.0 - 0.14 * cosT);

    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: begin,
              end: end,
              colors: heroVariant
                  ? const [
                      Color(0xFFFF7A2F),
                      Color(0xFFF62E75),
                      Color(0xFFD92B7A),
                      Color(0xFFFF6D2D),
                    ]
                  : const [
                      Color(0xFFD91E85),
                      Color(0xFFFF2F75),
                      Color(0xFFFF6224),
                      Color(0xFFFFA51F),
                    ],
              stops: const [0.0, 0.38, 0.72, 1.0],
            ),
          ),
        ),
        // Drifting soft cyan/teal luminous orb
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: cyanCenter,
              radius: (heroVariant ? 0.78 : 0.88) + 0.08 * sin2T,
              colors: [
                const Color(0xFF1EC8C8).withValues(alpha: 0.84),
                const Color(0xFF28B5D8).withValues(alpha: 0.36),
                Colors.transparent,
              ],
              stops: const [0.0, 0.45, 1.0],
            ),
          ),
        ),
        // Drifting warm golden-yellow sweep
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: goldCenter,
              radius: 0.90 + 0.08 * cosT,
              colors: [
                const Color(0xFFFFCA3A).withValues(alpha: 0.80),
                const Color(0xFFFF7B36).withValues(alpha: 0.32),
                Colors.transparent,
              ],
              stops: const [0.0, 0.48, 1.0],
            ),
          ),
        ),
        // Drifting deep magenta glow anchor
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: magentaCenter,
              radius: 0.95 + 0.07 * sinT,
              colors: [
                const Color(0xFFFF1E6B).withValues(alpha: 0.74),
                const Color(0xFFA9268E).withValues(alpha: 0.30),
                Colors.transparent,
              ],
              stops: const [0.0, 0.5, 1.0],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final listenable = drift;
    if (listenable == null) {
      return RepaintBoundary(child: _buildAtPhase(0.0));
    }
    return RepaintBoundary(
      child: ValueListenableBuilder<double>(
        valueListenable: listenable,
        builder: (_, phase, _) => _buildAtPhase(phase),
      ),
    );
  }
}
