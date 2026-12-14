import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muses/features/podcasts/application/podcasty_import_provider.dart';
import 'package:muses/features/podcasts/data/imports/podcasty_models.dart';
import 'package:muses/providers/music_player_provider.dart';
import 'package:muses/services/media_kind.dart';
import 'package:muses/services/playable_media.dart';

const _episode = ImportedPodcastEpisode(
  episodeId: 'episode',
  podcastId: 'show',
  title: 'Downloaded episode',
  channelName: 'Show',
  sourceUrl: 'https://example.com/episode',
  sourceType: 'youtube',
  localAudioPath: '/podcasts/episode.mp3',
  importedAtMs: 1,
);

class _Imports extends PodcastyImportNotifier {
  @override
  PodcastyLibraryState build() => const PodcastyLibraryState();

  void finishLoading() {
    state = const PodcastyLibraryState(isLoaded: true, episodes: [_episode]);
  }
}

void main() {
  test(
    'restored imported episode keeps podcast caption routing without display tags',
    () async {
      const original = PlayableMedia(
        id: 'episode',
        source: '/podcasts/episode.mp3',
        title: 'Downloaded episode',
        artist: 'Show',
        kind: MediaKind.episode,
        displayMetadata: {'importedPodcast': true},
      );
      final restored = PlayableMedia.fromJson(original.toJson())!;
      // Reproduce the real session boundary that discarded the old routing flag.
      expect(restored.displayMetadata['importedPodcast'], isNull);
      final imports = _Imports();
      final container = ProviderContainer(
        overrides: [
          currentMediaItemProvider.overrideWithBuild(
            (ref, notifier) => Stream<MediaItem?>.value(restored.toMediaItem()),
          ),
          podcastyImportProvider.overrideWith(() => imports),
        ],
      );
      addTearDown(container.dispose);
      final subscription = container.listen(
        currentImportedPodcastProvider,
        (_, _) {},
      );
      addTearDown(subscription.close);
      await container.read(currentMediaItemProvider.future);
      expect(container.read(currentImportedPodcastProvider), isNull);
      imports.finishLoading();
      expect(container.read(currentImportedPodcastProvider), same(_episode));
    },
  );

  for (final kind in [MediaKind.song, MediaKind.episode]) {
    test(
      'does not route an unrelated ${kind.name} to downloaded captions',
      () async {
        final imports = _Imports();
        final container = ProviderContainer(
          overrides: [
            currentMediaItemProvider.overrideWithBuild(
              (ref, notifier) => Stream<MediaItem?>.value(
                MediaItem(
                  id: 'other',
                  title: 'Other',
                  extras: {
                    'kind': kind.name,
                    'source': kind == MediaKind.song
                        ? _episode.localAudioPath
                        : '/other.mp3',
                    'displayMetadata': {'importedPodcast': true},
                  },
                ),
              ),
            ),
            podcastyImportProvider.overrideWith(() => imports),
          ],
        );
        addTearDown(container.dispose);
        final subscription = container.listen(
          currentImportedPodcastProvider,
          (_, _) {},
        );
        addTearDown(subscription.close);
        container.read(podcastyImportProvider);
        imports.finishLoading();
        await container.read(currentMediaItemProvider.future);
        expect(container.read(currentImportedPodcastProvider), isNull);
      },
    );
  }
}
