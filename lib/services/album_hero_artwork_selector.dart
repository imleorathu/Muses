import 'dart:io';

import 'package:flutter/foundation.dart';

/// Input payload sent to a background isolate for content-hashed album cover
/// selection.
class _ArtworkSelectionInput {
  const _ArtworkSelectionInput({
    required this.explicitCover,
    required this.trackCovers,
  });

  final String? explicitCover;
  final List<String> trackCovers;
}

/// Deterministically selects a single representative hero artwork for an album
/// by grouping identical images by **content hash** (not just file path),
/// ignoring missing or corrupted files, and choosing the most frequently used
/// artwork across the album's tracks.
///
/// Results are cached in a bounded LRU map keyed by the album's track-cover
/// signature so reopening an album is instant and never re-hashes files unless
/// the tracks or artwork change.
class AlbumHeroArtworkSelector {
  AlbumHeroArtworkSelector._();

  static const int _maxCacheEntries = 128;
  static final Map<String, String?> _cache = <String, String?>{};

  static void clearCache() => _cache.clear();

  /// Computes a stable cache key for an album's explicit cover + track covers.
  static String cacheKey({
    String? explicitCover,
    required Iterable<String?> trackCovers,
  }) {
    final buf = StringBuffer(explicitCover?.trim() ?? '');
    for (final cover in trackCovers) {
      final c = cover?.trim() ?? '';
      if (c.isNotEmpty) {
        buf
          ..write('|')
          ..write(c);
      }
    }
    return buf.toString();
  }

  /// Synchronous cache lookup so the Album page paints the cached hero cover
  /// on frame 1 without flicker.
  static String? peekCached({
    String? explicitCover,
    required Iterable<String?> trackCovers,
  }) {
    final key = cacheKey(
      explicitCover: explicitCover,
      trackCovers: trackCovers,
    );
    if (!_cache.containsKey(key)) return null;
    final hit = _cache.remove(key);
    _cache[key] = hit;
    return hit;
  }

  /// Resolves the most commonly used valid artwork across [trackCovers] on a
  /// background isolate (grouping identical images by content hash).
  static Future<String?> resolve({
    String? explicitCover,
    required Iterable<String?> trackCovers,
  }) async {
    final normalizedCovers = <String>[
      for (final c in trackCovers)
        if (c != null && c.trim().isNotEmpty) c.trim(),
    ];
    final explicit = explicitCover?.trim();
    final key = cacheKey(
      explicitCover: explicit,
      trackCovers: normalizedCovers,
    );
    if (_cache.containsKey(key)) {
      final hit = _cache.remove(key);
      _cache[key] = hit;
      return hit;
    }

    // Fast path: 0 or 1 distinct candidate path with no need to spawn an isolate
    // when it is a remote/content URI.
    if (normalizedCovers.isEmpty && (explicit == null || explicit.isEmpty)) {
      _putCache(key, null);
      return null;
    }

    final selected = await compute(
      _selectInIsolate,
      _ArtworkSelectionInput(
        explicitCover: explicit,
        trackCovers: normalizedCovers,
      ),
    );
    _putCache(key, selected);
    return selected;
  }

  /// Synchronous variant for unit tests.
  @visibleForTesting
  static String? selectSync({
    String? explicitCover,
    required List<String> trackCovers,
  }) => _selectInIsolate(
    _ArtworkSelectionInput(
      explicitCover: explicitCover?.trim(),
      trackCovers: trackCovers,
    ),
  );

  static void _putCache(String key, String? value) {
    if (_cache.length >= _maxCacheEntries && !_cache.containsKey(key)) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = value;
  }
}

class _ArtworkGroup {
  _ArtworkGroup({
    required this.representativePath,
    required this.fileSizeBytes,
    required this.firstTrackIndex,
    required this.matchesExplicit,
  }) : count = 1;

  String representativePath;
  int fileSizeBytes;
  final int firstTrackIndex;
  bool matchesExplicit;
  int count;
}

String? _selectInIsolate(_ArtworkSelectionInput input) {
  final explicit = input.explicitCover?.trim();
  String? explicitHash;
  if (explicit != null && explicit.isNotEmpty) {
    final inspected = _inspectArtwork(explicit);
    if (inspected != null) {
      explicitHash = inspected.contentKey;
    }
  }

  final groups = <String, _ArtworkGroup>{};
  final inspectedByPath = <String, ({String contentKey, int sizeBytes})?>{};

  for (var i = 0; i < input.trackCovers.length; i++) {
    final path = input.trackCovers[i];
    final info = inspectedByPath.putIfAbsent(path, () => _inspectArtwork(path));
    if (info == null) continue;

    final existing = groups[info.contentKey];
    if (existing == null) {
      groups[info.contentKey] = _ArtworkGroup(
        representativePath: path,
        fileSizeBytes: info.sizeBytes,
        firstTrackIndex: i,
        matchesExplicit:
            explicitHash != null && info.contentKey == explicitHash,
      );
    } else {
      existing.count++;
      if (info.sizeBytes > existing.fileSizeBytes) {
        existing.fileSizeBytes = info.sizeBytes;
        existing.representativePath = path;
      }
      if (explicitHash != null && info.contentKey == explicitHash) {
        existing.matchesExplicit = true;
      }
    }
  }

  if (groups.isEmpty) {
    // No valid track covers; fall back to explicit album cover if valid.
    return explicitHash != null ? explicit : null;
  }

  _ArtworkGroup? winner;
  for (final group in groups.values) {
    if (winner == null) {
      winner = group;
      continue;
    }
    if (group.count != winner.count) {
      if (group.count > winner.count) winner = group;
      continue;
    }
    // Tie-breaker 1: matches explicit album cover metadata.
    if (group.matchesExplicit != winner.matchesExplicit) {
      if (group.matchesExplicit) winner = group;
      continue;
    }
    // Tie-breaker 2: higher image quality (larger file size).
    if (group.fileSizeBytes != winner.fileSizeBytes) {
      if (group.fileSizeBytes > winner.fileSizeBytes) winner = group;
      continue;
    }
    // Tie-breaker 3: deterministic track order.
    if (group.firstTrackIndex < winner.firstTrackIndex) {
      winner = group;
    }
  }

  return winner?.representativePath;
}

({String contentKey, int sizeBytes})? _inspectArtwork(String raw) {
  final lower = raw.toLowerCase();
  if (lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.startsWith('content://') ||
      lower.startsWith('network://')) {
    return (contentKey: 'uri:$raw', sizeBytes: 0);
  }

  final filePath = lower.startsWith('file://')
      ? (Uri.tryParse(raw)?.toFilePath() ?? raw)
      : raw;
  try {
    final file = File(filePath);
    if (!file.existsSync()) return null;
    final length = file.lengthSync();
    // Ignore empty or tiny corrupted/placeholder files.
    if (length < 64) return null;

    final bytes = file.readAsBytesSync();
    if (bytes.length < 12 || !_hasValidImageSignature(bytes)) {
      return null;
    }
    final hash = _fnv1a64(bytes);
    return (contentKey: 'hash:$length:$hash', sizeBytes: length);
  } catch (_) {
    return null;
  }
}

/// Validates common image magic bytes so corrupted or non-image files are
/// ignored when selecting the album hero cover.
bool _hasValidImageSignature(Uint8List bytes) {
  // JPEG: FF D8 FF
  if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return true;
  // PNG: 89 50 4E 47 0D 0A 1A 0A
  if (bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return true;
  }
  // WebP: RIFF .... WEBP
  if (bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return true;
  }
  // GIF: GIF8
  if (bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38) {
    return true;
  }
  // BMP: BM
  if (bytes[0] == 0x42 && bytes[1] == 0x4D) return true;
  // ISO BMFF (AVIF / HEIC): .... ftyp
  if (bytes[4] == 0x66 &&
      bytes[5] == 0x74 &&
      bytes[6] == 0x79 &&
      bytes[7] == 0x70) {
    return true;
  }
  return false;
}

/// Fast 64-bit FNV-1a content hash for grouping identical artwork files.
String _fnv1a64(Uint8List bytes) {
  var hash = 0xcbf29ce484222325;
  // Sample stride keeps multi-megabyte covers fast while remaining collision-
  // resistant; covers <= 256 KB are hashed byte-for-byte.
  final step = bytes.length > 262144 ? (bytes.length ~/ 65536) : 1;
  for (var i = 0; i < bytes.length; i += step) {
    hash ^= bytes[i];
    hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  return hash.toRadixString(16);
}
