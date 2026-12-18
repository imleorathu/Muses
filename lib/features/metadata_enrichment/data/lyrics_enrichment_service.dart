import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:muses/constants/app_info.dart';
import 'package:muses/features/metadata_enrichment/data/metadata_cleaner.dart';
import 'package:muses/services/platform_bridge.dart';
import 'package:muses/services/player_lyrics_persistence.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Genuine timestamp fidelity detected from retrieved lyrics (never invented).
enum LyricsFormat { plain, lineSynced, wordSynced }

/// Verified lyrics payload retrieved for a specific recording.
class EnrichedLyricsResult {
  const EnrichedLyricsResult({
    required this.content,
    required this.format,
    required this.providerSource,
    required this.trackId,
    required this.retrievedAtMs,
  });

  final String content;
  final LyricsFormat format;
  final String providerSource;
  final String trackId;
  final int retrievedAtMs;

  bool get isSynced =>
      format == LyricsFormat.lineSynced || format == LyricsFormat.wordSynced;
  bool get isWordSynced => format == LyricsFormat.wordSynced;

  Map<String, Object?> toJson() => {
    'content': content,
    'format': format.name,
    'providerSource': providerSource,
    'trackId': trackId,
    'retrievedAtMs': retrievedAtMs,
  };

  factory EnrichedLyricsResult.fromJson(Map<String, dynamic> map) =>
      EnrichedLyricsResult(
        content: map['content']?.toString() ?? '',
        format:
            LyricsFormat.values.asNameMap()[map['format']] ??
            LyricsFormat.plain,
        providerSource: map['providerSource']?.toString() ?? 'unknown',
        trackId: map['trackId']?.toString() ?? '',
        retrievedAtMs: (map['retrievedAtMs'] as num?)?.toInt() ?? 0,
      );
}

typedef LyricsFetcher =
    Future<String> Function(
      String trackId,
      String trackName,
      String artistName, {
      String filePath,
      int durationMs,
    });

typedef LyricsSaver = Future<void> Function(String source, String lyrics);

/// Online lyrics retrieval integrated into the metadata enrichment pipeline.
///
/// Manifest inspection of Mornye-Extension `registry.json` verified that:
/// - `apple-music` (`v1.5.8`) genuinely declares `lyrics_provider: true`.
/// - `spotify-web`, `ytmusic-spotiflac`, `deezer`, `tidal-web`, `qobuz-web`,
///   `amazon`, `soundcloud`, `jiosaavn`, `beatport`, `bugs-music`,
///   `melon-music`, and `genie-music` do NOT declare `lyrics_provider`.
///
/// Accordingly, this service prioritizes `apple-music` first through Muses's
/// existing `PlatformBridge.getLyricsLRC` pipeline (which falls back to Muses's
/// built-in lyrics sources without duplicating the lyrics engine) and stores
/// verified lyrics via `persistPlayerLyrics`.
class LyricsEnrichmentService {
  LyricsEnrichmentService._();

  static const _cachePrefsKey = 'muses_enriched_lyrics_cache_v1';

  /// Extension IDs in `registry.json` verified to declare `lyrics_provider`.
  static const List<String> verifiedLyricsExtensions = ['apple-music'];

  /// Priority rank for a lyrics provider ID:
  /// 0 = Apple Music extension (`extension:apple-music`),
  /// 1 = Built-in Apple Music (`apple_music` / `apple`),
  /// 2 = Spotify extension / Spotify providers (`spotify`, `spotiflac_lyrics`),
  /// 3 = All other providers (preserving their relative order).
  static int lyricsProviderPriority(String providerId) {
    final lower = providerId.trim().toLowerCase();
    if (lower == 'extension:apple-music' || lower == 'extension:apple_music') {
      return 0;
    }
    if (lower.contains('apple')) return 1;
    if (lower.contains('spotify') || lower.contains('spotiflac')) return 2;
    return 3;
  }

  /// Orders [providers] strictly as:
  /// 1. Apple Music extension & Apple Music,
  /// 2. Spotify,
  /// 3. All other providers in their original relative order.
  static List<String> orderLyricsProviders(Iterable<String> providers) {
    final unique = <String>[];
    final seen = <String>{};
    for (final raw in providers) {
      final id = raw.trim();
      if (id.isEmpty) continue;
      if (seen.add(id.toLowerCase())) {
        unique.add(id);
      }
    }
    final indexed = unique.indexed.toList();
    indexed.sort((a, b) {
      final rankCmp = lyricsProviderPriority(
        a.$2,
      ).compareTo(lyricsProviderPriority(b.$2));
      if (rankCmp != 0) return rankCmp;
      return a.$1.compareTo(b.$1);
    });
    return [for (final item in indexed) item.$2];
  }

  /// Human-readable label for a lyrics provider source.
  static String displayProviderName(String providerId) {
    final lower = providerId.trim().toLowerCase();
    if (lower.contains('apple')) return 'Apple Music';
    if (lower.contains('spotify') || lower.contains('spotiflac')) {
      return 'Spotify';
    }
    if (lower.contains('lrclib')) return 'LRCLIB';
    if (lower.contains('lrcred')) return 'LRCRED';
    if (lower.contains('lyricsplus')) return 'LyricsPlus';
    if (lower.contains('musixmatch')) return 'Musixmatch';
    if (lower.contains('netease')) return 'NetEase';
    if (lower.contains('muses_lyrics')) return 'Muses';
    return providerId.replaceFirst(RegExp(r'^extension:'), '').trim();
  }

  static final _lineTimestamp = RegExp(r'\[\d{1,2}:\d{2}(?:[.,]\d{1,3})?\]');
  static final _wordTimestamp = RegExp(r'<\d{1,2}:\d{2}(?:[.,]\d{1,3})?>');

  /// Detects genuine lyrics format without inventing timestamps.
  static LyricsFormat detectFormat(String rawLyrics) {
    if (_wordTimestamp.hasMatch(rawLyrics)) return LyricsFormat.wordSynced;
    if (_lineTimestamp.hasMatch(rawLyrics)) return LyricsFormat.lineSynced;
    return LyricsFormat.plain;
  }

  /// Fetches lyrics for a verified recording using strict provider priority:
  /// 1. Apple Music extension & built-in Apple Music,
  /// 2. Spotify,
  /// 3. All other enabled providers,
  /// 4. Direct verified LRCLIB fallback.
  static Future<EnrichedLyricsResult?> fetchLyrics({
    required String trackId,
    required String title,
    required String artist,
    String? album,
    String filePath = '',
    int durationMs = 0,
    String? preferredProvider,
    LyricsFetcher? fetcher,
    Future<List<String>> Function()? enabledProvidersLoader,
    Future<Map<String, dynamic>> Function(
      String provider, {
      required String trackName,
      required String artistName,
      String spotifyId,
      int durationMs,
    })?
    providerFetcher,
    Future<({String content, String provider})?> Function({
      required String title,
      required String artist,
      String? album,
      int durationMs,
    })?
    directFallback,
  }) async {
    final cleanTitle = MetadataCleaner.clean(title);
    final cleanArtist = MetadataCleaner.clean(artist);
    final cleanAlbum = album != null ? MetadataCleaner.clean(album) : null;
    if (cleanTitle.isEmpty || cleanArtist.isEmpty) return null;

    final cacheKey = _cacheKey(trackId, cleanTitle, cleanArtist);
    final cached = await _readCache(cacheKey);
    if (cached != null && cached.content.trim().isNotEmpty) {
      return cached;
    }

    String trimmed = '';
    String provider = 'apple-music';

    if (fetcher != null) {
      try {
        final raw = await fetcher(
          trackId,
          cleanTitle,
          cleanArtist,
          filePath: filePath,
          durationMs: durationMs,
        );
        trimmed = raw.trim();
        if (preferredProvider != null &&
            verifiedLyricsExtensions.contains(preferredProvider)) {
          provider = preferredProvider;
        } else {
          provider = 'apple-music / built-in';
        }
      } catch (_) {
        trimmed = '';
      }
    } else {
      // Strictly query enabled lyrics providers in order:
      // Apple Music extension -> Apple Music -> Spotify -> all other providers.
      List<String> enabled = const [];
      try {
        enabled =
            await (enabledProvidersLoader ??
                PlatformBridge.getEnabledLyricsProviders)();
      } catch (_) {
        enabled = const [];
      }

      final ordered = orderLyricsProviders(<String>[
        'extension:apple-music',
        'apple_music',
        'extension:spotify-web',
        'spotiflac_lyrics',
        ...enabled,
      ]);

      final queryProvider =
          providerFetcher ?? PlatformBridge.getLyricsFromProvider;
      for (final providerId in ordered) {
        try {
          final map = await queryProvider(
            providerId,
            trackName: cleanTitle,
            artistName: cleanArtist,
            spotifyId: trackId,
            durationMs: durationMs,
          );
          final lrc = (map['lyrics'] ?? map['lrc'] ?? '').toString().trim();
          if (lrc.isNotEmpty) {
            trimmed = lrc;
            final reported = (map['source'] ?? map['provider'] ?? '')
                .toString()
                .trim();
            provider = reported.isNotEmpty ? reported : providerId;
            break;
          }
        } catch (_) {
          // Provider had no lyrics or is not installed; continue to next.
        }
      }

      // Secondary native fallback if per-provider calls were unavailable.
      if (trimmed.isEmpty && providerFetcher == null) {
        try {
          final map = await PlatformBridge.getLyricsLRCWithSource(
            trackId,
            cleanTitle,
            cleanArtist,
            filePath: filePath,
            durationMs: durationMs,
          );
          final lrc = (map['lyrics'] ?? map['lrc'] ?? '').toString().trim();
          if (lrc.isNotEmpty) {
            trimmed = lrc;
            final reported = (map['source'] ?? map['provider'] ?? '')
                .toString()
                .trim();
            provider = reported.isNotEmpty ? reported : 'apple-music';
          }
        } catch (_) {
          trimmed = '';
        }
      }
    }

    // If native/extension lyrics providers returned nothing (e.g. backend not
    // initialized), fall back to verified direct LRCLIB lookup unless a custom
    // test fetcher was explicitly injected without directFallback.
    if (trimmed.isEmpty && (fetcher == null || directFallback != null)) {
      try {
        final fallback = directFallback ?? _fetchDirectLrclib;
        final direct = await fallback(
          title: cleanTitle,
          artist: cleanArtist,
          album: cleanAlbum,
          durationMs: durationMs,
        );
        if (direct != null && direct.content.trim().isNotEmpty) {
          trimmed = direct.content.trim();
          provider = direct.provider;
        }
      } catch (_) {}
    }

    if (trimmed.isEmpty) return null;

    final result = EnrichedLyricsResult(
      content: trimmed,
      format: detectFormat(trimmed),
      providerSource: provider,
      trackId: trackId,
      retrievedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _writeCache(cacheKey, result);
    return result;
  }

  static Future<({String content, String provider})?> _fetchDirectLrclib({
    required String title,
    required String artist,
    String? album,
    int durationMs = 0,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      // 1. Exact recording match via /api/get
      final getParams = <String, String>{
        'track_name': title,
        'artist_name': artist,
        if (album != null && album.isNotEmpty) 'album_name': album,
        if (durationMs > 0) 'duration': (durationMs / 1000).round().toString(),
      };
      final exact = await _getJson(
        client,
        Uri.https('lrclib.net', '/api/get', getParams),
      );
      if (exact is Map<String, dynamic>) {
        final picked = _extractVerifiedLrclibLyrics(
          exact,
          expectedTitle: title,
          expectedArtist: artist,
          durationMs: durationMs,
        );
        if (picked != null) return (content: picked, provider: 'lrclib');
      }

      // 2. Fallback search via /api/search with strict title/artist/duration check
      final searchParams = <String, String>{
        'track_name': title,
        'artist_name': artist,
      };
      final searched = await _getJson(
        client,
        Uri.https('lrclib.net', '/api/search', searchParams),
      );
      if (searched is List) {
        String? bestPlain;
        for (final entry in searched.whereType<Map<String, dynamic>>()) {
          final picked = _extractVerifiedLrclibLyrics(
            entry,
            expectedTitle: title,
            expectedArtist: artist,
            durationMs: durationMs,
          );
          if (picked == null) continue;
          if (detectFormat(picked) != LyricsFormat.plain) {
            return (content: picked, provider: 'lrclib');
          }
          bestPlain ??= picked;
        }
        if (bestPlain != null) return (content: bestPlain, provider: 'lrclib');
      }
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static String? _extractVerifiedLrclibLyrics(
    Map<String, dynamic> row, {
    required String expectedTitle,
    required String expectedArtist,
    required int durationMs,
  }) {
    if (row['instrumental'] == true) return null;
    final rowTitle = (row['trackName'] ?? row['name'] ?? '').toString().trim();
    final rowArtist = (row['artistName'] ?? '').toString().trim();
    if (!_titlesCompatible(expectedTitle, rowTitle)) return null;
    if (!_artistsCompatible(expectedArtist, rowArtist)) return null;

    final rowDurationSec = (row['duration'] as num?)?.toDouble();
    if (durationMs > 0 && rowDurationSec != null && rowDurationSec > 0) {
      final diffMs = (durationMs - (rowDurationSec * 1000).round()).abs();
      if (diffMs > 12000) return null;
    }

    final synced = (row['syncedLyrics'] ?? '').toString().trim();
    if (synced.isNotEmpty) return synced;
    final plain = (row['plainLyrics'] ?? '').toString().trim();
    if (plain.isNotEmpty) return plain;
    return null;
  }

  static bool _titlesCompatible(String a, String b) {
    final na = _norm(a);
    final nb = _norm(b);
    if (na.isEmpty || nb.isEmpty) return false;
    return na == nb || na.contains(nb) || nb.contains(na);
  }

  static bool _artistsCompatible(String a, String b) {
    final na = _norm(a);
    final nb = _norm(b);
    if (na.isEmpty || nb.isEmpty) return false;
    if (na == nb || na.contains(nb) || nb.contains(na)) return true;
    final primaryA = na.split(RegExp(r'\s+')).first;
    return primaryA.length >= 3 && nb.contains(primaryA);
  }

  static String _norm(String raw) => MetadataCleaner.clean(raw)
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static Future<dynamic> _getJson(HttpClient client, Uri uri) async {
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 6));
      request.headers.set('User-Agent', 'Muses/${AppInfo.version} (Android)');
      request.headers.set('Accept', 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode != 200) {
        await response.drain<void>();
        return null;
      }
      final body = await response.transform(utf8.decoder).join();
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }

  /// Stores retrieved lyrics into Muses's existing lyrics persistence layer.
  static Future<bool> saveLyrics({
    required String filePath,
    required EnrichedLyricsResult lyrics,
    LyricsSaver? saver,
  }) async {
    if (filePath.trim().isEmpty || lyrics.content.trim().isEmpty) return false;
    try {
      final save = saver ?? persistPlayerLyrics;
      await save(filePath, lyrics.content);
      return true;
    } catch (_) {
      return false;
    }
  }

  static String _cacheKey(String trackId, String title, String artist) =>
      '${trackId.trim()}|${title.toLowerCase()}|${artist.toLowerCase()}';

  static Future<EnrichedLyricsResult?> _readCache(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cachePrefsKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final entry = decoded[key];
      if (entry is Map<String, dynamic>) {
        return EnrichedLyricsResult.fromJson(entry);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeCache(
    String key,
    EnrichedLyricsResult result,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cachePrefsKey);
      final map = raw != null && raw.isNotEmpty
          ? Map<String, dynamic>.from(jsonDecode(raw) as Map)
          : <String, dynamic>{};
      map[key] = result.toJson();
      if (map.length > 200) {
        map.remove(map.keys.first);
      }
      await prefs.setString(_cachePrefsKey, jsonEncode(map));
    } catch (_) {}
  }

  @visibleForTesting
  static Future<void> clearCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cachePrefsKey);
    } catch (_) {}
  }
}
