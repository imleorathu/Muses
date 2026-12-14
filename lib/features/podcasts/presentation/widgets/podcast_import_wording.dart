import 'package:muses/features/podcasts/data/imports/podcasty_models.dart';

/// What the podcast import shows people: Muses preparing an episode for
/// offline playback, in its own words, never the engine's stage names or
/// errors. Percentages appear only where the engine measured them.

/// The import's overall line.
String podcastImportHeadline(PodcastImportJobState job) {
  if (job.isFailed) return podcastImportFailure(job);
  final state = job.technicalState;
  if (state != null) {
    return switch (state) {
      PodcastImportStates.analyzing => 'Preparing for offline playback...',
      PodcastImportStates.preparingAudio => 'Preparing for offline playback...',
      PodcastImportStates.verifyingFiles => 'Almost ready...',
      PodcastImportStates.savingEpisode => 'Organizing your podcast...',
      PodcastImportStates.readyForOfflinePlayback =>
        'Ready for offline playback.',
      PodcastImportStates.playing => 'Ready for offline playback.',
      _ => 'Preparing for offline playback...',
    };
  }
  // RSS, direct and playlist imports report stages only.
  return switch (job.stageIndex) {
    4 => 'Getting audio ready...',
    5 => 'Preparing podcast captions...',
    6 => 'Preparing podcast artwork...',
    7 => 'Organizing your podcast...',
    8 || 9 => 'Almost ready...',
    10 => 'Ready for offline playback.',
    _ => 'Preparing for offline playback...',
  };
}

/// The audio's own line, with its measured percentage when there is one.
String podcastImportAudioLine(PodcastImportJobState job) {
  if (job.audioReady) return 'Audio ready for offline playback.';
  final fraction = podcastImportAudioFraction(job);
  if (fraction == null) return 'Getting audio ready...';
  return 'Getting audio ready... ${(fraction * 100).floor()}%';
}

/// The audio's measured progress from 0 to 1, or null when unknown.
double? podcastImportAudioFraction(PodcastImportJobState job) {
  if (job.audioReady) return 1;
  final fraction = job.audioFraction;
  if (fraction != null) return fraction.clamp(0.0, 1.0);
  // RSS and direct imports count bytes only.
  if (job.technicalState == null && job.stageIndex == 4 && job.totalBytes > 0) {
    return (job.downloadedBytes / job.totalBytes).clamp(0.0, 1.0);
  }
  return null;
}

/// The captions' own line, or null when captions were not asked for or have
/// not started.
String? podcastImportCaptionLine(PodcastImportJobState job) =>
    switch (job.captionState) {
      PodcastImportStates.extractingCaptions => 'Preparing podcast captions...',
      PodcastImportStates.captionsReady => 'Captions ready.',
      PodcastImportStates.captionsUnavailable =>
        'Captions unavailable. The podcast will play without them.',
      _ => null,
    };

/// A failed import in plain words; the engine's message stays in the log.
String podcastImportFailure(PodcastImportJobState job) {
  final raw = (job.errorMessage ?? '').toLowerCase();
  if (raw.contains('storage') || raw.contains('space')) {
    return 'Not enough storage to prepare this podcast. Free some space and try again.';
  }
  if (raw.contains('http 403') ||
      raw.contains('http 429') ||
      raw.contains('re-resolution')) {
    return 'YouTube did not allow the audio right now. Try again in a moment.';
  }
  if (raw.contains('network') ||
      raw.contains('timeout') ||
      raw.contains('unable to resolve host') ||
      raw.contains('connection') ||
      raw.contains('incomplete')) {
    return 'The connection dropped while preparing the podcast. Try again.';
  }
  if (raw.contains('mp3') || raw.contains('conversion')) {
    return 'The audio could not be prepared for offline playback. Try again.';
  }
  if (raw.contains('save')) {
    return 'The podcast could not be saved. Try again.';
  }
  return 'The podcast could not be prepared for offline playback. Try again.';
}

/// Why captions could not be downloaded, in plain words.
String podcastCaptionFailure(Object error) {
  final raw = error.toString().toLowerCase();
  if (raw.contains('original') && raw.contains('caption')) {
    return 'YouTube has no original auto-generated captions for this podcast.';
  }
  if (raw.contains('no captions were found')) {
    return 'This podcast has no captions.';
  }
  return 'Captions could not be downloaded. Check your connection and try again.';
}
