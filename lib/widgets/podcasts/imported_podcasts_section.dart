import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/providers/music_player_provider.dart';
import 'package:muses/providers/podcasty_import_provider.dart';
import 'package:muses/services/podcasty/podcasty_models.dart';
import 'package:muses/theme/app_tokens.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/app_alert_dialog.dart';
import 'package:muses/widgets/app_bottom_sheet.dart';
import 'package:muses/widgets/app_icon.dart';
import 'package:muses/widgets/app_loading_indicator.dart';
import 'package:muses/widgets/app_progress_indicator.dart';
import 'package:muses/widgets/cover_caption.dart';
import 'package:muses/widgets/desktop/context_menu.dart';
import 'package:muses/widgets/podcasts/podcast_common.dart';
import 'package:muses/widgets/podcasts/podcast_shelves.dart';
import 'package:muses/widgets/podcasts/podcast_show_tiles.dart'
    show podcastCoverRadius;
import 'package:muses/widgets/shelf_tile_ink.dart';
import 'package:muses/widgets/track_card.dart';

/// Maps internal import stages to clean, user-friendly Muses status labels.
/// Uses the same stages as the Add Podcast sheet.
String friendlyImportStatusLabel(PodcastImportJobState job) {
  if (job.isFailed) {
    return job.errorMessage?.trim().isNotEmpty == true
        ? job.errorMessage!.trim()
        : 'Could not prepare podcast';
  }
  return switch (job.stageIndex) {
    1 => 'Checking YouTube URL...',
    2 => 'Getting Video Information...',
    3 => 'Selecting Audio Quality...',
    4 => 'Downloading MP3...',
    5 => 'Downloading Captions...',
    6 => 'Preparing Podcast...',
    7 => 'Saving to Your Podcasts...',
    8 || 9 => 'Ready to Play...',
    _ => 'Preparing Podcast...',
  };
}

/// Native Muses "Your Podcasts" section and active processing rows, built
/// exclusively with Muses's `PodcastSectionTitle`, `TrackCardSegment`,
/// `TrackCard`, `AppProgressIndicator`, and `showContextMenu`.
class ImportedPodcastsSection extends ConsumerWidget {
  const ImportedPodcastsSection({super.key, required this.inset});

  final double inset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(podcastyImportProvider);
    final jobs = state.visibleJobs;
    final episodes = state.episodes;
    if (jobs.isEmpty && episodes.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PodcastSectionTitle(title: 'Your Podcasts', inset: inset, first: true),
        for (final (i, job) in jobs.indexed)
          TrackCardSegment(
            first: i == 0,
            last: i == jobs.length - 1,
            child: _ProcessingPodcastRow(job: job),
          ),
        if (jobs.isNotEmpty && episodes.isNotEmpty) const SizedBox(height: 12),
        if (episodes.isNotEmpty)
          PodcastTileShelf(
            storageId: 'your-podcasts',
            inset: inset,
            itemCount: episodes.length,
            itemBuilder: (context, index, width) => _YourPodcastCardTile(
              key: ValueKey(episodes[index].episodeId),
              episode: episodes[index],
              queue: episodes,
              width: width,
            ),
          ),
      ],
    );
  }
}

class _ProcessingPodcastRow extends ConsumerWidget {
  const _ProcessingPodcastRow({required this.job});

  final PodcastImportJobState job;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final notifier = ref.read(podcastyImportProvider.notifier);
    final statusLabel = friendlyImportStatusLabel(job);
    final pct = job.stageIndex == 4 && job.totalBytes > 0
        ? ' · ${(job.downloadedBytes / job.totalBytes * 100).clamp(0, 100).round()}%'
        : '';

    return TrackCard(
      style: collectionTrackCardStyle(context),
      leadingArtwork: true,
      leading: SizedBox.square(
        dimension: context.tokens.coverList,
        child: Container(
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: context.tokens.borderRadiusThumb,
          ),
          alignment: Alignment.center,
          child: job.isFailed
              ? AppIcon.adaptive(
                  Icons.error_outline,
                  color: colors.error,
                  size: 22,
                )
              : const AppLoadingIndicator(size: 20),
        ),
      ),
      title: job.title,
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            job.isFailed ? statusLabel : '$statusLabel$pct',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: job.isFailed ? colors.error : colors.onSurfaceVariant,
            ),
          ),
          if (job.isActive) ...[
            const SizedBox(height: 6),
            AppProgressIndicator.linear(
              value: job.stageIndex == 4 && job.totalBytes > 0
                  ? (job.downloadedBytes / job.totalBytes).clamp(0.0, 1.0)
                  : null,
              wavy: false,
              minHeight: 2.5,
              semanticsLabel: statusLabel,
            ),
          ],
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (job.isFailed)
            IconButton(
              tooltip: 'Retry',
              icon: const AppIcon.adaptive(Icons.refresh),
              onPressed: () => notifier.retryJob(job.jobId),
            ),
          IconButton(
            tooltip: job.isFailed ? 'Dismiss' : 'Cancel',
            icon: const AppIcon.adaptive(Icons.close),
            onPressed: () => job.isFailed
                ? notifier.dismissJob(job.jobId)
                : notifier.cancelJob(job.jobId),
          ),
        ],
      ),
    );
  }
}

/// Square card tile matching `PodcastShowTile` dimensions, radius, and
/// caption typography used by Popular / Your shows shelves.
class _YourPodcastCardTile extends ConsumerWidget {
  const _YourPodcastCardTile({
    super.key,
    required this.episode,
    required this.queue,
    required this.width,
  });

  final ImportedPodcastEpisode episode;
  final List<ImportedPodcastEpisode> queue;
  final double width;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isCurrent = ref.watch(
      currentMediaItemProvider.select(
        (item) => item.value?.id == episode.episodeId,
      ),
    );
    final isPlaying = isCurrent && ref.watch(playbackPlayingProvider);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final radius = BorderRadius.circular(podcastCoverRadius(context));
    final notifier = ref.read(podcastyImportProvider.notifier);

    void playOrToggle() => ignorePodcastFuture(
      isCurrent
          ? ref.read(musicPlayerControllerProvider).togglePlayPause(isPlaying)
          : notifier.playEpisode(episode, queue: queue),
    );

    final durationText = episode.durationMs > 0
        ? podcastLengthLabel(
            context,
            Duration(milliseconds: episode.durationMs),
          )
        : null;
    final subtitleText = [episode.channelName, ?durationText].join(' · ');

    return Builder(
      builder: (tileContext) {
        Future<void> openMenu(Offset position, {Offset? origin}) =>
            _showYourPodcastMenu(
              tileContext,
              ref,
              episode: episode,
              queue: queue,
              position: position,
              origin: origin ?? contextMenuOriginOf(tileContext),
            );

        return Semantics(
          button: true,
          label: '${episode.title}, $subtitleText',
          excludeSemantics: true,
          child: ShelfTileInk(
            onTap: playOrToggle,
            onLongPress: () => unawaited(
              openMenu(contextMenuOriginOf(tileContext) ?? Offset.zero),
            ),
            borderRadius: radius,
            child: SizedBox(
              width: width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  AspectRatio(
                    aspectRatio: 1,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _LocalPodcastArtwork(
                          path: episode.artworkPath,
                          size: width,
                          borderRadius: radius,
                        ),
                        Positioned(
                          top: 6,
                          right: 6,
                          child: Builder(
                            builder: (btnCtx) => GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                final origin = contextMenuOriginOf(btnCtx);
                                unawaited(
                                  openMenu(
                                    origin ?? Offset.zero,
                                    origin: origin,
                                  ),
                                );
                              },
                              child: Container(
                                width: 28,
                                height: 28,
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.52),
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: const Icon(
                                  Icons.more_horiz,
                                  size: 16,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (episode.isInProgress)
                          Positioned(
                            left: 8,
                            right: 8,
                            bottom: 8,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: SizedBox(
                                height: 3,
                                child: ColoredBox(
                                  color: Colors.white.withValues(alpha: 0.28),
                                  child: FractionallySizedBox(
                                    alignment: AlignmentDirectional.centerStart,
                                    widthFactor: episode.progressFraction.clamp(
                                      0.04,
                                      1.0,
                                    ),
                                    child: ColoredBox(color: colors.primary),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  SizedBox(height: coverCaptionGap(context)),
                  Text(
                    episode.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: coverCaptionStyle(
                      context,
                      theme.textTheme.labelLarge?.copyWith(
                        color: isCurrent ? colors.primary : colors.onSurface,
                        fontSize: context.isMuses ? 13 : null,
                        fontWeight: context.isMuses ? FontWeight.w400 : null,
                      ),
                    ),
                  ),
                  Text(
                    subtitleText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: coverCaptionStyle(
                      context,
                      theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _LocalPodcastArtwork extends StatelessWidget {
  const _LocalPodcastArtwork({
    required this.path,
    required this.size,
    this.borderRadius,
  });

  final String? path;
  final double size;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius ?? context.tokens.borderRadiusThumb;
    final colors = Theme.of(context).colorScheme;
    final filePath = path;
    if (filePath != null && filePath.isNotEmpty) {
      final file = File(filePath);
      if (file.existsSync()) {
        final ratio = MediaQuery.devicePixelRatioOf(context);
        return ClipRRect(
          borderRadius: radius,
          child: Image.file(
            file,
            width: size,
            height: size,
            fit: BoxFit.cover,
            cacheWidth: (size * ratio).round(),
          ),
        );
      }
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: radius,
      ),
      alignment: Alignment.center,
      child: AppIcon.adaptive(
        Icons.podcasts,
        size: size * 0.4,
        color: colors.onSurfaceVariant,
      ),
    );
  }
}

/// Native Muses Liquid Glass three-dot context menu for imported podcasts.
Future<void> _showYourPodcastMenu(
  BuildContext context,
  WidgetRef ref, {
  required ImportedPodcastEpisode episode,
  required List<ImportedPodcastEpisode> queue,
  required Offset position,
  Offset? origin,
}) async {
  final l10n = context.l10n;
  final notifier = ref.read(podcastyImportProvider.notifier);
  final controller = ref.read(musicPlayerControllerProvider);

  void enqueue({required bool playNext}) {
    final playable = notifier.toPlayable(episode);
    unawaited(
      (playNext
              ? controller.playNext(playable)
              : controller.addToQueue(playable))
          .then((_) {
            if (context.mounted) {
              showPodcastMessage(
                context,
                playNext
                    ? l10n.snackbarPlayingNext
                    : l10n.snackbarAddedToQueueGeneric,
              );
            }
          }),
    );
  }

  await showContextMenu(
    context,
    position: position,
    origin: origin,
    groups: [
      [
        ContextMenuAction(
          icon: Icons.play_arrow_rounded,
          label: episode.isInProgress ? 'Resume' : 'Play',
          onSelected: () =>
              ignorePodcastFuture(notifier.playEpisode(episode, queue: queue)),
        ),
        ContextMenuAction(
          icon: Icons.playlist_play,
          label: 'Play Next',
          onSelected: () => enqueue(playNext: true),
        ),
        ContextMenuAction(
          icon: Icons.queue_music,
          label: 'Add to Queue',
          onSelected: () => enqueue(playNext: false),
        ),
      ],
      [
        if (episode.hasCaptions)
          ContextMenuAction(
            icon: Icons.closed_caption_outlined,
            label: 'View Captions',
            onSelected: () =>
                ignorePodcastFuture(_showCaptionsSheet(context, episode)),
          ),
        ContextMenuAction(
          icon: Icons.info_outline,
          label: 'Episode Details',
          onSelected: () =>
              ignorePodcastFuture(_showEpisodeDetailsSheet(context, episode)),
        ),
        ContextMenuAction(
          icon: Icons.refresh,
          label: 'Refresh Captions',
          onSelected: () => ignorePodcastFuture(
            _refreshCaptionsDialog(context, ref, episode),
          ),
        ),
      ],
      [
        ContextMenuAction(
          icon: episode.isFavourite ? Icons.star_rounded : Icons.star_outline,
          label: episode.isFavourite
              ? 'Remove from Favourites'
              : 'Add to Favourites',
          onSelected: () =>
              ignorePodcastFuture(notifier.toggleFavourite(episode)),
        ),
        ContextMenuAction(
          icon: Icons.delete_outline,
          label: 'Remove Podcast',
          destructive: true,
          onSelected: () =>
              ignorePodcastFuture(_confirmRemovePodcast(context, ref, episode)),
        ),
      ],
    ],
  );
}

Future<void> _showCaptionsSheet(
  BuildContext context,
  ImportedPodcastEpisode episode,
) async {
  var content = '';
  if (episode.captionPath != null && episode.captionPath!.isNotEmpty) {
    final file = File(episode.captionPath!);
    if (await file.exists()) {
      content = await file.readAsString();
    }
  }
  if (!context.mounted) return;
  final cleanText = content
      .replaceAll(RegExp(r'[\[<]\d{2}:\d{2}\.\d{2,3}[\]>]'), '')
      .trim();
  await showAppScrollableBottomSheet<void>(
    context: context,
    title: 'Captions',
    subtitle: episode.title,
    builder: (sheetContext, controller) => ListView(
      controller: controller,
      padding: EdgeInsets.fromLTRB(
        sheetContext.tokens.gapXl,
        sheetContext.tokens.gapSm,
        sheetContext.tokens.gapXl,
        sheetContext.tokens.gapXl,
      ),
      children: [
        SelectableText(
          cleanText.isEmpty
              ? 'No captions available for this episode.'
              : cleanText,
          style: Theme.of(
            sheetContext,
          ).textTheme.bodyMedium?.copyWith(height: 1.55),
        ),
      ],
    ),
  );
}

Future<void> _showEpisodeDetailsSheet(
  BuildContext context,
  ImportedPodcastEpisode episode,
) async {
  final durationText = episode.durationMs > 0
      ? podcastLengthLabel(context, Duration(milliseconds: episode.durationMs))
      : 'Unknown';
  await showAppScrollableBottomSheet<void>(
    context: context,
    title: episode.title,
    subtitle: episode.channelName,
    builder: (sheetContext, controller) => ListView(
      controller: controller,
      padding: EdgeInsets.fromLTRB(
        sheetContext.tokens.gapXl,
        sheetContext.tokens.gapSm,
        sheetContext.tokens.gapXl,
        sheetContext.tokens.gapXl,
      ),
      children: [
        Text(
          [
            'Duration: $durationText',
            if (episode.audioLanguage != null &&
                episode.audioLanguage!.isNotEmpty)
              'Audio: ${episode.audioLanguage}',
            if (episode.captionLanguage != null &&
                episode.captionLanguage!.isNotEmpty)
              'Captions: ${episode.captionLanguage}',
            'Available Offline',
          ].join(' · '),
          style: Theme.of(sheetContext).textTheme.bodySmall?.copyWith(
            color: Theme.of(sheetContext).colorScheme.onSurfaceVariant,
          ),
        ),
        if (episode.description.trim().isNotEmpty) ...[
          SizedBox(height: sheetContext.tokens.gapMd),
          SelectableText(
            episode.description.trim(),
            style: Theme.of(
              sheetContext,
            ).textTheme.bodyMedium?.copyWith(height: 1.5),
          ),
        ],
      ],
    ),
  );
}

Future<void> _refreshCaptionsDialog(
  BuildContext context,
  WidgetRef ref,
  ImportedPodcastEpisode episode,
) async {
  String? language;
  if (episode.sourceType == 'youtube') {
    try {
      final raw = await ref
          .read(podcastyImportProvider.notifier)
          .analyzeUrl(episode.sourceUrl);
      if (!context.mounted || raw == null) return;
      final tracks = AnalyzedPodcastSource.fromMap(
        raw,
      ).captionTracks.where((c) => c.isAutoGenerated).toList();
      if (tracks.isEmpty) {
        showPodcastMessage(
          context,
          'No auto-generated captions are available for this video.',
        );
        return;
      }
      language = await showAppBottomSheet<String>(
        context: context,
        title: 'Caption Language',
        builder: (sheetContext) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final track in tracks)
              AppSheetOption.choice(
                title: Text(track.label),
                selected: episode.captionLanguage == track.languageCode,
                onTap: () => Navigator.of(sheetContext).pop(track.languageCode),
              ),
          ],
        ),
      );
    } catch (_) {
      if (context.mounted) {
        showPodcastMessage(
          context,
          'Could not get caption languages. Please retry.',
        );
      }
      return;
    }
  } else {
    language = episode.captionLanguage;
  }
  if (language == null || !context.mounted) return;
  showPodcastMessage(context, 'Preparing Captions...');
  try {
    await ref
        .read(podcastyImportProvider.notifier)
        .extractCaptionsAgain(episode, preferredLanguage: language);
    if (context.mounted) {
      showPodcastMessage(context, 'Captions updated');
    }
  } catch (error) {
    if (context.mounted) {
      showPodcastMessage(context, 'Could not refresh captions');
    }
  }
}

Future<void> _confirmRemovePodcast(
  BuildContext context,
  WidgetRef ref,
  ImportedPodcastEpisode episode,
) async {
  final confirmed = await showAppConfirmDialog(
    context,
    title: 'Remove Podcast',
    message:
        'Remove "${episode.title}" from Your Podcasts? Only this podcast\'s offline audio, artwork, and captions will be removed.',
    confirmLabel: 'Remove',
    destructive: true,
  );
  if (!confirmed || !context.mounted) return;
  await ref.read(podcastyImportProvider.notifier).deleteEpisode(episode);
  if (context.mounted) {
    showPodcastMessage(context, 'Removed "${episode.title}"');
  }
}
