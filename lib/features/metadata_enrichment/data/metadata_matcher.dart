import 'package:muses/features/metadata_enrichment/data/metadata_cleaner.dart';
import 'package:muses/features/song_share/data/song_share_metadata_service.dart';

/// Normalized track metadata returned by an online catalog provider.
class ProviderTrackCandidate {
  const ProviderTrackCandidate({
    required this.providerId,
    required this.title,
    required this.artist,
    this.album,
    this.albumArtist,
    this.genre,
    this.releaseDate,
    this.releaseYear,
    this.trackNumber,
    this.discNumber,
    this.isrc,
    this.composer,
    this.copyright,
    this.recordLabel,
    this.publisher,
    this.artworkUrl,
    this.durationMs,
  });

  final String providerId;
  final String title;
  final String artist;
  final String? album;
  final String? albumArtist;
  final String? genre;
  final String? releaseDate;
  final String? releaseYear;
  final int? trackNumber;
  final int? discNumber;
  final String? isrc;
  final String? composer;
  final String? copyright;
  final String? recordLabel;
  final String? publisher;
  final String? artworkUrl;
  final int? durationMs;

  factory ProviderTrackCandidate.fromMap(
    String providerId,
    Map<String, dynamic> map,
  ) {
    String? pick(List<String> keys) {
      for (final k in keys) {
        final v = map[k]?.toString().trim();
        if (v != null && v.isNotEmpty) return v;
      }
      return null;
    }

    int? pickInt(List<String> keys) {
      for (final k in keys) {
        final v = map[k];
        if (v is int && v > 0) return v;
        if (v is num && v > 0) return v.round();
        if (v is String) {
          final parsed = int.tryParse(v.split('/').first.trim());
          if (parsed != null && parsed > 0) return parsed;
        }
      }
      return null;
    }

    final rawDuration =
        map['duration_ms'] ?? map['durationMs'] ?? map['duration'];
    int? durationMs;
    if (rawDuration is num && rawDuration > 0) {
      durationMs = rawDuration < 10000
          ? (rawDuration * 1000).round()
          : rawDuration.round();
    }

    final releaseDate = pick(['release_date', 'releaseDate', 'date']);
    final year =
        pick(['release_year', 'releaseYear', 'year']) ??
        (releaseDate != null
            ? RegExp(r'\b(19|20)\d{2}\b').firstMatch(releaseDate)?.group(0)
            : null);

    return ProviderTrackCandidate(
      providerId: providerId,
      title: pick(['name', 'title', 'track_name']) ?? '',
      artist: pick(['artists', 'artist', 'artist_name']) ?? '',
      album: pick(['album_name', 'album', 'albumName']),
      albumArtist: pick(['album_artist', 'albumArtist']),
      genre: pick(['genre', 'genres']),
      releaseDate: releaseDate,
      releaseYear: year,
      trackNumber: pickInt(['track_number', 'trackNumber', 'track']),
      discNumber: pickInt(['disc_number', 'discNumber', 'disc']),
      isrc: normalizeAndValidateIsrc(pick(['isrc'])),
      composer: pick(['composer']),
      copyright: pick(['copyright']),
      recordLabel: pick(['label', 'record_label', 'recordLabel']),
      publisher: pick(['publisher', 'label']),
      artworkUrl: pick(['images', 'cover_url', 'coverUrl', 'artwork_url']),
      durationMs: durationMs,
    );
  }
}

/// Verified field-by-field merge result ready for safe tag writing.
class EnrichedMetadataPlan {
  const EnrichedMetadataPlan({
    required this.fieldsToWrite,
    required this.primaryProviderId,
    required this.contributingProviders,
    this.artworkUrl,
    this.artworkProviderId,
    required this.confidenceScore,
  });

  final Map<String, String> fieldsToWrite;
  final String primaryProviderId;
  final List<String> contributingProviders;
  final String? artworkUrl;
  final String? artworkProviderId;
  final int confidenceScore;

  bool get hasChanges => fieldsToWrite.isNotEmpty || artworkUrl != null;
}

/// Strict recording matcher and field-by-field merger.
///
/// Enforces:
/// 1. Exact validated ISRC match (highest priority)
/// 2. Normalized title + primary artist match (Unicode-safe)
/// 3. Album name similarity
/// 4. Duration proximity
/// 5. Recording version agreement (original vs live/remix/acoustic/instrumental/remastered)
///
/// Rejects ambiguous or low-confidence matches and never merges metadata from
/// two different recordings.
class MetadataMatcher {
  MetadataMatcher._();

  static const int minConfidenceScore = 85;

  /// Scores [candidate] against a cleaned local track. Returns null when the
  /// candidate is a version mismatch or fails core identity checks.
  static int? scoreCandidate({
    required String cleanTitle,
    required String cleanArtist,
    String? cleanAlbum,
    String? localIsrc,
    int? localDurationMs,
    required ProviderTrackCandidate candidate,
  }) {
    final candTitle = MetadataCleaner.clean(candidate.title);
    final candArtist = MetadataCleaner.clean(candidate.artist);
    if (candTitle.isEmpty) return null;

    // Recording version guard: never confuse original vs live/remix/etc.
    final localVersion = detectRecordingVersion(cleanTitle, album: cleanAlbum);
    final candVersion = detectRecordingVersion(
      candTitle,
      album: candidate.album,
    );
    if (localVersion != candVersion) return null;

    // 1. Exact validated ISRC match.
    final validLocalIsrc = normalizeAndValidateIsrc(localIsrc);
    final validCandIsrc = normalizeAndValidateIsrc(candidate.isrc);
    if (validLocalIsrc != null &&
        validCandIsrc != null &&
        validLocalIsrc == validCandIsrc) {
      return 120;
    }

    // 2. Normalized title & primary artist comparison.
    final normLocalTitle = _normalize(cleanTitle);
    final normCandTitle = _normalize(candTitle);
    if (normLocalTitle.isEmpty || normCandTitle.isEmpty) return null;

    final titleExact = normLocalTitle == normCandTitle;
    final titleClose =
        normCandTitle.contains(normLocalTitle) ||
        normLocalTitle.contains(normCandTitle);
    if (!titleExact && !titleClose) return null;

    final normLocalArtist = _normalizePrimaryArtist(cleanArtist);
    final normCandArtist = _normalizePrimaryArtist(candArtist);
    var artistExact = false;
    if (normLocalArtist.isNotEmpty) {
      if (normCandArtist.isEmpty) return null;
      artistExact = normLocalArtist == normCandArtist;
      final artistClose =
          normCandArtist.contains(normLocalArtist) ||
          normLocalArtist.contains(normCandArtist);
      if (!artistExact && !artistClose) return null;
    }

    var score = 0;
    score += titleExact ? 50 : 34;
    if (normLocalArtist.isNotEmpty) {
      score += artistExact ? 40 : 28;
    } else {
      // Filename-only tracks without artist require exact title + album/duration.
      score += 25;
    }

    // 3. Album similarity.
    final normLocalAlbum = _normalize(cleanAlbum ?? '');
    final normCandAlbum = _normalize(candidate.album ?? '');
    if (normLocalAlbum.isNotEmpty && normCandAlbum.isNotEmpty) {
      if (normLocalAlbum == normCandAlbum) {
        score += 12;
      } else if (normCandAlbum.contains(normLocalAlbum) ||
          normLocalAlbum.contains(normCandAlbum)) {
        score += 6;
      }
    }

    // 4. Duration comparison.
    if (localDurationMs != null &&
        candidate.durationMs != null &&
        localDurationMs > 0 &&
        candidate.durationMs! > 0) {
      final diffMs = (localDurationMs - candidate.durationMs!).abs();
      if (diffMs <= 3000) {
        score += 10;
      } else if (diffMs <= 8000) {
        score += 4;
      } else if (diffMs > 20000) {
        // Large duration divergence indicates a different edit/recording.
        return null;
      } else {
        score -= 12;
      }
    }

    return score >= minConfidenceScore ? score : null;
  }

  /// Verifies that [secondary] refers to the exact same recording as [primary]
  /// before allowing missing fields to be supplemented from [secondary].
  static bool isSameRecording(
    ProviderTrackCandidate primary,
    ProviderTrackCandidate secondary,
  ) {
    final pIsrc = normalizeAndValidateIsrc(primary.isrc);
    final sIsrc = normalizeAndValidateIsrc(secondary.isrc);
    if (pIsrc != null && sIsrc != null) {
      return pIsrc == sIsrc;
    }
    final pVersion = detectRecordingVersion(
      primary.title,
      album: primary.album,
    );
    final sVersion = detectRecordingVersion(
      secondary.title,
      album: secondary.album,
    );
    if (pVersion != sVersion) return false;

    final titleMatch =
        _normalize(MetadataCleaner.clean(primary.title)) ==
        _normalize(MetadataCleaner.clean(secondary.title));
    final artistMatch =
        _normalizePrimaryArtist(MetadataCleaner.clean(primary.artist)) ==
        _normalizePrimaryArtist(MetadataCleaner.clean(secondary.artist));
    if (!titleMatch || !artistMatch) return false;

    if (primary.durationMs != null &&
        secondary.durationMs != null &&
        (primary.durationMs! - secondary.durationMs!).abs() > 6000) {
      return false;
    }
    return true;
  }

  /// Selects the best reliable match from a single provider's results.
  /// Rejects ambiguous ties where two different recordings score equally high.
  static ({ProviderTrackCandidate candidate, int score})? pickBestMatch({
    required String cleanTitle,
    required String cleanArtist,
    String? cleanAlbum,
    String? localIsrc,
    int? localDurationMs,
    required List<ProviderTrackCandidate> candidates,
  }) {
    final scored = <({ProviderTrackCandidate candidate, int score})>[];
    for (final c in candidates) {
      final s = scoreCandidate(
        cleanTitle: cleanTitle,
        cleanArtist: cleanArtist,
        cleanAlbum: cleanAlbum,
        localIsrc: localIsrc,
        localDurationMs: localDurationMs,
        candidate: c,
      );
      if (s != null) scored.add((candidate: c, score: s));
    }
    if (scored.isEmpty) return null;
    scored.sort((a, b) => b.score.compareTo(a.score));
    final best = scored.first;
    if (scored.length > 1) {
      final second = scored[1];
      final tiedDifferent =
          best.score == second.score &&
          !isSameRecording(best.candidate, second.candidate);
      if (tiedDifferent && best.score < 110) return null;
    }
    return best;
  }

  /// Builds a field-by-field merge plan from ordered verified provider matches.
  ///
  /// - Preserves existing valid local metadata.
  /// - Replaces clearly corrupted/promotional values.
  /// - Never overwrites [manuallyEditedFields].
  /// - Supplements missing fields from secondary providers ONLY when
  ///   [isSameRecording] confirms the exact same recording.
  static EnrichedMetadataPlan buildMergePlan({
    required Map<String, String?> existingTags,
    required bool hasValidArtwork,
    required List<({ProviderTrackCandidate candidate, int score})>
    orderedMatches,
    Set<String> manuallyEditedFields = const {},
  }) {
    final primary = orderedMatches.first;
    final verifiedSet = <ProviderTrackCandidate>[primary.candidate];
    final providers = <String>[primary.candidate.providerId];

    for (final next in orderedMatches.skip(1)) {
      if (isSameRecording(primary.candidate, next.candidate)) {
        verifiedSet.add(next.candidate);
        if (!providers.contains(next.candidate.providerId)) {
          providers.add(next.candidate.providerId);
        }
      }
    }

    String? firstValue(String? Function(ProviderTrackCandidate c) getter) {
      for (final c in verifiedSet) {
        final v = getter(c)?.trim();
        if (v != null && v.isNotEmpty) return v;
      }
      return null;
    }

    final writes = <String, String>{};

    // First purge any website/download-site noise across ALL existing tag
    // fields (title, artist, album, album_artist, genre, composer, publisher,
    // label, copyright, comment), respecting manuallyEditedFields.
    for (final entry in MetadataCleaner.cleanAllNoisyTags(
      existingTags,
    ).entries) {
      if (!manuallyEditedFields.contains(entry.key)) {
        writes[entry.key] = entry.value;
      }
    }

    void mergeField(String key, String? candidateValue) {
      if (manuallyEditedFields.contains(key)) return;
      final incoming = candidateValue?.trim();
      if (incoming == null || incoming.isEmpty) return;
      final current = existingTags[key]?.trim();
      final shouldReplace =
          current == null ||
          current.isEmpty ||
          MetadataCleaner.isCorruptedOrNoisy(current);
      if (shouldReplace && current != incoming) {
        writes[key] = incoming;
      }
    }

    mergeField('title', firstValue((c) => c.title));
    mergeField('artist', firstValue((c) => c.artist));
    mergeField('album', firstValue((c) => c.album));
    mergeField('album_artist', firstValue((c) => c.albumArtist));
    mergeField('genre', firstValue((c) => c.genre));
    mergeField('date', firstValue((c) => c.releaseDate ?? c.releaseYear));
    mergeField('year', firstValue((c) => c.releaseYear));
    mergeField('track_number', firstValue((c) => c.trackNumber?.toString()));
    mergeField('disc_number', firstValue((c) => c.discNumber?.toString()));
    mergeField('isrc', firstValue((c) => normalizeAndValidateIsrc(c.isrc)));
    mergeField('composer', firstValue((c) => c.composer));
    mergeField('copyright', firstValue((c) => c.copyright));
    mergeField('label', firstValue((c) => c.recordLabel));
    mergeField('publisher', firstValue((c) => c.publisher));

    String? artworkUrl;
    String? artworkProviderId;
    if (!hasValidArtwork && !manuallyEditedFields.contains('artwork')) {
      for (final c in verifiedSet) {
        final url = c.artworkUrl?.trim();
        if (url != null &&
            (url.startsWith('https://') || url.startsWith('http://'))) {
          artworkUrl = url;
          artworkProviderId = c.providerId;
          break;
        }
      }
    }

    return EnrichedMetadataPlan(
      fieldsToWrite: writes,
      primaryProviderId: primary.candidate.providerId,
      contributingProviders: providers,
      artworkUrl: artworkUrl,
      artworkProviderId: artworkProviderId,
      confidenceScore: primary.score,
    );
  }

  static String _normalize(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String _normalizePrimaryArtist(String artist) {
    final primary = artist
        .split(
          RegExp(
            r'\s*(?:,|&|\bfeat\.?\b|\bft\.?\b|;)\s*',
            caseSensitive: false,
          ),
        )
        .first;
    return _normalize(primary);
  }
}
