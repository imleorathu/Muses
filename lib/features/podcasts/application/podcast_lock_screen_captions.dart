import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:muses/controllers/player_metadata_controller.dart';
import 'package:muses/models/settings.dart';
import 'package:muses/services/lock_screen_lyrics.dart';
import 'package:muses/services/media_kind.dart';

/// Podcast captions on the Android lock screen.
///
/// The lock screen shows what the system media session holds, so the line
/// being spoken is put in the session in place of the channel name while the
/// lock screen shows; the episode's title, artwork and controls stay. This
/// reuses the songs' lock-screen lyrics engine ([LockScreenLyrics]) as it is,
/// with a reader that loads captions for imported podcast episodes only, and
/// its own setting ([AppSettings.podcastLockScreenCaptions]):
///
/// - A song never gets a line from here, whatever this setting is, and the
///   songs' own setting and engine work exactly as before.
/// - When the songs' setting is on, its engine already shows episodes'
///   captions, so this layer stays off rather than show the line twice.
/// - The engine times each line from the session's own playback state (the
///   Media3 position, its update time and speed), so seeking, pausing and
///   speed changes move the line with the audio.
///
/// Where and whether a lock screen shows the session's subtitle is up to the
/// phone; some show only the title.
class PodcastLockScreenCaptions {
  PodcastLockScreenCaptions._();

  static LockScreenLyrics? _installed;
  static bool _enabled = false;

  /// Installs the layer beneath the songs' lock-screen lyrics: call before
  /// the playback runtime starts its media session, which reads the platform
  /// instance once. Android only.
  static void install(AppSettings settings) {
    if (_installed != null) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final layer = _installed = LockScreenLyrics(
      AudioServicePlatform.instance,
      metadata: EpisodeCaptionMetadata.new,
    )..keepTitle = true;
    AudioServicePlatform.instance = layer;
    configure(settings);
  }

  /// Follows the settings: on for podcasts unless the songs' lock-screen
  /// lyrics, which cover episodes too, are on.
  ///
  /// Both engines listen to the same lock-screen state channel, which takes
  /// one listener at a time: whichever cancels last silences the other. So
  /// call this before the playback runtime is configured with the same
  /// settings. Turning off happens at once, before the songs' engine starts
  /// listening; turning on waits for a microtask, after the songs' engine has
  /// stopped listening.
  static void configure(AppSettings settings) {
    final enabled =
        settings.podcastLockScreenCaptions && !settings.lockScreenLyrics;
    _enabled = enabled;
    final installed = _installed;
    if (installed == null) return;
    if (!enabled) {
      installed.enabled = false;
      return;
    }
    scheduleMicrotask(() {
      if (_enabled) installed.enabled = true;
    });
  }

  @visibleForTesting
  static bool get enabled => _enabled;
}

/// Reads captions for imported podcast episodes, and nothing for any other
/// item, so a song or station keeps its own title and artist here.
class EpisodeCaptionMetadata extends PlayerMetadataController {
  EpisodeCaptionMetadata();

  @override
  Future<void> load(
    MediaItem? item, {
    bool inspectUnresolvedContentUri = false,
  }) => super.load(
    isImportedPodcastEpisode(item) ? item : null,
    inspectUnresolvedContentUri: inspectUnresolvedContentUri,
  );
}

/// Whether [item] is an episode prepared by the podcast import, which keeps
/// its captions in a sidecar next to its offline audio. A restored session
/// loses the display flag, so the import's own audio folder counts too.
bool isImportedPodcastEpisode(MediaItem? item) {
  if (item == null || mediaKindOf(item) != MediaKind.episode) return false;
  final display = item.extras?['displayMetadata'];
  if (display is Map && display['importedPodcast'] == true) return true;
  final source = item.extras?['source'];
  return source is String && source.contains('/files/muses_podcasts/audio/');
}
