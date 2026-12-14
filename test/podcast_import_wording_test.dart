import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muses/features/podcasts/application/podcast_lock_screen_captions.dart';
import 'package:muses/features/podcasts/data/imports/podcasty_models.dart';
import 'package:muses/features/podcasts/presentation/widgets/podcast_import_wording.dart';
import 'package:muses/models/settings.dart';

PodcastImportJobState _job({
  String? technicalState,
  double? audioFraction,
  bool audioReady = false,
  String? captionState,
  String status = 'running',
  String? errorMessage,
  int stageIndex = 4,
  int downloadedBytes = 0,
  int totalBytes = 0,
}) => PodcastImportJobState(
  jobId: 'job',
  title: 'Episode',
  sourceType: 'youtube',
  requestArgs: const {},
  technicalState: technicalState,
  audioFraction: audioFraction,
  audioReady: audioReady,
  captionState: captionState,
  status: status,
  errorMessage: errorMessage,
  stageIndex: stageIndex,
  downloadedBytes: downloadedBytes,
  totalBytes: totalBytes,
);

void main() {
  group('podcast import wording', () {
    test('never says downloading', () {
      final lines = [
        for (final state in [
          PodcastImportStates.analyzing,
          PodcastImportStates.preparingAudio,
          PodcastImportStates.verifyingFiles,
          PodcastImportStates.savingEpisode,
          PodcastImportStates.readyForOfflinePlayback,
        ])
          podcastImportHeadline(_job(technicalState: state)),
        for (var stage = 1; stage <= 10; stage++)
          podcastImportHeadline(_job(stageIndex: stage)),
      ];
      for (final line in lines) {
        expect(line.toLowerCase(), isNot(contains('download')));
      }
    });

    test('shows a percentage only when the engine measured one', () {
      final unknown = _job(technicalState: PodcastImportStates.preparingAudio);
      expect(podcastImportAudioFraction(unknown), isNull);
      expect(podcastImportAudioLine(unknown), 'Getting audio ready...');

      final measured = _job(
        technicalState: PodcastImportStates.preparingAudio,
        audioFraction: 0.347,
      );
      expect(podcastImportAudioLine(measured), 'Getting audio ready... 34%');

      final ready = _job(audioReady: true);
      expect(podcastImportAudioFraction(ready), 1);
      expect(
        podcastImportAudioLine(ready),
        'Audio ready for offline playback.',
      );
    });

    test('byte-counted imports report their bytes', () {
      final job = _job(stageIndex: 4, downloadedBytes: 25, totalBytes: 100);
      expect(podcastImportAudioFraction(job), 0.25);
    });

    test('captions keep their own line', () {
      expect(podcastImportCaptionLine(_job()), isNull);
      expect(
        podcastImportCaptionLine(
          _job(captionState: PodcastImportStates.extractingCaptions),
        ),
        'Preparing podcast captions...',
      );
      expect(
        podcastImportCaptionLine(
          _job(captionState: PodcastImportStates.captionsReady),
        ),
        'Captions ready.',
      );
      expect(
        podcastImportCaptionLine(
          _job(captionState: PodcastImportStates.captionsUnavailable),
        ),
        'Captions unavailable. The podcast will play without them.',
      );
    });

    test('failures hide the engine message', () {
      final job = _job(
        status: 'failed',
        errorMessage: 'Audio download failed (HTTP 403)',
      );
      final line = podcastImportHeadline(job);
      expect(line, isNot(contains('HTTP')));
      expect(line, contains('YouTube'));
      expect(
        podcastImportFailure(
          _job(status: 'failed', errorMessage: 'java.lang.Weird'),
        ),
        'The podcast could not be prepared for offline playback. Try again.',
      );
    });
  });

  group('podcast lock screen captions', () {
    test('only imported podcast episodes are read', () {
      expect(isImportedPodcastEpisode(null), isFalse);
      expect(
        isImportedPodcastEpisode(const MediaItem(id: 'song', title: 'Song')),
        isFalse,
      );
      expect(
        isImportedPodcastEpisode(
          const MediaItem(
            id: 'rss',
            title: 'Feed episode',
            extras: {'kind': 'episode'},
          ),
        ),
        isFalse,
      );
      expect(
        isImportedPodcastEpisode(
          const MediaItem(
            id: 'yt',
            title: 'Imported episode',
            extras: {
              'kind': 'episode',
              'displayMetadata': {'importedPodcast': true},
            },
          ),
        ),
        isTrue,
      );
      // A restored session drops the display flag.
      expect(
        isImportedPodcastEpisode(
          const MediaItem(
            id: 'yt',
            title: 'Restored episode',
            extras: {
              'kind': 'episode',
              'source':
                  '/data/user/0/com.musesapp.muses/files/muses_podcasts/audio/a.mp3',
            },
          ),
        ),
        isTrue,
      );
    });

    test('the songs setting takes precedence', () {
      PodcastLockScreenCaptions.configure(
        const AppSettings().copyWith(
          podcastLockScreenCaptions: true,
          lockScreenLyrics: false,
        ),
      );
      expect(PodcastLockScreenCaptions.enabled, isTrue);

      PodcastLockScreenCaptions.configure(
        const AppSettings().copyWith(
          podcastLockScreenCaptions: true,
          lockScreenLyrics: true,
        ),
      );
      expect(PodcastLockScreenCaptions.enabled, isFalse);

      PodcastLockScreenCaptions.configure(
        const AppSettings().copyWith(
          podcastLockScreenCaptions: false,
          lockScreenLyrics: false,
        ),
      );
      expect(PodcastLockScreenCaptions.enabled, isFalse);
    });
  });
}
