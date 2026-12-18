import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:muses/constants/app_info.dart';
import 'package:muses/features/song_share/data/song_share_metadata_service.dart';

/// Direct HTTPS public catalog search adapters (Apple Music / iTunes Search,
/// Deezer Public Catalog, MusicBrainz) that work even when the native JS
/// extension runtime is not yet initialized.
class DirectCatalogSearch {
  DirectCatalogSearch._();

  static const appleMusicId = 'apple-music-direct';
  static const deezerId = 'deezer-direct';
  static const musicBrainzId = 'musicbrainz-direct';

  static const List<String> fallbackProviderIds = [
    appleMusicId,
    deezerId,
    musicBrainzId,
  ];

  static bool isDirectProvider(String providerId) =>
      providerId == appleMusicId ||
      providerId == deezerId ||
      providerId == musicBrainzId;

  static Future<List<Map<String, dynamic>>> search(
    String providerId,
    String query, {
    int limit = 8,
    http.Client? client,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final httpClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      return switch (providerId) {
        appleMusicId => await _searchAppleMusic(trimmed, limit, httpClient),
        deezerId => await _searchDeezer(trimmed, limit, httpClient),
        musicBrainzId => await _searchMusicBrainz(trimmed, limit, httpClient),
        _ => const [],
      };
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  /// Queries Apple's official iTunes / Apple Music public catalog API.
  static Future<List<Map<String, dynamic>>> _searchAppleMusic(
    String query,
    int limit,
    http.Client client,
  ) async {
    final uri = Uri.https('itunes.apple.com', '/search', {
      'term': query,
      'media': 'music',
      'entity': 'song',
      'limit': limit.clamp(1, 15).toString(),
    });
    final resp = await client
        .get(uri, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode} from Apple Music catalog');
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map<String, dynamic>) return const [];
    final results = decoded['results'];
    if (results is! List) return const [];

    final tracks = <Map<String, dynamic>>[];
    for (final item in results.whereType<Map<String, dynamic>>()) {
      final name = item['trackName']?.toString().trim() ?? '';
      final artist = item['artistName']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      final rawArt = item['artworkUrl100']?.toString() ?? '';
      final hiResArt = rawArt.isNotEmpty
          ? rawArt.replaceFirst(RegExp(r'\d+x\d+bb\.'), '1000x1000bb.')
          : null;
      final releaseDate = item['releaseDate']?.toString() ?? '';
      final isoDate = releaseDate.length >= 10
          ? releaseDate.substring(0, 10)
          : releaseDate;
      tracks.add(<String, dynamic>{
        'name': name,
        'artists': artist,
        'album_name': item['collectionName']?.toString().trim(),
        'album_artist': item['artistName']?.toString().trim(),
        'genre': item['primaryGenreName']?.toString().trim(),
        'release_date': isoDate,
        'track_number': item['trackNumber'],
        'disc_number': item['discNumber'],
        'duration_ms': item['trackTimeMillis'],
        'images': hiResArt,
      });
    }
    return tracks;
  }

  /// Queries Deezer's public catalog and resolves official ISRCs for top hits.
  static Future<List<Map<String, dynamic>>> _searchDeezer(
    String query,
    int limit,
    http.Client client,
  ) async {
    final uri = Uri.https('api.deezer.com', '/search/track', {
      'q': query,
      'limit': limit.clamp(1, 8).toString(),
    });
    final resp = await client
        .get(uri, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode} from Deezer catalog');
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map<String, dynamic>) return const [];
    final data = decoded['data'];
    if (data is! List) return const [];

    final tracks = <Map<String, dynamic>>[];
    var detailFetches = 0;
    for (final item in data.whereType<Map<String, dynamic>>()) {
      final name = item['title']?.toString().trim() ?? '';
      final artist =
          (item['artist'] as Map<String, dynamic>?)?['name']
              ?.toString()
              .trim() ??
          '';
      if (name.isEmpty) continue;
      final albumMap = item['album'] as Map<String, dynamic>?;
      final albumName = albumMap?['title']?.toString().trim();
      final cover =
          albumMap?['cover_xl']?.toString() ??
          albumMap?['cover_big']?.toString();
      String? isrc;
      String? releaseDate;
      int? trackNumber;
      int? discNumber;
      final trackId = item['id'];
      if (trackId != null && detailFetches < 3) {
        detailFetches++;
        try {
          final detailResp = await client
              .get(
                Uri.https('api.deezer.com', '/track/$trackId'),
                headers: const {'Accept': 'application/json'},
              )
              .timeout(const Duration(seconds: 6));
          if (detailResp.statusCode == 200) {
            final detail = jsonDecode(detailResp.body);
            if (detail is Map<String, dynamic>) {
              isrc = normalizeAndValidateIsrc(detail['isrc']?.toString());
              releaseDate = detail['release_date']?.toString();
              trackNumber = (detail['track_position'] as num?)?.toInt();
              discNumber = (detail['disk_number'] as num?)?.toInt();
            }
          }
        } catch (_) {}
      }
      tracks.add(<String, dynamic>{
        'name': name,
        'artists': artist,
        'album_name': albumName,
        'release_date': releaseDate,
        'track_number': trackNumber,
        'disc_number': discNumber,
        'isrc': isrc,
        'duration_ms': ((item['duration'] as num?)?.toInt() ?? 0) * 1000,
        'images': cover,
      });
    }
    return tracks;
  }

  /// Queries MusicBrainz public recording search API.
  static Future<List<Map<String, dynamic>>> _searchMusicBrainz(
    String query,
    int limit,
    http.Client client,
  ) async {
    final uri = Uri.https('musicbrainz.org', '/ws/2/recording/', {
      'query': query,
      'fmt': 'json',
      'limit': limit.clamp(1, 8).toString(),
    });
    final resp = await client
        .get(
          uri,
          headers: const {
            'User-Agent':
                'MusesAndroid/${AppInfo.version} (https://github.com/imleorathu/Muses)',
            'Accept': 'application/json',
          },
        )
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode} from MusicBrainz');
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map<String, dynamic>) return const [];
    final recordings = decoded['recordings'];
    if (recordings is! List) return const [];

    final tracks = <Map<String, dynamic>>[];
    for (final rec in recordings.whereType<Map<String, dynamic>>()) {
      final name = rec['title']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      final credits = rec['artist-credit'];
      final artist = credits is List
          ? credits
                .whereType<Map<String, dynamic>>()
                .map((c) => c['name']?.toString().trim() ?? '')
                .where((n) => n.isNotEmpty)
                .join(', ')
          : '';
      final releases = rec['releases'];
      String? album;
      String? date;
      if (releases is List && releases.isNotEmpty) {
        final first = releases.first;
        if (first is Map<String, dynamic>) {
          album = first['title']?.toString().trim();
          date = first['date']?.toString().trim();
        }
      }
      final isrcs = rec['isrcs'];
      final isrc = isrcs is List && isrcs.isNotEmpty
          ? normalizeAndValidateIsrc(isrcs.first?.toString())
          : null;
      tracks.add(<String, dynamic>{
        'name': name,
        'artists': artist,
        'album_name': album,
        'release_date': date,
        'isrc': isrc,
        'duration_ms': (rec['length'] as num?)?.toInt(),
      });
    }
    return tracks;
  }
}
