import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/features/song_share/data/social_story_share_channel.dart';
import 'package:muses/features/song_share/data/song_share_metadata_service.dart';
import 'package:muses/features/song_share/presentation/song_share_card.dart';
import 'package:muses/features/song_share/presentation/song_share_style.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/screens/lyrics_share_screen.dart'
    show LyricsCardSaver, saveShareCardWithSystemDialog;
import 'package:muses/theme/app_tokens.dart';
import 'package:muses/theme/cover_palette.dart';
import 'package:muses/theme/page_transitions.dart';
import 'package:muses/utils/widget_capture.dart';
import 'package:muses/widgets/app_bottom_sheet.dart';
import 'package:muses/widgets/app_icon.dart';
import 'package:muses/widgets/app_icon_button.dart';
import 'package:muses/widgets/app_snack_bar.dart';
import 'package:muses/widgets/expressive_button.dart';
import 'package:muses/widgets/settings_group.dart';
import 'package:share_plus/share_plus.dart' show ShareParams, SharePlus, XFile;

/// Opens the fullscreen Song Share preview modal where users inspect,
/// customize, verify ISRC metadata, and share the 9:16 card to Instagram
/// Stories, WhatsApp, Facebook, Telegram, or the system share sheet.
Future<void> openSongSharePreview(
  BuildContext context, {
  required SongShareData data,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final style = await SongShareStyle.load();
  if (!navigator.mounted) return;
  await navigator.push(
    SteadyPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => SongSharePreviewScreen(data: data, initialStyle: style),
    ),
  );
}

/// Fullscreen preview and customization experience for sharing a song card.
class SongSharePreviewScreen extends StatefulWidget {
  const SongSharePreviewScreen({
    super.key,
    required this.data,
    this.initialStyle = const SongShareStyle(),
    this.saveImage = saveShareCardWithSystemDialog,
    this.artworkOverride,
  });

  final SongShareData data;
  final SongShareStyle initialStyle;
  final LyricsCardSaver saveImage;

  @visibleForTesting
  final Widget? artworkOverride;

  @override
  State<SongSharePreviewScreen> createState() => _SongSharePreviewScreenState();
}

class _SongSharePreviewScreenState extends State<SongSharePreviewScreen> {
  final _cardKey = GlobalKey();
  final _shareButtonKey = GlobalKey();
  late SongShareStyle _style = widget.initialStyle;
  AvailableSocialApps _apps = const AvailableSocialApps();
  SongMetadataDetails? _metadata;
  List<IsrcMatchCandidate> _pendingCandidates = const [];
  bool _extractingMetadata = true;
  bool _lookingUpIsrc = false;

  /// Matches LyricsShareScreen: lower pane switches between Share/Apps and Style.
  bool _styling = false;
  bool _sharing = false;
  Color? _resolvedCoverColor;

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
    unawaited(_extractMetadata());
    unawaited(SocialStoryShareChannel.cleanupStaleSongShareFiles());
  }

  Future<void> _loadApps() async {
    final apps = await SocialStoryShareChannel.getAvailableApps();
    if (!mounted) return;
    setState(() => _apps = apps);
  }

  Future<void> _extractMetadata() async {
    final details = await SongShareMetadataService.extract(widget.data);
    if (!mounted) return;
    setState(() {
      _metadata = details;
      _extractingMetadata = false;
    });
    if (!details.hasVerifiedIsrc) {
      unawaited(_lookupIsrc(automatic: true));
    }
  }

  void _updateStyle(SongShareStyle next) {
    setState(() => _style = next);
    unawaited(next.save());
  }

  Future<void> _lookupIsrc({bool automatic = false}) async {
    final current = _metadata;
    if (_lookingUpIsrc || current == null) return;
    setState(() {
      _lookingUpIsrc = true;
      _pendingCandidates = const [];
    });
    try {
      final result = await SongShareMetadataService.searchIsrcOnline(current);
      if (!mounted) return;
      switch (result.status) {
        case IsrcVerificationStatus.verifiedFromLookup:
          final match = result.verifiedMatch!;
          final updated = current.copyWith(
            isrc: match.isrc,
            album: current.album ?? match.album,
            releaseYear: current.releaseYear ?? match.releaseYear,
            durationMs: current.durationMs ?? match.durationMs,
            musicBrainzRecordingId:
                current.musicBrainzRecordingId ?? match.musicBrainzRecordingId,
            isrcStatus: IsrcVerificationStatus.verifiedFromLookup,
            isrcSource: match.source,
          );
          SongShareMetadataService.remember(widget.data, updated);
          setState(() => _metadata = updated);
          if (!automatic) {
            showAppSnackBar(
              context,
              content: Text('Verified ISRC:${match.isrc} (${match.source})'),
            );
          }
        case IsrcVerificationStatus.needsConfirmation:
          setState(() => _pendingCandidates = result.candidates);
          if (!automatic) {
            await _showCandidatePicker(current, result.candidates);
          }
        case IsrcVerificationStatus.unavailable:
        case IsrcVerificationStatus.verifiedFromFile:
          if (!automatic) {
            showAppSnackBar(
              context,
              content: const Text(
                'Verified ISRC unavailable for this exact recording.',
              ),
            );
          }
      }
    } finally {
      if (mounted) setState(() => _lookingUpIsrc = false);
    }
  }

  Future<void> _showCandidatePicker(
    SongMetadataDetails current,
    List<IsrcMatchCandidate> candidates,
  ) async {
    final picked = await showAppBottomSheet<IsrcMatchCandidate>(
      context: context,
      useRootNavigator: true,
      title: 'Confirm Recording Match',
      subtitle: 'Select the exact recording to use its ISRC',
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: AppSheetOptions(
          children: [
            for (final candidate in candidates)
              AppSheetOption(
                leading: const AppIcon(Icons.verified_outlined),
                title: Text('${candidate.title} · ${candidate.artist}'),
                subtitle: Text(
                  [
                    'ISRC:${candidate.isrc}',
                    candidate.source,
                    if (candidate.album != null) candidate.album!,
                    if (candidate.releaseYear != null) candidate.releaseYear!,
                    candidate.versionKind.name,
                  ].join(' · '),
                ),
                onTap: () => Navigator.pop(sheetContext, candidate),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final updated = current.copyWith(
      isrc: picked.isrc,
      album: current.album ?? picked.album,
      releaseYear: current.releaseYear ?? picked.releaseYear,
      durationMs: current.durationMs ?? picked.durationMs,
      musicBrainzRecordingId:
          current.musicBrainzRecordingId ?? picked.musicBrainzRecordingId,
      isrcStatus: IsrcVerificationStatus.verifiedFromLookup,
      isrcSource: picked.source,
    );
    SongShareMetadataService.remember(widget.data, updated);
    setState(() {
      _metadata = updated;
      _pendingCandidates = const [];
    });
  }

  Future<File?> _renderSharePng() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return null;
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final fileName = '${SocialStoryShareChannel.filePrefix}$stamp.png';
    final file = await captureBoundaryToPngFile(
      _cardKey,
      pixelRatio: songShareCardPixelRatio,
      fileName: fileName,
      opaque: true,
    );
    if (file == null) {
      throw StateError('Song share card could not be captured');
    }
    unawaited(
      SocialStoryShareChannel.cleanupStaleSongShareFiles(keepPath: file.path),
    );
    return file;
  }

  Future<void> _copyText(String value, String confirmation) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    showAppSnackBar(context, content: Text(confirmation));
  }

  Future<void> _shareToSystemSheet() async {
    if (_sharing) return;
    final l10n = context.l10n;
    final origin = _originOf(_shareButtonKey.currentContext);
    setState(() => _sharing = true);
    try {
      final file = await _renderSharePng();
      if (file == null) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'image/png')],
          text: widget.data.shareCaption(),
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
    if (destination == SocialShareDestination.instagramStory) {
      return _prepareAndLaunchInstagramStory();
    }
    final l10n = context.l10n;
    final origin = _originOf(_shareButtonKey.currentContext);
    setState(() => _sharing = true);
    try {
      final file = await _renderSharePng();
      if (file == null) return;
      final launched = await SocialStoryShareChannel.shareToApp(
        destination,
        file,
        caption: widget.data.shareCaption(),
      );
      if (!launched) {
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path, mimeType: 'image/png')],
            text: widget.data.shareCaption(),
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

  /// Prepares the verified ISRC clipboard search query, shows concise
  /// Instagram Music Library steps, and launches Instagram Story composer.
  Future<void> _prepareAndLaunchInstagramStory() async {
    final details = _metadata;
    final isrcQuery = details?.instagramIsrcQuery;
    final fallbackSearch =
        details?.alternativeSearchQuery ?? widget.data.shareCaption();
    final primaryQuery = isrcQuery ?? fallbackSearch;

    await Clipboard.setData(ClipboardData(text: primaryQuery));
    if (!mounted) return;

    final proceed = await showAppBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      title: 'Instagram Stories Music',
      subtitle: isrcQuery != null
          ? 'Copied $isrcQuery to clipboard'
          : 'ISRC unavailable, copied "$fallbackSearch" instead',
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'In Instagram Story composer:',
                      style: Theme.of(sheetContext).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '1. Open Stickers and select Music.\n'
                      '2. Paste $primaryQuery into the search box.\n'
                      '3. Select the matching original recording.\n'
                      '4. Publish your Story.',
                      style: Theme.of(sheetContext).textTheme.bodySmall,
                    ),
                    if (isrcQuery != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        'If Instagram does not list the ISRC, search "$fallbackSearch".',
                        style: Theme.of(sheetContext).textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  if (isrcQuery != null) ...[
                    Expanded(
                      child: ExpressiveButton(
                        tonal: true,
                        onPressed: () {
                          Clipboard.setData(
                            ClipboardData(text: fallbackSearch),
                          );
                          showAppSnackBar(
                            sheetContext,
                            content: Text('Copied "$fallbackSearch"'),
                          );
                        },
                        child: const Text(
                          'Copy Title',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    flex: 2,
                    child: ExpressiveButton(
                      onPressed: () => Navigator.pop(sheetContext, true),
                      icon: const AppIcon(Icons.auto_awesome_outlined),
                      child: const Text(
                        'Open Instagram',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );

    if (proceed != true || !mounted) return;
    final l10n = context.l10n;
    final origin = _originOf(_shareButtonKey.currentContext);
    setState(() => _sharing = true);
    try {
      final file = await _renderSharePng();
      if (file == null) return;
      final (topTone, bottomTone) = songSharePastelColors(
        _resolvedCoverColor,
        preset: _style.backgroundGradient,
      );
      final launched = await SocialStoryShareChannel.shareToInstagramStory(
        file,
        topBackgroundColor: topTone,
        bottomBackgroundColor: bottomTone,
      );
      if (!launched) {
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path, mimeType: 'image/png')],
            text: widget.data.shareCaption(),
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

  Future<void> _saveImage() async {
    if (_sharing) return;
    final l10n = context.l10n;
    final safeName = widget.data.title
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
        .trim();
    setState(() => _sharing = true);
    try {
      final file = await _renderSharePng();
      if (file == null) return;
      final saved = await widget.saveImage(
        '${safeName.isEmpty ? 'song' : safeName}.png',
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

  static ButtonStyle _actionStyle(ThemeData theme) => ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(64, 56)),
    textStyle: WidgetStatePropertyAll(theme.textTheme.titleMedium),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = context.tokens;
    final l10n = context.l10n;
    final hasIsrc = _metadata?.hasVerifiedIsrc ?? false;

    return Scaffold(
      appBar: AppBar(
        leading: AppIconButton(
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          icon: const AppIcon(Icons.close),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(l10n.shareSongTitle),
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
                child: _buildCardPreview(context),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                tokens.gapLg,
                tokens.gapSm,
                tokens.gapLg,
                tokens.gapSm,
              ),
              child: Row(
                children: [
                  Expanded(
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
                      onChanged: (styling) =>
                          setState(() => _styling = styling),
                    ),
                  ),
                  if (hasIsrc) ...[
                    SizedBox(width: tokens.gapMd),
                    _IsrcVerifiedChip(
                      onTap: () => _copyText(
                        _metadata!.instagramIsrcQuery!,
                        'Copied ${_metadata!.instagramIsrcQuery!} for Instagram',
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              flex: 4,
              child: IndexedStack(
                index: _styling ? 1 : 0,
                children: [
                  _buildAppsAndIsrcPane(context, scheme, tokens),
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

  /// Matches LyricsShareScreen._card with direct finger drag & pinch-to-resize.
  /// Dragging moves the floating card; pinching resizes it; double-tap resets.
  Widget _buildCardPreview(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: AspectRatio(
        aspectRatio:
            songShareCardLogicalSize.width / songShareCardLogicalSize.height,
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
                  1.30,
                );
                final delta = details.focalPoint - _gestureStartFocal;
                var nextX = (_gestureStartOffsetX + (delta.dx / (previewW / 2)))
                    .clamp(-0.85, 0.85);
                var nextY = (_gestureStartOffsetY + (delta.dy / (previewH / 2)))
                    .clamp(-0.85, 0.85);

                // Subtle magnetic snap to horizontal/vertical center.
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
              onScaleEnd: (_) => unawaited(_style.save()),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(28),
                      boxShadow: [
                        BoxShadow(
                          color: colors.shadow.withValues(alpha: 0.22),
                          blurRadius: 24,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(28),
                      child: FittedBox(
                        child: CoverSourceColorBuilder(
                          imageSource: widget.data.artUri,
                          builder: (context, coverColor) {
                            _resolvedCoverColor = coverColor;
                            return RepaintBoundary(
                              key: _cardKey,
                              child: SongShareCard(
                                data: widget.data,
                                metadata: _metadata,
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

  Widget _buildAppsAndIsrcPane(
    BuildContext context,
    ColorScheme scheme,
    AppTokens tokens,
  ) {
    final details = _metadata;
    final hasIsrc = details?.hasVerifiedIsrc ?? false;
    final isrcQuery = details?.instagramIsrcQuery;

    final destinations = <(SocialShareDestination, String, String, IconData)>[
      if (_apps.instagram)
        (
          SocialShareDestination.instagramStory,
          'Instagram Stories',
          hasIsrc
              ? 'Copies $isrcQuery & opens Story composer'
              : 'Opens Story composer with card artwork',
          Icons.auto_awesome_outlined,
        ),
      if (_apps.whatsapp)
        (
          SocialShareDestination.whatsapp,
          'WhatsApp',
          'Share card to WhatsApp Status or chat',
          Icons.chat_bubble_outline,
        ),
      if (_apps.facebook)
        (
          SocialShareDestination.facebook,
          'Facebook',
          'Share card to Facebook Stories or feed',
          Icons.public_outlined,
        ),
      if (_apps.telegram)
        (
          SocialShareDestination.telegram,
          'Telegram',
          'Send card to Telegram',
          Icons.send_outlined,
        ),
    ];

    return ListView(
      padding: EdgeInsets.fromLTRB(tokens.gapMd, 0, tokens.gapMd, tokens.gapMd),
      children: [
        _SharePaneRow(
          first: true,
          last: destinations.isEmpty,
          selected: hasIsrc,
          icon: hasIsrc ? Icons.verified_rounded : Icons.music_note_outlined,
          title: _extractingMetadata
              ? 'Inspecting audio metadata...'
              : _lookingUpIsrc
              ? 'Searching online for ISRC...'
              : hasIsrc && isrcQuery != null
              ? isrcQuery
              : _pendingCandidates.isNotEmpty
              ? '${_pendingCandidates.length} ISRC matches found'
              : 'ISRC unavailable',
          subtitle: hasIsrc
              ? (details?.isrcSource != null
                    ? 'Verified via ${details!.isrcSource} · Tap to copy'
                    : 'Verified · Tap to copy for Instagram')
              : 'Tap to search online recording ISRC',
          trailingLabel: hasIsrc && isrcQuery != null
              ? 'Copy'
              : _pendingCandidates.isNotEmpty && details != null
              ? 'Review'
              : _lookingUpIsrc
              ? '...'
              : 'Search',
          onTap: () {
            if (hasIsrc && isrcQuery != null) {
              _copyText(isrcQuery, 'Copied $isrcQuery for Instagram');
            } else if (_pendingCandidates.isNotEmpty && details != null) {
              _showCandidatePicker(details, _pendingCandidates);
            } else if (!_extractingMetadata && !_lookingUpIsrc) {
              _lookupIsrc();
            }
          },
        ),
        for (final (i, (dest, title, subtitle, icon)) in destinations.indexed)
          _SharePaneRow(
            first: false,
            last: i == destinations.length - 1,
            selected: dest == SocialShareDestination.instagramStory,
            icon: icon,
            title: title,
            subtitle: subtitle,
            onTap: _sharing ? null : () => _shareToDestination(dest),
          ),
      ],
    );
  }

  /// Matches LyricsShareScreen._StylePane using SettingsSegmentedChoice groups.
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
          'Template',
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final (tpl, title) in const [
                (SongShareTemplate.classic, 'Classic'),
                (SongShareTemplate.frostedGlass, 'Liquid Glass'),
                (SongShareTemplate.midnight, 'Midnight'),
                (SongShareTemplate.minimalPoster, 'Minimal'),
                (SongShareTemplate.vinyl, 'Vinyl'),
                (SongShareTemplate.polaroid, 'Polaroid'),
              ])
                ChoiceChip(
                  label: Text(title),
                  selected: _style.template == tpl,
                  onSelected: (_) => _updateStyle(_style.applyTemplate(tpl)),
                ),
            ],
          ),
        ),
        group(
          'Layout',
          Column(
            children: [
              SettingsSegmentedChoice<SongShareLayout>(
                semanticLabel: 'Layout',
                options: const [
                  SettingsSegmentOption(
                    value: SongShareLayout.vertical,
                    label: 'Card',
                    icon: Icons.crop_portrait,
                  ),
                  SettingsSegmentOption(
                    value: SongShareLayout.compact,
                    label: 'Banner',
                    icon: Icons.view_agenda_outlined,
                  ),
                  SettingsSegmentOption(
                    value: SongShareLayout.vinyl,
                    label: 'Vinyl',
                    icon: Icons.album_outlined,
                  ),
                ],
                selected: _style.cardLayout,
                onChanged: (layout) =>
                    _updateStyle(_style.copyWith(cardLayout: layout)),
              ),
              const SizedBox(height: 8),
              SettingsSegmentedChoice<SongShareArtworkShape>(
                semanticLabel: 'Artwork shape',
                options: const [
                  SettingsSegmentOption(
                    value: SongShareArtworkShape.rounded,
                    label: 'Rounded',
                  ),
                  SettingsSegmentOption(
                    value: SongShareArtworkShape.sharp,
                    label: 'Square',
                  ),
                  SettingsSegmentOption(
                    value: SongShareArtworkShape.circle,
                    label: 'Circle',
                  ),
                ],
                selected: _style.artworkShape,
                onChanged: (shape) =>
                    _updateStyle(_style.copyWith(artworkShape: shape)),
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
                        max: 1.30,
                        value: _style.cardScale,
                        onChanged: (v) =>
                            _updateStyle(_style.copyWith(cardScale: v)),
                      ),
                    ),
                  ],
                ),
              ),
              SettingsSegmentedChoice<SongShareCardPosition>(
                semanticLabel: 'Position',
                options: const [
                  SettingsSegmentOption(
                    value: SongShareCardPosition.top,
                    label: 'Top',
                  ),
                  SettingsSegmentOption(
                    value: SongShareCardPosition.center,
                    label: 'Center',
                  ),
                  SettingsSegmentOption(
                    value: SongShareCardPosition.bottom,
                    label: 'Bottom',
                  ),
                ],
                selected: _style.cardPosition,
                onChanged: (pos) => _updateStyle(
                  _style.copyWith(
                    cardPosition: pos,
                    cardOffsetX: 0.0,
                    cardOffsetY: 0.0,
                  ),
                ),
              ),
              if (_style.hasCustomTransform) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => _updateStyle(_style.resetTransform()),
                    icon: const AppIcon(Icons.restart_alt_rounded, size: 18),
                    label: const Text('Reset position & size'),
                  ),
                ),
              ],
            ],
          ),
        ),
        group(
          'Background',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final (preset, title) in const [
                    (SongShareGradientPreset.pastel, 'Pastel'),
                    (SongShareGradientPreset.vivid, 'Vivid'),
                    (SongShareGradientPreset.sunset, 'Sunset'),
                    (SongShareGradientPreset.mesh, 'Aurora'),
                    (SongShareGradientPreset.monochrome, 'Mono'),
                    (SongShareGradientPreset.none, 'None'),
                  ])
                    ChoiceChip(
                      label: Text(title),
                      selected: _style.backgroundGradient == preset,
                      onSelected: (_) => _updateStyle(
                        _style.copyWith(backgroundGradient: preset),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              SwitchListTile.adaptive(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                title: const Text('Artwork blur background'),
                value: _style.useBackgroundArtwork,
                onChanged: (v) =>
                    _updateStyle(_style.copyWith(useBackgroundArtwork: v)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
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
          'Card Surface',
          Column(
            children: [
              SettingsSegmentedChoice<SongShareCardAppearance>(
                semanticLabel: 'Card',
                options: const [
                  SettingsSegmentOption(
                    value: SongShareCardAppearance.white,
                    label: 'White',
                  ),
                  SettingsSegmentOption(
                    value: SongShareCardAppearance.frosted,
                    label: 'Frosted',
                  ),
                  SettingsSegmentOption(
                    value: SongShareCardAppearance.dark,
                    label: 'Dark',
                  ),
                  SettingsSegmentOption(
                    value: SongShareCardAppearance.transparent,
                    label: 'Clear',
                  ),
                ],
                selected: _style.cardAppearance,
                onChanged: (app) =>
                    _updateStyle(_style.copyWith(cardAppearance: app)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    Text('Corners', style: label),
                    Expanded(
                      child: Slider(
                        min: 0,
                        max: 32,
                        value: _style.cardRadius,
                        onChanged: (v) =>
                            _updateStyle(_style.copyWith(cardRadius: v)),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    Text('Shadow', style: label),
                    Expanded(
                      child: Slider(
                        min: 0,
                        max: 1,
                        value: _style.cardShadow,
                        onChanged: (v) =>
                            _updateStyle(_style.copyWith(cardShadow: v)),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    Text('Artwork', style: label),
                    Expanded(
                      child: Slider(
                        min: 0.78,
                        max: 1.0,
                        value: _style.artworkScale,
                        onChanged: (v) =>
                            _updateStyle(_style.copyWith(artworkScale: v)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        group(
          context.l10n.lyricsShareAlign,
          SettingsSegmentedChoice<TextAlign>(
            semanticLabel: context.l10n.lyricsShareAlign,
            options: const [
              SettingsSegmentOption(
                value: TextAlign.start,
                label: 'Left',
                icon: Icons.format_align_left,
              ),
              SettingsSegmentOption(
                value: TextAlign.center,
                label: 'Center',
                icon: Icons.format_align_center,
              ),
              SettingsSegmentOption(
                value: TextAlign.end,
                label: 'Right',
                icon: Icons.format_align_right,
              ),
            ],
            selected: _style.textAlign,
            onChanged: (align) =>
                _updateStyle(_style.copyWith(textAlign: align)),
          ),
        ),
        group(
          'Typography',
          Column(
            children: [
              SettingsSegmentedChoice<SongShareTypography>(
                semanticLabel: 'Typography',
                options: const [
                  SettingsSegmentOption(
                    value: SongShareTypography.modern,
                    label: 'Modern',
                  ),
                  SettingsSegmentOption(
                    value: SongShareTypography.editorial,
                    label: 'Editorial',
                  ),
                  SettingsSegmentOption(
                    value: SongShareTypography.bold,
                    label: 'Bold',
                  ),
                  SettingsSegmentOption(
                    value: SongShareTypography.mono,
                    label: 'Mono',
                  ),
                ],
                selected: _style.typography,
                onChanged: (typo) =>
                    _updateStyle(_style.copyWith(typography: typo)),
              ),
              const SizedBox(height: 8),
              SettingsSegmentedChoice<SongShareTextColor>(
                semanticLabel: 'Text color',
                options: const [
                  SettingsSegmentOption(
                    value: SongShareTextColor.auto,
                    label: 'Auto',
                  ),
                  SettingsSegmentOption(
                    value: SongShareTextColor.dark,
                    label: 'Dark',
                  ),
                  SettingsSegmentOption(
                    value: SongShareTextColor.light,
                    label: 'Light',
                  ),
                  SettingsSegmentOption(
                    value: SongShareTextColor.accent,
                    label: 'Accent',
                  ),
                ],
                selected: _style.textColor,
                onChanged: (color) =>
                    _updateStyle(_style.copyWith(textColor: color)),
              ),
            ],
          ),
        ),
        group(
          'Details',
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilterChip(
                label: const Text('Title'),
                selected: _style.showTitle,
                onSelected: (v) => _updateStyle(_style.copyWith(showTitle: v)),
              ),
              FilterChip(
                label: const Text('Artist'),
                selected: _style.showArtist,
                onSelected: (v) => _updateStyle(_style.copyWith(showArtist: v)),
              ),
              FilterChip(
                label: const Text('Album'),
                selected: _style.showAlbum,
                onSelected: (v) => _updateStyle(_style.copyWith(showAlbum: v)),
              ),
              FilterChip(
                label: const Text('Year'),
                selected: _style.showYear,
                onSelected: (v) => _updateStyle(_style.copyWith(showYear: v)),
              ),
              FilterChip(
                label: const Text('Muses'),
                selected: _style.showBranding,
                onSelected: (v) =>
                    _updateStyle(_style.copyWith(showBranding: v)),
              ),
              FilterChip(
                label: const Text('ISRC Tag'),
                selected: _style.showTechnicalIds,
                onSelected: (v) =>
                    _updateStyle(_style.copyWith(showTechnicalIds: v)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _IsrcVerifiedChip extends StatelessWidget {
  const _IsrcVerifiedChip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.secondaryContainer,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.verified_rounded,
                size: 16,
                color: scheme.onSecondaryContainer,
              ),
              const SizedBox(width: 4),
              Text(
                'ISRC',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: scheme.onSecondaryContainer,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Styled identically to LyricsShareScreen's `_LineChoice` grouped cards.
class _SharePaneRow extends StatelessWidget {
  const _SharePaneRow({
    required this.first,
    required this.last,
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailingLabel,
    required this.onTap,
  });

  final bool first;
  final bool last;
  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final String? trailingLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final outer = Radius.circular(first || last ? 20 : 6);
    final inner = const Radius.circular(6);
    final radius = BorderRadius.vertical(
      top: first ? outer : inner,
      bottom: last ? outer : inner,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 2),
      child: Material(
        color: selected
            ? scheme.secondaryContainer.withValues(alpha: 0.55)
            : scheme.surfaceContainerLow,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                AppIcon(
                  icon,
                  size: 20,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (trailingLabel != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      trailingLabel!,
                      style: Theme.of(
                        context,
                      ).textTheme.labelLarge?.copyWith(color: scheme.primary),
                    ),
                  )
                else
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
  }
}
