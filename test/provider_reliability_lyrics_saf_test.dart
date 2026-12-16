import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/features/metadata_enrichment/application/background_metadata_enrichment_service.dart';
import 'package:muses/features/metadata_enrichment/data/lyrics_enrichment_service.dart';
import 'package:muses/features/metadata_enrichment/data/provider_reliability_policy.dart';
import 'package:muses/features/metadata_enrichment/presentation/search_metadata_sheet.dart';
import 'package:muses/features/song_share/data/social_story_share_channel.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/services/library_database.dart';
import 'package:muses/services/metadata_cover_resources.dart';
import 'package:muses/services/metadata_persistence_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });
  group('Test A: Provider reliability, retry policies & fallback', () {
    test(
      'HTTP 429 respects Retry-After and immediately falls back to Spotify',
      () async {
        var now = 1000000;
        final policy = ProviderReliabilityPolicy(nowMs: () => now);
        final written = <MetadataSaveRequest>[];
        final service = BackgroundMetadataEnrichmentService(
          reliabilityPolicy: policy,
          isOnline: () async => true,
          readTags: (_) async => {'title': 'Lover', 'artist': 'Taylor Swift'},
          searchProvider: (providerId, query, {int limit = 6}) async {
            if (providerId == 'apple-music') {
              throw Exception('HTTP 429 Too Many Requests retry-after: 45');
            }
            if (providerId == 'spotify-web') {
              return [
                {
                  'name': 'Lover',
                  'artists': 'Taylor Swift',
                  'album_name': 'Lover',
                  'genre': 'Pop',
                  'release_date': '2019-08-23',
                  'isrc': 'USUG11901473',
                  'duration_ms': 221000,
                },
              ];
            }
            return const [];
          },
          writeTags: (req) async {
            written.add(req);
            return const MetadataSaveResult.saved();
          },
          updateDatabase: (_, _) async {},
        );

        final result = await service.enrichTrack(
          LocalLibraryItem(
            id: 't-429',
            trackName: 'Lover',
            artistName: 'Taylor Swift',
            albumName: '',
            filePath: '/Music/lover.flac',
            fileModTime: 1700000000,
            scannedAt: DateTime(2026, 12, 15),
            coverPath: '/cache/cover.jpg',
            duration: 221,
          ),
          providers: const ['apple-music', 'spotify-web', 'deezer'],
        );

        expect(result.outcome, TrackEnrichmentOutcome.enriched);
        expect(result.queriedProviders, ['apple-music', 'spotify-web']);
        expect(policy.canQueryProvider('apple-music'), isFalse);
        expect(policy.canQueryProvider('spotify-web'), isTrue);

        // After Retry-After (45s), Apple Music becomes available again.
        now += 46000;
        expect(policy.canQueryProvider('apple-music'), isTrue);
      },
    );

    test(
      'HTTP 5xx uses exponential backoff; auth error pauses until config change',
      () {
        var now = 2000000;
        final policy = ProviderReliabilityPolicy(nowMs: () => now);

        policy.recordProviderFailure(
          'apple-music',
          ProviderFailureKind.http5xx,
        );
        expect(policy.canQueryProvider('apple-music'), isFalse);
        now += 29000;
        expect(policy.canQueryProvider('apple-music'), isFalse);
        now += 2000; // 31s > 30s
        expect(policy.canQueryProvider('apple-music'), isTrue);

        // Second consecutive 5xx backs off to 120s.
        policy.recordProviderFailure(
          'apple-music',
          ProviderFailureKind.http5xx,
        );
        now += 60000;
        expect(policy.canQueryProvider('apple-music'), isFalse);
        now += 61000;
        expect(policy.canQueryProvider('apple-music'), isTrue);

        // Auth/config failure stays paused until resetConfigFailures().
        policy.recordProviderFailure(
          'qobuz-web',
          ProviderFailureKind.authOrConfigError,
        );
        now += 3600 * 1000;
        expect(policy.canQueryProvider('qobuz-web'), isFalse);
        policy.resetConfigFailures();
        expect(policy.canQueryProvider('qobuz-web'), isTrue);
      },
    );

    test(
      'deduplicates concurrent identical requests and supports offline positive cache',
      () async {
        var now = 3000000;
        final policy = ProviderReliabilityPolicy(nowMs: () => now);
        var calls = 0;

        final futures = await Future.wait([
          policy.deduplicate('apple-music::lover', () async {
            calls++;
            await Future<void>.delayed(const Duration(milliseconds: 20));
            return 'ok';
          }),
          policy.deduplicate('apple-music::lover', () async {
            calls++;
            return 'ok';
          }),
        ]);
        expect(calls, 1);
        expect(futures, ['ok', 'ok']);

        await policy.cachePositive(
          'track-offline',
          providerId: 'apple-music',
          payload: {'title': 'Lover'},
        );
        // Even past 7d TTL, offline read still returns positive cache.
        now += const Duration(days: 8).inMilliseconds;
        expect(await policy.getCachedLookup('track-offline'), isNull);
        final stale = await policy.getCachedLookup(
          'track-offline',
          allowStaleOffline: true,
        );
        expect(stale?.payload?['title'], 'Lover');
      },
    );
  });

  group('Test C: Lyrics format detection & persistence', () {
    test(
      'detects plain, line-synced, and word-synced lyrics without inventing timestamps',
      () {
        expect(
          LyricsEnrichmentService.detectFormat('Line one\nLine two'),
          LyricsFormat.plain,
        );
        expect(
          LyricsEnrichmentService.detectFormat(
            '[00:12.34]Line one\n[00:16.00]Line two',
          ),
          LyricsFormat.lineSynced,
        );
        expect(
          LyricsEnrichmentService.detectFormat(
            '[00:12.34]<00:12.34>Line <00:13.00>one',
          ),
          LyricsFormat.wordSynced,
        );
      },
    );

    test(
      'fetches and saves verified lyrics via existing persistence callback',
      () async {
        await LyricsEnrichmentService.clearCache();
        String? savedPath;
        String? savedContent;

        final lyrics = await LyricsEnrichmentService.fetchLyrics(
          trackId: 't-lyr-1',
          title: 'Blinding Lights [PagalWorld.com]',
          artist: 'The Weeknd',
          filePath: '/Music/blinding.flac',
          durationMs: 200000,
          preferredProvider: 'apple-music',
          fetcher: (id, name, artist, {filePath = '', durationMs = 0}) async {
            expect(name, 'Blinding Lights');
            return '[00:10.00]I been tryna call';
          },
        );
        expect(lyrics, isNotNull);
        expect(lyrics!.format, LyricsFormat.lineSynced);
        expect(lyrics.providerSource, 'apple-music');

        final ok = await LyricsEnrichmentService.saveLyrics(
          filePath: '/Music/blinding.flac',
          lyrics: lyrics,
          saver: (path, content) async {
            savedPath = path;
            savedContent = content;
          },
        );
        expect(ok, isTrue);
        expect(savedPath, '/Music/blinding.flac');
        expect(savedContent, '[00:10.00]I been tryna call');
      },
    );
  });

  group('Test D: Android SAF write permission guard', () {
    test(
      'returns safPermissionRequired instead of claiming success when SAF write revoked',
      () async {
        var writeCalled = false;
        final service = BackgroundMetadataEnrichmentService(
          reliabilityPolicy: ProviderReliabilityPolicy(),
          isOnline: () async => true,
          readTags: (_) async => {'title': 'Song', 'artist': 'Artist'},
          searchProvider: (providerId, query, {int limit = 6}) async => [
            {
              'name': 'Song',
              'artists': 'Artist',
              'album_name': 'Album',
              'genre': 'Pop',
              'release_date': '2024',
              'isrc': 'USAAA2400001',
            },
          ],
          checkSafPermission: (_) async => {
            'has_read': true,
            'has_write': false,
            'needs_regrant': true,
          },
          writeTags: (_) async {
            writeCalled = true;
            return const MetadataSaveResult.saved();
          },
        );

        final result = await service.enrichTrack(
          LocalLibraryItem(
            id: 'saf-1',
            trackName: 'Song',
            artistName: 'Artist',
            albumName: '',
            filePath:
                'content://com.android.externalstorage.documents/tree/primary%3AMusic/document/song.flac',
            fileModTime: 1700000000,
            scannedAt: DateTime(2026, 12, 15),
          ),
          providers: const ['apple-music'],
        );

        expect(result.outcome, TrackEnrichmentOutcome.safPermissionRequired);
        expect(writeCalled, isFalse);
      },
    );
  });

  group('Test B: Search Metadata sheet UI', () {
    testWidgets(
      'displays verified candidate fields, ISRC, lyrics badge, and Apply button',
      (tester) async {
        await LyricsEnrichmentService.clearCache();
        final service = BackgroundMetadataEnrichmentService(
          reliabilityPolicy: ProviderReliabilityPolicy(),
          isOnline: () async => true,
          ensureProviders: () async => ['apple-music'],
          readTags: (_) async => const {},
          searchProvider: (providerId, query, {int limit = 6}) async => [
            {
              'name': 'Blinding Lights',
              'artists': 'The Weeknd',
              'album_name': 'After Hours',
              'genre': 'Pop',
              'release_date': '2020-03-20',
              'isrc': 'USUG11904206',
            },
          ],
          lyricsFetcher:
              (id, name, artist, {filePath = '', durationMs = 0}) async =>
                  '[00:10.00]I been tryna call',
        );

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => showSearchMetadataSheet(
                    context,
                    mediaItem: const MediaItem(
                      id: '/Music/blinding.mp3',
                      title: 'Blinding Lights [PagalWorld.com]',
                      artist: 'The Weeknd',
                    ),
                    service: service,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Search Metadata'), findsOneWidget);
        expect(find.text('Blinding Lights'), findsOneWidget);
        expect(find.text('The Weeknd'), findsOneWidget);
        expect(find.text('ISRC USUG11904206'), findsOneWidget);
        expect(find.text('Synced Lyrics · Apple Music'), findsOneWidget);
        expect(find.text('Lyrics · Apple Music'), findsOneWidget);
        expect(find.text('Apply Metadata'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'falls back to direct Apple Music catalog and title-only search when extension runtime is empty and artist tag is corrupted',
      () async {
        final queries = <(String, String)>[];
        final service = BackgroundMetadataEnrichmentService(
          reliabilityPolicy: ProviderReliabilityPolicy(),
          isOnline: () async => true,
          ensureProviders: () async => const [],
          readTags: (_) async => const {},
          searchProvider: (providerId, query, {int limit = 6}) async {
            queries.add((providerId, query));
            if (providerId == 'apple-music-direct' && query == 'Nee Korinaal') {
              return [
                {
                  'name': 'Nee Korinaal',
                  'artists': 'Karthik & Swetha Mohan',
                  'album_name': '180 (Original Motion Picture Soundtrack)',
                  'genre': 'Tamil',
                  'release_date': '2011-03-30',
                },
              ];
            }
            return const [];
          },
          lyricsFetcher:
              (id, name, artist, {filePath = '', durationMs = 0}) async => '',
        );

        final result = await service.searchManualCandidates(
          title: 'Nee Korinaal- MassTamilan.com',
          artist: 'Sharreth - MassTamilan.com',
        );

        expect(result.options, isNotEmpty);
        expect(result.options.first.candidate.title, 'Nee Korinaal');
        expect(result.options.first.candidate.artist, 'Karthik & Swetha Mohan');
        expect(
          queries.any(
            (q) => q.$1 == 'apple-music-direct' && q.$2 == 'Nee Korinaal',
          ),
          isTrue,
        );
      },
    );

    test('resolves local and SAF file paths from MediaItem extras source key', () {
      const localItem = MediaItem(
        id: 'track-123',
        title: 'Nee Korinaal',
        extras: {'source': '/storage/emulated/0/Music/nee_korinaal.mp3'},
      );
      expect(
        SongShareData.resolveLocalFileFromMediaItem(localItem),
        '/storage/emulated/0/Music/nee_korinaal.mp3',
      );

      const safItem = MediaItem(
        id: 'track-456',
        title: 'Nee Korinaal',
        extras: {
          'source':
              'content://com.android.externalstorage.documents/tree/primary%3AMusic/document/1234',
        },
      );
      expect(
        SongShareData.resolveLocalFileFromMediaItem(safItem),
        'content://com.android.externalstorage.documents/tree/primary%3AMusic/document/1234',
      );

      const streamItem = MediaItem(
        id: 'radio-1',
        title: 'Live Radio',
        extras: {'source': 'https://example.com/stream.mp3'},
      );
      expect(SongShareData.resolveLocalFileFromMediaItem(streamItem), isNull);
    });

    test(
      'MetadataPersistenceService FFmpeg fallback resolves codec from staged temp path for opaque SAF URIs including FLAC',
      () async {
        MetadataSaveCodec? usedCodec;
        String? writtenBackSafUri;
        final covers = MetadataCoverResources();
        final service = MetadataPersistenceService(
          covers: covers,
          edit: (path, metadata) async => {
            'method': 'ffmpeg',
            'temp_path': '/tmp/saf_12345.flac',
            'saf_uri': path,
          },
          read: (_) async => const {},
          embed: (codec, path, coverPath, metadata, artistTagMode) async {
            usedCodec = codec;
            return path;
          },
          writeBack: (outputPath, safUri) async {
            writtenBackSafUri = safUri;
            return true;
          },
        );

        const opaqueSafUri =
            'content://com.android.externalstorage.documents/tree/primary%3AMusic/document/99999';
        final result = await service.save(
          MetadataSaveRequest(
            filePath: opaqueSafUri,
            metadata: const {'title': 'Nee Korinaal', 'artist': 'Karthik'},
            artistTagMode: 'joined',
            preserveUnspecifiedTags: false,
          ),
        );
        await covers.dispose();

        expect(result.failure, isNull);
        expect(usedCodec, MetadataSaveCodec.flac);
        expect(writtenBackSafUri, opaqueSafUri);
      },
    );

    test(
      'LyricsEnrichmentService falls back to direct LRCLIB provider when native lyrics backend fails',
      () async {
        await LyricsEnrichmentService.clearCache();
        final res = await LyricsEnrichmentService.fetchLyrics(
          trackId: 'lrclib-fallback-1',
          title: 'Nee Korinaal- MassTamilan.com',
          artist: 'Karthik',
          album: '180',
          fetcher: (id, name, artist, {filePath = '', durationMs = 0}) async =>
              throw StateError('Rust backend is not initialized'),
          directFallback:
              ({
                required String title,
                required String artist,
                String? album,
                int durationMs = 0,
              }) async {
                expect(title, 'Nee Korinaal');
                expect(artist, 'Karthik');
                expect(album, '180');
                return (
                  content: '[00:12.50]Nee Korinaal Vaanam Maruma',
                  provider: 'lrclib',
                );
              },
        );
        expect(res, isNotNull);
        expect(res!.format, LyricsFormat.lineSynced);
        expect(res.providerSource, 'lrclib');
      },
    );

    test(
      'LyricsEnrichmentService falls back to direct LRCLIB provider when native lyrics backend fails',
      () async {
        await LyricsEnrichmentService.clearCache();
        final res = await LyricsEnrichmentService.fetchLyrics(
          trackId: 'lrclib-fallback-1',
          title: 'Nee Korinaal- MassTamilan.com',
          artist: 'Karthik',
          album: '180',
          fetcher: (id, name, artist, {filePath = '', durationMs = 0}) async =>
              throw StateError('Rust backend is not initialized'),
          directFallback:
              ({
                required String title,
                required String artist,
                String? album,
                int durationMs = 0,
              }) async {
                expect(title, 'Nee Korinaal');
                expect(artist, 'Karthik');
                expect(album, '180');
                return (
                  content: '[00:12.50]Nee Korinaal Vaanam Maruma',
                  provider: 'lrclib',
                );
              },
        );
        expect(res, isNotNull);
        expect(res!.format, LyricsFormat.lineSynced);
        expect(res.providerSource, 'lrclib');
      },
    );

    test(
      'LyricsEnrichmentService orders Apple Music extension first, Spotify second, then all other providers',
      () {
        final ordered = LyricsEnrichmentService.orderLyricsProviders(const [
          'lrclib',
          'musixmatch',
          'spotiflac_lyrics',
          'apple_music',
          'extension:spotify-web',
          'extension:apple-music',
          'lrcred',
        ]);
        expect(ordered, const [
          'extension:apple-music',
          'apple_music',
          'spotiflac_lyrics',
          'extension:spotify-web',
          'lrclib',
          'musixmatch',
          'lrcred',
        ]);
      },
    );

    test(
      'LyricsEnrichmentService queries Apple Music first, then Spotify, then other providers',
      () async {
        await LyricsEnrichmentService.clearCache();
        final attempts = <String>[];
        final res = await LyricsEnrichmentService.fetchLyrics(
          trackId: 'order-check-1',
          title: 'Blinding Lights',
          artist: 'The Weeknd',
          enabledProvidersLoader: () async => const ['lrclib', 'musixmatch'],
          providerFetcher:
              (
                String provider, {
                required String trackName,
                required String artistName,
                String spotifyId = '',
                int durationMs = 0,
              }) async {
                attempts.add(provider);
                if (provider == 'extension:spotify-web') {
                  return {
                    'lyrics': '[00:10.00]I said ooh I am blinded by the lights',
                    'source': 'Spotify',
                  };
                }
                return {};
              },
        );

        expect(attempts, const [
          'extension:apple-music',
          'apple_music',
          'extension:spotify-web',
        ]);
        expect(res, isNotNull);
        expect(res!.providerSource, 'Spotify');
        expect(res.format, LyricsFormat.lineSynced);
      },
    );
  });
}
