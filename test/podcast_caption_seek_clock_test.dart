import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:muses/features/podcasts/application/podcast_caption_sync_engine.dart';
import 'package:muses/features/podcasts/application/podcast_caption_timeline.dart';

void main() {
  late PodcastCaptionSyncEngine engine;
  setUp(() {
    engine = PodcastCaptionSyncEngine();
    engine.load(
      'episode',
      PodcastCaptionTimeline.parse(
        jsonEncode({
          'segments': [
            {
              'startMs': 1000,
              'endMs': 3000,
              'text': 'Before seek',
              'words': [
                {'startMs': 1000, 'text': 'Before'},
                {'startMs': 2000, 'text': 'seek'},
              ],
            },
            {
              'startMs': 6000,
              'endMs': 9000,
              'text': 'After seek',
              'words': [
                {'startMs': 6000, 'text': 'After'},
                {'startMs': 7000, 'text': 'seek'},
              ],
            },
          ],
        }),
        durationUs: 10000000,
      ),
    );
  });
  tearDown(() => engine.dispose());

  PodcastPlaybackClockSample sample(
    int seconds, {
    String episode = 'episode',
  }) => PodcastPlaybackClockSample(
    episodeId: episode,
    positionUs: seconds * 1000000,
    playing: false,
    buffering: false,
    speed: 1,
  );

  for (final target in [2, 7]) {
    test(
      'paused seek to $target rejects old read and refreshes without a tick',
      () async {
        final old = Completer<PodcastPlaybackClockSample?>();
        final seen = <int>[];
        engine.clock.addListener(
          () => seen.add(engine.clock.value!.positionUs),
        );
        final pending = engine.refreshClock(() => old.future);
        final seek = engine.refreshClock(
          () async => sample(target),
          transportChanged: true,
        );
        old.complete(sample(target == 2 ? 7 : 2));
        await Future.wait([pending, seek]);
        expect(seen, [target * 1000000]);
        expect(engine.selection.value.cueIndex, target == 2 ? 0 : 1);
        expect(engine.selection.value.wordIndex, 1);
      },
    );
  }

  test(
    'rapid seeks coalesce to latest native position with one read at a time',
    () async {
      final old = Completer<PodcastPlaybackClockSample?>();
      var reads = 0;
      final pending = engine.refreshClock(() {
        reads++;
        return old.future;
      });
      for (final target in [7, 2, 8]) {
        unawaited(
          engine.refreshClock(() async {
            reads++;
            return sample(target);
          }, transportChanged: true),
        );
      }
      old.complete(sample(1));
      await pending;
      expect(reads, 2);
      expect(engine.clock.value!.positionUs, 8000000);
      expect(engine.selection.value.cueIndex, 1);
    },
  );

  test(
    'ordinary polling publishes samples while another read is queued',
    () async {
      final first = Completer<PodcastPlaybackClockSample?>();
      final second = Completer<PodcastPlaybackClockSample?>();
      final seen = <int>[];
      engine.clock.addListener(() {
        seen.add(engine.clock.value!.positionUs);
        expect(engine.selection.value.cueIndex, seen.last < 6000000 ? 0 : 1);
      });
      final pending = engine.refreshClock(() => first.future);
      unawaited(engine.refreshClock(() => second.future));
      first.complete(sample(2));
      await Future<void>.delayed(Duration.zero);
      expect(seen, [2000000]);
      second.complete(sample(7));
      await pending;
      expect(seen, [2000000, 7000000]);
    },
  );

  test('reload during a native read uses the new episode reader', () async {
    final old = Completer<PodcastPlaybackClockSample?>();
    final pending = engine.refreshClock(() => old.future);
    engine.load('new-episode', engine.timeline!);
    unawaited(
      engine.refreshClock(() async => sample(7, episode: 'new-episode')),
    );
    old.complete(sample(2));
    await pending;
    expect(engine.clock.value!.episodeId, 'new-episode');
    expect(engine.selection.value.cueIndex, 1);
  });

  test('dispose during a read rejects its result', () async {
    final old = Completer<PodcastPlaybackClockSample?>();
    var notifications = 0;
    engine.clock.addListener(() => notifications++);
    final pending = engine.refreshClock(() => old.future);
    engine.dispose();
    old.complete(sample(7));
    await pending;
    expect(notifications, 0);
  });
}
