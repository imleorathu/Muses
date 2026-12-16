import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:muses/models/track.dart';
import 'package:muses/services/library_database.dart';
import 'package:muses/services/listening_statistics.dart';
import 'package:muses/services/platform_bridge.dart';
import 'package:muses/services/playable_media.dart';
import 'package:muses/utils/artist_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A single ranked song inside Muses's All-Time Replay.
class AllTimeReplaySong {
  const AllTimeReplaySong({
    required this.rank,
    required this.trackKey,
    required this.title,
    required this.artist,
    required this.album,
    required this.plays,
    required this.milliseconds,
    required this.lastDay,
    this.artwork,
    this.libraryItem,
  });

  final int rank;
  final String trackKey;
  final String title;
  final String artist;
  final String album;
  final int plays;
  final int milliseconds;
  final String lastDay;
  final String? artwork;

  /// Resolved local library record (by exact path or stable title+artist match
  /// so renamed/moved music folders keep their all-time statistics playable).
  final LocalLibraryItem? libraryItem;

  String? get playableSource =>
      libraryItem?.filePath ??
      (trackKey.startsWith('/') || trackKey.startsWith('content://')
          ? trackKey
          : null);

  String? get resolvedArtUri {
    final libCover = libraryItem?.coverPath?.trim();
    if (libCover != null && libCover.isNotEmpty) return libCover;
    final art = artwork?.trim();
    if (art != null && art.isNotEmpty) return art;
    return null;
  }

  PlayableMedia? toPlayableMedia() {
    final item = libraryItem;
    if (item != null) {
      return PlayableMedia(
        id: item.id,
        source: item.filePath,
        title: item.trackName,
        artist: item.artistName,
        album: item.albumName,
        artUri: item.coverPath ?? resolvedArtUri,
        duration: item.duration != null
            ? Duration(seconds: item.duration!)
            : null,
        bitDepth: item.bitDepth,
        sampleRate: item.sampleRate,
        bitrate: item.bitrate,
        format: item.format,
        genre: item.genre,
      );
    }
    final src = playableSource;
    if (src == null) return null;
    return PlayableMedia(
      id: trackKey,
      source: src,
      title: title,
      artist: artist,
      album: album,
      artUri: resolvedArtUri,
    );
  }

  Track toTrack() {
    final item = libraryItem;
    if (item != null) {
      return Track(
        id: item.id,
        name: item.trackName,
        artistName: item.artistName,
        albumName: item.albumName,
        albumArtist: item.albumArtist,
        coverUrl: item.coverPath ?? resolvedArtUri,
        duration: item.duration ?? 0,
        trackNumber: item.trackNumber,
        discNumber: item.discNumber,
        releaseDate: item.releaseDate,
        isrc: item.isrc,
        source: 'local',
      );
    }
    return Track(
      id: trackKey,
      name: title,
      artistName: artist,
      albumName: album,
      coverUrl: resolvedArtUri,
      duration: 0,
      source: 'local',
    );
  }
}

/// Complete live state for the All-Time Replay Home card and detail screen.
class AllTimeReplayState {
  const AllTimeReplayState({
    this.songs = const [],
    this.topArtists = const [],
    this.totalPlays = 0,
    this.totalMilliseconds = 0,
  });

  final List<AllTimeReplaySong> songs;
  final List<String> topArtists;
  final int totalPlays;
  final int totalMilliseconds;

  bool get isEmpty => songs.isEmpty;

  /// Formats dynamic top artists for the Replay Home card footer:
  /// e.g. "Adele, Taylor Swift, The Weeknd, and more"
  String formattedArtistSummary({int maxNames = 4}) {
    if (topArtists.isEmpty) return '';
    if (topArtists.length == 1) return topArtists.first;
    final shown = topArtists.take(maxNames).toList(growable: false);
    if (topArtists.length > maxNames) {
      return '${shown.join(', ')}, and more';
    }
    if (shown.length == 2) return '${shown[0]} and ${shown[1]}';
    return '${shown.sublist(0, shown.length - 1).join(', ')}, and ${shown.last}';
  }

  List<PlayableMedia> get playableQueue => [
    for (final song in songs) ?song.toPlayableMedia(),
  ];
}

/// Resolves [snapshot] against the local library so songs remain playable even
/// if folders moved or were rescanned, and merges moved duplicates safely.
Future<AllTimeReplayState> buildAllTimeReplayState(
  AllTimeListeningSnapshot snapshot, {
  Future<List<LocalLibraryItem>> Function()? loadLibraryItems,
}) async {
  if (snapshot.isEmpty) return const AllTimeReplayState();

  List<LocalLibraryItem> libraryItems = const [];
  try {
    libraryItems = await (loadLibraryItems ?? _loadLocalLibraryItems)();
  } catch (_) {}

  final byPath = <String, LocalLibraryItem>{};
  final byIdentity = <String, LocalLibraryItem>{};
  for (final item in libraryItems) {
    byPath[item.filePath] = item;
    final idKey = _stableSongIdentity(item.trackName, item.artistName);
    if (idKey.isNotEmpty) {
      byIdentity.putIfAbsent(idKey, () => item);
    }
  }

  // Merge entries that resolve to the same local song (e.g. folder moved).
  final merged = <String, _MutableReplayEntry>{};
  for (final row in snapshot.tracks) {
    final resolved =
        byPath[row.track.key] ??
        byIdentity[_stableSongIdentity(row.track.title, row.track.artist)];
    final mergeKey =
        resolved?.filePath ??
        _stableSongIdentity(
          row.track.title,
          row.track.artist,
        ).ifEmpty(row.track.key);
    final existing = merged[mergeKey];
    if (existing == null) {
      merged[mergeKey] = _MutableReplayEntry(
        trackKey: resolved?.filePath ?? row.track.key,
        title: resolved?.trackName.trim().isNotEmpty == true
            ? resolved!.trackName.trim()
            : row.track.title,
        artist: resolved?.artistName.trim().isNotEmpty == true
            ? resolved!.artistName.trim()
            : row.track.artist,
        album: resolved?.albumName.trim().isNotEmpty == true
            ? resolved!.albumName.trim()
            : row.track.album,
        artwork: resolved?.coverPath ?? row.track.artwork,
        plays: row.plays,
        milliseconds: row.milliseconds,
        lastDay: row.lastDay,
        libraryItem: resolved,
      );
    } else {
      existing.plays += row.plays;
      existing.milliseconds += row.milliseconds;
      if (row.lastDay.compareTo(existing.lastDay) > 0) {
        existing.lastDay = row.lastDay;
      }
      existing.artwork ??= resolved?.coverPath ?? row.track.artwork;
      existing.libraryItem ??= resolved;
    }
  }

  final sorted = merged.values.toList()
    ..sort((a, b) {
      final byPlays = b.plays.compareTo(a.plays);
      if (byPlays != 0) return byPlays;
      final byTime = b.milliseconds.compareTo(a.milliseconds);
      if (byTime != 0) return byTime;
      return b.lastDay.compareTo(a.lastDay);
    });

  final artistPlays = <String, int>{};
  final artistMs = <String, int>{};
  var totalPlays = 0;
  var totalMs = 0;
  final songs = <AllTimeReplaySong>[];

  for (var i = 0; i < sorted.length; i++) {
    final entry = sorted[i];
    totalPlays += entry.plays;
    totalMs += entry.milliseconds;
    songs.add(
      AllTimeReplaySong(
        rank: i + 1,
        trackKey: entry.trackKey,
        title: entry.title,
        artist: entry.artist,
        album: entry.album,
        plays: entry.plays,
        milliseconds: entry.milliseconds,
        lastDay: entry.lastDay,
        artwork: entry.artwork,
        libraryItem: entry.libraryItem,
      ),
    );
    for (final artist in splitArtistTagValues(entry.artist)) {
      final clean = artist.trim();
      if (clean.isEmpty || clean.toLowerCase() == 'unknown artist') continue;
      artistPlays[clean] = (artistPlays[clean] ?? 0) + entry.plays;
      artistMs[clean] = (artistMs[clean] ?? 0) + entry.milliseconds;
    }
  }

  final topArtists = artistPlays.keys.toList()
    ..sort((a, b) {
      final byPlays = (artistPlays[b] ?? 0).compareTo(artistPlays[a] ?? 0);
      if (byPlays != 0) return byPlays;
      return (artistMs[b] ?? 0).compareTo(artistMs[a] ?? 0);
    });

  return AllTimeReplayState(
    songs: songs,
    topArtists: topArtists.isNotEmpty ? topArtists : snapshot.topArtists,
    totalPlays: totalPlays,
    totalMilliseconds: totalMs,
  );
}

Future<List<LocalLibraryItem>> _loadLocalLibraryItems() async {
  final rows = await LibraryDatabase.instance.getPage(limit: 5000, offset: 0);
  return [for (final row in rows) LocalLibraryItem.fromJson(row)];
}

String _stableSongIdentity(String title, String artist) {
  final t = title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final a = artist.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  if (t.isEmpty) return '';
  return '$t|$a';
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}

class _MutableReplayEntry {
  _MutableReplayEntry({
    required this.trackKey,
    required this.title,
    required this.artist,
    required this.album,
    required this.plays,
    required this.milliseconds,
    required this.lastDay,
    this.artwork,
    this.libraryItem,
  });

  final String trackKey;
  final String title;
  final String artist;
  final String album;
  int plays;
  int milliseconds;
  String lastDay;
  String? artwork;
  LocalLibraryItem? libraryItem;
}

/// Live cached provider for All-Time Replay. Subscribes directly to
/// [ListeningStatisticsStore.onChanged] so only the Replay card and detail page
/// refresh when a qualifying play is recorded, never rebuilding the Home page.
final allTimeReplayProvider = FutureProvider<AllTimeReplayState>((ref) async {
  final sub = ListeningStatisticsStore.instance.onChanged.listen((_) {
    ref.invalidateSelf();
  });
  ref.onDispose(sub.cancel);

  await listeningRecorder.flush();
  final snapshot = await ListeningStatisticsStore.instance.loadAllTimeReplay(
    limit: 100,
  );
  return buildAllTimeReplayState(snapshot);
});

/// Minimum time after installing Muses before the All-Time Replay card appears
/// on the Home page (two weeks).
const Duration allTimeReplayUnlockAge = Duration(days: 14);

const String _firstInstallTimePrefKey = 'muses_first_install_time_ms';

/// Returns true once at least [allTimeReplayUnlockAge] (14 days) have elapsed
/// since [firstInstallTime].
bool isAllTimeReplayUnlocked({
  required DateTime firstInstallTime,
  DateTime? now,
}) {
  final current = now ?? DateTime.now();
  return current.difference(firstInstallTime) >= allTimeReplayUnlockAge;
}

/// Resolves whether the All-Time Replay card should be shown on Home.
///
/// Uses Android's `PackageInfo.firstInstallTime` when available and falls back
/// to a persisted first-launch timestamp in [SharedPreferences]. Listening
/// statistics continue recording from day one so the card is populated as soon
/// as two weeks have passed.
final allTimeReplayUnlockedProvider = FutureProvider<bool>((ref) async {
  int? installTimeMs;
  try {
    final state = await PlatformBridge.ensureInstallMarker();
    if (state.firstInstallTimeMs != null && state.firstInstallTimeMs! > 0) {
      installTimeMs = state.firstInstallTimeMs;
    }
  } catch (_) {
    // Non-Android or test environment; fall back to SharedPreferences below.
  }

  final prefs = await SharedPreferences.getInstance();
  if (installTimeMs == null) {
    final stored = prefs.getInt(_firstInstallTimePrefKey);
    if (stored != null && stored > 0) {
      installTimeMs = stored;
    } else {
      installTimeMs = DateTime.now().millisecondsSinceEpoch;
      await prefs.setInt(_firstInstallTimePrefKey, installTimeMs);
    }
  }

  return isAllTimeReplayUnlocked(
    firstInstallTime: DateTime.fromMillisecondsSinceEpoch(installTimeMs),
  );
});
