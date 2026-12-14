import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muses/features/podcasts/application/podcast_caption_timeline.dart';
import 'package:muses/features/podcasts/application/podcasty_import_provider.dart';
import 'package:muses/features/podcasts/data/imports/podcasty_models.dart';
import 'package:muses/features/podcasts/presentation/widgets/podcast_caption_section.dart';
import 'package:muses/features/podcasts/presentation/widgets/podcast_import_wording.dart';

const _episode = ImportedPodcastEpisode(
  episodeId: 'yt_abcdefghijk',
  podcastId: 'channel',
  title: 'Episode',
  channelName: 'Channel',
  sourceUrl: 'https://www.youtube.com/watch?v=abcdefghijk',
  sourceType: 'youtube',
  videoId: 'abcdefghijk',
  localAudioPath: '/audio/Episode_abcdefghijk.mp3',
  importedAtMs: 1,
);

class _Importer extends PodcastyImportNotifier {
  _Importer(this._jobs);
  final Map<String, PodcastImportJobState> _jobs;
  int _downloads = 0;

  @override
  PodcastyLibraryState build() => PodcastyLibraryState(
    isLoaded: true,
    episodes: const [_episode],
    jobs: _jobs,
  );

  @override
  Future<ImportedPodcastEpisode> extractCaptionsAgain(
    ImportedPodcastEpisode episode, {
    String? preferredLanguage,
    String? preferredTrackId,
  }) async {
    _downloads++;
    expect(preferredLanguage, isNull);
    expect(preferredTrackId, isNull);
    await Future<void>.delayed(Duration.zero);
    return episode;
  }
}

(_Importer, PodcastyImportNotifier) _start([
  Map<String, PodcastImportJobState> jobs = const {},
]) {
  final importer = _Importer(jobs);
  final container = ProviderContainer(
    overrides: [podcastyImportProvider.overrideWith(() => importer)],
  );
  addTearDown(container.dispose);
  return (importer, container.read(podcastyImportProvider.notifier));
}

void main() {
  test(
    'asking twice shares one download, and a later request starts anew',
    () async {
      final (importer, notifier) = _start();
      await Future.wait([
        notifier.downloadOriginalCaptions(_episode),
        notifier.downloadOriginalCaptions(_episode),
      ]);
      expect(importer._downloads, 1);
      await notifier.downloadOriginalCaptions(_episode);
      expect(importer._downloads, 2);
    },
  );

  test('a running import of the episode owns its captions', () {
    PodcastImportJobState job(String status) => PodcastImportJobState(
      jobId: 'job',
      title: 'Episode',
      sourceType: 'youtube',
      status: status,
      requestArgs: const {
        'url': 'https://youtu.be/abcdefghijk',
        'episodeId': 'yt_abcdefghijk',
      },
    );
    final (_, running) = _start({'job': job('running')});
    expect(running.isPreparingCaptions(_episode), isTrue);
    final (_, failed) = _start({'job': job('failed')});
    expect(failed.isPreparingCaptions(_episode), isFalse);
  });

  test('a publisher LRC becomes a timeline that lasts line to line', () {
    final timeline = PodcastCaptionTimeline.parse(
      podcastCaptionJsonFromLrc('[00:01.00]First\n[00:03.50]Second'),
      durationUs: 8000000,
    );
    expect(timeline.cues.map((cue) => cue.text), ['First', 'Second']);
    expect(timeline.cues.first.endUs, 3500000);
    expect(timeline.cues.last.endUs, 8000000);
    expect(jsonDecode(podcastCaptionJsonFromLrc('')), {'segments': <Object>[]});
  });

  test('caption failures are told in plain words', () {
    expect(
      podcastCaptionFailure(
        PlatformException(
          code: 'CAPTION_FAILED',
          message:
              'YouTube has no auto-generated captions in the original language.',
        ),
      ),
      'YouTube has no original auto-generated captions for this podcast.',
    );
    expect(
      podcastCaptionFailure(StateError('HTTP 429')),
      startsWith('Captions could not be downloaded.'),
    );
  });
}
