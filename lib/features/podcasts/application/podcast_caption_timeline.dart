import 'dart:convert';

/// Provider timing is kept in integer microseconds. Tokens are source-timed
/// chunks: text is never split into invented, evenly spaced word timings.
class PodcastCaptionWord {
  const PodcastCaptionWord({required this.startUs, required this.text});
  final int startUs;
  final String text;
}

class PodcastCaptionCue {
  const PodcastCaptionCue({
    required this.startUs,
    required this.endUs,
    required this.text,
    this.words = const [],
  });
  final int startUs;
  final int endUs;
  final String text;
  final List<PodcastCaptionWord> words;
}

class PodcastCaptionSelection {
  const PodcastCaptionSelection(this.cueIndex, this.wordIndex);
  static const none = PodcastCaptionSelection(-1, -1);
  final int cueIndex;
  final int wordIndex;

  @override
  bool operator ==(Object other) =>
      other is PodcastCaptionSelection &&
      cueIndex == other.cueIndex &&
      wordIndex == other.wordIndex;
  @override
  int get hashCode => Object.hash(cueIndex, wordIndex);
}

/// Immutable, pre-parsed interval index. A max-end tree finds the latest
/// active interval in O(log n), including overlapping/rolling captions whose
/// newest interval has already ended. Gaps deliberately have no active cue.
class PodcastCaptionTimeline {
  PodcastCaptionTimeline._(this.cues, this.validationIssues) {
    while (_leafCount < cues.length) {
      _leafCount *= 2;
    }
    _ends = List<int>.filled(_leafCount * 2, -1);
    for (var i = 0; i < cues.length; i++) {
      _ends[_leafCount + i] = cues[i].endUs;
    }
    for (var i = _leafCount - 1; i > 0; i--) {
      _ends[i] = _ends[i * 2] > _ends[i * 2 + 1]
          ? _ends[i * 2]
          : _ends[i * 2 + 1];
    }
  }

  final List<PodcastCaptionCue> cues;
  final List<String> validationIssues;
  int _leafCount = 1;
  late final List<int> _ends;

  /// Reads the podcast extractor's original millisecond JSON sidecar. This
  /// normalizes a separate in-memory view; the source document is untouched.
  factory PodcastCaptionTimeline.parse(
    String source, {
    required int durationUs,
  }) {
    final decoded = jsonDecode(source);
    if (decoded is! Map || decoded['segments'] is! List) {
      throw const FormatException('Podcast caption JSON has no segments');
    }
    final issues = <String>[];
    final raw =
        <
          ({int start, int? end, String text, List<PodcastCaptionWord> words})
        >[];
    int? milliseconds(Object? value) {
      if (value is! num || !value.isFinite || value < 0 || value > 86400000) {
        return null;
      }
      return (value * 1000).round();
    }

    for (final entry in decoded['segments'] as List) {
      if (entry is! Map) {
        issues.add('invalid_segment');
        continue;
      }
      final start = milliseconds(entry['startMs']);
      final text = entry['text'] is String
          ? (entry['text'] as String).trim()
          : '';
      if (start == null ||
          text.isEmpty ||
          (durationUs > 0 && start >= durationUs)) {
        issues.add('invalid_start_or_text');
        continue;
      }
      final words = <PodcastCaptionWord>[];
      var validWords = true;
      final entries = entry['words'];
      if (entries is List) {
        for (final word in entries) {
          if (word is! Map) {
            validWords = false;
            break;
          }
          final t = milliseconds(word['startMs']);
          final text = word['text'];
          if (t == null ||
              t < start ||
              text is! String ||
              text.trim().isEmpty ||
              (words.isNotEmpty && t < words.last.startUs)) {
            validWords = false;
            break;
          }
          words.add(PodcastCaptionWord(startUs: t, text: text));
        }
      }
      if (!validWords) {
        words.clear();
        issues.add('invalid_word_timing');
      }
      raw.add((
        start: start,
        end: milliseconds(entry['endMs']),
        text: text,
        words: words,
      ));
    }
    raw.sort((a, b) => a.start.compareTo(b.start));
    final result = <PodcastCaptionCue>[];
    final seen = <String>{};
    for (var i = 0; i < raw.length; i++) {
      final cue = raw[i];
      var end = cue.end;
      if (end == null) {
        var next = i + 1;
        while (next < raw.length && raw[next].start == cue.start) {
          next++;
        }
        end = next < raw.length
            ? raw[next].start
            : (durationUs > 0 ? durationUs : null);
        issues.add('inferred_segment_end');
      }
      if (end == null || end <= cue.start) {
        issues.add('invalid_end');
        continue;
      }
      if (durationUs > 0 && end > durationUs) {
        end = durationUs;
        issues.add('end_clamped_to_audio');
      }
      final validWords = cue.words.every((w) => w.startUs < end!);
      final words = validWords ? cue.words : <PodcastCaptionWord>[];
      if (!validWords) {
        issues.add('word_after_segment_end');
      }
      final signature =
          '${cue.start}:$end:${cue.text}:${words.map((w) => '${w.startUs}:${w.text}').join('|')}';
      if (!seen.add(signature)) {
        issues.add('duplicate_segment');
        continue;
      }
      result.add(
        PodcastCaptionCue(
          startUs: cue.start,
          endUs: end,
          text: cue.text,
          words: List.unmodifiable(words),
        ),
      );
    }
    return PodcastCaptionTimeline._(
      List.unmodifiable(result),
      List.unmodifiable(issues),
    );
  }

  PodcastCaptionSelection at(int mediaPositionUs, {int adjustmentUs = 0}) {
    final position = mediaPositionUs - adjustmentUs;
    if (position < 0 || cues.isEmpty) return PodcastCaptionSelection.none;
    var low = 0, high = cues.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (cues[mid].startUs <= position) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    final cue = _rightmost(1, 0, _leafCount, low, position);
    if (cue < 0) return PodcastCaptionSelection.none;
    final words = cues[cue].words;
    low = 0;
    high = words.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (words[mid].startUs <= position) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return PodcastCaptionSelection(cue, low - 1);
  }

  int _rightmost(int node, int start, int end, int upper, int position) {
    if (start >= upper || _ends[node] <= position) return -1;
    if (end - start == 1) return start < cues.length ? start : -1;
    final middle = (start + end) ~/ 2;
    final right = _rightmost(node * 2 + 1, middle, end, upper, position);
    return right >= 0
        ? right
        : _rightmost(node * 2, start, middle, upper, position);
  }
}
