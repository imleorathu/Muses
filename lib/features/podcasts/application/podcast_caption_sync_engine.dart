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

  int get generation => _generation;
  String? get episodeId => _episodeId;
  PodcastCaptionTimeline? get timeline => _timeline;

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
    clock.value = sample;
    // A seek can move backward by a single microsecond. Do not "steady" or
    // smooth it forward: select directly from the new audio position.
    selection.value = _timeline!.at(
      sample.positionUs,
      adjustmentUs: _adjustmentUs,
    );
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
