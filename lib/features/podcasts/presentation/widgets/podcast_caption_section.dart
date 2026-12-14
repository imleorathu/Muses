import 'dart:async';
import 'dart:convert';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/features/podcasts/application/podcast_caption_sync_engine.dart';
import 'package:muses/features/podcasts/application/podcast_caption_timeline.dart';
import 'package:muses/features/podcasts/application/podcasty_import_provider.dart';
import 'package:muses/features/podcasts/data/imports/podcasty_bridge.dart';
import 'package:muses/features/podcasts/data/imports/podcasty_models.dart';
import 'package:muses/features/podcasts/presentation/widgets/podcast_import_wording.dart';
import 'package:muses/providers/music_player_provider.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/services/source_metadata_events.dart';
import 'package:muses/utils/lyrics_parser.dart';
import 'package:muses/utils/playback_seek_preview.dart';
import 'package:muses/widgets/player_lyrics.dart';

PodcastCaptionTimeline _parsePodcast((String, int, String?) input) =>
    PodcastCaptionTimeline.parse(
      input.$1,
      durationUs: input.$2,
      expectedVideoId: input.$3,
    );

/// A publisher's LRC transcript as the timeline's segments. Lines without an
/// end last until the next one.
String podcastCaptionJsonFromLrc(String lrc) => jsonEncode({
  'segments': [
    for (final line in LyricsParser.parse(lrc).lines)
      if (line.text.trim().isNotEmpty)
        {
          'startMs': line.time.inMilliseconds,
          'text': line.text,
          if (line.hasWordTiming)
            'words': [
              for (final word in line.words)
                if (word.text.trim().isNotEmpty)
                  {'startMs': word.time.inMilliseconds, 'text': word.text},
            ],
        },
  ],
});

/// Retains Muses's lyric layout and animations, replacing only its clock for
/// downloaded podcasts. Reads use the selected engine; Media3 snapshots run
/// on Media3's owned playback looper.
class PodcastCaptionSection extends ConsumerStatefulWidget {
  const PodcastCaptionSection({
    super.key,
    required this.item,
    required this.seekPreview,
    required this.colorScheme,
    required this.isActive,
    this.options,
  });
  final MediaItem item;
  final PlaybackSeekPreview seekPreview;
  final ColorScheme colorScheme;
  final bool isActive;
  final Widget? options;

  @override
  ConsumerState<PodcastCaptionSection> createState() =>
      _PodcastCaptionSectionState();
}

class _PodcastCaptionSectionState extends ConsumerState<PodcastCaptionSection>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _channel = MethodChannel('com.musesapp.muses/media3_player');
  final _engine = PodcastCaptionSyncEngine();
  final _position = ValueNotifier(Duration.zero);
  late final Ticker _ticker;
  ProviderSubscription<Duration>? _transport;
  ProviderSubscription<bool>? _playing;
  ProviderSubscription<bool>? _loading;
  ProviderSubscription<PodcastyLibraryState>? _library;
  ParsedLyrics? _lyrics;
  void Function()? _unsubscribeMetadata;
  String? _error;
  String? _repairedSource;
  bool _waitingForImport = false;
  int _loadGeneration = 0;
  bool _visible = true;
  int _frame = 0;
  int _adjustmentUs = 0;
  int? _lastPositionUs;
  PodcastCaptionSelection _lastSelection = PodcastCaptionSelection.none;
  static const _diagnostics = bool.fromEnvironment('MUSES_FRAME_DIAGNOSTICS');
  String get _source => widget.item.extras?['source']?.toString() ?? '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _engine.clock.addListener(_clockChanged);
    // Read every other display frame; timestamps still come solely from Media3.
    _ticker = createTicker((_) {
      if (_frame++ % 2 == 0) unawaited(_read());
    });
    _transport = ref.listenManual(
      playbackPositionProvider,
      (_, _) => unawaited(_read(transportChanged: true)),
    );
    _playing = ref.listenManual(
      playbackPlayingProvider,
      (_, _) => _syncTicker(),
    );
    _loading = ref.listenManual(
      playbackLoadingProvider,
      (_, _) => _syncTicker(),
    );
    _library = ref.listenManual(podcastyImportProvider, (before, after) {
      final oldEpisode = before?.episodes
          .where((ep) => ep.localAudioPath == _source)
          .firstOrNull;
      final newEpisode = after.episodes
          .where((ep) => ep.localAudioPath == _source)
          .firstOrNull;
      // An import that stopped early publishes no captions: look again.
      final importEnded =
          _waitingForImport &&
          newEpisode != null &&
          !ref
              .read(podcastyImportProvider.notifier)
              .isPreparingCaptions(newEpisode);
      if (importEnded ||
          before?.isLoaded != after.isLoaded ||
          (oldEpisode == null) != (newEpisode == null) ||
          oldEpisode?.captionAdjustmentUs != newEpisode?.captionAdjustmentUs) {
        unawaited(_load());
      }
    });
    _unsubscribeMetadata = SourceMetadataEvents.instance.subscribe((
      source,
    ) async {
      if (mounted && source == _source) await _load();
    });
    widget.seekPreview.addListener(_seekChanged);
    unawaited(_load());
  }

  void _seekChanged() {
    unawaited(_read(transportChanged: true));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant PodcastCaptionSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.seekPreview != widget.seekPreview) {
      oldWidget.seekPreview.removeListener(_seekChanged);
      widget.seekPreview.addListener(_seekChanged);
    }
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.extras?['source'] != _source) {
      unawaited(_load());
    }
    _syncTicker();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncTicker();

  bool get _active =>
      mounted &&
      widget.isActive &&
      _visible &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);

  void _syncTicker() {
    if (_active &&
        ref.read(playbackPlayingProvider) &&
        !ref.read(playbackLoadingProvider)) {
      if (!_ticker.isActive) _ticker.start();
    } else {
      _ticker.stop();
    }
    if (_active) unawaited(_read());
  }

  /// The saved captions, or null when they are missing or not usable.
  Future<PodcastCaptionTimeline?> _readTimeline(
    ImportedPodcastEpisode episode,
  ) async {
    final durationUs = widget.item.duration?.inMicroseconds ?? 0;
    try {
      final document = await PodcastyBridge.instance.readCaptionDocument(
        episode.localAudioPath,
      );
      if (document == null) return null;
      var text = document['text'] as String;
      final videoId = episode.videoId;
      if (document['format'] != 'json') {
        // A YouTube LRC without its JSON does not say which track it is.
        if (videoId != null && videoId.isNotEmpty) return null;
        text = podcastCaptionJsonFromLrc(text);
      }
      final timeline = await compute(_parsePodcast, (
        text,
        durationUs,
        videoId == null || videoId.isEmpty ? null : videoId,
      ));
      return timeline.cues.isEmpty ? null : timeline;
    } on PlatformException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _load({bool retry = false}) async {
    final load = ++_loadGeneration;
    final source = _source;
    _engine.clear();
    _lastPositionUs = null;
    _lastSelection = PodcastCaptionSelection.none;
    _lyrics = null;
    _error = null;
    _waitingForImport = false;
    if (mounted) setState(() {});
    try {
      final library = ref.read(podcastyImportProvider);
      if (!library.isLoaded) return;
      final episodes = library.episodes;
      final episode = episodes
          .where((ep) => ep.localAudioPath == source)
          .firstOrNull;
      if (episode == null) {
        throw const FormatException('Podcast record is unavailable.');
      }
      final timeline = await _readTimeline(episode);
      if (timeline == null) {
        if (!mounted || load != _loadGeneration) return;
        final importer = ref.read(podcastyImportProvider.notifier);
        // A running import saves the captions and reloads this view.
        if (importer.isPreparingCaptions(episode)) {
          _waitingForImport = true;
          return;
        }
        if (!PodcastyImportNotifier.canDownloadCaptions(episode)) {
          setState(() => _error = 'This podcast has no captions.');
          return;
        }
        // Download once per episode here; after that only on request. Saving
        // the files publishes a metadata event, which loads this view again.
        if (!retry && _repairedSource == source) {
          throw const FormatException('Captions could not be read');
        }
        try {
          await importer.downloadOriginalCaptions(episode);
        } finally {
          _repairedSource = source;
        }
        return;
      }
      if (!mounted || load != _loadGeneration || source != _source) return;
      _adjustmentUs = episode.captionAdjustmentUs;
      _engine.load(widget.item.id, timeline, adjustmentUs: _adjustmentUs);
      final lines = [
        for (final (index, cue) in timeline.cues.indexed)
          LyricLine(
            time: Duration(microseconds: cue.startUs),
            end: Duration(microseconds: cue.endUs),
            text: cue.text,
            words: [
              for (var i = 0; i < cue.words.length; i++)
                LyricWord(
                  time: Duration(microseconds: cue.words[i].startUs),
                  end: Duration(microseconds: timeline.wordEndUs(index, i)),
                  text: cue.words[i].text,
                ),
            ],
          ),
      ];
      setState(
        () => _lyrics = ParsedLyrics(
          synced: true,
          wordSynced: lines.any((line) => line.hasWordTiming),
          lines: lines,
          plainText: '',
        ),
      );
      await _read();
      _syncTicker();
    } catch (error) {
      if (mounted && load == _loadGeneration) {
        setState(() => _error = podcastCaptionFailure(error));
      }
    }
  }

  Future<void> _read({bool transportChanged = false}) async {
    if (!_active || _engine.timeline == null) return;
    final source = _source;
    final episode = widget.item.id;
    try {
      await _engine.refreshClock(() async {
        if (!ref.read(settingsProvider).media3Engine) {
          return _readSelectedClock(source, episode);
        }
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'getPodcastClock',
          {'source': source},
        );
        // Restored paused sessions have no Media3 source yet. The selected
        // deck also owns compatibility/USB output and engine-switch fallback.
        if (raw == null) return _readSelectedClock(source, episode);
        if (raw['source'] != source) return null;
        return PodcastPlaybackClockSample(
          episodeId: episode,
          positionUs: (raw['positionUs'] as num).toInt(),
          playing: raw['playing'] == true,
          buffering: raw['buffering'] == true,
          speed: (raw['speed'] as num).toDouble(),
        );
      }, transportChanged: transportChanged);
    } on PlatformException catch (error) {
      // The engine can refuse one read while it changes source. The next
      // frame or transport change reads again, so the captions stay.
      debugPrint('Podcast caption clock read failed: ${error.message}');
    }
  }

  Future<PodcastPlaybackClockSample?> _readSelectedClock(
    String source,
    String episode,
  ) async {
    final position = await ref
        .read(musicPlayerControllerProvider)
        .readPositionForSource(source);
    if (!mounted || position == null) return null;
    final playback = ref.read(playbackStateProvider).value;
    return PodcastPlaybackClockSample(
      episodeId: episode,
      positionUs: position.inMicroseconds,
      playing: playback?.playing == true,
      buffering:
          playback?.processingState == AudioProcessingState.buffering ||
          playback?.processingState == AudioProcessingState.loading,
      speed: playback?.speed ?? 1,
    );
  }

  void _clockChanged() {
    final sample = _engine.clock.value;
    if (!_active || sample == null) return;
    final episode = sample.episodeId;
    final firstClock = _lastPositionUs == null;
    final previousSelection = _lastSelection;
    final positionUs = sample.positionUs;
    _position.value = Duration(microseconds: positionUs - _adjustmentUs);
    if (firstClock) setState(() {});
    if (_diagnostics &&
        (firstClock || (positionUs - _lastPositionUs!).abs() > 500000)) {
      final selection = _engine.selection.value;
      debugPrint(
        'MUSES_CAPTION_SEEK ${jsonEncode({'episode': episode, 'positionUs': positionUs, 'cue': selection.cueIndex, 'word': selection.wordIndex})}',
      );
    }
    if (_diagnostics &&
        previousSelection != _engine.selection.value &&
        _lastPositionUs != null) {
      final selection = _engine.selection.value;
      if (selection.cueIndex >= 0) {
        final cue = _engine.timeline!.cues[selection.cueIndex];
        final boundary =
            (selection.wordIndex >= 0
                ? cue.words[selection.wordIndex].startUs
                : cue.startUs) +
            _adjustmentUs;
        final speed = sample.speed;
        final delta = positionUs - _lastPositionUs!;
        if (delta > 0 &&
            delta < 250000 * speed &&
            _lastPositionUs! < boundary &&
            positionUs >= boundary) {
          debugPrint(
            'MUSES_CAPTION_METRICS ${jsonEncode({'episode': episode, 'cue': selection.cueIndex, 'word': selection.wordIndex, 'positionUs': positionUs, 'boundaryUs': boundary, 'speed': speed, 'clockDetectionLateMs': (positionUs - boundary) / speed / 1000})}',
          );
        }
      }
    }
    _lastPositionUs = positionUs;
    _lastSelection = _engine.selection.value;
  }

  @override
  Widget build(BuildContext context) {
    final lyrics = _lyrics;
    if (lyrics == null || _engine.clock.value == null) {
      return Center(
        child: _error == null
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    TextButton(
                      onPressed: () => unawaited(_load(retry: true)),
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
      );
    }
    return Stack(
      children: [
        Positioned.fill(
          child: SyncedLyricsView(
            lyrics: lyrics,
            seekPreview: widget.seekPreview,
            colorScheme: widget.colorScheme,
            isActive: widget.isActive,
            showPronunciation: false,
            showTranslation: false,
            authoritativePosition: _position,
            authoritativeOffset: Duration(microseconds: _adjustmentUs),
            captionIndexAt: (position) =>
                _engine.timeline!.lineAt(position.inMicroseconds),
          ),
        ),
        if (widget.options != null) widget.options!,
      ],
    );
  }

  @override
  void dispose() {
    _loadGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    widget.seekPreview.removeListener(_seekChanged);
    _unsubscribeMetadata?.call();
    _library?.close();
    _loading?.close();
    _transport?.close();
    _playing?.close();
    _ticker.dispose();
    _position.dispose();
    _engine.dispose();
    super.dispose();
  }
}
