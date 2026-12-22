import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muses/features/metadata_enrichment/application/background_metadata_enrichment_service.dart';
import 'package:muses/features/metadata_enrichment/data/metadata_cleaner.dart';
import 'package:muses/features/metadata_enrichment/data/metadata_matcher.dart';
import 'package:muses/features/metadata_enrichment/data/metadata_provider_bootstrap.dart';
import 'package:muses/services/library_database.dart';
import 'package:muses/services/metadata_persistence_service.dart';

LocalLibraryItem _item({
  String id = 'track-1',
  String title = 'Blinding Lights',
  String artist = 'The Weeknd',
  String album = '',
  String filePath = '/storage/emulated/0/Music/track.flac',
  String? genre,
  String? releaseDate,
  String? isrc,
  String? coverPath,
  int duration = 200,
}) => LocalLibraryItem(
  id: id,
  trackName: title,
  artistName: artist,
  albumName: album,
  filePath: filePath,
  fileModTime: 1700000000,
  scannedAt: DateTime(2026, 12, 15),
  genre: genre,
  releaseDate: releaseDate,
  isrc: isrc,
  coverPath: coverPath,
  duration: duration,
);

void main() {
  group('MetadataCleaner', () {
    test(
      'strips URLs, PagalWorld, MassTamilan, bitrates, codecs, and promo tags',
      () {
        expect(
          MetadataCleaner.clean('Blinding Lights [PagalWorld.com] (320kbps)'),
          'Blinding Lights',
        );
        expect(
          MetadataCleaner.clean(
            'Kesariya (MassTamilan.dev) (Official Music Video)',
          ),
          'Kesariya',
        );
        expect(
          MetadataCleaner.clean('Shape of You - www.SongsPK.info [FLAC 24bit]'),
          'Shape of You',
        );
        expect(
          MetadataCleaner.clean('Nee Korinaal- MassTamilan.com'),
          'Nee Korinaal',
        );
        expect(
          MetadataCleaner.clean('Nee Korinaal - MassTamilan.so'),
          'Nee Korinaal',
        );
        expect(
          MetadataCleaner.clean(
            'Track Name https://mp3juice.cc/song (Lyric Video)',
          ),
          'Track Name',
        );

        final allCleaned = MetadataCleaner.cleanAllNoisyTags({
          'title': 'Nee Korinaal- MassTamilan.com',
          'artist': 'Karthik - www.MassTamilan.dev',
          'album': '180 [MassTamilan.com]',
          'album_artist': 'Sharreth - SongsPK.info',
          'composer': 'Sharreth (PagalWorld.com)',
          'publisher': 'MassTamilan.com',
          'label': 'Think Music - MassTamilan.fm',
          'copyright': 'Downloaded from MassTamilan.com',
          'comment': 't.me/tamilmp3 MassTamilan.com',
        });
        expect(allCleaned['title'], 'Nee Korinaal');
        expect(allCleaned['artist'], 'Karthik');
        expect(allCleaned['album'], '180');
        expect(allCleaned['album_artist'], 'Sharreth');
        expect(allCleaned['composer'], 'Sharreth');
        expect(allCleaned['publisher'], '');
        expect(allCleaned['label'], 'Think Music');
        expect(allCleaned['copyright'], '');
        expect(allCleaned['comment'], '');
      },
    );

    test(
      'preserves Tamil, Sinhala, Unicode, and Live/Remix/Acoustic/Remastered',
      () {
        expect(
          MetadataCleaner.clean('காதல் ரோஜாவே [MassTamilan.dev] (320kbps)'),
          'காதல் ரோஜாவே',
        );
        expect(
          MetadataCleaner.clean('සඳරේණු වෑහෙනා (Official Audio) [MP3]'),
          'සඳරේණු වෑහෙනා',
        );
        expect(
          MetadataCleaner.clean('Cruel Summer (Live) [DownloadMing.SE]'),
          'Cruel Summer (Live)',
        );
        expect(
          MetadataCleaner.clean('Lover (Remix) [PagalWorld.com]'),
          'Lover (Remix)',
        );
        expect(
          MetadataCleaner.clean('Hotel California (Acoustic) (24bit)'),
          'Hotel California (Acoustic)',
        );
      },
    );

    test(
      'extracts artist and title from filename-only and Tamil/Sinhala paths',
      () {
        final parsed = MetadataCleaner.extractFromFilename(
          '/Music/01 - The Weeknd - Blinding Lights [PagalWorld.com].mp3',
        );
        expect(parsed.artist, 'The Weeknd');
        expect(parsed.title, 'Blinding Lights');

        final tamil = MetadataCleaner.extractFromFilename(
          '/Music/காதல் ரோஜாவே [MassTamilan.dev].flac',
        );
        expect(tamil.title, 'காதல் ரோஜாவே');

        final sinhala = MetadataCleaner.extractFromFilename(
          '/Music/සඳරේණු වෑහෙනා (320kbps).m4a',
        );
        expect(sinhala.title, 'සඳරේණු වෑහෙනා');
      },
    );

    test('supports MP3, FLAC, M4A, AAC, OGG formats', () {
      expect(MetadataCleaner.isSupportedTagWriteFormat('/a/b.mp3'), isTrue);
      expect(MetadataCleaner.isSupportedTagWriteFormat('/a/b.flac'), isTrue);
      expect(MetadataCleaner.isSupportedTagWriteFormat('/a/b.m4a'), isTrue);
      expect(MetadataCleaner.isSupportedTagWriteFormat('/a/b.aac'), isTrue);
      expect(MetadataCleaner.isSupportedTagWriteFormat('/a/b.ogg'), isTrue);
      expect(MetadataCleaner.isSupportedTagWriteFormat('/a/b.txt'), isFalse);
    });
  });

  group('MetadataProviderBootstrap verification', () {
    test('requests the raw catalog from the GitHub contents API', () async {
      final client = MockClient((request) async {
        expect(request.url.host, 'api.github.com');
        expect(
          request.url.path,
          '/repositories/1132936528/contents/registry.json',
        );
        expect(request.url.queryParameters['ref'], 'main');
        expect(request.headers['accept'], 'application/vnd.github.raw+json');
        return http.Response(
          jsonEncode({
            'extensions': [
              {
                'id': 'apple-music',
                'version': '1.0',
                'download_url': 'https://example.com/provider.zip',
                'sha256': 'a' * 64,
              },
            ],
          }),
          200,
        );
      });
      addTearDown(client.close);
      final catalog = await MetadataProviderBootstrap.fetchCompatibleCatalog(
        client: client,
      );
      expect(catalog.single.id, 'apple-music');
    });

    test(
      'orders Apple Music #1, Spotify #2, YouTube Music #3, Deezer #4, excludes jellyfin',
      () {
        final ordered = MetadataProviderBootstrap.orderProvidersByPriority({
          'deezer',
          'jellyfin',
          'spotify-web',
          'jiosaavn',
          'apple-music',
          'ytmusic-spotiflac',
        });
        expect(ordered, [
          'apple-music',
          'spotify-web',
          'ytmusic-spotiflac',
          'deezer',
          'jiosaavn',
        ]);
      },
    );

    test('verifies SHA-256 and manifest metadata_provider capability', () {
      final archive = Archive()
        ..addFile(
          ArchiveFile.string(
            'manifest.json',
            jsonEncode({
              'id': 'apple-music',
              'type': ['metadata_provider'],
              'permissions': {
                'network': ['api.music.apple.com'],
              },
            }),
          ),
        );
      final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));
      final goodSha = sha256.convert(zipBytes).toString();

      expect(
        MetadataProviderBootstrap.verifyPackageIntegrityAndManifest(
          zipBytes,
          expectedSha256: goodSha,
        ),
        isTrue,
      );
      expect(
        MetadataProviderBootstrap.verifyPackageIntegrityAndManifest(
          zipBytes,
          expectedSha256: '0' * 64,
        ),
        isFalse,
      );
    });
  });

  group('BackgroundMetadataEnrichmentService sequential priority & merging', () {
    test(
      'queries Apple Music first and stops early when Apple Music is complete',
      () async {
        final written = <MetadataSaveRequest>[];
        final dbUpdates = <LocalLibraryItem>[];
        final service = BackgroundMetadataEnrichmentService(
          isOnline: () async => true,
          readTags: (_) async => {
            'title': 'Blinding Lights [PagalWorld.com]',
            'artist': 'The Weeknd',
          },
          searchProvider: (providerId, query, {int limit = 6}) async {
            if (providerId == 'apple-music') {
              return [
                {
                  'name': 'Blinding Lights',
                  'artists': 'The Weeknd',
                  'album_name': 'After Hours',
                  'album_artist': 'The Weeknd',
                  'genre': 'Pop',
                  'release_date': '2020-03-20',
                  'track_number': 9,
                  'disc_number': 1,
                  'isrc': 'USUG11904206',
                  'composer': 'Abel Tesfaye',
                  'label': 'XO / Republic',
                  'images': 'https://is1-ssl.mzstatic.com/cover.jpg',
                  'duration_ms': 200040,
                },
              ];
            }
            return const [];
          },
          downloadArtwork: (_) async => File('/tmp/mock_art.jpg'),
          writeTags: (req) async {
            written.add(req);
            return const MetadataSaveResult.saved();
          },
          updateDatabase: (updated, _) async => dbUpdates.add(updated),
        );

        final result = await service.enrichTrack(
          _item(
            title: 'Blinding Lights [PagalWorld.com]',
            artist: 'The Weeknd',
            filePath: '/Music/blinding.mp3',
          ),
          providers: const ['apple-music', 'spotify-web', 'deezer'],
        );

        expect(result.outcome, TrackEnrichmentOutcome.enriched);
        expect(result.queriedProviders, ['apple-music']);
        expect(written.single.metadata['title'], 'Blinding Lights');
        expect(written.single.metadata['isrc'], 'USUG11904206');
        expect(written.single.metadata['genre'], 'Pop');
        expect(written.single.selectedCoverPath, '/tmp/mock_art.jpg');
        expect(written.single.preserveUnspecifiedTags, isTrue);
        expect(dbUpdates.single.isrc, 'USUG11904206');
      },
    );

    test(
      'falls back to Spotify #2 for missing ISRC/artwork only when same recording verified',
      () async {
        final written = <MetadataSaveRequest>[];
        final service = BackgroundMetadataEnrichmentService(
          isOnline: () async => true,
          readTags: (_) async => {'title': 'Lover', 'artist': 'Taylor Swift'},
          searchProvider: (providerId, query, {int limit = 6}) async {
            if (providerId == 'apple-music') {
              return [
                {
                  'name': 'Lover',
                  'artists': 'Taylor Swift',
                  'album_name': 'Lover',
                  'genre': 'Pop',
                  'release_date': '2019-08-23',
                  'duration_ms': 221000,
                },
              ];
            }
            if (providerId == 'spotify-web') {
              return [
                {
                  'name': 'Lover',
                  'artists': 'Taylor Swift',
                  'album_name': 'Lover',
                  'isrc': 'USUG11901473',
                  'images': 'https://i.scdn.co/image/cover',
                  'duration_ms': 221300,
                },
              ];
            }
            return const [];
          },
          downloadArtwork: (_) async => File('/tmp/spotify_art.jpg'),
          writeTags: (req) async {
            written.add(req);
            return const MetadataSaveResult.saved();
          },
          updateDatabase: (_, _) async {},
        );

        final result = await service.enrichTrack(
          _item(title: 'Lover', artist: 'Taylor Swift', duration: 221),
          providers: const ['apple-music', 'spotify-web', 'deezer'],
        );

        expect(result.outcome, TrackEnrichmentOutcome.enriched);
        expect(result.queriedProviders, ['apple-music', 'spotify-web']);
        expect(result.plan?.primaryProviderId, 'apple-music');
        expect(result.plan?.contributingProviders, [
          'apple-music',
          'spotify-web',
        ]);
        expect(written.single.metadata['isrc'], 'USUG11901473');
        expect(written.single.metadata['genre'], 'Pop');
        expect(written.single.selectedCoverPath, '/tmp/spotify_art.jpg');
      },
    );

    test(
      'rejects live/remix mismatch and preserves clean existing metadata & manual edits',
      () async {
        final service = BackgroundMetadataEnrichmentService(
          isOnline: () async => true,
          readTags: (_) async => {
            'title': 'Cruel Summer',
            'artist': 'Taylor Swift',
          },
          searchProvider: (providerId, query, {int limit = 6}) async => [
            {
              'name': 'Cruel Summer (Live from Paris)',
              'artists': 'Taylor Swift',
              'isrc': 'USUG12399999',
              'duration_ms': 210000,
            },
            {
              'name': 'Cruel Summer (Remix)',
              'artists': 'Taylor Swift',
              'isrc': 'USUG12388888',
              'duration_ms': 210000,
            },
          ],
          writeTags: (_) async => const MetadataSaveResult.saved(),
          updateDatabase: (_, _) async {},
        );

        final mismatch = await service.enrichTrack(
          _item(title: 'Cruel Summer', artist: 'Taylor Swift'),
          providers: const ['apple-music', 'spotify-web'],
        );
        expect(mismatch.outcome, TrackEnrichmentOutcome.noReliableMatch);

        // Already complete clean track skips network calls entirely.
        var queried = false;
        final cleanService = BackgroundMetadataEnrichmentService(
          isOnline: () async => true,
          readTags: (_) async => {
            'title': 'Blinding Lights',
            'artist': 'The Weeknd',
            'album': 'After Hours',
            'genre': 'Pop',
            'year': '2020',
            'isrc': 'USUG11904206',
            'has_cover': true,
          },
          searchProvider: (_, _, {int limit = 6}) async {
            queried = true;
            return const [];
          },
        );
        final cleanResult = await cleanService.enrichTrack(
          _item(
            title: 'Blinding Lights',
            artist: 'The Weeknd',
            album: 'After Hours',
            genre: 'Pop',
            releaseDate: '2020',
            isrc: 'USUG11904206',
            coverPath: '/cache/cover.jpg',
          ),
          providers: const ['apple-music'],
        );
        expect(cleanResult.outcome, TrackEnrichmentOutcome.alreadyClean);
        expect(queried, isFalse);

        // Manually edited fields are never overwritten.
        final plan = MetadataMatcher.buildMergePlan(
          existingTags: const {
            'title': 'My Custom Title',
            'artist': 'The Weeknd',
          },
          hasValidArtwork: true,
          orderedMatches: const [
            (
              candidate: ProviderTrackCandidate(
                providerId: 'apple-music',
                title: 'Official Title',
                artist: 'The Weeknd',
                album: 'After Hours',
              ),
              score: 100,
            ),
          ],
          manuallyEditedFields: const {'title'},
        );
        expect(plan.fieldsToWrite.containsKey('title'), isFalse);
        expect(plan.fieldsToWrite['album'], 'After Hours');
      },
    );

    test(
      'skips network when offline and validates image magic bytes',
      () async {
        final service = BackgroundMetadataEnrichmentService(
          isOnline: () async => false,
        );
        final res = await service.enrichTrack(
          _item(title: 'Song'),
          providers: const ['apple-music'],
        );
        expect(res.outcome, TrackEnrichmentOutcome.skippedOffline);

        expect(
          BackgroundMetadataEnrichmentService.isValidImageBytes(
            Uint8List.fromList([0xFF, 0xD8, 0xFF, ...List.filled(40, 0)]),
          ),
          isTrue,
        );
        expect(
          BackgroundMetadataEnrichmentService.isValidImageBytes(
            Uint8List.fromList([0x00, 0x01, 0x02, 0x03]),
          ),
          isFalse,
        );
      },
    );
  });
}
