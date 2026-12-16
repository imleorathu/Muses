import 'package:muses/features/song_share/data/song_share_metadata_service.dart';

/// Reusable, Unicode-safe (Tamil, Sinhala, CJK, Arabic, Cyrillic, Latin)
/// cleaner for local music metadata tags and filenames before online lookup.
///
/// Never renames audio files on disk. Preserves meaningful recording version
/// descriptors (Live, Remix, Acoustic, Remastered, Instrumental, featured
/// artists) while stripping URLs, download-site credits, bitrate/codec labels,
/// and video-rip suffixes.
class MetadataCleaner {
  MetadataCleaner._();

  static final _urlPattern = RegExp(
    r'(?:https?://|t\.me/|telegram\.me/)\S+',
    caseSensitive: false,
  );
  static final _wwwPattern = RegExp(
    r'\bwww\.[^\s\]\)\},]+',
    caseSensitive: false,
  );
  static final _domainTld =
      r'(?:com|net|org|in|io|cc|co|me|fm|info|biz|tv|to|se|so|pw|xyz|dev|app|club|pro|live|site|online|pk|ws|li|gg|uk|de|fr|ru|jp|kr|lk|mobi|asia|top|vip|fun|music|mp3|audio|download)';
  static final _downloadSites =
      r'pagalworld|pagalfree|pagalnew|masstamilan|mass\s*tamilan|songspk|djpunjab|downloadming|mp3juice'
      r'|mr-?jatt|pendujatt|naasongs|starmusiq|tamilanda|isaimini|kuttyweb|tamildada|tamilmp3'
      r'|sensongs|wapking|djmaza|mymp3song|y2mate|ytmp3|savemp3|mp3skull|raag\.?fm|jatt\.?fm'
      r'|tamilrockers|ringtone|mp3tau|mp3quack|free-?mp3|downloaded\s+from|ripped\s+by';
  static final _qualityAndPromo =
      r'(?:128|160|192|256|320)\s*kbps'
      r'|(?:16|24)\s*bit(?:\s*/\s*\d+(?:\.\d+)?\s*khz)?'
      r'|\b(?:flac|mp3|aac|m4a|ogg|opus|wav|alac|hd|hq|4k|uhd)\b'
      r'|official\s*(?:music\s*)?video|official\s*audio'
      r'|official\s*lyrics?\s*video|lyrics?\s*video|video\s*rip|audio\s*only'
      r'|free\s*download|mp3\s*download|full\s*(?:hd\s*)?song';

  static final _bracketNoise = RegExp(
    '\\[[^\\]]*?(?:[a-z0-9-]+\\.$_domainTld|$_downloadSites|$_qualityAndPromo)[^\\]]*?\\]'
    '|\\([^\\)]*?(?:[a-z0-9-]+\\.$_domainTld|$_downloadSites|$_qualityAndPromo)[^\\)]*?\\)'
    '|\\{[^\\}]*?(?:[a-z0-9-]+\\.$_domainTld|$_downloadSites|$_qualityAndPromo)[^\\}]*?\\}',
    caseSensitive: false,
  );

  static final _bareDomain = RegExp(
    r'(?:^|[\s\-–—_|•·:/])(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+' +
        _domainTld +
        r'(?:/\S*)?(?=$|[\s\-–—_|•·,\]\)\}])',
    caseSensitive: false,
  );

  static final _bareSiteOrPromo = RegExp(
    '(?:^|[\\s\\-–—_|•·:/])(?:$_downloadSites|$_qualityAndPromo)(?=\$|[\\s\\-–—_|•·,\\]\\)\\}])',
    caseSensitive: false,
  );

  static final _placeholderValues = RegExp(
    r'^(?:unknown(?:\s+artist|\s+album|\s+title)?|untitled|various|track\s*\d+|audio\s*track\s*\d+|\d{1,3})$',
    caseSensitive: false,
  );

  /// Cleans promotional/download-site noise from a metadata string while
  /// preserving Unicode scripts and legitimate version descriptors.
  static String clean(String? raw) {
    if (raw == null) return '';
    var text = raw.trim();
    if (text.isEmpty) return '';

    text = text.replaceAll(_urlPattern, ' ');
    text = text.replaceAll(_wwwPattern, ' ');
    text = text.replaceAll(_bracketNoise, ' ');
    text = text.replaceAll(_bareDomain, ' ');
    text = text.replaceAll(_bareSiteOrPromo, ' ');

    // Remove empty brackets left after stripping inner noise.
    text = text.replaceAll(RegExp(r'[\(\[\{]\s*[\)\]\}]'), ' ');
    // Collapse whitespace and trim dangling separators (including en/em dashes).
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    text = text
        .replaceAll(RegExp(r'^[\s\-–—_|•·:/]+|[\s\-–—_|•·:/]+$'), '')
        .trim();
    return text;
  }

  /// Cleans website/download-site references across EVERY metadata tag field
  /// (`title`, `artist`, `album`, `album_artist`, `genre`, `composer`,
  /// `publisher`, `label`, `copyright`, `comment`) and returns only fields
  /// whose values changed after cleaning.
  static Map<String, String> cleanAllNoisyTags(Map<String, String?> existing) {
    const cleanableKeys = [
      'title',
      'artist',
      'album',
      'album_artist',
      'genre',
      'composer',
      'publisher',
      'label',
      'copyright',
      'comment',
    ];
    final cleaned = <String, String>{};
    for (final key in cleanableKeys) {
      final raw = existing[key]?.trim();
      if (raw == null || raw.isEmpty) continue;
      if (!isCorruptedOrNoisy(raw)) continue;
      final next = clean(raw);
      if (next != raw) {
        cleaned[key] = next;
      }
    }
    return cleaned;
  }

  /// Returns true when [raw] contains URLs, download-site names, bitrate/codec
  /// labels, promotional rip tags, or generic placeholder values.
  static bool isCorruptedOrNoisy(String? raw) {
    if (raw == null) return true;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return true;
    if (_placeholderValues.hasMatch(trimmed)) return true;
    if (_urlPattern.hasMatch(trimmed) ||
        _wwwPattern.hasMatch(trimmed) ||
        _bracketNoise.hasMatch(trimmed) ||
        _bareDomain.hasMatch(trimmed) ||
        _bareSiteOrPromo.hasMatch(trimmed)) {
      return true;
    }
    return false;
  }

  /// Extracts a clean `(title, artist)` pair from a local audio file path when
  /// embedded tags are missing or corrupted. Never renames the file on disk.
  static ({String title, String artist}) extractFromFilename(String filePath) {
    final segments = filePath.split(RegExp(r'[/\\]'));
    var base = segments.isEmpty ? filePath : segments.last;
    // Strip audio extension.
    base = base.replaceFirst(
      RegExp(
        r'\.(?:mp3|flac|m4a|aac|ogg|opus|wav|alac|wma|aiff?)$',
        caseSensitive: false,
      ),
      '',
    );
    // Strip leading track numbers like "01 - " or "02. ".
    base = base.replaceFirst(RegExp(r'^\d{1,3}\s*[\.\-_)\]]\s*'), '');
    // Replace underscores with spaces when no spaces exist.
    if (!base.contains(' ') && base.contains('_')) {
      base = base.replaceAll('_', ' ');
    }
    final cleaned = clean(base);
    final split = cleaned.split(RegExp(r'\s+[-–—]\s+'));
    if (split.length >= 2 &&
        split.first.trim().isNotEmpty &&
        split[1].trim().isNotEmpty) {
      return (
        artist: split.first.trim(),
        title: split.sublist(1).join(' - ').trim(),
      );
    }
    return (title: cleaned, artist: '');
  }

  /// Returns true when a track has missing essential metadata, missing artwork,
  /// or corrupted/promotional noise in its core fields.
  static bool needsEnrichment({
    required String? title,
    required String? artist,
    required String? album,
    String? releaseYear,
    String? genre,
    String? isrc,
    bool hasArtwork = true,
  }) {
    if (isCorruptedOrNoisy(title) || isCorruptedOrNoisy(artist)) return true;
    if (album == null || album.trim().isEmpty || isCorruptedOrNoisy(album)) {
      return true;
    }
    if (!hasArtwork) return true;
    final hasValidIsrc = normalizeAndValidateIsrc(isrc) != null;
    if (!hasValidIsrc) return true;
    if ((releaseYear == null || releaseYear.trim().isEmpty) ||
        (genre == null || genre.trim().isEmpty)) {
      return true;
    }
    return false;
  }

  /// Whether [filePath] has an audio format that supports safe lossless tag
  /// writing without re-encoding.
  static bool isSupportedTagWriteFormat(String filePath) {
    final lower = filePath.toLowerCase();
    return lower.endsWith('.mp3') ||
        lower.endsWith('.flac') ||
        lower.endsWith('.m4a') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.ogg') ||
        lower.endsWith('.opus') ||
        lower.startsWith('content://');
  }
}
