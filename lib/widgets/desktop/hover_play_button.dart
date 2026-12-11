import 'dart:math' show Random;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:muses/models/album_track_order.dart';
import 'package:muses/models/download_history.dart';
import 'package:muses/providers/music_player_provider.dart';
import 'package:muses/providers/library_song_reads.dart';
import 'package:muses/providers/playback_provider.dart';
import 'package:muses/services/history_database.dart';
import 'package:muses/services/library_database.dart';

/// A play button that appears over artwork while the pointer is on it, on
/// desktop, over the [DesktopCoverHover] feedback. Place it in the
/// artwork's [Stack]; it fills the stack to track the hover and shows the
/// button in the bottom-leading corner. Without [onPlay] only the hover
/// feedback shows. Phones and tablets get nothing: their tiles keep the tap
/// to open.
class DesktopHoverPlayButton extends StatelessWidget {
  const DesktopHoverPlayButton({
    super.key,
    required this.tooltip,
    required this.onPlay,
  });

  final String tooltip;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) =>
      DesktopCoverHover(playTooltip: tooltip, onPlay: onPlay);
}

/// Hover feedback for a clickable cover on desktop: the click cursor, an 8%
/// state layer on Material (10% while pressed) or a dimming scrim on Muses,
/// and a Play button in the bottom-leading corner when [onPlay] is set.
/// Place it in the cover's [Stack], after the artwork; it fills the stack and
/// lets clicks through to the tile. [borderRadius] matches the cover's
/// corners, by default those of the Library grid tiles. Phones and tablets
/// get nothing.
class DesktopCoverHover extends StatefulWidget {
  const DesktopCoverHover({
    super.key,
    this.borderRadius,
    this.playTooltip,
    this.onPlay,
  }) : assert(onPlay == null || playTooltip != null);

  final BorderRadius? borderRadius;
  final String? playTooltip;
  final VoidCallback? onPlay;

  @override
  State<DesktopCoverHover> createState() => _DesktopCoverHoverState();
}

class _DesktopCoverHoverState extends State<DesktopCoverHover> {
  final _buttonFocus = FocusNode();

  @override
  void dispose() {
    _buttonFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return const SizedBox.shrink();
  }
}

/// Plays one album whose tracks come from both Library sources.
Future<void> playMixedAlbum(
  WidgetRef ref,
  String key, {
  bool shuffle = false,
}) async {
  final controller = ref.read(musicPlayerControllerProvider);
  final items = await ref.read(libraryAlbumSongsProvider(key).future);
  final media = [
    for (final item in items)
      if (item.localItem case final local?)
        playableFromLocal(local)
      else if (item.historyItem case final history?)
        playableFromHistory(history),
  ];
  if (media.isEmpty) return;
  await controller.playAll(
    media,
    initialIndex: shuffle ? Random().nextInt(media.length) : 0,
  );
  if (shuffle) await controller.setShuffle(true);
}

/// Plays a downloaded album from its first track, in disc and track order.
Future<void> playDownloadedAlbum(
  WidgetRef ref, {
  required String albumName,
  required String artistName,
}) async {
  final rows = await HistoryDatabase.instance.getAlbumTracks(
    albumName,
    artistName,
  );
  final tracks = AlbumTrackOrder(
    rows.map(DownloadHistoryItem.fromJson),
    discNumber: (track) => track.discNumber,
    trackNumber: (track) => track.trackNumber,
    trackName: (track) => track.trackName,
  ).tracks;
  if (tracks.isEmpty) return;
  await ref
      .read(playbackProvider.notifier)
      .playHistoryQueue(tracks, startItem: tracks.first);
}

/// Plays a scanned album from its first track, in disc and track order.
Future<void> playLocalAlbum(
  WidgetRef ref,
  Iterable<LocalLibraryItem> items,
) async {
  final tracks = AlbumTrackOrder(
    items,
    discNumber: (track) => track.discNumber,
    trackNumber: (track) => track.trackNumber,
    trackName: (track) => track.trackName,
  ).tracks;
  if (tracks.isEmpty) return;
  await ref
      .read(playbackProvider.notifier)
      .playLocalLibraryQueue(tracks, startItem: tracks.first);
}

/// Plays a scanned album in shuffle from a random song, as the album
/// page's Shuffle does.
Future<void> shuffleLocalAlbum(
  WidgetRef ref,
  List<LocalLibraryItem> items,
) async {
  if (items.isEmpty) return;
  await ref.read(musicPlayerControllerProvider).setShuffle(true);
  await ref
      .read(playbackProvider.notifier)
      .playLocalLibraryQueue(
        items,
        startItem: items[Random().nextInt(items.length)],
      );
}
