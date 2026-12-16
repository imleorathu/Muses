import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:muses/features/metadata_enrichment/data/direct_catalog_search.dart';
import 'package:muses/features/metadata_enrichment/data/lyrics_enrichment_service.dart';
import 'package:muses/features/metadata_enrichment/data/metadata_cleaner.dart';
import 'package:muses/features/metadata_enrichment/data/metadata_matcher.dart';
import 'package:muses/features/metadata_enrichment/data/metadata_provider_bootstrap.dart';
import 'package:muses/features/metadata_enrichment/data/provider_reliability_policy.dart';
import 'package:muses/features/song_share/data/social_story_share_channel.dart';
import 'package:muses/features/song_share/data/song_share_metadata_service.dart';
import 'package:muses/services/library_database.dart';
import 'package:muses/services/metadata_cover_resources.dart';
import 'package:muses/services/metadata_persistence_service.dart';
import 'package:muses/services/platform_bridge.dart';
import 'package:muses/services/source_metadata_events.dart';
import 'package:muses/utils/logger.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _log = AppLogger('BackgroundMetadataEnrichment');

typedef ProviderTrackSearcher =
    Future<List<Map<String, dynamic>>> Function(
      String providerId,
      String query, {
      int limit,
    });

typedef TagWriter =
    Future<MetadataSaveResult> Function(MetadataSaveRequest request);

typedef ArtworkFetcher = Future<File?> Function(String url);

/// Outcome of enriching a single local track.
enum TrackEnrichmentOutcome {
  enriched,
  alreadyClean,
  noReliableMatch,
  skippedOffline,
  skippedUnsupported,
  safPermissionRequired,
  failed,
}

/// Candidate enriched with provider attribution and optional lyrics preview
/// for the Music Player's manual Search Metadata sheet.
class SearchMetadataOption {
  const SearchMetadataOption({
    required this.candidate,
    required this.score,
    this.lyrics,
  });

  final ProviderTrackCandidate candidate;
  final int score;
  final EnrichedLyricsResult? lyrics;
}

/// Detailed result for one track enrichment pass.
class TrackEnrichmentResult {
  const TrackEnrichmentResult({
    required this.outcome,
    this.plan,
    this.embeddedArtworkPath,
    this.lyrics,
    this.queriedProviders = const [],
  });

  final TrackEnrichmentOutcome outcome;
  final EnrichedMetadataPlan? plan;
  final String? embeddedArtworkPath;
  final EnrichedLyricsResult? lyrics;
  final List<String> queriedProviders;
}

/// Hidden background queue that cleans and enriches local music metadata using
/// verified Mornye-Extension JS metadata providers in strict priority order:
/// Apple Music -> Spotify Web -> YouTube Music -> Deezer -> Tidal -> Qobuz ->
/// Amazon Music -> SoundCloud -> JioSaavn -> other compatible providers.
///
/// Runs entirely off the UI thread with bounded concurrency, exponential
/// backoff, offline detection, persistent state resume, and safe non-re-encoding
/// tag writes. Never exposes extension UI or enables third-party downloads.
class BackgroundMetadataEnrichmentService {
  BackgroundMetadataEnrichmentService({
    ProviderTrackSearcher? searchProvider,
    Future<Map<String, dynamic>> Function(String filePath)? readTags,
    TagWriter? writeTags,
    ArtworkFetcher? downloadArtwork,
    Future<bool> Function()? isOnline,
    Future<List<String>> Function()? ensureProviders,
    Future<void> Function(LocalLibraryItem updated, String sourceId)?
    updateDatabase,
    ProviderReliabilityPolicy? reliabilityPolicy,
    LyricsFetcher? lyricsFetcher,
    LyricsSaver? lyricsSaver,
    Future<Map<String, dynamic>> Function(String uri)? checkSafPermission,
  }) : _searchProvider = searchProvider,
       _readTags = readTags,
       _writeTags = writeTags,
       _downloadArtwork = downloadArtwork,
       _isOnline = isOnline,
       _ensureProviders = ensureProviders,
       _updateDatabase = updateDatabase,
       _policy = reliabilityPolicy ?? ProviderReliabilityPolicy.instance,
       _lyricsFetcher = lyricsFetcher,
       _lyricsSaver = lyricsSaver,
       _checkSafPermission = checkSafPermission;

  static final BackgroundMetadataEnrichmentService instance =
      BackgroundMetadataEnrichmentService();

  static const _cachePrefsKey = 'muses_bg_enrichment_cache_v1';
  static const _pendingPrefsKey = 'muses_bg_enrichment_pending_v1';
  static const _noMatchCacheTtl = Duration(minutes: 15);
  static const _maxConcurrent = 2;

  final ProviderTrackSearcher? _searchProvider;
  final Future<Map<String, dynamic>> Function(String filePath)? _readTags;
  final TagWriter? _writeTags;
  final ArtworkFetcher? _downloadArtwork;
  final Future<bool> Function()? _isOnline;
  final Future<List<String>> Function()? _ensureProviders;
  final Future<void> Function(LocalLibraryItem updated, String sourceId)?
  _updateDatabase;
  final ProviderReliabilityPolicy _policy;
  final LyricsFetcher? _lyricsFetcher;
  final LyricsSaver? _lyricsSaver;
  final Future<Map<String, dynamic>> Function(String uri)? _checkSafPermission;

  final List<LocalLibraryItem> _queue = [];
  final Set<String> _queuedIds = {};
  final Map<String, ({String status, int timestampMs})> _resultCache = {};
  bool _cacheLoaded = false;
  bool _running = false;
  bool _stopped = false;

  /// Enqueues local tracks after a scan or folder index without blocking UI.
  Future<void> enqueueLibraryScan({int maxBatch = 250}) async {
    if (_stopped) return;
    await _loadCache();
    try {
      final page = await LibraryDatabase.instance.getQueueTrackPageResult(
        QueueLibraryDbQuery(includeLocal: true, limit: maxBatch, offset: 0),
      );
      final items = <LocalLibraryItem>[];
      for (final row in page.rows) {
        if (row['source'] != 'local') continue;
        final json = Map<String, dynamic>.from(row['item'] as Map);
        items.add(LocalLibraryItem.fromJson(json));
      }
      enqueueItems(items);
    } catch (e) {
      _log.d('Background enrichment queue load skipped: $e');
    }
  }

  /// Enqueues specific [items] for background enrichment, skipping tracks
  /// already cached as clean or recently failed.
  void enqueueItems(Iterable<LocalLibraryItem> items) {
    if (_stopped) return;
    var added = false;
    for (final item in items) {
      if (item.filePath.startsWith('network://')) continue;
      if (!MetadataCleaner.isSupportedTagWriteFormat(item.filePath)) continue;
      if (_isCachedFresh(item.id)) continue;
      if (!MetadataCleaner.needsEnrichment(
        title: item.trackName,
        artist: item.artistName,
        album: item.albumName,
        releaseYear: item.releaseDate,
        genre: item.genre,
        isrc: item.isrc,
        hasArtwork: item.coverPath != null && item.coverPath!.trim().isNotEmpty,
      )) {
        continue;
      }
      if (_queuedIds.add(item.id)) {
        _queue.add(item);
        added = true;
      }
    }
    if (added && !_running) {
      unawaited(_drainQueue());
    }
  }

  /// Resumes any pending enrichment IDs persisted before the last app restart.
  Future<void> resumePending() async {
    if (_stopped) return;
    await _loadCache();
    try {
      final prefs = await SharedPreferences.getInstance();
      final pending = prefs.getStringList(_pendingPrefsKey);
      if (pending == null || pending.isEmpty) return;
      await enqueueLibraryScan();
    } catch (_) {}
  }

  void stop() {
    _stopped = true;
    _queue.clear();
    _queuedIds.clear();
  }

  Future<void> _drainQueue() async {
    if (_running || _stopped) return;
    _running = true;
    try {
      await _loadCache();
      if (!await _checkOnline()) return;

      final extProviders =
          await (_ensureProviders ?? MetadataProviderBootstrap.ensureReady)();
      final providers = <String>[
        ...extProviders,
        for (final id in DirectCatalogSearch.fallbackProviderIds)
          if (!extProviders.contains(id)) id,
      ];
      if (providers.isEmpty || _stopped) return;

      await _persistPendingIds();
      while (_queue.isNotEmpty && !_stopped) {
        if (!await _checkOnline()) break;
        final batch = <LocalLibraryItem>[];
        while (batch.length < _maxConcurrent && _queue.isNotEmpty) {
          batch.add(_queue.removeAt(0));
        }
        await Future.wait(
          batch.map((item) async {
            try {
              final result = await enrichTrack(item, providers: providers);
              _recordOutcome(item.id, result.outcome);
            } catch (e) {
              _log.d('Enrichment error for ${item.id}: $e');
              _recordOutcome(item.id, TrackEnrichmentOutcome.failed);
            } finally {
              _queuedIds.remove(item.id);
            }
          }),
        );
        await _persistCache();
        await _persistPendingIds();
      }
    } finally {
      _running = false;
    }
  }

  /// Enriches a single [item] using sequential provider fallback in [providers]
  /// order (Apple Music first, Spotify Web second, then remaining providers).
  Future<TrackEnrichmentResult> enrichTrack(
    LocalLibraryItem item, {
    required List<String> providers,
    Set<String> manuallyEditedFields = const {},
  }) async {
    if (!MetadataCleaner.isSupportedTagWriteFormat(item.filePath)) {
      return const TrackEnrichmentResult(
        outcome: TrackEnrichmentOutcome.skippedUnsupported,
      );
    }
    if (!await _checkOnline()) {
      return const TrackEnrichmentResult(
        outcome: TrackEnrichmentOutcome.skippedOffline,
      );
    }

    // 1. Read embedded file tags asynchronously.
    Map<String, dynamic> rawTags = const {};
    try {
      final read = _readTags ?? PlatformBridge.readFileMetadata;
      rawTags = await read(item.filePath);
    } catch (_) {}

    final parsed = SongShareMetadataService.parseMetadataMap(
      rawTags,
      fallback: SongShareData(
        title: item.trackName,
        artist: item.artistName,
        album: item.albumName,
        releaseYear: item.releaseDate,
        isrc: item.isrc,
        songFile: item.filePath,
      ),
    );

    final hasArtwork =
        (item.coverPath != null && item.coverPath!.trim().isNotEmpty) ||
        rawTags['has_cover'] == true;

    if (!MetadataCleaner.needsEnrichment(
      title: parsed.title,
      artist: parsed.artist,
      album: parsed.album,
      releaseYear: parsed.releaseYear,
      genre: parsed.genre,
      isrc: parsed.isrc,
      hasArtwork: hasArtwork,
    )) {
      return const TrackEnrichmentResult(
        outcome: TrackEnrichmentOutcome.alreadyClean,
      );
    }

    // 2. Clean tags (or extract from filename when tags are empty/corrupted).
    var cleanTitle = MetadataCleaner.clean(parsed.title);
    var cleanArtist = MetadataCleaner.clean(
      parsed.artist.isNotEmpty ? parsed.artist : parsed.albumArtist,
    );
    final cleanAlbum = MetadataCleaner.clean(parsed.album);

    if (cleanTitle.isEmpty ||
        MetadataCleaner.isCorruptedOrNoisy(parsed.title)) {
      final fromFile = MetadataCleaner.extractFromFilename(item.filePath);
      if (cleanTitle.isEmpty) cleanTitle = fromFile.title;
      if (cleanArtist.isEmpty) cleanArtist = fromFile.artist;
    }
    if (cleanTitle.isEmpty) {
      return const TrackEnrichmentResult(
        outcome: TrackEnrichmentOutcome.noReliableMatch,
      );
    }

    final query = cleanArtist.isNotEmpty
        ? '$cleanArtist $cleanTitle'
        : cleanTitle;
    final itemDuration = item.duration;
    final durationMs =
        parsed.durationMs ??
        (itemDuration != null && itemDuration > 0 ? itemDuration * 1000 : null);

    // 3. Sequential provider fallback with provider-specific reliability policy:
    //    Apple Music #1 -> Spotify #2 -> YouTube Music #3 -> Deezer #4 -> ...
    final orderedMatches = <({ProviderTrackCandidate candidate, int score})>[];
    final queried = <String>[];
    final searcher = _searchProvider ?? _defaultSearchProvider;

    for (final providerId in providers) {
      if (!_policy.canQueryProvider(providerId)) continue;
      queried.add(providerId);
      final rawResults = await _queryWithReliability(
        searcher,
        providerId,
        query,
      );
      if (rawResults.isEmpty) continue;

      final candidates = [
        for (final m in rawResults)
          ProviderTrackCandidate.fromMap(providerId, m),
      ];
      final match = MetadataMatcher.pickBestMatch(
        cleanTitle: cleanTitle,
        cleanArtist: cleanArtist,
        cleanAlbum: cleanAlbum.isNotEmpty ? cleanAlbum : null,
        localIsrc: parsed.isrc,
        localDurationMs: durationMs,
        candidates: candidates,
      );
      if (match == null) {
        _policy.recordProviderFailure(providerId, ProviderFailureKind.noMatch);
        continue;
      }
      orderedMatches.add(match);

      // Stop early once we have a complete recording with ISRC, genre, year,
      // and artwork (no need to query lower-priority providers).
      final tentativePlan = MetadataMatcher.buildMergePlan(
        existingTags: _existingTagMap(parsed),
        hasValidArtwork: hasArtwork,
        orderedMatches: orderedMatches,
        manuallyEditedFields: manuallyEditedFields,
      );
      final hasIsrcNow =
          parsed.hasVerifiedIsrc ||
          tentativePlan.fieldsToWrite.containsKey('isrc');
      final hasGenreNow =
          (parsed.genre?.isNotEmpty ?? false) ||
          tentativePlan.fieldsToWrite.containsKey('genre');
      final hasYearNow =
          (parsed.releaseYear?.isNotEmpty ?? false) ||
          tentativePlan.fieldsToWrite.containsKey('year');
      final hasArtNow = hasArtwork || tentativePlan.artworkUrl != null;
      if (hasIsrcNow && hasGenreNow && hasYearNow && hasArtNow) {
        break;
      }
    }

    if (orderedMatches.isEmpty) {
      await _policy.cacheNoMatch(item.id);
      return TrackEnrichmentResult(
        outcome: TrackEnrichmentOutcome.noReliableMatch,
        queriedProviders: queried,
      );
    }

    final plan = MetadataMatcher.buildMergePlan(
      existingTags: _existingTagMap(parsed),
      hasValidArtwork: hasArtwork,
      orderedMatches: orderedMatches,
      manuallyEditedFields: manuallyEditedFields,
    );

    // Check SAF write permission before attempting embedded tag writes.
    if (item.filePath.startsWith('content://')) {
      final checkSaf =
          _checkSafPermission ?? PlatformBridge.checkSafWritePermission;
      final access = await checkSaf(item.filePath);
      if (access['has_write'] != true) {
        return TrackEnrichmentResult(
          outcome: TrackEnrichmentOutcome.safPermissionRequired,
          plan: plan,
          queriedProviders: queried,
        );
      }
    }

    if (!plan.hasChanges) {
      return TrackEnrichmentResult(
        outcome: TrackEnrichmentOutcome.alreadyClean,
        plan: plan,
        queriedProviders: queried,
      );
    }

    // 4. Artwork enrichment (Apple Music first -> Spotify -> fallbacks).
    File? downloadedArt;
    if (plan.artworkUrl != null) {
      downloadedArt = await (_downloadArtwork ?? downloadAndValidateArtwork)(
        plan.artworkUrl!,
      );
    }

    // 4b. Lyrics enrichment (Apple Music lyrics provider -> built-in fallback).
    EnrichedLyricsResult? enrichedLyrics;
    if (rawTags['lyrics'] == null ||
        rawTags['lyrics'].toString().trim().isEmpty) {
      enrichedLyrics = await LyricsEnrichmentService.fetchLyrics(
        trackId: item.id,
        title: plan.fieldsToWrite['title'] ?? cleanTitle,
        artist: plan.fieldsToWrite['artist'] ?? cleanArtist,
        album: plan.fieldsToWrite['album'] ?? cleanAlbum,
        filePath: item.filePath,
        durationMs: durationMs ?? 0,
        preferredProvider: plan.primaryProviderId,
        fetcher: _lyricsFetcher,
      );
    }

    // 5. Safe non-re-encoding tag write via MetadataPersistenceService.
    final fieldsWithLyrics = <String, String>{
      ...plan.fieldsToWrite,
      if (enrichedLyrics != null && enrichedLyrics.content.trim().isNotEmpty)
        'lyrics': enrichedLyrics.content.trim(),
    };
    final covers = MetadataCoverResources();
    try {
      final writer =
          _writeTags ??
          (req) => MetadataPersistenceService(covers: covers).save(req);
      final saveResult = await writer(
        MetadataSaveRequest(
          filePath: item.filePath,
          metadata: fieldsWithLyrics,
          artistTagMode: 'joined',
          selectedCoverPath: downloadedArt?.path,
          currentCoverPath: item.coverPath,
          preserveUnspecifiedTags: true,
        ),
      );
      if (saveResult.failure != null) {
        return TrackEnrichmentResult(
          outcome: TrackEnrichmentOutcome.failed,
          plan: plan,
          queriedProviders: queried,
        );
      }
      if (enrichedLyrics != null) {
        await LyricsEnrichmentService.saveLyrics(
          filePath: item.filePath,
          lyrics: enrichedLyrics,
          saver: _lyricsSaver,
        );
      }
      await SourceMetadataEvents.instance.publish(item.filePath);
      await _policy.cachePositive(
        item.id,
        providerId: plan.primaryProviderId,
        payload: plan.fieldsToWrite,
      );

      // 6. Sync updated metadata back into LibraryDatabase.
      final updatedJson = <String, dynamic>{
        ...item.toJson(),
        if (plan.fieldsToWrite['title'] != null)
          'trackName': plan.fieldsToWrite['title'],
        if (plan.fieldsToWrite['artist'] != null)
          'artistName': plan.fieldsToWrite['artist'],
        if (plan.fieldsToWrite['album'] != null)
          'albumName': plan.fieldsToWrite['album'],
        if (plan.fieldsToWrite['album_artist'] != null)
          'albumArtist': plan.fieldsToWrite['album_artist'],
        if (plan.fieldsToWrite['genre'] != null)
          'genre': plan.fieldsToWrite['genre'],
        if (plan.fieldsToWrite['date'] != null ||
            plan.fieldsToWrite['year'] != null)
          'releaseDate':
              plan.fieldsToWrite['date'] ?? plan.fieldsToWrite['year'],
        if (plan.fieldsToWrite['isrc'] != null)
          'isrc': plan.fieldsToWrite['isrc'],
        if (int.tryParse(plan.fieldsToWrite['track_number'] ?? '') != null)
          'trackNumber': int.parse(plan.fieldsToWrite['track_number']!),
        if (int.tryParse(plan.fieldsToWrite['disc_number'] ?? '') != null)
          'discNumber': int.parse(plan.fieldsToWrite['disc_number']!),
        if (downloadedArt != null) 'coverPath': downloadedArt.path,
      };
      final updatedItem = LocalLibraryItem.fromJson(updatedJson);
      final dbUpdate = _updateDatabase;
      if (dbUpdate != null) {
        await dbUpdate(updatedItem, '');
      } else {
        await _syncItemToLibraryDb(updatedItem);
      }

      return TrackEnrichmentResult(
        outcome: TrackEnrichmentOutcome.enriched,
        plan: plan,
        embeddedArtworkPath: downloadedArt?.path,
        lyrics: enrichedLyrics,
        queriedProviders: queried,
      );
    } finally {
      await covers.dispose();
    }
  }

  /// Manual Search Metadata flow triggered from the Music Player three-dot
  /// menu. Bypasses negative cache, queries Apple Music #1 -> Spotify #2 ->
  /// fallbacks, returns reliable candidates for user review, and checks lyrics.
  Future<({List<SearchMetadataOption> options, List<String> queriedProviders})>
  searchManualCandidates({
    required String title,
    required String artist,
    String? album,
    String? isrc,
    String? filePath,
    int? durationMs,
    List<String>? providersOverride,
  }) async {
    var cleanTitle = MetadataCleaner.clean(title);
    var cleanArtist = MetadataCleaner.clean(artist);
    final cleanAlbum = MetadataCleaner.clean(album);

    if (filePath != null && filePath.isNotEmpty) {
      try {
        final read = _readTags ?? PlatformBridge.readFileMetadata;
        final raw = await read(filePath);
        final parsed = SongShareMetadataService.parseMetadataMap(
          raw,
          fallback: SongShareData(
            title: title,
            artist: artist,
            album: album,
            isrc: isrc,
            songFile: filePath,
          ),
        );
        if (cleanTitle.isEmpty) {
          cleanTitle = MetadataCleaner.clean(parsed.title);
        }
        if (cleanArtist.isEmpty) {
          cleanArtist = MetadataCleaner.clean(parsed.artist);
        }
        isrc ??= parsed.isrc;
        durationMs ??= parsed.durationMs;
      } catch (_) {}
    }

    if (cleanTitle.isEmpty && filePath != null) {
      final fromFile = MetadataCleaner.extractFromFilename(filePath);
      cleanTitle = fromFile.title;
      if (cleanArtist.isEmpty) cleanArtist = fromFile.artist;
    }

    final query = cleanArtist.isNotEmpty
        ? '$cleanArtist $cleanTitle'
        : cleanTitle;
    if (query.trim().isEmpty) {
      return (
        options: const <SearchMetadataOption>[],
        queriedProviders: const <String>[],
      );
    }

    final extProviders =
        providersOverride ??
        await (_ensureProviders ?? MetadataProviderBootstrap.ensureReady)();
    final providers =
        providersOverride ??
        <String>[
          ...extProviders,
          for (final id in DirectCatalogSearch.fallbackProviderIds)
            if (!extProviders.contains(id)) id,
        ];
    final searcher = _searchProvider ?? _defaultSearchProvider;
    final queried = <String>[];
    final options = <SearchMetadataOption>[];
    final seenKey = <String>{};

    Future<void> runPass({
      required String passQuery,
      required String matchArtist,
    }) async {
      for (final providerId in providers) {
        if (!_policy.canQueryProvider(providerId)) continue;
        queried.add(providerId);
        final rawResults = await _queryWithReliability(
          searcher,
          providerId,
          passQuery,
        );
        if (rawResults.isEmpty) continue;
        for (final m in rawResults) {
          final cand = ProviderTrackCandidate.fromMap(providerId, m);
          var score = MetadataMatcher.scoreCandidate(
            cleanTitle: cleanTitle,
            cleanArtist: matchArtist,
            cleanAlbum: cleanAlbum.isNotEmpty ? cleanAlbum : null,
            localIsrc: isrc,
            localDurationMs: durationMs,
            candidate: cand,
          );
          // In title-only fallback for manual selection, surface strong title
          // matches even if the local file had a wrong/missing artist tag.
          if (score == null && matchArtist.isEmpty) {
            final normLocal = cleanTitle.toLowerCase().trim();
            final normCand = MetadataCleaner.clean(
              cand.title,
            ).toLowerCase().trim();
            if (normLocal.isNotEmpty &&
                (normCand == normLocal ||
                    normCand.contains(normLocal) ||
                    normLocal.contains(normCand))) {
              score = normCand == normLocal ? 88 : 78;
            }
          }
          if (score == null) continue;
          final dedupeKey =
              '${cand.isrc ?? ''}|${cand.title.toLowerCase()}|${cand.artist.toLowerCase()}|${cand.album?.toLowerCase() ?? ''}';
          if (!seenKey.add(dedupeKey)) continue;
          options.add(SearchMetadataOption(candidate: cand, score: score));
        }
        if (options.length >= 6) break;
      }
    }

    await runPass(passQuery: query, matchArtist: cleanArtist);
    // If combined artist+title search found nothing (common when downloaded
    // files have wrong/composer/corrupted artist tags), search by clean title
    // alone so the user can select the exact original recording.
    if (options.isEmpty &&
        cleanArtist.isNotEmpty &&
        cleanTitle.isNotEmpty &&
        query != cleanTitle) {
      await runPass(passQuery: cleanTitle, matchArtist: '');
    }

    options.sort((a, b) {
      final scoreDiff = b.score - a.score;
      if (scoreDiff.abs() >= 6) return scoreDiff;
      final providerCmp =
          LyricsEnrichmentService.lyricsProviderPriority(
            a.candidate.providerId,
          ).compareTo(
            LyricsEnrichmentService.lyricsProviderPriority(
              b.candidate.providerId,
            ),
          );
      if (providerCmp != 0) return providerCmp;
      return scoreDiff;
    });
    final topOptions = options.take(6).toList();

    // Check lyrics availability for the top candidate cleanly in background.
    if (topOptions.isNotEmpty) {
      final best = topOptions.first;
      final lyrics = await LyricsEnrichmentService.fetchLyrics(
        trackId: best.candidate.isrc ?? filePath ?? cleanTitle,
        title: best.candidate.title,
        artist: best.candidate.artist,
        album: best.candidate.album,
        filePath: filePath ?? '',
        durationMs: best.candidate.durationMs ?? durationMs ?? 0,
        preferredProvider: best.candidate.providerId,
        fetcher: _lyricsFetcher,
      );
      if (lyrics != null) {
        topOptions[0] = SearchMetadataOption(
          candidate: best.candidate,
          score: best.score,
          lyrics: lyrics,
        );
      }
    }

    return (options: topOptions, queriedProviders: queried);
  }

  static Future<List<Map<String, dynamic>>> _defaultSearchProvider(
    String providerId,
    String query, {
    int limit = 6,
  }) {
    if (DirectCatalogSearch.isDirectProvider(providerId)) {
      return DirectCatalogSearch.search(providerId, query, limit: limit);
    }
    return PlatformBridge.searchTracksWithMetadataProvider(
      providerId,
      query,
      limit: limit,
    );
  }

  Future<List<Map<String, dynamic>>> _queryWithReliability(
    ProviderTrackSearcher searcher,
    String providerId,
    String query,
  ) async {
    final dedupeKey = '$providerId::${query.toLowerCase().trim()}';
    return _policy.deduplicate(dedupeKey, () async {
      await _policy.respectRateLimit(providerId);
      try {
        final results = await searcher(
          providerId,
          query,
          limit: 6,
        ).timeout(const Duration(seconds: 10));
        _policy.recordProviderSuccess(providerId);
        return results;
      } catch (error) {
        final classified = ProviderReliabilityPolicy.classifyError(error);
        _policy.recordProviderFailure(
          providerId,
          classified.kind,
          retryAfter: classified.retryAfter,
        );
        return const <Map<String, dynamic>>[];
      }
    });
  }

  /// Downloads and validates cover art (magic bytes + actual image decode)
  /// into local cache before embedding.
  static Future<File?> downloadAndValidateArtwork(
    String url, {
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      final resp = await httpClient
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) return null;
      final bytes = resp.bodyBytes;
      if (!isValidImageBytes(bytes)) return null;

      // Verify image decodes cleanly with valid dimensions.
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final validDims = frame.image.width >= 100 && frame.image.height >= 100;
      frame.image.dispose();
      codec.dispose();
      if (!validDims) return null;

      final dir = await getTemporaryDirectory();
      final ext = _imageExtension(bytes);
      final file = File(
        '${dir.path}/muses_enriched_art_${DateTime.now().millisecondsSinceEpoch}.$ext',
      );
      await file.writeAsBytes(bytes, flush: true);
      return file;
    } catch (_) {
      return null;
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  /// Validates JPEG, PNG, or WebP magic headers and minimum payload size.
  @visibleForTesting
  static bool isValidImageBytes(Uint8List bytes) {
    if (bytes.length < 32) return false;
    final isJpeg = bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
    final isPng =
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47;
    final isWebp =
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes.length > 12 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50;
    return isJpeg || isPng || isWebp;
  }

  static String _imageExtension(Uint8List bytes) {
    if (bytes[0] == 0x89 && bytes[1] == 0x50) return 'png';
    if (bytes[0] == 0x52 && bytes[1] == 0x49) return 'webp';
    return 'jpg';
  }

  Future<bool> _checkOnline() async {
    if (_isOnline != null) return _isOnline();
    try {
      final results = await Connectivity().checkConnectivity();
      return results.any((r) => r != ConnectivityResult.none);
    } catch (_) {
      return true;
    }
  }

  Map<String, String?> _existingTagMap(SongMetadataDetails parsed) => {
    'title': parsed.title,
    'artist': parsed.artist,
    'album': parsed.album,
    'album_artist': parsed.albumArtist,
    'genre': parsed.genre,
    'date': parsed.releaseYear,
    'year': parsed.releaseYear,
    'track_number': parsed.trackNumber,
    'disc_number': parsed.discNumber,
    'isrc': parsed.isrc,
    'composer': parsed.composer,
    'copyright': parsed.copyright,
    'label': parsed.recordLabel,
    'publisher': parsed.publisher,
  };

  Future<void> _syncItemToLibraryDb(LocalLibraryItem updated) async {
    try {
      await LibraryDatabase.instance.upsertBatchExcludingHistory([
        updated.toJson(),
      ], sourceId: '');
    } catch (e) {
      _log.d('Library DB sync skipped for ${updated.id}: $e');
    }
  }

  bool _isCachedFresh(String id) {
    final entry = _resultCache[id];
    if (entry == null) return false;
    if (entry.status == 'enriched' || entry.status == 'clean') return true;
    final age = DateTime.now().millisecondsSinceEpoch - entry.timestampMs;
    return age < _noMatchCacheTtl.inMilliseconds;
  }

  void _recordOutcome(String id, TrackEnrichmentOutcome outcome) {
    final status = switch (outcome) {
      TrackEnrichmentOutcome.enriched => 'enriched',
      TrackEnrichmentOutcome.alreadyClean => 'clean',
      TrackEnrichmentOutcome.noReliableMatch => 'noMatch',
      TrackEnrichmentOutcome.failed ||
      TrackEnrichmentOutcome.safPermissionRequired ||
      TrackEnrichmentOutcome.skippedOffline ||
      TrackEnrichmentOutcome.skippedUnsupported => '',
    };
    if (status.isEmpty) return;
    _resultCache[id] = (
      status: status,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<void> _loadCache() async {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cachePrefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      for (final entry in decoded.entries) {
        if (entry.value is Map<String, dynamic>) {
          final map = entry.value as Map<String, dynamic>;
          final status = map['s']?.toString() ?? '';
          final ts = (map['t'] as num?)?.toInt() ?? 0;
          if (status.isNotEmpty) {
            _resultCache[entry.key] = (status: status, timestampMs: ts);
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _persistCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = <String, Map<String, Object>>{
        for (final entry in _resultCache.entries)
          entry.key: {'s': entry.value.status, 't': entry.value.timestampMs},
      };
      await prefs.setString(_cachePrefsKey, jsonEncode(encoded));
    } catch (_) {}
  }

  Future<void> _persistPendingIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _pendingPrefsKey,
        _queue.map((e) => e.id).take(500).toList(),
      );
    } catch (_) {}
  }
}
