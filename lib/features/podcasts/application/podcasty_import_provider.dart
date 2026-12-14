import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:muses/providers/music_player_provider.dart';
import 'package:muses/services/media_kind.dart';
import 'package:muses/services/playable_media.dart';
import 'package:muses/features/podcasts/data/imports/imported_podcast_database.dart';
import 'package:muses/features/podcasts/data/imports/podcasty_bridge.dart';
import 'package:muses/features/podcasts/data/imports/podcasty_models.dart';
import 'package:muses/services/source_metadata_events.dart';
import 'package:muses/utils/logger.dart';

final _log = AppLogger('PodcastyImport');

@immutable
class PodcastyLibraryState {
  const PodcastyLibraryState({
    this.isLoaded = false,
    this.episodes = const [],
    this.jobs = const {},
  });

  final bool isLoaded;
  final List<ImportedPodcastEpisode> episodes;
  final Map<String, PodcastImportJobState> jobs;

  List<ImportedPodcastEpisode> get recentlyAdded =>
      episodes.take(10).toList(growable: false);

  List<ImportedPodcastEpisode> get continueListening =>
      episodes.where((e) => e.isInProgress).toList(growable: false);

  List<ImportedPodcastEpisode> get favourites =>
      episodes.where((e) => e.isFavourite).toList(growable: false);

  List<ImportedPodcastEpisode> get completedEpisodes =>
      episodes.where((e) => e.completed).toList(growable: false);

  List<PodcastImportJobState> get visibleJobs => jobs.values
      .where((j) => j.status == 'running' || j.status == 'failed')
      .toList(growable: false);

  PodcastyLibraryState copyWith({
    bool? isLoaded,
    List<ImportedPodcastEpisode>? episodes,
    Map<String, PodcastImportJobState>? jobs,
  }) => PodcastyLibraryState(
    isLoaded: isLoaded ?? this.isLoaded,
    episodes: episodes ?? this.episodes,
    jobs: jobs ?? this.jobs,
  );
}

/// Resolve downloaded episodes from their library owner. Display-only tags
/// are filtered during session restoration and cannot identify this renderer.
final currentImportedPodcastProvider = Provider<ImportedPodcastEpisode?>((ref) {
  final item = ref.watch(currentMediaItemProvider).value;
  if (mediaKindOf(item) != MediaKind.episode) return null;
  final source = item?.extras?['source'];
  if (source is! String || source.isEmpty) return null;
  return ref.watch(
    podcastyImportProvider.select(
      (state) => state.episodes
          .where((episode) => episode.localAudioPath == source)
          .firstOrNull,
    ),
  );
});

class PodcastyImportNotifier extends Notifier<PodcastyLibraryState> {
  StreamSubscription<Map<dynamic, dynamic>>? _progressSub;
  final _captionWarnings = StreamController<String>.broadcast();
  Stream<String> captionWarnings() => _captionWarnings.stream;
  final _completedYouTubeImports =
      StreamController<ImportedPodcastEpisode>.broadcast();
  Stream<ImportedPodcastEpisode> completedYouTubeImports() =>
      _completedYouTubeImports.stream;
  final Map<String, Future<void>> _persistence = {};
  final Set<String> _startedPlayback = {};
  final Map<String, int> _captionRequests = {};
  int _captionRequestSerial = 0;
  final Set<String> _captionBackfills = {};
  final Map<String, Future<ImportedPodcastEpisode>> _captionDownloads = {};
  final _db = ImportedPodcastDatabase.instance;
  final _bridge = PodcastyBridge.instance;

  @override
  PodcastyLibraryState build() {
    _progressSub?.cancel();
    _progressSub = _bridge.progressEvents.listen(_onProgressEvent);
    ref.onDispose(() {
      _progressSub?.cancel();
      _progressSub = null;
      _completedYouTubeImports.close();
      _captionWarnings.close();
    });
    unawaited(_load());
    return const PodcastyLibraryState();
  }

  Future<void> _load() async {
    try {
      final list = await _db.getAll();
      state = state.copyWith(isLoaded: true, episodes: list);
      if (_bridge.isSupported) {
        unawaited(_prepareExistingArtwork(list));
        unawaited(_downloadMissingCaptions(list));
      }
    } catch (e, st) {
      _log.e('Failed to load imported podcasts: $e', e, st);
      state = state.copyWith(isLoaded: true);
    }
  }

  /// Episodes saved without captions, for example because the connection
  /// dropped or the app closed, get them the next time the library loads.
  Future<void> _downloadMissingCaptions(
    List<ImportedPodcastEpisode> episodes,
  ) async {
    for (final episode in episodes) {
      if (!ref.mounted) return;
      if (episode.hasCaptions ||
          !canDownloadCaptions(episode) ||
          isPreparingCaptions(episode) ||
          !_captionBackfills.add(episode.episodeId)) {
        continue;
      }
      try {
        await downloadOriginalCaptions(episode);
      } catch (error) {
        _log.w('Could not download missing podcast captions: $error');
      }
    }
  }

  static bool canDownloadCaptions(ImportedPodcastEpisode episode) =>
      (episode.videoId?.isNotEmpty ?? false) ||
      (episode.transcriptUrl?.isNotEmpty ?? false);

  /// Whether an import is still running for [episode]; it saves the captions.
  bool isPreparingCaptions(ImportedPodcastEpisode episode) =>
      state.jobs.values.any(
        (job) =>
            job.isActive &&
            (job.requestArgs['episodeId'] == episode.episodeId ||
                job.requestArgs['url'] == episode.sourceUrl),
      );

  /// Downloads the original auto-generated captions, or the publisher's
  /// transcript of a feed episode. Callers asking at once share one download.
  Future<ImportedPodcastEpisode> downloadOriginalCaptions(
    ImportedPodcastEpisode episode,
  ) => _captionDownloads[episode.episodeId] ??=
      extractCaptionsAgain(
        episode,
        preferredLanguage: (episode.videoId?.isEmpty ?? true)
            ? episode.captionLanguage
            : null,
      ).whenComplete(() {
        // A block: returning the removed future would make it wait for itself.
        _captionDownloads.remove(episode.episodeId);
      });

  Future<void> _prepareExistingArtwork(
    List<ImportedPodcastEpisode> episodes,
  ) async {
    // Sequential native IO keeps startup responsive and bounds bitmap memory.
    for (final episode in episodes) {
      if (!ref.mounted) return;
      final oldPath = episode.artworkPath;
      if (oldPath == null || oldPath.endsWith('.square-v2.jpg')) continue;
      try {
        final path = await _bridge.prepareArtwork(oldPath);
        if (!ref.mounted) return;
        if (path == null || path == oldPath) continue;
        await _db.setArtwork(episode.episodeId, path);
        if (!ref.mounted) return;
        state = state.copyWith(
          episodes: [
            for (final current in state.episodes)
              current.episodeId == episode.episodeId
                  ? current.copyWith(artworkPath: path)
                  : current,
          ],
        );
        final handler = ref.read(musicPlayerRuntimeProvider).handler;
        final item = handler?.mediaItem.value;
        if (item?.extras?['source'] == episode.localAudioPath &&
            mediaKindOf(item) == MediaKind.episode) {
          handler!.mediaItem.add(item!.copyWith(artUri: Uri.file(path)));
        }
        if (handler != null &&
            handler.queue.value.any(
              (queued) =>
                  queued.extras?['source'] == episode.localAudioPath &&
                  mediaKindOf(queued) == MediaKind.episode,
            )) {
          handler.queue.add([
            for (final queued in handler.queue.value)
              queued.extras?['source'] == episode.localAudioPath &&
                      mediaKindOf(queued) == MediaKind.episode
                  ? queued.copyWith(artUri: Uri.file(path))
                  : queued,
          ]);
        }
      } catch (error) {
        _log.w('Could not prepare podcast artwork: $error');
      }
    }
  }

  Future<void> setCaptionAdjustment(
    ImportedPodcastEpisode episode,
    int microseconds,
  ) async {
    await _db.setCaptionAdjustment(episode.episodeId, microseconds);
    if (!ref.mounted) return;
    state = state.copyWith(
      episodes: [
        for (final current in state.episodes)
          current.episodeId == episode.episodeId
              ? current.copyWith(captionAdjustmentUs: microseconds)
              : current,
      ],
    );
  }

  Future<void> reload() => _load();

  Future<Map<String, dynamic>?> analyzeUrl(String url) async {
    final raw = await _bridge.analyzeUrl(url);
    return raw?.cast<String, dynamic>();
  }

  Future<Map<String, dynamic>?> analyzePlaylist(String url) async {
    final raw = await _bridge.analyzePlaylist(url);
    return raw?.cast<String, dynamic>();
  }

  Future<String?> checkDuplicate({
    String? episodeId,
    String? sourceUrl,
    String? videoId,
  }) async {
    final existing = await _db.findBySourceOrId(
      episodeId: episodeId,
      sourceUrl: sourceUrl,
      videoId: videoId,
    );
    return existing?.title;
  }

  Future<String> startYouTubeImport({
    required AnalyzedPodcastSource source,
    String? preferredAudioTrackId,
    String? preferredCaptionLanguage,
    String? preferredCaptionTrackId,
    required bool extractCaptions,
  }) async {
    final duplicate = await checkDuplicate(
      videoId: source.videoId,
      sourceUrl: source.normalizedUrl,
    );
    if (duplicate != null) {
      throw StateError('"$duplicate" is already in Your Podcasts.');
    }
    for (final job in state.jobs.values) {
      if (job.isActive && job.requestArgs['url'] == source.normalizedUrl) {
        return job.jobId;
      }
    }
    final jobId =
        'yt_${source.videoId ?? DateTime.now().millisecondsSinceEpoch}_${DateTime.now().microsecondsSinceEpoch}';
    final args = <String, Object?>{
      'jobId': jobId,
      'sourceType': 'youtube',
      'url': source.normalizedUrl,
      if (source.videoId != null) 'episodeId': 'yt_${source.videoId}',
      'preferredAudioTrackId': preferredAudioTrackId,
      'preferredCaptionLanguage': preferredCaptionLanguage,
      'preferredCaptionTrackId': preferredCaptionTrackId,
      'extractCaptions': extractCaptions,
    };
    final jobState = PodcastImportJobState(
      jobId: jobId,
      title: source.title,
      sourceType: 'youtube',
      requestArgs: args,
      stageIndex: 1,
      stageName: 'Checking URL...',
      fraction: 0.02,
    );
    state = state.copyWith(jobs: {...state.jobs, jobId: jobState});
    await _bridge.startImport(args);
    return jobId;
  }

  Future<String> startPlaylistImport({
    required String playlistId,
    required String playlistTitle,
    required String playlistChannel,
    String? playlistThumbnail,
    required List<String> videoIds,
    String? preferredCaptionLanguage,
    required bool extractCaptions,
  }) async {
    final jobId = 'playlist_$playlistId';
    final args = <String, Object?>{
      'jobId': jobId,
      'sourceType': 'youtube_playlist',
      'playlistId': playlistId,
      'playlistTitle': playlistTitle,
      'playlistChannel': playlistChannel,
      'thumbnailUrl': playlistThumbnail,
      'videoIds': videoIds,
      'preferredCaptionLanguage': preferredCaptionLanguage,
      'extractCaptions': extractCaptions,
    };
    final jobState = PodcastImportJobState(
      jobId: jobId,
      title: playlistTitle,
      sourceType: 'youtube_playlist',
      requestArgs: args,
      stageIndex: 1,
      stageName: 'Checking URL...',
      fraction: 0.02,
    );
    state = state.copyWith(jobs: {...state.jobs, jobId: jobState});
    await _bridge.startImport(args);
    return jobId;
  }

  Future<String> startEpisodeImport({
    required String sourceType, // rss or direct
    required String sourceUrl,
    required String episodeId,
    required String podcastId,
    required String title,
    required String channelName,
    required String description,
    required String audioUrl,
    String? artworkUrl,
    int durationMs = 0,
    int publishedAtMs = 0,
    String? transcriptUrl,
    String? transcriptMimeType,
    String? transcriptLanguage,
    required bool extractCaptions,
  }) async {
    final jobId =
        '${sourceType}_${episodeId.hashCode.toUnsigned(32).toRadixString(16)}_${DateTime.now().microsecondsSinceEpoch}';
    final args = <String, Object?>{
      'jobId': jobId,
      'sourceType': sourceType,
      'url': sourceUrl,
      'episodeId': episodeId,
      'podcastId': podcastId,
      'title': title,
      'channelName': channelName,
      'description': description,
      'audioUrl': audioUrl,
      'artworkUrl': artworkUrl,
      'durationMs': durationMs,
      'publishedAtMs': publishedAtMs,
      'transcriptUrl': transcriptUrl,
      'transcriptMimeType': transcriptMimeType,
      'transcriptLanguage': transcriptLanguage,
      'extractCaptions': extractCaptions,
    };
    final jobState = PodcastImportJobState(
      jobId: jobId,
      title: title,
      sourceType: sourceType,
      requestArgs: args,
      stageIndex: 1,
      stageName: 'Checking URL...',
      fraction: 0.02,
    );
    state = state.copyWith(jobs: {...state.jobs, jobId: jobState});
    await _bridge.startImport(args);
    return jobId;
  }

  Future<void> cancelJob(String jobId) async {
    await _bridge.cancelImport(jobId);
    final updated = Map<String, PodcastImportJobState>.from(state.jobs)
      ..remove(jobId);
    state = state.copyWith(jobs: updated);
  }

  void dismissJob(String jobId) {
    final updated = Map<String, PodcastImportJobState>.from(state.jobs)
      ..remove(jobId);
    state = state.copyWith(jobs: updated);
  }

  Future<String?> retryJob(String jobId) async {
    final existing = state.jobs[jobId];
    if (existing == null) return null;
    final retryArgs = Map<String, Object?>.from(existing.requestArgs);
    final newJobId =
        '${existing.sourceType}_retry_${DateTime.now().microsecondsSinceEpoch}';
    retryArgs['jobId'] = newJobId;
    final updated = Map<String, PodcastImportJobState>.from(state.jobs)
      ..remove(jobId);
    updated[newJobId] = PodcastImportJobState(
      jobId: newJobId,
      title: existing.title,
      sourceType: existing.sourceType,
      requestArgs: retryArgs,
      stageIndex: 1,
      stageName: 'Retrying import...',
      fraction: 0.02,
    );
    state = state.copyWith(jobs: updated);
    await _bridge.startImport(retryArgs);
    return newJobId;
  }

  void _onProgressEvent(Map<dynamic, dynamic> event) {
    final jobId = event['jobId']?.toString() ?? '';
    if (jobId.isEmpty) return;
    final current = state.jobs[jobId];
    if (current == null) return;

    final status = (event['status'] ?? 'running').toString();
    final technicalState = event['state']?.toString();
    final track = event['track']?.toString() ?? 'job';
    final trackFraction = (event['trackFraction'] as num?)?.toDouble();
    final updatedJob = current.copyWith(
      // Each track keeps its own state, so captions finishing first never
      // hide the audio's progress, nor the audio the captions'.
      technicalState: track == 'job' || track == 'audio'
          ? technicalState
          : null,
      audioFraction: track == 'audio' ? trackFraction : null,
      audioReady: status == 'audio_ready' ? true : null,
      captionState: track == 'captions' ? technicalState : null,
      artworkState: track == 'artwork' ? technicalState : null,
      stageIndex: (event['stageIndex'] as num?)?.toInt() ?? current.stageIndex,
      stageName: (event['stageName'] ?? current.stageName).toString(),
      downloadedBytes:
          (event['downloadedBytes'] as num?)?.toInt() ??
          current.downloadedBytes,
      totalBytes: (event['totalBytes'] as num?)?.toInt() ?? current.totalBytes,
      speedBytesPerSec:
          (event['speedBytesPerSec'] as num?)?.toInt() ??
          current.speedBytesPerSec,
      fraction: (event['fraction'] as num?)?.toDouble() ?? current.fraction,
      status: status,
      errorMessage: event['errorMessage']?.toString(),
    );

    if (status == 'completed' || status == 'audio_ready') {
      // The job stays while captions are still on their way after the audio.
      if (status == 'audio_ready') {
        state = state.copyWith(
          jobs: {
            ...state.jobs,
            jobId: updatedJob.copyWith(status: 'running'),
          },
        );
      }
      final payload = event['resultPayload'];
      if (payload is Map) {
        final previous = _persistence[jobId] ?? Future<void>.value();
        final next = previous.then(
          (_) => _persistCompletedImport(
            jobId,
            payload,
            current,
            audioReady: status == 'audio_ready',
          ),
        );
        _persistence[jobId] = next;
        unawaited(
          next.whenComplete(() {
            if (identical(_persistence[jobId], next)) {
              _persistence.remove(jobId);
            }
          }),
        );
      } else {
        dismissJob(jobId);
      }
      return;
    }

    if (status == 'cancelled') {
      dismissJob(jobId);
      return;
    }

    state = state.copyWith(jobs: {...state.jobs, jobId: updatedJob});
  }

  Future<void> _persistCompletedImport(
    String jobId,
    Map<dynamic, dynamic> payload,
    PodcastImportJobState job, {
    bool audioReady = false,
  }) async {
    try {
      final episode = ImportedPodcastEpisode(
        episodeId: (payload['episodeId'] ?? jobId).toString(),
        podcastId: (payload['podcastId'] ?? 'imported_podcast').toString(),
        title: (payload['title'] ?? job.title).toString(),
        channelName: (payload['channelName'] ?? 'Podcast').toString(),
        description: (payload['description'] ?? '').toString(),
        sourceUrl: (payload['sourceUrl'] ?? '').toString(),
        sourceType: (payload['sourceType'] ?? job.sourceType).toString(),
        videoId: payload['videoId']?.toString(),
        transcriptUrl: job.requestArgs['transcriptUrl']?.toString(),
        localAudioPath: (payload['localAudioPath'] ?? '').toString(),
        artworkPath: payload['artworkPath']?.toString(),
        durationMs: (payload['durationMs'] as num?)?.toInt() ?? 0,
        publishedAtMs:
            (payload['publishedAtMs'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
        importedAtMs: DateTime.now().millisecondsSinceEpoch,
        audioLanguage: payload['audioLanguage']?.toString(),
        captionLanguage: payload['captionLanguage']?.toString(),
        captionPath: payload['captionPath']?.toString(),
        captionFormat: payload['captionFormat']?.toString(),
        captionCueCount: (payload['captionCueCount'] as num?)?.toInt() ?? 0,
        sourceAudioCodec: payload['sourceAudioCodec']?.toString(),
        finalMp3Bitrate: (payload['finalMp3Bitrate'] as num?)?.toInt(),
        audioDownloadDurationMs: (payload['audioDownloadDurationMs'] as num?)
            ?.toInt(),
        captionExtractionDurationMs:
            (payload['captionExtractionDurationMs'] as num?)?.toInt(),
        originalAudioLanguage: payload['originalAudioLanguage']?.toString(),
        audioTrackId: payload['audioTrackId']?.toString(),
        audioFormatId: payload['audioFormatId']?.toString(),
        audioTrackKind: payload['audioTrackKind']?.toString(),
        isOriginalAudio: payload['isOriginalAudio'] as bool?,
        audioSelectionReason: payload['audioSelectionReason']?.toString(),
        sourceAudioBitrateKbps: (payload['sourceAudioBitrateKbps'] as num?)
            ?.toInt(),
        finalAudioCodec: payload['finalAudioCodec']?.toString(),
      );
      final existing = await _db.findBySourceOrId(episodeId: episode.episodeId);
      final saved = existing == null
          ? episode
          : episode.copyWith(
              positionMs: existing.positionMs,
              completed: existing.completed,
              isFavourite: existing.isFavourite,
              captionAdjustmentUs: existing.captionAdjustmentUs,
            );
      await _db.upsert(saved);
      final warning = payload['captionWarning']?.toString();
      if (warning != null && warning.isNotEmpty && !_captionWarnings.isClosed) {
        _captionWarnings.add(warning);
      }
      final updatedJobs = Map<String, PodcastImportJobState>.from(state.jobs);
      if (!audioReady) updatedJobs.remove(jobId);
      final list = await _db.getAll();
      state = state.copyWith(episodes: list, jobs: updatedJobs);
      unawaited(SourceMetadataEvents.instance.publish(episode.localAudioPath));
      if (episode.sourceType == 'youtube' &&
          !_completedYouTubeImports.isClosed &&
          _startedPlayback.add(jobId)) {
        _completedYouTubeImports.add(episode);
      }
    } catch (e, st) {
      _log.e('Failed to persist imported podcast: $e', e, st);
      state = state.copyWith(
        jobs: {
          ...state.jobs,
          jobId: job.copyWith(
            status: 'failed',
            errorMessage: 'Could not save podcast. Retry the import.',
          ),
        },
      );
    }
  }

  PlayableMedia toPlayable(ImportedPodcastEpisode ep) => PlayableMedia(
    id: ep.episodeId,
    source: ep.localAudioPath,
    originSource: ep.sourceUrl,
    title: ep.title,
    artist: ep.channelName,
    album: ep.channelName,
    // A raw file path is not a URI the media session can load: hand it
    // over as file:// so the notification and lock screen show the art.
    artUri: ep.artworkPath == null ? null : normalizeArtUri(ep.artworkPath!),
    duration: ep.durationMs > 0 ? Duration(milliseconds: ep.durationMs) : null,
    kind: MediaKind.episode,
    collectionId: ep.podcastId,
    displayMetadata: {
      'importedPodcast': true,
      'captionAdjustmentUs': ep.captionAdjustmentUs,
      if (ep.captionPath != null) 'captionPath': ep.captionPath,
      if (ep.captionLanguage != null) 'captionLanguage': ep.captionLanguage,
      if (ep.audioLanguage != null) 'audioLanguage': ep.audioLanguage,
    },
  );

  Future<void> playEpisode(
    ImportedPodcastEpisode episode, {
    List<ImportedPodcastEpisode>? queue,
    bool resumeFromSaved = true,
  }) async {
    final list = (queue != null && queue.isNotEmpty) ? queue : [episode];
    final idx = list.indexWhere((e) => e.episodeId == episode.episodeId);
    final controller = ref.read(musicPlayerControllerProvider);
    await controller.playAll([
      for (final ep in list) toPlayable(ep),
    ], initialIndex: idx < 0 ? 0 : idx);
    if (resumeFromSaved && episode.positionMs > 5000 && !episode.completed) {
      await controller.seek(Duration(milliseconds: episode.positionMs));
    }
  }

  Future<void> toggleFavourite(ImportedPodcastEpisode episode) async {
    final next = !episode.isFavourite;
    await _db.setFavourite(episode.episodeId, next);
    state = state.copyWith(
      episodes: [
        for (final ep in state.episodes)
          if (ep.episodeId == episode.episodeId)
            ep.copyWith(isFavourite: next)
          else
            ep,
      ],
    );
  }

  Future<void> markCompleted(
    ImportedPodcastEpisode episode,
    bool completed,
  ) async {
    final pos = completed ? episode.durationMs : 0;
    await _db.updatePlaybackProgress(
      episode.episodeId,
      positionMs: pos,
      completed: completed,
    );
    state = state.copyWith(
      episodes: [
        for (final ep in state.episodes)
          if (ep.episodeId == episode.episodeId)
            ep.copyWith(positionMs: pos, completed: completed)
          else
            ep,
      ],
    );
  }

  Future<void> savePlaybackPosition(
    String episodeId,
    Duration position,
    Duration? duration,
  ) async {
    final idx = state.episodes.indexWhere((e) => e.episodeId == episodeId);
    if (idx < 0) return;
    final ep = state.episodes[idx];
    final durMs = duration?.inMilliseconds ?? ep.durationMs;
    final posMs = position.inMilliseconds;
    final completed = durMs > 0 && posMs >= (durMs * 0.95).round();
    await _db.updatePlaybackProgress(
      episodeId,
      positionMs: posMs,
      completed: completed,
    );
    final updated = List<ImportedPodcastEpisode>.from(state.episodes);
    updated[idx] = ep.copyWith(positionMs: posMs, completed: completed);
    state = state.copyWith(episodes: updated);
  }

  Future<ImportedPodcastEpisode> extractCaptionsAgain(
    ImportedPodcastEpisode episode, {
    String? preferredLanguage,
    String? preferredTrackId,
  }) async {
    final request = ++_captionRequestSerial;
    _captionRequests[episode.episodeId] = request;
    late final Map<dynamic, dynamic> res;
    try {
      res = await _bridge.extractCaptions(
        localAudioPath: episode.localAudioPath,
        videoId: episode.videoId,
        transcriptUrl: episode.transcriptUrl,
        preferredLanguage: preferredLanguage,
        preferredTrackId: preferredTrackId,
      );
    } catch (_) {
      if (_captionRequests[episode.episodeId] == request) {
        _captionRequests.remove(episode.episodeId);
      }
      rethrow;
    }
    if (_captionRequests[episode.episodeId] != request) {
      throw StateError('A newer caption selection superseded this request.');
    }
    _captionRequests.remove(episode.episodeId);
    final captionPath = (res['captionPath'] ?? '').toString();
    final captionLang = (res['captionLanguage'] ?? preferredLanguage ?? 'en')
        .toString();
    final captionFormat = (res['captionFormat'] ?? 'lrc').toString();
    final cueCount = (res['cueCount'] as num?)?.toInt() ?? 0;

    await _db.updateCaptions(
      episode.episodeId,
      captionPath: captionPath,
      captionLanguage: captionLang,
      captionFormat: captionFormat,
      captionCueCount: cueCount,
    );
    final currentEpisode =
        state.episodes
            .where((ep) => ep.episodeId == episode.episodeId)
            .firstOrNull ??
        episode;
    final updatedEpisode = currentEpisode.copyWith(
      captionPath: captionPath,
      captionLanguage: captionLang,
      captionFormat: captionFormat,
      captionCueCount: cueCount,
    );
    state = state.copyWith(
      episodes: [
        for (final ep in state.episodes)
          if (ep.episodeId == episode.episodeId) updatedEpisode else ep,
      ],
    );
    unawaited(SourceMetadataEvents.instance.publish(episode.localAudioPath));
    return updatedEpisode;
  }

  Future<void> deleteEpisode(ImportedPodcastEpisode episode) async {
    await _bridge.deleteEpisodeFiles(
      localAudioPath: episode.localAudioPath,
      artworkPath: episode.artworkPath,
      captionPath: episode.captionPath,
    );
    await _db.delete(episode.episodeId);
    state = state.copyWith(
      episodes: state.episodes
          .where((e) => e.episodeId != episode.episodeId)
          .toList(growable: false),
    );
  }
}

final podcastyImportProvider =
    NotifierProvider<PodcastyImportNotifier, PodcastyLibraryState>(
      PodcastyImportNotifier.new,
    );
