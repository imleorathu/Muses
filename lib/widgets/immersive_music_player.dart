import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/controllers/player_metadata_controller.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/providers/music_player_provider.dart';
import 'package:muses/providers/runtime_profile_provider.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/services/link/link_source_names.dart';
import 'package:muses/theme/cover_palette.dart';
import 'package:muses/utils/playback_seek_preview.dart';
import 'package:muses/widgets/audio_info_sheet.dart';
import 'package:muses/widgets/audio_output_button.dart';
import 'package:muses/widgets/immersive_format_badge.dart';
import 'package:muses/widgets/muses_chrome.dart';
import 'package:muses/widgets/muses_context_menu.dart';
import 'package:muses/widgets/muses_playback_button.dart';
import 'package:muses/widgets/muses_playback_time.dart';
import 'package:muses/widgets/muses_player_background.dart';
import 'package:muses/widgets/muses_player_favorite_button.dart';
import 'package:muses/widgets/muses_player_layout.dart';
import 'package:muses/widgets/playback_seek_slider.dart';
import 'package:muses/widgets/playback_time_builder.dart';
import 'package:muses/widgets/player_artwork.dart';
import 'package:muses/widgets/player_gesture_regions.dart';
import 'package:muses/widgets/player_kinds/player_kind_state.dart';
import 'package:muses/widgets/player_kinds/player_kind_widgets.dart';
import 'package:muses/widgets/player_lyrics_controls.dart';
import 'package:muses/widgets/player_track_swipe.dart';
import 'package:muses/widgets/player_volume_control.dart';

part 'immersive_player_pages.dart';

/// The song page and its lyrics and Up Next pages over one backdrop and one
/// set of controls. The route owns the session, the page state and menus.
class ImmersiveMusicPlayer extends ConsumerWidget {
  const ImmersiveMusicPlayer({
    super.key,
    required this.item,
    required this.artwork,
    required this.opacity,
    required this.metadata,
    required this.preview,
    required this.minimizeLabel,
    required this.onMinimize,
    required this.onLyrics,
    required this.onQueue,
    required this.onTitle,
    required this.onMore,
    this.page = 0,
    this.lyrics,
    this.queue,
    this.compactArtwork,
    this.controlsHidden = false,
  });

  final MediaItem item;
  final Widget artwork;
  final Animation<double> opacity;
  final PlayerMetadataController metadata;
  final PlaybackSeekPreview preview;
  final String minimizeLabel;
  final VoidCallback onMinimize, onLyrics, onQueue;
  final void Function(BuildContext, MediaItem) onTitle;
  final ValueChanged<BuildContext> onMore;

  /// 0 is the song, 1 its lyrics and 2 Up Next.
  final int page;
  final Widget? lyrics, queue;

  /// The small cover in the lyrics and Up Next header.
  final Widget? compactArtwork;

  /// Idle lyrics hide the controls and reveal the lines under them.
  final bool controlsHidden;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final insets = MediaQuery.viewPaddingOf(context);
    final showVolume = ref.watch(
      settingsProvider.select((s) => s.playerShowVolume),
    );
    return Scaffold(
      body: PlayerTrackSwipe(
        queue: ref.watch(playQueueProvider).value ?? const [],
        currentIndex: ref.watch(currentQueueIndexProvider),
        onSelected: (entry) async {
          final queue = ref.read(playQueueProvider).value;
          final index = queue?.indexWhere((e) => identical(e, entry)) ?? -1;
          if (index >= 0) {
            await ref.read(musicPlayerControllerProvider).jumpTo(index);
          }
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final h = constraints.maxHeight;
            final w = constraints.maxWidth;
            final side = w > h;
            final width = math.min(
              540.0,
              (w - insets.horizontal) * (side ? .54 : 1),
            );
            final left =
                insets.left + (w - insets.horizontal - width) * (side ? 1 : .5);
            final margin = width * .082;
            final font = (width * .052).clamp(16.0, 24.0);
            final scaled = MediaQuery.textScalerOf(context).scale(font);
            final header = math.max(48.0, scaled * 2.4);
            // Anchor the footer above Android navigation. Spend spare height on
            // the cover first, then distribute the gaps between the five rows.
            final bottom = math.min(h * .925, h - insets.bottom - 24);
            final gap = math.max(48.0, h * .055);
            final volume = bottom - gap;
            final transport = volume - math.max(56.0, h * .103);
            final seek = transport - math.max(68.0, h * .108);
            final title = seek - math.max(h * .069, header / 2 + 24);
            final shift = math.max(0.0, insets.top + 4 + header / 2 - title);
            final heroEnd = side
                ? left + margin
                : math.max(1.0, title - header / 2 + 2);
            final handle = math.max(insets.top + 12, h * .079);
            // In landscape the cover vacates the left pane for the panel.
            final compactSize = header + 16;
            final compactTop = side
                ? math.max(insets.top, title + shift - compactSize / 2)
                : handle + 28;
            final pageTop = side
                ? insets.top + 12
                : compactTop + compactSize + 12;
            final panelHeight =
                (side ? h - insets.bottom : seek + shift - 30) - pageTop;
            Widget hide(Widget child) => PlayerLyricsControlsVisibility(
              hidden: controlsHidden && page == 1,
              child: child,
            );
            Widget row(
              double center,
              double height,
              Widget child, {
              double? inset,
            }) => Positioned(
              left: (inset ?? margin),
              right: (inset ?? margin),
              top: center + shift - height / 2,
              height: height,
              child: child,
            );
            final controls = SizedBox(
              width: width,
              height: h + shift,
              child: Stack(
                children: [
                  row(
                    seek + 12,
                    68,
                    hide(
                      _Timeline(
                        item: item,
                        metadata: metadata,
                        preview: preview,
                      ),
                    ),
                  ),
                  row(
                    showVolume ? transport : (seek + bottom) / 2,
                    64,
                    hide(_Transport(width: width)),
                    inset: width * .228 - 32,
                  ),
                  if (showVolume) row(volume, 48, hide(const _Volume())),
                  row(
                    bottom,
                    48,
                    hide(
                      PlayerQueueSwipeRegion(
                        onOpenQueue: onQueue,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _PageButton(
                              tooltip: page == 1
                                  ? context.l10n.nowPlayingTabPlayer
                                  : context.l10n.nowPlayingTabLyrics,
                              selected: page == 1,
                              icon: CupertinoIcons.quote_bubble,
                              size: 27,
                              onPressed: onLyrics,
                            ),
                            const AudioOutputButton(
                              color: Colors.white70,
                              iconSize: 27,
                            ),
                            _PageButton(
                              tooltip: context.l10n.nowPlayingUpNext,
                              selected: page == 2,
                              icon: CupertinoIcons.list_bullet,
                              size: 26,
                              onPressed: onQueue,
                            ),
                          ],
                        ),
                      ),
                    ),
                    inset: width * .202 - 24,
                  ),
                ],
              ),
            );
            return _TouchReveal(
              content: _Backdrop(
                item: item,
                side: side,
                end: heroEnd,
                hero: page == 0,
                foreground: (shade) => _HeaderTransition(
                  expanded: Rect.fromLTWH(
                    0,
                    0,
                    side ? heroEnd : w,
                    side ? h : heroEnd,
                  ),
                  compact: Rect.fromLTWH(
                    left + margin,
                    compactTop,
                    compactSize,
                    compactSize,
                  ),
                  titleCenter: title + shift,
                  titleWidth: width - 2 * margin + 16,
                  side: side,
                  showPanel: page != 0,
                  artwork: artwork,
                  thumbnail: compactArtwork,
                  onReturn: page == 1 ? onLyrics : onQueue,
                  header: FadeTransition(
                    opacity: opacity,
                    child: _header(context, ref, font, width),
                  ),
                  shade: shade,
                  panelBounds: Rect.fromLTWH(
                    side ? insets.left : left,
                    pageTop,
                    side ? left - insets.left : width,
                    math.max(0.0, h - pageTop - (side ? insets.bottom : 0)),
                  ),
                  panel: _PageSwitcher(
                    child: switch (page) {
                      1 when lyrics != null => _SecondaryPage(
                        key: const ValueKey(1),
                        visibleHeight: panelHeight,
                        controlsHidden: controlsHidden,
                        lyrics: true,
                        child: lyrics!,
                      ),
                      2 when queue != null => _SecondaryPage(
                        key: const ValueKey(2),
                        visibleHeight: panelHeight,
                        controlsHidden: false,
                        lyrics: false,
                        child: queue!,
                      ),
                      _ => null,
                    },
                  ),
                  controls: Positioned(
                    left: left,
                    width: width,
                    top: 0,
                    bottom: 0,
                    child: FadeTransition(
                      opacity: opacity,
                      child: shift > 0
                          ? SingleChildScrollView(child: controls)
                          : controls,
                    ),
                  ),
                ),
              ),
              top: handle - 24,
              handle: Semantics(
                button: true,
                label: minimizeLabel,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onMinimize,
                  child: SizedBox(
                    width: 56,
                    height: 48,
                    child: Center(
                      child: Container(
                        width: width * .092,
                        height: width * .013,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _header(
    BuildContext context,
    WidgetRef ref,
    double font,
    double width,
  ) {
    final blur = ref.watch(musesBlurEnabledProvider);
    final size = (width * .071).clamp(27.0, 36.0);
    Widget action(Widget button) => SizedBox.square(
      dimension: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          MusesGlass.navigation(
            blurEnabled: blur,
            radius: size / 2,
            tintColor: Colors.white,
            strongTint: true,
            tintOpacity: .34,
            highlightIntensity: .35,
            child: SizedBox.square(dimension: size),
          ),
          button,
        ],
      ),
    );
    return PlayerTrackSwipeRegion(
      child: Row(
        children: [
          const SizedBox(width: 8),
          Expanded(
            child: PlayerTrackSwipeTitles(
              current: item,
              builder: (entry) => Builder(
                builder: (ctx) => GestureDetector(
                  onTap: () => onTitle(ctx, entry),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: font,
                          height: 1.18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        entry.artist ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: font,
                          height: 1.18,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          action(
            MusesPlayerFavoriteButton(
              mediaItem: item,
              color: Colors.white,
              iconSize: size * .70,
              padding: const EdgeInsets.all(12),
            ),
          ),
          MusesMenuReturn(
            child: Builder(
              builder: (button) => action(
                IconButton(
                  tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
                  color: Colors.white,
                  iconSize: size * .70,
                  icon: const Icon(CupertinoIcons.ellipsis),
                  onPressed: () => onMore(button),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Backdrop extends StatelessWidget {
  const _Backdrop({
    required this.item,
    required this.foreground,
    required this.side,
    required this.end,
    this.hero = true,
  });

  final MediaItem item;
  final Widget Function(Widget shade) foreground;
  final bool side;
  final double end;

  /// The sharp cover; the blurred wash stays on every page.
  final bool hero;

  @override
  Widget build(BuildContext context) {
    final uri = item.artUri?.toString();
    final motion = musesPlayerPanelMotion(context);
    final scheme = Theme.of(context).colorScheme;
    return CoverSourceColorBuilder(
      imageSource: uri,
      builder: (context, source) {
        final color = source ?? scheme.primary;
        final luminance = color.computeLuminance();
        // Lift the shadows on light covers without lifting the highlights:
        // the final veil limits even a white source to 45% sRGB under text.
        final tone = HSLColor.fromColor(color);
        final wash = tone
            .withLightness(.44 + .54 * math.sqrt(luminance))
            .withSaturation(tone.saturation * .55)
            .toColor();
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarDividerColor: Colors.transparent,
            systemNavigationBarIconBrightness: Brightness.light,
            systemNavigationBarContrastEnforced: false,
          ),
          child: RepaintBoundary(
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Only diffuse the small cached cover. The foreground stays sharp.
                if (uri != null)
                  // Without the sharp cover the wash reaches the top, else
                  // its edge shows across the lyrics and Up Next header.
                  AnimatedPositioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    top: side || !hero ? 0 : end * .44,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : motion.duration,
                    curve: motion.curve,
                    child: ImageFiltered(
                      imageFilter: ui.ImageFilter.blur(
                        sigmaX: 54,
                        sigmaY: 54,
                        tileMode: TileMode.clamp,
                      ),
                      child: PlayerArtwork(
                        artUri: uri,
                        cacheWidth: PlayerArtwork.miniCacheWidth,
                        colorScheme: scheme,
                        crossfade: motion,
                      ),
                    ),
                  ),
                AnimatedContainer(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : motion.duration,
                  curve: motion.curve,
                  color: wash.withValues(
                    alpha: uri == null ? 1 : .30 + luminance * .27,
                  ),
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x8C000000),
                        Color(0x8C000000),
                        Color(0xB6000000),
                      ],
                      stops: [0, .68, 1],
                    ),
                  ),
                ),
                foreground(
                  IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(
                              alpha: .36 + .20 * luminance,
                            ),
                            Colors.transparent,
                          ],
                          stops: const [0, .155],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Transport extends ConsumerWidget {
  const _Transport({required this.width});
  final double width;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(playbackPlayingProvider);
    final controller = ref.read(musicPlayerControllerProvider);
    final l10n = context.l10n;
    final skip = (width * .1).clamp(32.0, 48.0);
    final play = (width * (playing ? .15 : .128)).clamp(40.0, 60.0);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        MusesPlaybackButton(
          icon: CupertinoIcons.backward_fill,
          color: Colors.white,
          iconSize: skip,
          padding: EdgeInsets.all((64 - skip) / 2),
          tooltip: playerPreviousTooltip(l10n, MediaKind.song, chapters: false),
          onPressed: controller.previous,
        ),
        MusesPlaybackButton(
          icon: playing ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
          color: Colors.white,
          iconSize: play,
          padding: EdgeInsets.all((64 - play) / 2),
          tooltip: playing ? l10n.actionPause : l10n.tooltipPlay,
          loading: ref.watch(playbackLoadingProvider),
          onPressed: () => controller.togglePlayPause(playing),
        ),
        MusesPlaybackButton(
          icon: CupertinoIcons.forward_fill,
          color: Colors.white,
          iconSize: skip,
          padding: EdgeInsets.all((64 - skip) / 2),
          tooltip: playerNextTooltip(l10n, MediaKind.song, chapters: false),
          onPressed: controller.next,
        ),
      ],
    );
  }
}

class _Volume extends StatelessWidget {
  const _Volume();

  @override
  Widget build(BuildContext context) => const Row(
    spacing: 10,
    children: [
      Icon(CupertinoIcons.speaker_fill, size: 16, color: Colors.white70),
      Expanded(
        child: PlayerVolumeControl(
          trackOnly: true,
          immersive: true,
          foreground: Colors.white70,
        ),
      ),
      Icon(CupertinoIcons.speaker_3_fill, size: 19, color: Colors.white70),
    ],
  );
}

class _Timeline extends ConsumerWidget {
  const _Timeline({
    required this.item,
    required this.metadata,
    required this.preview,
  });
  final MediaItem item;
  final PlayerMetadataController metadata;
  final PlaybackSeekPreview preview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(playbackPositionProvider);
    final playback = ref.watch(playbackStateProvider).value;
    final duration = item.duration ?? Duration.zero;
    const style = TextStyle(
      color: Color(0xF5FFFFFF),
      fontSize: 12.8,
      fontWeight: FontWeight.w500,
    );
    return RepaintBoundary(
      child: Stack(
        children: [
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: Colors.white,
              inactiveTrackColor: Colors.white38,
            ),
            child: Semantics(
              label: context.l10n.musicPlaybackPosition,
              child: PlaybackSeekSlider(
                key: ValueKey(item.id),
                position: position,
                duration: duration,
                onSeek: ref.read(musicPlayerControllerProvider).seek,
                preview: preview,
                playing: ref.watch(playbackPlayingProvider),
                edgeAligned: true,
                immersive: true,
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 32,
            height: 26,
            child: ValueListenableBuilder(
              valueListenable: preview,
              builder: (context, value, _) => PlaybackTimeBuilder(
                key: ValueKey(item.id),
                position: position,
                duration: duration,
                playback: playback,
                preview: value,
                builder: (context, seconds) => Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: MusesPlaybackTime(
                          seconds: seconds,
                          style: style,
                        ),
                      ),
                    ),
                    if (duration > Duration.zero)
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: MusesPlaybackTime(
                            seconds: (duration.inSeconds - seconds).clamp(
                              0,
                              duration.inSeconds,
                            ),
                            remaining: true,
                            style: style,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: 32,
            height: 26,
            left: 0,
            right: 0,
            child: Center(
              child: FractionallySizedBox(
                widthFactor: .48,
                child: ListenableBuilder(
                  listenable: metadata,
                  builder: (context, _) {
                    final label =
                        metadata.simpleQualityLabel ?? metadata.qualityLabel;
                    if (label == null || label.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return Semantics(
                      button: true,
                      label: context.l10n.audioInfoTitle,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => showAudioInfoSheet(
                          context,
                          metadata: metadata,
                          linkSources: ref.read(linkSourceNamesProvider),
                        ),
                        child: Center(
                          child: ImmersiveFormatBadge(
                            metadata: metadata.metadata,
                            quality: label,
                            style: style,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
