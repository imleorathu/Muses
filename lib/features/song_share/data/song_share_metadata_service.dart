import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:muses/constants/app_info.dart';
import 'package:muses/features/song_share/data/social_story_share_channel.dart';
import 'package:muses/services/platform_bridge.dart';

/// Recording version classification used to prevent confusing an original
/// studio recording with live, remix, cover, remastered, or instrumental cuts.
enum RecordingVersionKind {
  original,
  live,
  remix,
  cover,
  remastered,
  instrumental,
  acoustic,
  demo,
}

/// Verification provenance of an ISRC.
enum IsrcVerificationStatus {
  /// Valid ISO 3901 ISRC read directly from the audio file's embedded metadata.
  verifiedFromFile,

  /// Valid ISO 3901 ISRC verified via online music metadata search.
  verifiedFromLookup,

  /// Lookup returned multiple or conflicting candidates; user must confirm.
  needsConfirmation,

  /// No valid ISRC found in metadata or online search.
  unavailable,
}

/// Complete extracted metadata tags for a song being shared.
class SongMetadataDetails {
  const SongMetadataDetails({
    required this.title,
    this.artist = '',
    this.album,
    this.albumArtist,
    this.isrc,
    this.trackNumber,
    this.discNumber,
    this.releaseYear,
    this.durationMs,
    this.genre,
    this.composer,
    this.publisher,
    this.recordLabel,
    this.copyright,
    this.musicBrainzRecordingId,
    this.musicBrainzReleaseId,
    this.otherIdentifiers = const {},
    this.versionKind = RecordingVersionKind.original,
    this.isrcStatus = IsrcVerificationStatus.unavailable,
    this.isrcSource,
  });

  final String title;
  final String artist;
  final String? album;
  final String? albumArtist;
  final String? isrc;
  final String? trackNumber;
  final String? discNumber;
  final String? releaseYear;
  final int? durationMs;
  final String? genre;
  final String? composer;
  final String? publisher;
  final String? recordLabel;
  final String? copyright;
  final String? musicBrainzRecordingId;
  final String? musicBrainzReleaseId;
  final Map<String, String> otherIdentifiers;
  final RecordingVersionKind versionKind;
  final IsrcVerificationStatus isrcStatus;

  /// Provenance label such as `File tags`, `MusicBrainz`, or `Deezer`.
  final String? isrcSource;

  bool get hasVerifiedIsrc =>
      isrc != null &&
      (isrcStatus == IsrcVerificationStatus.verifiedFromFile ||
          isrcStatus == IsrcVerificationStatus.verifiedFromLookup);

  /// Exact Instagram Music Library search query when ISRC is verified.
  String? get instagramIsrcQuery => hasVerifiedIsrc ? 'ISRC:$isrc' : null;

  /// Fallback search text when Instagram does not index the ISRC.
  String get alternativeSearchQuery {
    final by = artist.trim();
    final name = title.trim();
    if (by.isEmpty) return name;
    if (name.isEmpty) return by;
    return '$by $name';
  }

  SongMetadataDetails copyWith({
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    String? isrc,
    String? trackNumber,
    String? discNumber,
    String? releaseYear,
    int? durationMs,
    String? genre,
    String? composer,
    String? publisher,
    String? recordLabel,
    String? copyright,
    String? musicBrainzRecordingId,
    String? musicBrainzReleaseId,
    Map<String, String>? otherIdentifiers,
    RecordingVersionKind? versionKind,
    IsrcVerificationStatus? isrcStatus,
    String? isrcSource,
  }) => SongMetadataDetails(
    title: title ?? this.title,
    artist: artist ?? this.artist,
    album: album ?? this.album,
    albumArtist: albumArtist ?? this.albumArtist,
    isrc: isrc ?? this.isrc,
    trackNumber: trackNumber ?? this.trackNumber,
    discNumber: discNumber ?? this.discNumber,
    releaseYear: releaseYear ?? this.releaseYear,
    durationMs: durationMs ?? this.durationMs,
    genre: genre ?? this.genre,
    composer: composer ?? this.composer,
    publisher: publisher ?? this.publisher,
    recordLabel: recordLabel ?? this.recordLabel,
    copyright: copyright ?? this.copyright,
    musicBrainzRecordingId:
        musicBrainzRecordingId ?? this.musicBrainzRecordingId,
    musicBrainzReleaseId: musicBrainzReleaseId ?? this.musicBrainzReleaseId,
    otherIdentifiers: otherIdentifiers ?? this.otherIdentifiers,
    versionKind: versionKind ?? this.versionKind,
    isrcStatus: isrcStatus ?? this.isrcStatus,
    isrcSource: isrcSource ?? this.isrcSource,
  );
}

/// Candidate returned by the online ISRC metadata search engine.
class IsrcMatchCandidate {
  const IsrcMatchCandidate({
    required this.isrc,
    required this.title,
    required this.artist,
    this.album,
    this.releaseYear,
    this.durationMs,
    this.musicBrainzRecordingId,
    this.source = 'MusicBrainz',
    required this.versionKind,
    required this.score,
  });

  final String isrc;
  final String title;
  final String artist;
  final String? album;
  final String? releaseYear;
  final int? durationMs;
  final String? musicBrainzRecordingId;
  final String source;
  final RecordingVersionKind versionKind;
  final int score;
}

/// Result of an online ISRC metadata search.
class IsrcLookupResult {
  const IsrcLookupResult({
    required this.status,
    this.verifiedMatch,
    this.candidates = const [],
  });

  final IsrcVerificationStatus status;
  final IsrcMatchCandidate? verifiedMatch;
  final List<IsrcMatchCandidate> candidates;
}

/// Removes download-website references, URLs, bare domains, bitrate tags, and
/// video-rip suffixes from metadata fields before online ISRC search, while
/// preserving recording version markers (Live, Remix, Remastered, etc.).
String sanitizeMetadataForSearch(String? raw) {
  if (raw == null) return '';
  var text = raw.trim();
  if (text.isEmpty) return '';

  // 1. Remove full URLs and www.* links.
  text = text.replaceAll(RegExp(r'https?://\S+', caseSensitive: false), ' ');
  text = text.replaceAll(
    RegExp(r'\bwww\.[^\s\]\)\},]+', caseSensitive: false),
    ' ',
  );

  // 2. Remove bracketed/parenthesized website tags, download-site credits,
  //    bitrate/codec badges, and YouTube rip labels (keeping version words).
  text = text.replaceAll(
    RegExp(
      r'[\[\(\{][^\]\)\}]*('
      r'\b[a-z0-9-]+\.(?:com|net|org|in|io|cc|co|me|fm|info|biz|tv|to|se|pw|xyz|dev|app|club|pro|site|online|pk|ws|li|gg|uk|de|fr|ru|jp|kr)\b'
      r'|pagalworld|pagalfree|masstamilan|songspk|djpunjab|downloadming|mp3juice'
      r'|mr-?jatt|pendujatt|naasongs|starmusiq|tamilanda|isaimini|kuttyweb'
      r'|sensongs|wapking|djmaza|mymp3song|y2mate|ytmp3|savemp3|mp3skull'
      r'|free\s*download|mp3\s*download|full\s*song'
      r'|(?:128|192|256|320)\s*kbps|\b(?:hd|hq|4k|uhd|flac|mp3|m4a|24\s*bit)\b'
      r'|official\s*(?:music\s*)?video|official\s*audio|official\s*lyric\s*video|lyric\s*video|audio\s*only'
      r')[^\]\)\}]*[\]\)\}]',
      caseSensitive: false,
    ),
    ' ',
  );

  // 3. Remove bare domain names anywhere in the string.
  text = text.replaceAll(
    RegExp(
      r'\b[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.(?:com|net|org|in|io|cc|co|me|fm|info|biz|tv|to|se|pw|xyz|dev|app|club|pro|site|online|pk|ws|gg|uk|de|fr|ru)(?:/\S*)?\b',
      caseSensitive: false,
    ),
    ' ',
  );

  // 4. Remove bare known download-site names or trailing rip labels.
  text = text.replaceAll(
    RegExp(
      r'\b(?:pagalworld|pagalfree|masstamilan|songspk|djpunjab|downloadming|mp3juice'
      r'|mr-?jatt|pendujatt|naasongs|starmusiq|tamilanda|isaimini|kuttyweb'
      r'|sensongs|wapking|djmaza|mymp3song|y2mate|ytmp3|savemp3|mp3skull'
      r'|(?:128|192|256|320)\s*kbps|free\s*download|mp3\s*download)\b',
      caseSensitive: false,
    ),
    ' ',
  );

  // 5. Collapse whitespace and strip dangling separator punctuation.
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  text = text.replaceAll(RegExp(r'^[\s\-_|•·:]+|[\s\-_|•·:]+$'), '').trim();
  text = text.replaceAll(RegExp(r'[\(\[\{]\s*[\)\]\}]'), ' ');
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  text = text.replaceAll(RegExp(r'^[\s\-_|•·:]+|[\s\-_|•·:]+$'), '').trim();
  return text;
}

/// Validates and normalizes an ISO 3901 ISRC (12 chars: CC-XXX-YY-NNNNN).
/// Returns null if invalid; never fabricates an ISRC.
String? normalizeAndValidateIsrc(String? raw) {
  if (raw == null) return null;
  final cleaned = raw
      .trim()
      .toUpperCase()
      .replaceFirst(RegExp(r'^ISRC\s*:\s*'), '')
      .replaceAll(RegExp(r'[\s\-_]'), '');
  final valid = RegExp(r'^[A-Z]{2}[A-Z0-9]{3}\d{2}\d{5}$');
  if (!valid.hasMatch(cleaned)) return null;
  return cleaned;
}

/// Detects recording version markers from title/album/comment metadata so
/// original studio tracks are never matched to live, remix, cover, remaster,
/// or instrumental recordings.
RecordingVersionKind detectRecordingVersion(
  String title, {
  String? album,
  String? disambiguation,
}) {
  final combined = [title, ?album, ?disambiguation].join(' ').toLowerCase();

  if (RegExp(
    r'\b(remix|rework|vip mix|club mix|dub mix)\b',
  ).hasMatch(combined)) {
    return RecordingVersionKind.remix;
  }
  if (RegExp(
    r'\b(live|in concert|unplugged|live at|live from|live in)\b',
  ).hasMatch(combined)) {
    return RecordingVersionKind.live;
  }
  if (RegExp(r'\b(instrumental|karaoke|backing track)\b').hasMatch(combined)) {
    return RecordingVersionKind.instrumental;
  }
  if (RegExp(r'\b(remaster|remastered)\b').hasMatch(combined)) {
    return RecordingVersionKind.remastered;
  }
  if (RegExp(
    r'\b(cover|tribute to|originally performed by)\b',
  ).hasMatch(combined)) {
    return RecordingVersionKind.cover;
  }
  if (RegExp(r'\b(acoustic)\b').hasMatch(combined)) {
    return RecordingVersionKind.acoustic;
  }
  if (RegExp(r'\b(demo)\b').hasMatch(combined)) {
    return RecordingVersionKind.demo;
  }
  return RecordingVersionKind.original;
}

typedef MetadataReader = Future<Map<String, dynamic>> Function(String filePath);

/// Extracts complete audio tags asynchronously, caches verified ISRC results,
/// and searches online music metadata catalogs (MusicBrainz + Deezer) using
/// all extracted song metadata when an embedded ISRC is missing.
class SongShareMetadataService {
  SongShareMetadataService._();

  static final Map<String, SongMetadataDetails> _cache = {};
  static const _maxCacheEntries = 128;
  static const _userAgent =
      'MusesAndroid/${AppInfo.version} (https://github.com/imleorathu/Muses)';

  @visibleForTesting
  static void clearCache() => _cache.clear();

  static String _cacheKey(SongShareData data) {
    final file = data.songFile?.trim();
    if (file != null && file.isNotEmpty) return 'file:$file';
    return 'meta:${data.title.trim().toLowerCase()}|${data.artist.trim().toLowerCase()}';
  }

  /// Reads all available tags from [data.songFile] (ID3, FLAC/Vorbis, MP4/M4A,
  /// Opus, SAF URIs) and merges them with [data]. Cached for fast re-opens.
  static Future<SongMetadataDetails> extract(
    SongShareData data, {
    MetadataReader? reader,
  }) async {
    final key = _cacheKey(data);
    final cached = _cache[key];
    if (cached != null) return cached;

    Map<String, dynamic> raw = const {};
    final filePath = data.songFile?.trim();
    if (filePath != null &&
        filePath.isNotEmpty &&
        !filePath.startsWith('http://') &&
        !filePath.startsWith('https://')) {
      try {
        final read = reader ?? PlatformBridge.readFileMetadata;
        raw = await read(filePath);
      } catch (_) {
        raw = const {};
      }
    }

    final details = parseMetadataMap(raw, fallback: data);
    _putCache(key, details);
    return details;
  }

  /// Stores a user-confirmed or lookup-verified metadata entry in cache.
  static void remember(SongShareData data, SongMetadataDetails details) {
    _putCache(_cacheKey(data), details);
  }

  static void _putCache(String key, SongMetadataDetails details) {
    if (_cache.length >= _maxCacheEntries && !_cache.containsKey(key)) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = details;
  }

  /// Normalizes ID3, FLAC/Vorbis, MP4/M4A, and Rust tag keys into a single
  /// [SongMetadataDetails] record without inventing missing values.
  static SongMetadataDetails parseMetadataMap(
    Map<String, dynamic> raw, {
    required SongShareData fallback,
  }) {
    final lower = <String, String>{};
    void ingest(Map<String, dynamic> map) {
      for (final entry in map.entries) {
        final value = entry.value;
        if (value is Map<String, dynamic>) {
          ingest(value);
          continue;
        }
        final text = value?.toString().trim() ?? '';
        if (text.isEmpty) continue;
        lower.putIfAbsent(entry.key.trim().toLowerCase(), () => text);
      }
    }

    ingest(raw);

    String? pick(List<String> keys) {
      for (final k in keys) {
        final v = lower[k];
        if (v != null && v.isNotEmpty) return v;
      }
      return null;
    }

    final title =
        pick(['title', 'track_name', 'tit2', '\u00a9nam']) ?? fallback.title;
    final artist =
        pick(['artist', 'artist_name', 'tpe1', '\u00a9art']) ?? fallback.artist;
    final album =
        pick(['album', 'album_name', 'talb', '\u00a9alb']) ?? fallback.album;
    final albumArtist = pick(['album_artist', 'albumartist', 'tpe2', 'aart']);
    final rawIsrc =
        pick(['isrc', 'tsrc', '----:com.apple.itunes:isrc', 'txxx:isrc']) ??
        fallback.isrc;
    final verifiedIsrc = normalizeAndValidateIsrc(rawIsrc);

    final trackNumber = pick([
      'track_number',
      'tracknumber',
      'track',
      'trck',
      'trkn',
    ]);
    final discNumber = pick([
      'disc_number',
      'discnumber',
      'disc',
      'tpos',
      'disk',
    ]);
    final rawDate =
        pick([
          'date',
          'year',
          'release_date',
          'releaseyear',
          'tdrc',
          'tyer',
          '\u00a9day',
        ]) ??
        fallback.releaseYear;
    final releaseYear = rawDate == null
        ? null
        : RegExp(r'\b(19|20)\d{2}\b').firstMatch(rawDate)?.group(0);

    final durationMs = _parseDurationMs(
      pick(['duration_ms', 'durationms', 'duration', 'length_ms', 'tlen']),
    );
    final genre = pick(['genre', 'tcon', '\u00a9gen']);
    final composer = pick(['composer', 'tcom', '\u00a9wrt']);
    final publisher = pick(['publisher', 'tpub']);
    final recordLabel = pick([
      'label',
      'record_label',
      'organization',
      'publisher',
      'tpub',
    ]);
    final copyright = pick(['copyright', 'tcop', 'cprt']);

    final mbRecordingId = pick([
      'musicbrainz_recordingid',
      'musicbrainz_trackid',
      'musicbrainz recording id',
      'musicbrainz track id',
      'ufid:http://musicbrainz.org',
      '----:com.apple.itunes:musicbrainz track id',
    ]);
    final mbReleaseId = pick([
      'musicbrainz_albumid',
      'musicbrainz_releaseid',
      'musicbrainz album id',
      'musicbrainz release id',
      'txxx:musicbrainz album id',
      '----:com.apple.itunes:musicbrainz album id',
    ]);

    final otherIds = <String, String>{};
    for (final idKey in const [
      ('acoustid_id', 'AcoustID'),
      ('barcode', 'Barcode'),
      ('upc', 'UPC'),
      ('ean', 'EAN'),
      ('catalognumber', 'Catalog'),
      ('catalog_number', 'Catalog'),
      ('spotify_id', 'Spotify ID'),
      ('musicbrainz_artistid', 'MB Artist ID'),
      ('musicbrainz_releasegroupid', 'MB Release Group'),
    ]) {
      final value = lower[idKey.$1];
      if (value != null && value.isNotEmpty) {
        otherIds[idKey.$2] = value;
      }
    }

    final versionKind = detectRecordingVersion(title, album: album);
    return SongMetadataDetails(
      title: title,
      artist: artist,
      album: album,
      albumArtist: albumArtist,
      isrc: verifiedIsrc,
      trackNumber: trackNumber,
      discNumber: discNumber,
      releaseYear: releaseYear,
      durationMs: durationMs,
      genre: genre,
      composer: composer,
      publisher: publisher,
      recordLabel: recordLabel,
      copyright: copyright,
      musicBrainzRecordingId: mbRecordingId,
      musicBrainzReleaseId: mbReleaseId,
      otherIdentifiers: otherIds,
      versionKind: versionKind,
      isrcStatus: verifiedIsrc != null
          ? IsrcVerificationStatus.verifiedFromFile
          : IsrcVerificationStatus.unavailable,
      isrcSource: verifiedIsrc != null ? 'File tags' : null,
    );
  }

  /// Multi-source online ISRC search engine using all available music metadata
  /// (MusicBrainz recording ID -> parallel MusicBrainz + Deezer catalog search).
  /// Sanitizes download-website references from title/artist/album before
  /// querying. Sends only text metadata, never audio files.
  static Future<IsrcLookupResult> searchIsrcOnline(
    SongMetadataDetails details, {
    http.Client? client,
  }) async {
    var cleanTitle = sanitizeMetadataForSearch(details.title);
    var cleanArtist = sanitizeMetadataForSearch(
      details.artist.isNotEmpty ? details.artist : details.albumArtist,
    );
    final cleanAlbum = sanitizeMetadataForSearch(details.album);

    if (cleanArtist.isEmpty && cleanTitle.contains(' - ')) {
      final parts = cleanTitle.split(' - ');
      if (parts.length == 2 &&
          parts[0].trim().isNotEmpty &&
          parts[1].trim().isNotEmpty) {
        cleanArtist = parts[0].trim();
        cleanTitle = parts[1].trim();
      }
    }

    final cleanDetails = details.copyWith(
      title: cleanTitle.isNotEmpty ? cleanTitle : details.title,
      artist: cleanArtist,
      album: cleanAlbum.isNotEmpty ? cleanAlbum : null,
      versionKind: detectRecordingVersion(
        cleanTitle.isNotEmpty ? cleanTitle : details.title,
        album: cleanAlbum.isNotEmpty ? cleanAlbum : details.album,
      ),
    );

    if (cleanDetails.title.trim().isEmpty &&
        (cleanDetails.musicBrainzRecordingId ?? '').isEmpty) {
      return const IsrcLookupResult(status: IsrcVerificationStatus.unavailable);
    }

    final httpClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      // Stage 1: Direct MusicBrainz recording ID lookup when present in tags.
      final mbid = cleanDetails.musicBrainzRecordingId?.trim();
      if (mbid != null && mbid.isNotEmpty) {
        final direct = await _lookupMusicBrainzById(
          mbid,
          cleanDetails,
          httpClient,
        );
        if (direct != null) {
          return IsrcLookupResult(
            status: IsrcVerificationStatus.verifiedFromLookup,
            verifiedMatch: direct,
            candidates: [direct],
          );
        }
      }

      // Stage 2 & 3: Query MusicBrainz and Deezer in parallel for speed and
      // cross-source ISRC corroboration.
      final results = await Future.wait<List<IsrcMatchCandidate>>([
        if (cleanDetails.title.trim().isNotEmpty &&
            cleanDetails.artist.trim().isNotEmpty)
          _searchMusicBrainzCandidates(cleanDetails, httpClient)
        else
          Future.value(const <IsrcMatchCandidate>[]),
        if (cleanDetails.title.trim().isNotEmpty)
          _searchDeezerCandidates(cleanDetails, httpClient)
        else
          Future.value(const <IsrcMatchCandidate>[]),
      ]);

      return consolidateCandidates(<IsrcMatchCandidate>[
        ...results[0],
        ...results[1],
      ]);
    } catch (_) {
      return const IsrcLookupResult(status: IsrcVerificationStatus.unavailable);
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  /// Backwards-compatible alias calling [searchIsrcOnline].
  static Future<IsrcLookupResult> lookupMusicBrainzIsrc(
    SongMetadataDetails details, {
    http.Client? client,
  }) => searchIsrcOnline(details, client: client);

  static Future<IsrcMatchCandidate?> _lookupMusicBrainzById(
    String mbid,
    SongMetadataDetails target,
    http.Client client,
  ) async {
    try {
      final uri = Uri.https('musicbrainz.org', '/ws/2/recording/$mbid', {
        'inc': 'isrcs+releases+artist-credits',
        'fmt': 'json',
      });
      final response = await client
          .get(
            uri,
            headers: const {
              'User-Agent': _userAgent,
              'Accept': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      final body = jsonDecode(response.body);
      if (body is! Map<String, dynamic>) return null;
      final isrcs = body['isrcs'];
      if (isrcs is! List || isrcs.isEmpty) return null;
      final valid = normalizeAndValidateIsrc(isrcs.first?.toString());
      if (valid == null) return null;
      final recTitle = body['title']?.toString().trim() ?? target.title;
      final version = detectRecordingVersion(
        recTitle,
        album: target.album,
        disambiguation: body['disambiguation']?.toString(),
      );
      if (version != target.versionKind) return null;
      return IsrcMatchCandidate(
        isrc: valid,
        title: recTitle,
        artist: target.artist,
        album: target.album,
        releaseYear: target.releaseYear,
        durationMs: (body['length'] as num?)?.toInt() ?? target.durationMs,
        musicBrainzRecordingId: mbid,
        source: 'MusicBrainz ID',
        versionKind: version,
        score: 120,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<List<IsrcMatchCandidate>> _searchMusicBrainzCandidates(
    SongMetadataDetails details,
    http.Client client,
  ) async {
    final escapedTitle = _escapeLucene(details.title.trim());
    final escapedArtist = _escapeLucene(details.artist.trim());
    final album = details.album?.trim() ?? '';

    final queries = <String>[
      if (album.isNotEmpty)
        'recording:"$escapedTitle" AND artist:"$escapedArtist" AND release:"${_escapeLucene(album)}"',
      'recording:"$escapedTitle" AND artist:"$escapedArtist"',
    ];

    for (final query in queries) {
      try {
        final uri = Uri.https('musicbrainz.org', '/ws/2/recording/', {
          'query': query,
          'fmt': 'json',
          'limit': '10',
        });
        final response = await client
            .get(
              uri,
              headers: const {
                'User-Agent': _userAgent,
                'Accept': 'application/json',
              },
            )
            .timeout(const Duration(seconds: 8));
        if (response.statusCode != 200) continue;
        final body = jsonDecode(response.body);
        if (body is! Map<String, dynamic>) continue;
        final found = extractMusicBrainzCandidates(body, details);
        if (found.isNotEmpty) return found;
      } catch (_) {}
    }
    return const [];
  }

  static Future<List<IsrcMatchCandidate>> _searchDeezerCandidates(
    SongMetadataDetails details,
    http.Client client,
  ) async {
    final title = details.title.trim();
    final artist = details.artist.trim();
    final album = details.album?.trim() ?? '';
    final queryParts = <String>[
      if (artist.isNotEmpty) 'artist:"$artist"',
      'track:"$title"',
      if (album.isNotEmpty) 'album:"$album"',
    ];
    final queries = <String>[
      queryParts.join(' '),
      if (album.isNotEmpty)
        [if (artist.isNotEmpty) 'artist:"$artist"', 'track:"$title"'].join(' '),
    ];

    for (final q in queries) {
      try {
        final uri = Uri.https('api.deezer.com', '/search/track', {
          'q': q,
          'limit': '6',
        });
        final response = await client
            .get(uri, headers: const {'Accept': 'application/json'})
            .timeout(const Duration(seconds: 8));
        if (response.statusCode != 200) continue;
        final body = jsonDecode(response.body);
        if (body is! Map<String, dynamic>) continue;
        final data = body['data'];
        if (data is! List || data.isEmpty) continue;

        final candidates = <IsrcMatchCandidate>[];
        var inspected = 0;
        for (final item in data.whereType<Map<String, dynamic>>()) {
          if (inspected >= 3) break;
          final recTitle = item['title']?.toString().trim() ?? '';
          final recArtist =
              (item['artist'] as Map<String, dynamic>?)?['name']
                  ?.toString()
                  .trim() ??
              '';
          final recAlbum = (item['album'] as Map<String, dynamic>?)?['title']
              ?.toString()
              .trim();
          final recVersion = detectRecordingVersion(recTitle, album: recAlbum);
          if (recVersion != details.versionKind) continue;

          final baseScore = _scoreMetadataMatch(
            target: details,
            candidateTitle: recTitle,
            candidateArtist: recArtist,
            candidateAlbum: recAlbum,
            candidateYear: null,
            candidateDurationMs:
                ((item['duration'] as num?)?.toInt() ?? 0) * 1000,
          );
          if (baseScore == null) continue;

          final trackId = item['id'];
          if (trackId == null) continue;
          inspected++;
          final detailUri = Uri.https('api.deezer.com', '/track/$trackId');
          final detailResp = await client
              .get(detailUri, headers: const {'Accept': 'application/json'})
              .timeout(const Duration(seconds: 6));
          if (detailResp.statusCode != 200) continue;
          final detailBody = jsonDecode(detailResp.body);
          if (detailBody is! Map<String, dynamic>) continue;
          final validIsrc = normalizeAndValidateIsrc(
            detailBody['isrc']?.toString(),
          );
          if (validIsrc == null) continue;
          final releaseDate = detailBody['release_date']?.toString();
          final year = releaseDate != null
              ? RegExp(r'\b(19|20)\d{2}\b').firstMatch(releaseDate)?.group(0)
              : null;
          final finalScore =
              _scoreMetadataMatch(
                target: details,
                candidateTitle: recTitle,
                candidateArtist: recArtist,
                candidateAlbum: recAlbum,
                candidateYear: year,
                candidateDurationMs:
                    ((detailBody['duration'] as num?)?.toInt() ?? 0) * 1000,
              ) ??
              baseScore;
          candidates.add(
            IsrcMatchCandidate(
              isrc: validIsrc,
              title: recTitle,
              artist: recArtist,
              album: recAlbum,
              releaseYear: year,
              durationMs:
                  ((detailBody['duration'] as num?)?.toInt() ?? 0) * 1000,
              source: 'Deezer',
              versionKind: recVersion,
              score: finalScore,
            ),
          );
        }
        if (candidates.isNotEmpty) return candidates;
      } catch (_) {}
    }
    return const [];
  }

  @visibleForTesting
  static IsrcLookupResult evaluateMusicBrainzResponse(
    Map<String, dynamic> body,
    SongMetadataDetails target,
  ) => consolidateCandidates(extractMusicBrainzCandidates(body, target));

  @visibleForTesting
  static List<IsrcMatchCandidate> extractMusicBrainzCandidates(
    Map<String, dynamic> body,
    SongMetadataDetails target,
  ) {
    final recordings = body['recordings'];
    if (recordings is! List || recordings.isEmpty) return const [];

    final targetAlbum = _normalizeText(target.album ?? '');
    final targetVersion = target.versionKind;
    final candidates = <IsrcMatchCandidate>[];
    final seenIsrcs = <String>{};

    for (final entry in recordings) {
      if (entry is! Map<String, dynamic>) continue;
      final isrcs = entry['isrcs'];
      if (isrcs is! List || isrcs.isEmpty) continue;

      final recTitle = entry['title']?.toString().trim() ?? '';
      final disambiguation = entry['disambiguation']?.toString().trim();
      final artistCredits = entry['artist-credit'];
      final recArtist = artistCredits is List
          ? artistCredits
                .whereType<Map<String, dynamic>>()
                .map((c) => c['name']?.toString().trim() ?? '')
                .where((n) => n.isNotEmpty)
                .join(', ')
          : '';
      final releases = entry['releases'];
      String? matchedAlbum;
      String? matchedYear;
      if (releases is List && releases.isNotEmpty) {
        for (final rel in releases.whereType<Map<String, dynamic>>()) {
          final relTitle = rel['title']?.toString().trim() ?? '';
          final relDate = rel['date']?.toString().trim();
          if (matchedAlbum == null && relTitle.isNotEmpty) {
            matchedAlbum = relTitle;
            matchedYear = relDate != null
                ? RegExp(r'\b(19|20)\d{2}\b').firstMatch(relDate)?.group(0)
                : null;
          }
          if (targetAlbum.isNotEmpty &&
              _normalizeText(relTitle) == targetAlbum) {
            matchedAlbum = relTitle;
            matchedYear = relDate != null
                ? RegExp(r'\b(19|20)\d{2}\b').firstMatch(relDate)?.group(0)
                : matchedYear;
            break;
          }
        }
      }

      final recVersion = detectRecordingVersion(
        recTitle,
        album: matchedAlbum,
        disambiguation: disambiguation,
      );
      if (recVersion != targetVersion) continue;

      final score = _scoreMetadataMatch(
        target: target,
        candidateTitle: recTitle,
        candidateArtist: recArtist,
        candidateAlbum: matchedAlbum,
        candidateYear: matchedYear,
        candidateDurationMs: (entry['length'] as num?)?.toInt(),
      );
      if (score == null) continue;

      for (final rawIsrc in isrcs) {
        final valid = normalizeAndValidateIsrc(rawIsrc?.toString());
        if (valid == null || !seenIsrcs.add(valid)) continue;
        candidates.add(
          IsrcMatchCandidate(
            isrc: valid,
            title: recTitle,
            artist: recArtist,
            album: matchedAlbum,
            releaseYear: matchedYear,
            durationMs: (entry['length'] as num?)?.toInt(),
            musicBrainzRecordingId: entry['id']?.toString(),
            source: 'MusicBrainz',
            versionKind: recVersion,
            score: score,
          ),
        );
      }
    }
    return candidates;
  }

  /// Consolidates candidates across online sources. When multiple sources
  /// corroborate the same ISRC, boosts confidence; when different ISRCs tie,
  /// requires user confirmation instead of guessing.
  @visibleForTesting
  static IsrcLookupResult consolidateCandidates(
    List<IsrcMatchCandidate> rawCandidates,
  ) {
    if (rawCandidates.isEmpty) {
      return const IsrcLookupResult(status: IsrcVerificationStatus.unavailable);
    }

    final byIsrc = <String, IsrcMatchCandidate>{};
    final sourcesByIsrc = <String, Set<String>>{};
    for (final c in rawCandidates) {
      final sources = sourcesByIsrc.putIfAbsent(c.isrc, () => <String>{});
      sources.add(c.source);
      final existing = byIsrc[c.isrc];
      if (existing == null || c.score > existing.score) {
        byIsrc[c.isrc] = c;
      }
    }

    final merged = <IsrcMatchCandidate>[
      for (final entry in byIsrc.entries)
        () {
          final c = entry.value;
          final sources = sourcesByIsrc[entry.key]!;
          final bonus = sources.length > 1 ? 15 : 0;
          return IsrcMatchCandidate(
            isrc: c.isrc,
            title: c.title,
            artist: c.artist,
            album: c.album,
            releaseYear: c.releaseYear,
            durationMs: c.durationMs,
            musicBrainzRecordingId: c.musicBrainzRecordingId,
            source: sources.join(' + '),
            versionKind: c.versionKind,
            score: c.score + bonus,
          );
        }(),
    ]..sort((a, b) => b.score.compareTo(a.score));

    final best = merged.first;
    final clearWinner =
        best.score >= 90 &&
        (merged.length == 1 || best.score - merged[1].score >= 10);

    if (clearWinner) {
      return IsrcLookupResult(
        status: IsrcVerificationStatus.verifiedFromLookup,
        verifiedMatch: best,
        candidates: merged,
      );
    }

    return IsrcLookupResult(
      status: IsrcVerificationStatus.needsConfirmation,
      candidates: merged.take(5).toList(),
    );
  }

  static int? _scoreMetadataMatch({
    required SongMetadataDetails target,
    required String candidateTitle,
    required String candidateArtist,
    String? candidateAlbum,
    String? candidateYear,
    int? candidateDurationMs,
  }) {
    final targetTitle = _normalizeText(target.title);
    final targetArtist = _normalizeText(target.artist);
    final targetAlbum = _normalizeText(target.album ?? '');
    final normTitle = _normalizeText(candidateTitle);
    final normArtist = _normalizeText(candidateArtist);

    if (normTitle.isEmpty) return null;
    final titleExact = normTitle == targetTitle;
    final titleContains =
        normTitle.contains(targetTitle) || targetTitle.contains(normTitle);
    if (!titleExact && !titleContains) return null;

    var artistExact = false;
    if (targetArtist.isNotEmpty) {
      if (normArtist.isEmpty) return null;
      artistExact = normArtist == targetArtist;
      final artistContains =
          normArtist.contains(targetArtist) ||
          targetArtist.contains(normArtist);
      if (!artistExact && !artistContains) return null;
    }

    var score = 0;
    if (titleExact) {
      score += 50;
    } else {
      score += 32;
    }
    if (artistExact) {
      score += 40;
    } else if (targetArtist.isNotEmpty) {
      score += 24;
    }
    if (targetAlbum.isNotEmpty &&
        candidateAlbum != null &&
        _normalizeText(candidateAlbum) == targetAlbum) {
      score += 10;
    }
    if (target.releaseYear != null &&
        candidateYear != null &&
        target.releaseYear == candidateYear) {
      score += 5;
    }
    if (target.durationMs != null &&
        candidateDurationMs != null &&
        target.durationMs! > 0 &&
        candidateDurationMs > 0) {
      final diffMs = (target.durationMs! - candidateDurationMs).abs();
      if (diffMs <= 3000) {
        score += 8;
      } else if (diffMs > 15000) {
        score -= 15;
      }
    }
    return score;
  }

  static int? _parseDurationMs(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final parsed = double.tryParse(raw);
    if (parsed == null || parsed <= 0) return null;
    // Values below 10000 are typically seconds; larger values are milliseconds.
    return parsed < 10000 ? (parsed * 1000).round() : parsed.round();
  }

  static String _normalizeText(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String _escapeLucene(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
}
