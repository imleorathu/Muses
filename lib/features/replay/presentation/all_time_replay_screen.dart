import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/features/replay/application/all_time_replay_provider.dart';
import 'package:muses/features/replay/presentation/all_time_replay_card.dart';
import 'package:muses/features/replay/presentation/all_time_replay_share_screen.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/providers/music_player_provider.dart';
import 'package:muses/providers/runtime_profile_provider.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/album_detail_header.dart' show AlbumPlayActions;
import 'package:muses/widgets/app_bottom_sheet.dart';
import 'package:muses/widgets/app_icon.dart';
import 'package:muses/widgets/app_icon_button.dart';
import 'package:muses/widgets/app_snack_bar.dart';
import 'package:muses/widgets/decorative_phase.dart';
import 'package:muses/widgets/muses_chrome.dart';
import 'package:muses/widgets/muses_glass_press.dart';
import 'package:muses/widgets/player_artwork.dart';
import 'package:muses/widgets/track_collection_quick_actions.dart';

/// Dedicated Apple Music Replay-inspired detail screen showing the user's
/// all-time most-played local songs ranked by actual play count.
class AllTimeReplayScreen extends ConsumerWidget {
  const AllTimeReplayScreen({super.key});

  Future<void> _playQueue(
    BuildContext context,
    WidgetRef ref,
    AllTimeReplayState state, {
    int initialIndex = 0,
    bool shuffle = false,
  }) async {
    final playable = state.playableQueue;
    if (playable.isEmpty) {
      showAppSnackBar(
        context,
        content: const Text('No playable local tracks found yet.'),
      );
      return;
    }
    final queue = shuffle ? (List.of(playable)..shuffle()) : playable;
    final startIndex = shuffle ? 0 : initialIndex.clamp(0, queue.length - 1);
    await ref
        .read(musicPlayerControllerProvider)
        .playAll(queue, initialIndex: startIndex);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final replayAsync = ref.watch(allTimeReplayProvider);
    final scheme = Theme.of(context).colorScheme;
    final topInset = MediaQuery.paddingOf(context).top;

    final darkSurface = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarBrightness: Brightness.dark,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: darkSurface
            ? Brightness.light
            : Brightness.dark,
        systemNavigationBarContrastEnforced: false,
      ),
      child: Scaffold(
        body: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: _ReplayHeroHeader(
                topInset: topInset,
                state: replayAsync.value ?? const AllTimeReplayState(),
                onBack: () => Navigator.of(context).maybePop(),
                onPlay: () {
                  final data = replayAsync.value;
                  if (data != null && !data.isEmpty) {
                    _playQueue(context, ref, data, initialIndex: 0);
                  }
                },
                onShuffle: () {
                  final data = replayAsync.value;
                  if (data != null && !data.isEmpty) {
                    _playQueue(context, ref, data, shuffle: true);
                  }
                },
                onShareTopSong: () {
                  final data = replayAsync.value;
                  if (data != null && data.songs.isNotEmpty) {
                    openAllTimeReplayShare(context, song: data.songs.first);
                  }
                },
              ),
            ),
            replayAsync.when(
              loading: () => const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (_, _) => SliverFillRemaining(
                hasScrollBody: false,
                child: _EmptyReplayBody(
                  scheme: scheme,
                  message: 'Could not load your listening history right now.',
                ),
              ),
              data: (state) {
                if (state.isEmpty) {
                  return SliverFillRemaining(
                    hasScrollBody: false,
                    child: _EmptyReplayBody(
                      scheme: scheme,
                      message:
                          'Listen to your favorite songs for at least 30 seconds and your All-Time Replay will automatically appear here.',
                    ),
                  );
                }
                return SliverPadding(
                  padding: EdgeInsets.only(
                    top: 8,
                    bottom: MediaQuery.paddingOf(context).bottom + 110,
                  ),
                  sliver: SliverList.separated(
                    itemCount: state.songs.length,
                    separatorBuilder: (_, _) => Divider(
                      height: 1,
                      indent: 84,
                      endIndent: 16,
                      color: scheme.outlineVariant.withValues(alpha: 0.25),
                    ),
                    itemBuilder: (context, index) {
                      final song = state.songs[index];
                      return _ReplayRankedTrackTile(
                        song: song,
                        onTap: () => _playQueue(
                          context,
                          ref,
                          state,
                          initialIndex: index,
                        ),
                        onMore: () =>
                            _showReplaySongOptions(context, ref, song),
                      );
                    },
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showReplaySongOptions(
    BuildContext context,
    WidgetRef ref,
    AllTimeReplaySong song,
  ) async {
    await showAppBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      title: song.title,
      subtitle:
          '#${song.rank} All Time · ${song.artist} · ${song.plays} ${song.plays == 1 ? 'play' : 'plays'}',
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: AppSheetOptions(
          children: [
            AppSheetOption(
              leading: const AppIcon(Icons.auto_awesome_outlined),
              title: const Text('Share Replay Card'),
              subtitle: Text('REPLAY ${song.plays} · 9:16 social card'),
              onTap: () {
                Navigator.pop(sheetContext);
                openAllTimeReplayShare(context, song: song);
              },
            ),
            AppSheetOption(
              leading: const AppIcon(Icons.more_horiz_rounded),
              title: const Text('More Song Options'),
              subtitle: const Text('Queue, album, artist, metadata & more'),
              onTap: () {
                Navigator.pop(sheetContext);
                TrackCollectionQuickActions.showTrackOptionsSheet(
                  context,
                  ref,
                  song.toTrack(),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ReplayHeroHeader extends StatefulWidget {
  const _ReplayHeroHeader({
    required this.topInset,
    required this.state,
    required this.onBack,
    required this.onPlay,
    required this.onShuffle,
    required this.onShareTopSong,
  });

  final double topInset;
  final AllTimeReplayState state;
  final VoidCallback onBack;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;
  final VoidCallback onShareTopSong;

  @override
  State<_ReplayHeroHeader> createState() => _ReplayHeroHeaderState();
}

class _ReplayHeroHeaderState extends State<_ReplayHeroHeader>
    with SingleTickerProviderStateMixin {
  final _drift = DecorativePhase(const Duration(seconds: 22));
  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
  );
  bool _motion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (_motion) {
      _drift.start();
      if (_entrance.status == AnimationStatus.dismissed) {
        _entrance.forward();
      }
    } else {
      _drift.stop();
      _entrance.value = 1.0;
    }
  }

  @override
  void dispose() {
    _drift.dispose();
    _entrance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topInset = widget.topInset;
    final state = widget.state;
    final onBack = widget.onBack;
    final onPlay = widget.onPlay;
    final onShuffle = widget.onShuffle;
    final hasSongs = !state.isEmpty;
    final topSong = hasSongs ? state.songs.first : null;
    final artistsSummary = state.formattedArtistSummary(maxNames: 3);
    final entranceCurve = CurvedAnimation(
      parent: _entrance,
      curve: Curves.easeOutCubic,
    );

    return SizedBox(
      height: (hasSongs ? 430 : 410) + topInset,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AllTimeReplayGradientCanvas(
            heroVariant: true,
            drift: _motion ? _drift : null,
          ),
          // Soft animated concentric light rings breathing behind hero title
          if (_motion)
            ValueListenableBuilder<double>(
              valueListenable: _drift,
              builder: (_, phase, _) =>
                  CustomPaint(painter: _AnimatedHeroRingsPainter(phase: phase)),
            )
          else
            const CustomPaint(painter: _AnimatedHeroRingsPainter(phase: 0.0)),
          // Soft bottom atmospheric depth for legibility
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.12),
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.30),
                ],
                stops: const [0.0, 0.45, 1.0],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, topInset + 10, 20, 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Top bar: Muses native Liquid Glass / Material back & share buttons
                Row(
                  children: [
                    _MusesHeaderCircleAction(
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).backButtonTooltip,
                      icon: context.isMuses
                          ? Icons.chevron_left
                          : Icons.arrow_back,
                      onPressed: onBack,
                    ),
                    const Spacer(),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Image.asset(
                          'assets/images/logo-transparent.png',
                          width: 16,
                          height: 16,
                          color: Colors.white.withValues(alpha: 0.92),
                          errorBuilder: (_, _, _) => Icon(
                            Icons.music_note_rounded,
                            size: 16,
                            color: Colors.white.withValues(alpha: 0.92),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          context.l10n.appName,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.92),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 10),
                    if (hasSongs)
                      _MusesHeaderCircleAction(
                        tooltip: 'Share Replay',
                        icon: Icons.ios_share,
                        onPressed: widget.onShareTopSong,
                      ),
                  ],
                ),
                const Spacer(),
                // Animated entrance + gentle floating motion on hero title
                FadeTransition(
                  opacity: entranceCurve,
                  child: ScaleTransition(
                    scale: Tween<double>(
                      begin: 0.94,
                      end: 1.0,
                    ).animate(entranceCurve),
                    child: _motion
                        ? ValueListenableBuilder<double>(
                            valueListenable: _drift,
                            builder: (_, phase, child) {
                              final dy = math.sin(phase * math.pi * 2) * 3.5;
                              return Transform.translate(
                                offset: Offset(0, dy),
                                child: child,
                              );
                            },
                            child: _buildHeroTitle(topSong),
                          )
                        : _buildHeroTitle(topSong),
                  ),
                ),
                const Spacer(),
                const Text(
                  'Replay All Time',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Your most-played songs across your listening history.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.88),
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 18),
                // Exact Muses AlbumPlayActions (Play + Shuffle) used across
                // all existing album, mix, and playlist detail screens.
                Opacity(
                  opacity: hasSongs ? 1.0 : 0.5,
                  child: IgnorePointer(
                    ignoring: !hasSongs,
                    child: AlbumPlayActions(
                      playLabel: 'Play',
                      shuffleTooltip: 'Shuffle',
                      onPlay: onPlay,
                      onShuffle: onShuffle,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  artistsSummary.isNotEmpty
                      ? 'Featuring $artistsSummary · ${state.totalPlays} total plays'
                      : 'Plays are counted automatically from your local library.',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.84),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroTitle(AllTimeReplaySong? topSong) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'All Time',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.90),
            fontSize: 54,
            fontWeight: FontWeight.w700,
            letterSpacing: -1.6,
            height: 1.0,
          ),
        ),
        if (topSong != null) ...[
          const SizedBox(height: 10),
          GestureDetector(
            onTap: widget.onShareTopSong,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.28),
                      width: 0.7,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.auto_awesome_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '#1 ${topSong.title} · ${topSong.plays} ${topSong.plays == 1 ? 'play' : 'plays'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _AnimatedHeroRingsPainter extends CustomPainter {
  const _AnimatedHeroRingsPainter({required this.phase});

  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final theta = phase * math.pi * 2;
    final center = Offset(
      size.width * (0.5 + 0.04 * math.cos(theta)),
      size.height * (0.36 + 0.03 * math.sin(theta)),
    );
    final pulse = 1.0 + 0.05 * math.sin(theta * 2);
    for (var i = 0; i < 4; i++) {
      final radius = (74.0 + i * 38.0) * pulse;
      final alpha = (0.16 - i * 0.03).clamp(0.04, 0.18);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = Colors.white.withValues(alpha: alpha);
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(_AnimatedHeroRingsPainter oldDelegate) =>
      oldDelegate.phase != phase;
}

/// Native Muses Liquid Glass navigation circle button (and Material tonal
/// circle button in Material theme), matching [AlbumDetailHeader] exactly.
class _MusesHeaderCircleAction extends ConsumerWidget {
  const _MusesHeaderCircleAction({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (context.isMuses) {
      final dark = Theme.of(context).brightness == Brightness.dark;
      return MusesGlassPress(
        radius: 22,
        enabled: true,
        child: MusesGlass.navigation(
          radius: 22,
          tintColor: dark ? Colors.black : Colors.white,
          tintOpacity: dark ? 0.45 : 0.55,
          blurEnabled: ref.watch(musesBlurEnabledProvider),
          child: SizedBox.square(
            dimension: 44,
            child: AppIconButton(
              tooltip: tooltip,
              icon: AppIcon(icon, color: Colors.white),
              onPressed: onPressed,
            ),
          ),
        ),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return AppIconButton.filledTonal(
      tooltip: tooltip,
      icon: AppIcon(icon),
      style: IconButton.styleFrom(
        backgroundColor: scheme.surfaceContainerHigh.withValues(alpha: 0.78),
        foregroundColor: scheme.onSurfaceVariant,
      ),
      onPressed: onPressed,
    );
  }
}

class _ReplayRankedTrackTile extends StatelessWidget {
  const _ReplayRankedTrackTile({
    required this.song,
    required this.onTap,
    required this.onMore,
  });

  final AllTimeReplaySong song;
  final VoidCallback onTap;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox.square(
                dimension: 50,
                child: PlayerArtwork(
                  artUri: song.resolvedArtUri,
                  songFile: song.playableSource,
                  colorScheme: scheme,
                  cacheWidth: 150,
                  iconSize: 22,
                ),
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 24,
              child: Text(
                '${song.rank}',
                textAlign: TextAlign.center,
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${song.artist} · ${song.plays} ${song.plays == 1 ? 'play' : 'plays'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: MaterialLocalizations.of(context).showMenuTooltip,
              icon: AppIcon(
                Icons.more_horiz_rounded,
                color: scheme.onSurfaceVariant,
              ),
              onPressed: onMore,
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyReplayBody extends StatelessWidget {
  const _EmptyReplayBody({required this.scheme, required this.message});

  final ColorScheme scheme;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 36, 32, 96),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.auto_graph_rounded,
            size: 48,
            color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 14),
          Text(
            'No All-Time Replay Yet',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
