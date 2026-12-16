import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/features/replay/application/all_time_replay_provider.dart';
import 'package:muses/features/replay/presentation/all_time_replay_share_card.dart';
import 'package:muses/features/song_share/data/social_story_share_channel.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/screens/lyrics_share_screen.dart'
    show LyricsCardSaver, saveShareCardWithSystemDialog;
import 'package:muses/theme/app_tokens.dart';
import 'package:muses/theme/cover_palette.dart';
import 'package:muses/theme/page_transitions.dart';
import 'package:muses/utils/widget_capture.dart';
import 'package:muses/widgets/app_icon.dart';
import 'package:muses/widgets/app_icon_button.dart';
import 'package:muses/widgets/app_snack_bar.dart';
import 'package:muses/widgets/expressive_button.dart';
import 'package:muses/widgets/settings_group.dart';
import 'package:share_plus/share_plus.dart' show ShareParams, SharePlus, XFile;

/// Opens the dedicated All-Time Replay Share Card preview and share screen.
Future<void> openAllTimeReplayShare(
  BuildContext context, {
  required AllTimeReplaySong song,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  if (!navigator.mounted) return;
  await navigator.push(
    SteadyPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => AllTimeReplayShareScreen(song: song),
    ),
  );
}

/// Preview and customization screen for the 9:16 All-Time Replay stat card.
/// Supports direct 1-finger drag to position, 2-finger pinch to resize,
/// double-tap to reset, blurred album-art / shade-matched backgrounds, and
/// direct sharing to Instagram Stories, WhatsApp, Facebook, Telegram, or Save.
class AllTimeReplayShareScreen extends StatefulWidget {
  const AllTimeReplayShareScreen({
    super.key,
    required this.song,
    this.saveImage = saveShareCardWithSystemDialog,
    this.artworkOverride,
  });

  final AllTimeReplaySong song;
  final LyricsCardSaver saveImage;

  @visibleForTesting
  final Widget? artworkOverride;

  @override
  State<AllTimeReplayShareScreen> createState() =>
      _AllTimeReplayShareScreenState();
}

class _AllTimeReplayShareScreenState extends State<AllTimeReplayShareScreen> {
  final _cardKey = GlobalKey();
  final _shareButtonKey = GlobalKey();
  ReplayShareStyle _style = const ReplayShareStyle();
  AvailableSocialApps _apps = const AvailableSocialApps();
  Color? _resolvedCoverColor;
  bool _styling = false;
  bool _sharing = false;

  double _gestureStartScale = 1.0;
  double _gestureStartOffsetX = 0.0;
  double _gestureStartOffsetY = 0.0;
  Offset _gestureStartFocal = Offset.zero;
  bool _snappedX = false;
  bool _snappedY = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadApps());
    unawaited(SocialStoryShareChannel.cleanupStaleSongShareFiles());
  }

  Future<void> _loadApps() async {
    final apps = await SocialStoryShareChannel.getAvailableApps();
    if (!mounted) return;
    setState(() => _apps = apps);
  }

  void _updateStyle(ReplayShareStyle next) => setState(() => _style = next);

  Future<File?> _capturePng() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return null;
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final fileName = '${SocialStoryShareChannel.filePrefix}replay_$stamp.png';
    final file = await captureBoundaryToPngFile(
      _cardKey,
      pixelRatio: replayShareCardPixelRatio,
      fileName: fileName,
      opaque: true,
    );
    if (file == null) {
      throw StateError('Replay share card could not be captured');
    }
    unawaited(
      SocialStoryShareChannel.cleanupStaleSongShareFiles(keepPath: file.path),
    );
    return file;
  }

  String get _caption =>
      '${widget.song.title} - ${widget.song.artist} · Replay ${widget.song.plays} on Muses';

  Future<void> _saveImage() async {
    if (_sharing) return;
    final l10n = context.l10n;
    final safeName = widget.song.title
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
        .trim();
    setState(() => _sharing = true);
    try {
      final file = await _capturePng();
      if (file == null) return;
      final saved = await widget.saveImage(
        '${safeName.isEmpty ? 'replay' : '${safeName}_replay'}.png',
        await file.readAsBytes(),
      );
      if (saved && mounted) {
        showAppSnackBar(context, content: Text(l10n.lyricsShareSaved));
      }
    } catch (_) {
      if (mounted) {
        showAppSnackBar(context, content: Text(l10n.shareSongError));
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _shareToSystemSheet() async {
    if (_sharing) return;
    final l10n = context.l10n;
    final origin = _originOf(_shareButtonKey.currentContext);
    setState(() => _sharing = true);
    try {
      final file = await _capturePng();
      if (file == null) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'image/png')],
          text: _caption,
          sharePositionOrigin: origin,
        ),
      );
    } catch (_) {
      if (mounted) {
        showAppSnackBar(context, content: Text(l10n.shareSongError));
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _shareToDestination(SocialShareDestination destination) async {
    if (_sharing) return;
    if (destination == SocialShareDestination.systemSheet) {
      return _shareToSystemSheet();
    }
    final l10n = context.l10n;
    final origin = _originOf(_shareButtonKey.currentContext);
    setState(() => _sharing = true);
    try {
      final file = await _capturePng();
      if (file == null) return;
      final shades = replayArtworkShades(
        _resolvedCoverColor,
        mode: _style.backgroundMode,
      );
      final bool launched;
      if (destination == SocialShareDestination.instagramStory) {
        launched = await SocialStoryShareChannel.shareToInstagramStory(
          file,
          topBackgroundColor: shades.deep,
          bottomBackgroundColor: shades.mid,
        );
      } else {
        launched = await SocialStoryShareChannel.shareToApp(
          destination,
          file,
          caption: _caption,
        );
      }
      if (!launched) {
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path, mimeType: 'image/png')],
            text: _caption,
            sharePositionOrigin: origin,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        showAppSnackBar(context, content: Text(l10n.shareSongError));
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  static Rect? _originOf(BuildContext? context) {
    final box = context?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  static ButtonStyle _actionStyle(ThemeData theme) => ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(64, 56)),
    textStyle: WidgetStatePropertyAll(theme.textTheme.titleMedium),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tokens = context.tokens;
    final l10n = context.l10n;

    return Scaffold(
      appBar: AppBar(
        leading: AppIconButton(
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          icon: const AppIcon(Icons.close),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('Share Replay'),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              flex: 6,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  vertical: tokens.gapSm,
                  horizontal: tokens.gapMd,
                ),
                child: _buildInteractivePreview(colors),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                tokens.gapLg,
                tokens.gapSm,
                tokens.gapLg,
                tokens.gapSm,
              ),
              child: SettingsSegmentedChoice<bool>(
                options: [
                  const SettingsSegmentOption(
                    value: false,
                    label: 'Apps',
                    icon: Icons.auto_awesome_outlined,
                  ),
                  SettingsSegmentOption(
                    value: true,
                    label: l10n.lyricsSharePaneStyle,
                    icon: Icons.palette_outlined,
                  ),
                ],
                selected: _styling,
                onChanged: (styling) => setState(() => _styling = styling),
              ),
            ),
            Expanded(
              flex: 4,
              child: IndexedStack(
                index: _styling ? 1 : 0,
                children: [
                  _buildAppsPane(context, tokens),
                  _buildStylePane(context, tokens),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                tokens.gapMd,
                tokens.gapSm,
                tokens.gapMd,
                tokens.gapMd,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: ExpressiveButton(
                      tonal: true,
                      icon: const AppIcon(Icons.download_outlined),
                      style: _actionStyle(theme),
                      onPressed: _sharing ? null : _saveImage,
                      child: Text(l10n.lyricsShareSave),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ExpressiveButton(
                      key: _shareButtonKey,
                      icon: _sharing
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const AppIcon(Icons.ios_share),
                      style: _actionStyle(theme),
                      onPressed: _sharing ? null : _shareToSystemSheet,
                      child: Text(l10n.lyricsShareAction),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInteractivePreview(ColorScheme colors) {
    return Center(
      child: AspectRatio(
        aspectRatio:
            replayShareCardLogicalSize.width /
            replayShareCardLogicalSize.height,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final previewW = constraints.maxWidth.clamp(1.0, double.infinity);
            final previewH = constraints.maxHeight.clamp(1.0, double.infinity);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onDoubleTap: () {
                HapticFeedback.lightImpact();
                _updateStyle(_style.resetTransform());
              },
              onScaleStart: (details) {
                _gestureStartScale = _style.cardScale;
                _gestureStartOffsetX = _style.cardOffsetX;
                _gestureStartOffsetY = _style.cardOffsetY;
                _gestureStartFocal = details.focalPoint;
                _snappedX = _style.cardOffsetX == 0.0;
                _snappedY = _style.cardOffsetY == 0.0;
              },
              onScaleUpdate: (details) {
                final nextScale = (_gestureStartScale * details.scale).clamp(
                  0.65,
                  1.25,
                );
                final delta = details.focalPoint - _gestureStartFocal;
                var nextX = (_gestureStartOffsetX + (delta.dx / (previewW / 2)))
                    .clamp(-0.85, 0.85);
                var nextY = (_gestureStartOffsetY + (delta.dy / (previewH / 2)))
                    .clamp(-0.85, 0.85);

                if (nextX.abs() < 0.035) {
                  if (!_snappedX) HapticFeedback.selectionClick();
                  _snappedX = true;
                  nextX = 0.0;
                } else {
                  _snappedX = false;
                }
                if (nextY.abs() < 0.035) {
                  if (!_snappedY) HapticFeedback.selectionClick();
                  _snappedY = true;
                  nextY = 0.0;
                } else {
                  _snappedY = false;
                }

                setState(() {
                  _style = _style.copyWith(
                    cardScale: nextScale,
                    cardOffsetX: nextX,
                    cardOffsetY: nextY,
                  );
                });
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(28),
                      boxShadow: [
                        BoxShadow(
                          color: colors.shadow.withValues(alpha: 0.25),
                          blurRadius: 24,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(28),
                      child: FittedBox(
                        child: CoverSourceColorBuilder(
                          imageSource: widget.song.resolvedArtUri,
                          builder: (context, coverColor) {
                            _resolvedCoverColor = coverColor;
                            return RepaintBoundary(
                              key: _cardKey,
                              child: AllTimeReplayShareCard(
                                song: widget.song,
                                style: _style,
                                coverColor: coverColor,
                                artworkOverride: widget.artworkOverride,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                  if (_styling)
                    Positioned(
                      left: 10,
                      right: 10,
                      bottom: 10,
                      child: IgnorePointer(
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Text(
                              'Drag to move · Pinch to resize · Double-tap to reset',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildAppsPane(BuildContext context, AppTokens tokens) {
    final destinations = <(SocialShareDestination, String, String, IconData)>[
      if (_apps.instagram)
        (
          SocialShareDestination.instagramStory,
          'Instagram Stories',
          'Share 9:16 Replay card directly to Stories',
          Icons.auto_awesome_outlined,
        ),
      if (_apps.whatsapp)
        (
          SocialShareDestination.whatsapp,
          'WhatsApp',
          'Share Replay card to Status or chat',
          Icons.chat_bubble_outline,
        ),
      if (_apps.facebook)
        (
          SocialShareDestination.facebook,
          'Facebook',
          'Share Replay card to Stories or feed',
          Icons.public_outlined,
        ),
      if (_apps.telegram)
        (
          SocialShareDestination.telegram,
          'Telegram',
          'Send Replay card to Telegram',
          Icons.send_outlined,
        ),
      (
        SocialShareDestination.systemSheet,
        'More Apps',
        'Open Android share sheet',
        Icons.ios_share,
      ),
    ];

    final scheme = Theme.of(context).colorScheme;
    return ListView.builder(
      padding: EdgeInsets.symmetric(horizontal: tokens.gapMd),
      itemCount: destinations.length,
      itemBuilder: (context, index) {
        final (dest, title, subtitle, icon) = destinations[index];
        final first = index == 0;
        final last = index == destinations.length - 1;
        final outer = Radius.circular(first || last ? 20 : 6);
        const inner = Radius.circular(6);
        return Padding(
          padding: EdgeInsets.only(bottom: last ? 0 : 2),
          child: Material(
            color: dest == SocialShareDestination.instagramStory
                ? scheme.secondaryContainer.withValues(alpha: 0.55)
                : scheme.surfaceContainerLow,
            borderRadius: BorderRadius.vertical(
              top: first ? outer : inner,
              bottom: last ? outer : inner,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _sharing ? null : () => _shareToDestination(dest),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    AppIcon(
                      icon,
                      size: 20,
                      color: dest == SocialShareDestination.instagramStory
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: Theme.of(context).textTheme.bodyLarge
                                ?.copyWith(fontWeight: FontWeight.w500),
                          ),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    AppIcon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildStylePane(BuildContext context, AppTokens tokens) {
    final label = Theme.of(context).textTheme.titleSmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    Widget group(String title, Widget choice) => Padding(
      padding: EdgeInsets.only(bottom: tokens.gapMd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 8, bottom: 8),
            child: Text(title, style: label),
          ),
          choice,
        ],
      ),
    );

    return ListView(
      padding: EdgeInsets.symmetric(horizontal: tokens.gapMd),
      children: [
        group(
          'Background',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final (mode, title) in const [
                    (ReplayShareBackgroundMode.blurredArtwork, 'Blurred Art'),
                    (ReplayShareBackgroundMode.artworkShades, 'Art Shades'),
                    (ReplayShareBackgroundMode.cinematicTeal, 'Teal'),
                    (ReplayShareBackgroundMode.midnight, 'Dark'),
                  ])
                    ChoiceChip(
                      label: Text(title),
                      selected: _style.backgroundMode == mode,
                      onSelected: (_) =>
                          _updateStyle(_style.copyWith(backgroundMode: mode)),
                    ),
                ],
              ),
              if (_style.backgroundMode ==
                  ReplayShareBackgroundMode.blurredArtwork)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                  child: Row(
                    children: [
                      Text('Blur', style: label),
                      Expanded(
                        child: Slider(
                          min: 0,
                          max: 60,
                          value: _style.backgroundBlur,
                          onChanged: (v) =>
                              _updateStyle(_style.copyWith(backgroundBlur: v)),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        group(
          'Card Style & Frame',
          Column(
            children: [
              SettingsSegmentedChoice<ReplayShareCardVariant>(
                semanticLabel: 'Card Style',
                options: const [
                  SettingsSegmentOption(
                    value: ReplayShareCardVariant.framedRings,
                    label: 'Framed Rings',
                    icon: Icons.album_outlined,
                  ),
                  SettingsSegmentOption(
                    value: ReplayShareCardVariant.spotlight,
                    label: 'Spotlight',
                    icon: Icons.auto_awesome_outlined,
                  ),
                ],
                selected: _style.variant,
                onChanged: (v) => _updateStyle(_style.copyWith(variant: v)),
              ),
              const SizedBox(height: 8),
              SettingsSegmentedChoice<ReplayShareFrameStyle>(
                semanticLabel: 'Frame',
                options: const [
                  SettingsSegmentOption(
                    value: ReplayShareFrameStyle.white,
                    label: 'White',
                  ),
                  SettingsSegmentOption(
                    value: ReplayShareFrameStyle.glass,
                    label: 'Glass',
                  ),
                  SettingsSegmentOption(
                    value: ReplayShareFrameStyle.dark,
                    label: 'Dark',
                  ),
                ],
                selected: _style.frameStyle,
                onChanged: (f) => _updateStyle(_style.copyWith(frameStyle: f)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                child: Row(
                  children: [
                    Text('Corners', style: label),
                    Expanded(
                      child: Slider(
                        min: 8,
                        max: 36,
                        value: _style.cardRadius,
                        onChanged: (v) =>
                            _updateStyle(_style.copyWith(cardRadius: v)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        group(
          'Size & Position (Drag / Pinch on card)',
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    Text('Card size', style: label),
                    Expanded(
                      child: Slider(
                        min: 0.65,
                        max: 1.25,
                        value: _style.cardScale,
                        onChanged: (v) =>
                            _updateStyle(_style.copyWith(cardScale: v)),
                      ),
                    ),
                  ],
                ),
              ),
              if (_style.hasCustomTransform)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => _updateStyle(_style.resetTransform()),
                    icon: const AppIcon(Icons.restart_alt_rounded, size: 18),
                    label: const Text('Reset position & size'),
                  ),
                ),
            ],
          ),
        ),
        group(
          'Highlight Stat',
          SettingsSegmentedChoice<ReplayShareMetricFocus>(
            semanticLabel: 'Highlight Stat',
            options: const [
              SettingsSegmentOption(
                value: ReplayShareMetricFocus.playCount,
                label: 'Play Count',
              ),
              SettingsSegmentOption(
                value: ReplayShareMetricFocus.listeningTime,
                label: 'Listening Time',
              ),
            ],
            selected: _style.metricFocus,
            onChanged: (m) => _updateStyle(_style.copyWith(metricFocus: m)),
          ),
        ),
        group(
          'Details',
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilterChip(
                label: const Text('Rings'),
                selected: _style.showRings,
                onSelected: (v) => _updateStyle(_style.copyWith(showRings: v)),
              ),
              FilterChip(
                label: const Text('Rank'),
                selected: _style.showRank,
                onSelected: (v) => _updateStyle(_style.copyWith(showRank: v)),
              ),
              FilterChip(
                label: const Text('Artist'),
                selected: _style.showArtist,
                onSelected: (v) => _updateStyle(_style.copyWith(showArtist: v)),
              ),
              FilterChip(
                label: const Text('Duration'),
                selected: _style.showDuration,
                onSelected: (v) =>
                    _updateStyle(_style.copyWith(showDuration: v)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
