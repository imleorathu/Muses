import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:muses/features/podcasts/application/podcast_caption_timeline.dart';
import 'package:muses/features/podcasts/application/podcast_caption_sync_engine.dart';

PodcastCaptionTimeline timeline(
  List<Map<String, Object?>> segments, {
  int durationUs = 10000000,
}) => PodcastCaptionTimeline.parse(
  jsonEncode({'segments': segments}),
  durationUs: durationUs,
);

void main() {
  test('rolling captions move forward and finish each word in time', () {
    final t = timeline([
      {
        'startMs': 0,
        'endMs': 5000,
        'text': 'statistics on',
        'words': [
          {'startMs': 800, 'text': 'statistics'},
          {'startMs': 1600, 'text': 'on'},
        ],
      },
      {'startMs': 2000, 'endMs': 3000, 'text': 'youth'},
    ]);
    // The older cue is still inside its interval, but its line is over.
    expect(t.lineAt(1999999), 0);
    expect(t.lineAt(2000000), 1);
    expect(t.lineAt(4000000), 1);
    // A pause keeps the last line instead of showing none.
    expect(t.lineAt(9000000), 1);
    expect(t.wordEndUs(0, 0), 1600000);
    expect(t.wordEndUs(0, 1), 2000000);
  });
  test('a word before a pause does not sweep over the silence', () {
    final t = timeline([
      {
        'startMs': 0,
        'endMs': 9000,
        'text': 'access. It',
        'words': [
          {'startMs': 0, 'text': 'access.'},
          {'startMs': 5000, 'text': 'It'},
        ],
      },
    ]);
    expect(t.wordEndUs(0, 0), 900000);
    expect(t.cues.single.words.last.startUs, 5000000);
  });
  test('retains cue separators without changing source word timestamps', () {
    final t = timeline([
      {
        'startMs': 1000,
        'endMs': 4000,
        'text': 'One two, three.',
        'words': [
          {'startMs': 1000, 'text': 'One'},
          {'startMs': 1500, 'text': 'two,'},
          {'startMs': 2000, 'text': 'three.'},
        ],
      },
    ]);
    expect(
      t.cues.single.words.map((word) => word.text).join(),
      'One two, three.',
    );
    expect(t.cues.single.words.map((word) => word.startUs), [
      1000000,
      1500000,
      2000000,
    ]);
    expect(t.at(1500000).wordIndex, 1);
  });
  test(
    'preserves milliseconds precisely, boundaries and genuine word chunks',
    () {
      final t = timeline([
        {
          'startMs': 1234,
          'endMs': 4000,
          'text': 'One two',
          'words': [
            {'startMs': 1234, 'text': 'One'},
            {'startMs': 1567, 'text': 'two'},
          ],
        },
      ]);
      expect(t.at(1233999), PodcastCaptionSelection.none);
      expect(t.at(1234000).wordIndex, 0);
      expect(t.at(1566999).wordIndex, 0);
      expect(t.at(1567000).wordIndex, 1);
      expect(t.at(4000000), PodcastCaptionSelection.none);
    },
  );
  test('finds active older overlaps after the newest interval ends', () {
    final t = timeline([
      {'startMs': 1000, 'endMs': 5000, 'text': 'A'},
      {'startMs': 2000, 'endMs': 2500, 'text': 'B'},
    ]);
    expect(t.at(2200000).cueIndex, 1);
    expect(t.at(3000000).cueIndex, 0);
    expect(t.at(5000000), PodcastCaptionSelection.none);
  });
  test('line-only timing is not converted into invented word timing', () {
    final t = timeline([
      {'startMs': 100, 'endMs': 400, 'text': 'A complete sentence'},
    ]);
    expect(t.at(200000).cueIndex, 0);
    expect(t.at(200000).wordIndex, -1);
  });
  test('validates malformed timing and keeps source JSON untouched', () {
    final raw = jsonEncode({
      'segments': [
        {'startMs': -1, 'endMs': 300, 'text': 'negative'},
        {'startMs': 100, 'endMs': 80, 'text': 'backwards'},
        {'startMs': 200, 'endMs': 300, 'text': 'valid'},
        {'startMs': 200, 'endMs': 300, 'text': 'valid'},
        {'startMs': 20000, 'endMs': 30000, 'text': 'outside audio'},
      ],
    });
    final t = PodcastCaptionTimeline.parse(raw, durationUs: 1000000);
    expect(t.cues.length, 1);
    expect(t.validationIssues, contains('duplicate_segment'));
    final original = jsonDecode(raw) as Map<String, Object?>;
    expect((original['segments']! as List<Object?>).length, 5);
  });
  test('unknown ends use a real next start or known audio duration', () {
    final t = timeline([
      {'startMs': 100, 'text': 'A'},
      {'startMs': 800, 'text': 'B'},
    ], durationUs: 2000000);
    expect(t.cues[0].endUs, 800000);
    expect(t.cues[1].endUs, 2000000);
  });
  test(
    '10,000-cue index agrees with interval lookup through gaps and overlaps',
    () {
      final t = timeline([
        for (var i = 0; i < 10000; i++)
          {
            'startMs': i * 100,
            'endMs': i * 100 + (i.isEven ? 150 : 20),
            'text': '$i',
          },
      ], durationUs: 1100000000);
      for (var p = 0; p < 1000000000; p += 7919000) {
        var expected = -1;
        for (var i = 0; i < t.cues.length; i++) {
          if (t.cues[i].startUs <= p && t.cues[i].endUs > p) expected = i;
        }
        expect(t.at(p).cueIndex, expected);
      }
    },
  );
  test(
    'clock selection uses media position at every speed, pause and buffering',
    () {
      final t = timeline([
        {
          'startMs': 1000,
          'endMs': 4000,
          'text': 'A B',
          'words': [
            {'startMs': 1000, 'text': 'A'},
            {'startMs': 2000, 'text': 'B'},
          ],
        },
      ]);
      final engine = PodcastCaptionSyncEngine();
      addTearDown(engine.dispose);
      engine.load('episode', t);
      for (final speed in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]) {
        engine.accept(
          PodcastPlaybackClockSample(
            episodeId: 'episode',
            positionUs: 2100000,
            playing: true,
            buffering: false,
            speed: speed,
          ),
          generation: engine.generation,
        );
        expect(engine.selection.value.wordIndex, 1);
        engine.accept(
          PodcastPlaybackClockSample(
            episodeId: 'episode',
            positionUs: 1999999,
            playing: false,
            buffering: true,
            speed: speed,
          ),
          generation: engine.generation,
        );
        expect(
          engine.selection.value.wordIndex,
          0,
        ); // A sub-ms backward seek is immediate.
      }
    },
  );
  test(
    'late responses, including reloads of the same episode, cannot change selection',
    () {
      final t = timeline([
        {'startMs': 0, 'endMs': 1000, 'text': 'A'},
      ]);
      final e = PodcastCaptionSyncEngine();
      addTearDown(e.dispose);
      e.load('one', t);
      final old = e.generation;
      e.load('two', t);
      e.accept(
        const PodcastPlaybackClockSample(
          episodeId: 'one',
          positionUs: 100,
          playing: true,
          buffering: false,
          speed: 1,
        ),
        generation: old,
      );
      expect(e.selection.value, PodcastCaptionSelection.none);
      final second = e.generation;
      e.load('two', t);
      e.accept(
        const PodcastPlaybackClockSample(
          episodeId: 'two',
          positionUs: 100,
          playing: true,
          buffering: false,
          speed: 1,
        ),
        generation: second,
      );
      expect(e.selection.value, PodcastCaptionSelection.none);
    },
  );
  test('episode adjustment is separate and never scales source timestamps', () {
    final t = timeline([
      {'startMs': 1000, 'endMs': 2000, 'text': 'A'},
    ]);
    expect(t.at(1050000, adjustmentUs: 100000), PodcastCaptionSelection.none);
    expect(t.at(1100000, adjustmentUs: 100000).cueIndex, 0);
    expect(t.cues.single.startUs, 1000000);
  });
}
