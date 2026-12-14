import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:muses/features/podcasts/application/podcast_caption_timeline.dart';

void main() {
  final document = jsonEncode({
    'identity': {'videoId': 'abcdefghijk', 'trackId': 'a.ta', 'language': 'ta'},
    'segments': [
      {'startMs': 0, 'endMs': 1000, 'text': 'caption'},
    ],
  });
  test('caption loader verifies episode and exact selected track', () {
    expect(
      PodcastCaptionTimeline.parse(
        document,
        durationUs: 2000000,
        expectedVideoId: 'abcdefghijk',
        expectedTrackId: 'a.ta',
        expectedLanguage: 'ta',
      ).cues,
      hasLength(1),
    );
    for (final mismatch in ['other-video', '']) {
      expect(
        () => PodcastCaptionTimeline.parse(
          document,
          durationUs: 2000000,
          expectedVideoId: mismatch,
        ),
        throwsFormatException,
      );
    }
    expect(
      () => PodcastCaptionTimeline.parse(
        document,
        durationUs: 2000000,
        expectedTrackId: 'a.en',
      ),
      throwsFormatException,
    );
    expect(
      () => PodcastCaptionTimeline.parse(
        document,
        durationUs: 2000000,
        expectedLanguage: 'en',
      ),
      throwsFormatException,
    );
  });
  test(
    'legacy captions cannot be mistaken for identity-validated captions',
    () {
      expect(
        () => PodcastCaptionTimeline.parse(
          '{"segments":[]}',
          durationUs: 1000000,
          expectedVideoId: 'abcdefghijk',
        ),
        throwsFormatException,
      );
    },
  );
}
