import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/features/metadata_enrichment/application/background_metadata_enrichment_service.dart';
import 'package:muses/features/metadata_enrichment/data/lyrics_enrichment_service.dart';
import 'package:muses/features/song_share/data/social_story_share_channel.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/providers/local_library_provider.dart';
import 'package:muses/providers/music_player_provider.dart';
import 'package:muses/services/library_database.dart';
import 'package:muses/services/metadata_cover_resources.dart';
import 'package:muses/services/metadata_persistence_service.dart';
import 'package:muses/services/platform_bridge.dart';
import 'package:muses/services/source_metadata_events.dart';
import 'package:muses/widgets/app_bottom_sheet.dart';
import 'package:muses/widgets/app_icon.dart';
import 'package:muses/widgets/app_snack_bar.dart';
import 'package:muses/widgets/expressive_button.dart';
import 'package:muses/widgets/player_artwork.dart';
import 'package:path_provider/path_provider.dart';

/// Opens the Music Player's manual Search Metadata sheet using Muses's
/// Liquid Glass sheet surface. Never exposes extension or provider settings.
Future<void> showSearchMetadataSheet(
  BuildContext context, {
  required MediaItem mediaItem,
  BackgroundMetadataEnrichmentService? service,
}) {
  return showAppBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    maxHeightFactor: 0.78,
    title: context.l10n.nowPlayingSearchMetadata,
    subtitle: [
      mediaItem.title,
      if ((mediaItem.artist ?? '').trim().isNotEmpty) mediaItem.artist!.trim(),
    ].join(' · '),
    builder: (sheetContext) => _SearchMetadataSheetBody(
      mediaItem: mediaItem,
      service: service ?? BackgroundMetadataEnrichmentService.instance,
    ),
  );
}

class _SearchMetadataSheetBody extends StatefulWidget {
  const _SearchMetadataSheetBody({
    required this.mediaItem,
    required this.service,
  });

  final MediaItem mediaItem;
  final BackgroundMetadataEnrichmentService service;

  @override
  State<_SearchMetadataSheetBody> createState() =>
      _SearchMetadataSheetBodyState();
}

class _SearchMetadataSheetBodyState extends State<_SearchMetadataSheetBody> {
  List<SearchMetadataOption> _options = const [];
  int _selectedIndex = 0;
  bool _loading = true;
  bool _applying = false;
  bool _safPermissionMissing = false;
  bool _loadingLyrics = false;
  String? _errorMessage;

  String? get _filePath =>
      SongShareData.resolveLocalFileFromMediaItem(widget.mediaItem);

  @override
  void initState() {
    super.initState();
    unawaited(_search());
  }

  Future<void> _search() async {
    setState(() {
      _loading = true;
      _errorMessage = null;
      _safPermissionMissing = false;
    });
    try {
      final share = SongShareData.fromMediaItem(widget.mediaItem);
      final result = await widget.service.searchManualCandidates(
        title: share.title,
        artist: share.artist,
        album: share.album,
        isrc: share.isrc,
        filePath: share.songFile,
        durationMs: widget.mediaItem.duration?.inMilliseconds,
      );
      if (!mounted) return;
      setState(() {
        _options = result.options;
        _selectedIndex = 0;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = 'Could not search music metadata right now.';
      });
    }
  }

  Future<void> _selectCandidate(int index) async {
    if (index < 0 || index >= _options.length) return;
    setState(() => _selectedIndex = index);
    final option = _options[index];
    if (option.lyrics != null) return;
    setState(() => _loadingLyrics = true);
    try {
      final cand = option.candidate;
      final fetched = await LyricsEnrichmentService.fetchLyrics(
        trackId: cand.isrc ?? _filePath ?? cand.title,
        title: cand.title,
        artist: cand.artist,
        album: cand.album,
        filePath: _filePath ?? '',
        durationMs:
            cand.durationMs ?? widget.mediaItem.duration?.inMilliseconds ?? 0,
        preferredProvider: cand.providerId,
      );
      if (!mounted) return;
      if (fetched != null && index < _options.length) {
        final updated = List<SearchMetadataOption>.of(_options);
        updated[index] = SearchMetadataOption(
          candidate: cand,
          score: option.score,
          lyrics: fetched,
        );
        setState(() {
          _options = updated;
          _loadingLyrics = false;
        });
      } else {
        setState(() => _loadingLyrics = false);
      }
    } catch (_) {
      if (mounted) setState(() => _loadingLyrics = false);
    }
  }

  static String _lyricsPreviewText(String raw) {
    final timestamp = RegExp(
      r'(?:\[\d{1,2}:\d{2}(?:[.,]\d{1,3})?\]|<\d{1,2}:\d{2}(?:[.,]\d{1,3})?>)',
    );
    final lines = <String>[];
    for (final line in raw.split('\n')) {
      final cleaned = line.replaceAll(timestamp, '').trim();
      if (cleaned.isEmpty || cleaned.startsWith('[')) continue;
      lines.add(cleaned);
      if (lines.length >= 3) break;
    }
    return lines.join('\n');
  }

  Future<void> _grantFolderAccessAndRetry() async {
    try {
      final granted = await PlatformBridge.pickSafTree();
      if (!mounted) return;
      if (granted != null && granted['can_write'] == true) {
        setState(() => _safPermissionMissing = false);
        await _applySelected();
      } else {
        showAppSnackBar(
          context,
          content: const Text(
            'Folder write permission was not granted. Song remains playable.',
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        content: const Text('Could not open folder permission picker.'),
      );
    }
  }

  Future<void> _applySelected() async {
    if (_applying || _options.isEmpty) return;
    final chosen = _options[_selectedIndex];
    final filePath = _filePath;
    if (filePath == null || filePath.trim().isEmpty) {
      showAppSnackBar(
        context,
        content: const Text('This track is not a writable local audio file.'),
      );
      return;
    }

    setState(() {
      _applying = true;
      _safPermissionMissing = false;
    });

    try {
      // Verify Android SAF write permission before attempting embedded write.
      if (filePath.startsWith('content://')) {
        final access = await PlatformBridge.checkSafWritePermission(filePath);
        if (!mounted) return;
        if (access['has_write'] != true) {
          setState(() {
            _applying = false;
            _safPermissionMissing = true;
          });
          return;
        }
      }

      // Download & persist album cover into Muses's permanent library_covers
      // folder so both the embedded audio file AND live player/library views
      // immediately switch to the new cover art.
      final cand = chosen.candidate;
      String? persistedCoverPath;
      if (cand.artworkUrl != null && cand.artworkUrl!.trim().isNotEmpty) {
        final downloadedArt =
            await BackgroundMetadataEnrichmentService.downloadAndValidateArtwork(
              cand.artworkUrl!,
            );
        if (downloadedArt != null) {
          persistedCoverPath = await _persistCoverToLibraryFolder(
            downloadedArt,
          );
        }
      }

      // Fetch lyrics BEFORE saving tags so verified lyrics are embedded into
      // the audio file itself (ID3 USLT / Vorbis LYRICS / M4A) AND saved into
      // Muses's lyrics store.
      final lyrics =
          chosen.lyrics ??
          await LyricsEnrichmentService.fetchLyrics(
            trackId: cand.isrc ?? filePath,
            title: cand.title,
            artist: cand.artist,
            album: cand.album,
            filePath: filePath,
            durationMs:
                cand.durationMs ??
                widget.mediaItem.duration?.inMilliseconds ??
                0,
            preferredProvider: cand.providerId,
          );

      // Replace ALL existing file tags cleanly: clear every standard tag field
      // first so old website/promotional junk is completely removed from the
      // audio file in storage/SAF, then populate verified metadata + lyrics.
      final fields = <String, String>{
        'title': cand.title.trim(),
        'artist': cand.artist.trim(),
        'album': (cand.album ?? '').trim(),
        'album_artist': (cand.albumArtist ?? cand.artist).trim(),
        'genre': (cand.genre ?? '').trim(),
        'date': (cand.releaseDate ?? cand.releaseYear ?? '').trim(),
        'year': (cand.releaseYear ?? '').trim(),
        'track_number': cand.trackNumber?.toString() ?? '',
        'disc_number': cand.discNumber?.toString() ?? '',
        'isrc': (cand.isrc ?? '').trim(),
        'composer': (cand.composer ?? '').trim(),
        'copyright': (cand.copyright ?? '').trim(),
        'label': (cand.recordLabel ?? '').trim(),
        'publisher': (cand.publisher ?? '').trim(),
        'comment': '',
        if (lyrics != null && lyrics.content.trim().isNotEmpty)
          'lyrics': lyrics.content.trim(),
      };

      final covers = MetadataCoverResources();
      MetadataSaveResult saveResult;
      try {
        saveResult = await MetadataPersistenceService(covers: covers).save(
          MetadataSaveRequest(
            filePath: filePath,
            metadata: fields,
            artistTagMode: 'joined',
            selectedCoverPath: persistedCoverPath,
            // Full replacement: remove all old/corrupted tags from the file.
            preserveUnspecifiedTags: false,
          ),
        );
      } finally {
        await covers.dispose();
      }

      if (!mounted) return;
      if (saveResult.failure != null) {
        final errText = saveResult.error?.toString() ?? '';
        if (errText.contains('saf_write_permission_required')) {
          setState(() {
            _applying = false;
            _safPermissionMissing = true;
          });
          return;
        }
        final detail = errText.trim().isNotEmpty
            ? errText.trim()
            : saveResult.failure!.name;
        showAppSnackBar(
          context,
          content: Text('Could not update embedded metadata ($detail).'),
        );
        setState(() => _applying = false);
        return;
      }

      // Persist retrieved lyrics into Muses's sidecar/player lyrics store too.
      if (lyrics != null) {
        await LyricsEnrichmentService.saveLyrics(
          filePath: filePath,
          lyrics: lyrics,
        );
      }

      // Evict stale cached album artwork so the new cover renders immediately.
      if (persistedCoverPath != null) {
        final imageCache = PaintingBinding.instance.imageCache;
        imageCache.clear();
        imageCache.clearLiveImages();
      }

      // Refresh local library DB, live player MediaItem, and listeners.
      try {
        await LibraryDatabase.instance.upsertBatchExcludingHistory([
          LocalLibraryItem(
            id: widget.mediaItem.id,
            trackName: cand.title,
            artistName: cand.artist,
            albumName: cand.album ?? widget.mediaItem.album ?? '',
            albumArtist: cand.albumArtist,
            filePath: filePath,
            fileModTime: DateTime.now().millisecondsSinceEpoch ~/ 1000,
            scannedAt: DateTime.now(),
            genre: cand.genre,
            releaseDate: cand.releaseDate ?? cand.releaseYear,
            isrc: cand.isrc,
            trackNumber: cand.trackNumber,
            discNumber: cand.discNumber,
            coverPath: persistedCoverPath,
            duration: cand.durationMs != null
                ? (cand.durationMs! / 1000).round()
                : widget.mediaItem.duration?.inSeconds,
          ).toJson(),
        ], sourceId: '');
      } catch (_) {}

      if (mounted) {
        try {
          final container = ProviderScope.containerOf(context, listen: false);
          container
              .read(musicPlayerControllerProvider)
              .updateTrackMetadataForSource(
                filePath,
                title: cand.title,
                artist: cand.artist,
                album: cand.album,
                artUri: persistedCoverPath != null
                    ? Uri.file(persistedCoverPath).toString()
                    : null,
                genre: cand.genre,
                isrc: cand.isrc,
              );
          unawaited(
            container.read(localLibraryProvider.notifier).reloadFromStorage(),
          );
        } catch (_) {}
      }

      await SourceMetadataEvents.instance.publish(filePath);
      if (!mounted) return;
      Navigator.of(context).pop();
      showAppSnackBar(
        context,
        content: Text(
          lyrics != null
              ? 'Updated metadata, cover art, and lyrics for ${cand.title}.'
              : persistedCoverPath != null
              ? 'Updated metadata and cover art for ${cand.title}.'
              : 'Updated metadata for ${cand.title}.',
        ),
      );
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  Future<String> _persistCoverToLibraryFolder(File downloadedArt) async {
    try {
      final supportDir = await getApplicationSupportDirectory();
      final coverDir = Directory('${supportDir.path}/library_covers');
      if (!await coverDir.exists()) {
        await coverDir.create(recursive: true);
      }
      final target = File(
        '${coverDir.path}/cover_enriched_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      await downloadedArt.copy(target.path);
      return target.path;
    } catch (_) {
      return downloadedArt.path;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    if (_loading) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox.square(
              dimension: 28,
              child: CircularProgressIndicator(strokeWidth: 2.6),
            ),
            const SizedBox(height: 14),
            Text(
              'Searching music metadata...',
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      );
    }

    if (_safPermissionMissing) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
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
              child: const Text(
                'Folder write permission is required to save embedded metadata into this folder. Your song stays playable.',
              ),
            ),
            const SizedBox(height: 14),
            ExpressiveButton(
              onPressed: _grantFolderAccessAndRetry,
              icon: const AppIcon(Icons.folder_open_outlined),
              child: const Text('Grant Folder Access'),
            ),
          ],
        ),
      );
    }

    if (_errorMessage != null || _options.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _errorMessage ?? 'No matching recording found.',
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 14),
            ExpressiveButton(
              tonal: true,
              onPressed: _search,
              icon: const AppIcon(Icons.refresh),
              child: const Text('Retry Search'),
            ),
          ],
        ),
      );
    }

    final selectedOption = _options[_selectedIndex];
    final selectedLyrics = selectedOption.lyrics;
    final lyricsPreview = selectedLyrics != null
        ? _lyricsPreviewText(selectedLyrics.content)
        : '';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 300),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _options.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final option = _options[index];
                final cand = option.candidate;
                final selected = index == _selectedIndex;
                final sourceName = option.lyrics != null
                    ? LyricsEnrichmentService.displayProviderName(
                        option.lyrics!.providerSource,
                      )
                    : null;
                final lyricsLabel = switch (option.lyrics?.format) {
                  LyricsFormat.wordSynced =>
                    sourceName != null && sourceName.isNotEmpty
                        ? 'Word-Synced Lyrics · $sourceName'
                        : 'Word-Synced Lyrics',
                  LyricsFormat.lineSynced =>
                    sourceName != null && sourceName.isNotEmpty
                        ? 'Synced Lyrics · $sourceName'
                        : 'Synced Lyrics',
                  LyricsFormat.plain =>
                    sourceName != null && sourceName.isNotEmpty
                        ? 'Plain Lyrics · $sourceName'
                        : 'Plain Lyrics',
                  null => 'Lyrics checked on select',
                };
                return InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => unawaited(_selectCandidate(index)),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: selected
                          ? scheme.primaryContainer.withValues(alpha: 0.45)
                          : scheme.surfaceContainerHighest.withValues(
                              alpha: 0.45,
                            ),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: selected
                            ? scheme.primary
                            : scheme.outlineVariant.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox.square(
                            dimension: 56,
                            child: PlayerArtwork(
                              artUri: cand.artworkUrl,
                              colorScheme: scheme,
                              cacheWidth: 168,
                              iconSize: 24,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                cand.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              Text(
                                cand.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              if ((cand.album ?? '').isNotEmpty ||
                                  (cand.releaseYear ?? '').isNotEmpty)
                                Text(
                                  [
                                    if ((cand.album ?? '').isNotEmpty)
                                      cand.album!,
                                    if ((cand.releaseYear ?? '').isNotEmpty)
                                      cand.releaseYear!,
                                    if ((cand.genre ?? '').isNotEmpty)
                                      cand.genre!,
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  if (cand.isrc != null)
                                    _MetaTagBadge(label: 'ISRC ${cand.isrc}'),
                                  _MetaTagBadge(label: lyricsLabel),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (_loadingLyrics)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                children: [
                  const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Checking lyrics...',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            )
          else if (selectedLyrics != null && lyricsPreview.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Lyrics · ${LyricsEnrichmentService.displayProviderName(selectedLyrics.providerSource)}',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    lyricsPreview,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 14),
          ExpressiveButton(
            onPressed: _applying ? null : _applySelected,
            icon: _applying
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const AppIcon(Icons.check_rounded),
            child: const Text('Apply Metadata'),
          ),
        ],
      ),
    );
  }
}

class _MetaTagBadge extends StatelessWidget {
  const _MetaTagBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: scheme.onSurfaceVariant,
          fontSize: 10.5,
        ),
      ),
    );
  }
}
