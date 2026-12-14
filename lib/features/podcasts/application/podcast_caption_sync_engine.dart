import 'package:flutter/foundation.dart';
import 'package:muses/features/podcasts/application/podcast_caption_timeline.dart';

/// A position read from the playback engine, never a wall-clock extrapolation.
class PodcastPlaybackClockSample {
  const PodcastPlaybackClockSample({
    required this.episodeId,
    required this.positionUs,
    required this.playing,
    required this.buffering,
    required this.speed,
    this.discontinuity = 0,
  });
  final String episodeId;
  final int positionUs;
  final bool playing;
  final bool buffering;
  final double speed;
  final int discontinuity;
}

/// Podcast-only caption state. There are no timers, elapsed-time anchors or
/// timestamp speed scaling here. The caller supplies authoritative snapshots;
/// the rendering subtree listens only to selection changes.
class PodcastCaptionSyncEngine {
  final selection = ValueNotifier(PodcastCaptionSelection.none);
  final clock = ValueNotifier<PodcastPlaybackClockSample?>(null);
  PodcastCaptionTimeline? _timeline;
  String? _episodeId;
  int _adjustmentUs = 0;
  int _generation = 0;
  bool _disposed = false;
  Future<void>? _clockRead;
  bool _readRequested = false;
  int _clockRevision = 0;
  Future<PodcastPlaybackClockSample?> Function()? _readClock;

  int get generation => _generation;
  String? get episodeId => _episodeId;
  PodcastCaptionTimeline? get timeline => _timeline;

  /// Coalesces native reads without losing a seek that arrives during one.
  /// Transport changes invalidate the old response even for the same episode.
  Future<void> refreshClock(
    Future<PodcastPlaybackClockSample?> Function() read, {
    bool transportChanged = false,
  }) {
    if (_disposed) return Future<void>.value();
    if (transportChanged) _clockRevision++;
    _readClock = read;
    _readRequested = true;
    final pending = _clockRead;
    // Display ticks may outpace the native looper. Queue one refresh without
    // retaining an awaiter for every frame until the whole queue drains.
    if (pending != null) {
      return transportChanged ? pending : Future<void>.value();
    }
    return _clockRead ??= _drainClock().whenComplete(() => _clockRead = null);
  }

  Future<void> _drainClock() async {
    while (_readRequested && !_disposed) {
      _readRequested = false;
      final generation = _generation;
      final revision = _clockRevision;
      final sample = await _readClock!();
      if (sample != null && revision == _clockRevision) {
        accept(sample, generation: generation);
      }
    }
  }

  void load(
    String episodeId,
    PodcastCaptionTimeline timeline, {
    int adjustmentUs = 0,
  }) {
    if (_disposed) return;
    _generation++;
    _episodeId = episodeId;
    _timeline = timeline;
    _adjustmentUs = adjustmentUs;
    clock.value = null;
    selection.value = PodcastCaptionSelection.none;
  }

  /// Capture [generation] before an asynchronous native read and pass it back
  /// here: even an old response for the same episode after reload is rejected.
  void accept(PodcastPlaybackClockSample sample, {required int generation}) {
    if (_disposed ||
        generation != _generation ||
        sample.episodeId != _episodeId ||
        sample.positionUs < 0 ||
        !sample.speed.isFinite ||
        sample.speed <= 0) {
      return;
    }
    // A seek can move backward by a single microsecond. Do not "steady" or
    // smooth it forward: select directly from the new audio position.
    selection.value = _timeline!.at(
      sample.positionUs,
      adjustmentUs: _adjustmentUs,
    );
    clock.value = sample;
  }

  void adjust(int adjustmentUs) {
    if (_disposed) return;
    _adjustmentUs = adjustmentUs;
    final sample = clock.value;
    if (sample != null) {
      selection.value = _timeline!.at(
        sample.positionUs,
        adjustmentUs: _adjustmentUs,
      );
    }
  }

  void clear() {
    if (_disposed) return;
    _generation++;
    _episodeId = null;
    _timeline = null;
    selection.value = PodcastCaptionSelection.none;
    clock.value = null;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    selection.dispose();
    clock.dispose();
  }
}
