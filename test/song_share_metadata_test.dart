import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/features/song_share/data/social_story_share_channel.dart';
import 'package:muses/features/song_share/data/song_share_metadata_service.dart';
import 'package:muses/features/song_share/presentation/song_share_card.dart';
import 'package:muses/features/song_share/presentation/song_share_style.dart';
import 'package:muses/l10n/l10n.dart';

void main() {
  group('ISRC validation and formatting', () {
    test('normalizes valid ISO 3901 ISRCs with hyphens or prefix', () {
      expect(normalizeAndValidateIsrc('US-UG1-19-01472'), 'USUG11901472');
      expect(normalizeAndValidateIsrc('ISRC:usug11901472'), 'USUG11901472');
      expect(normalizeAndValidateIsrc(' GBAYE0601498 '), 'GBAYE0601498');
    });

    test('rejects invalid or fabricated ISRCs', () {
      expect(normalizeAndValidateIsrc(null), isNull);
      expect(normalizeAndValidateIsrc(''), isNull);
      expect(normalizeAndValidateIsrc('INVALID123'), isNull);
      expect(normalizeAndValidateIsrc('123456789012'), isNull);
      expect(normalizeAndValidateIsrc('USUG1190147'), isNull);
    });
  });

  group('Recording version detection', () {
    test(
      'distinguishes original from live, remix, cover, remaster, instrumental',
      () {
        expect(
          detectRecordingVersion('Miss Americana & The Heartbreak Prince'),
          RecordingVersionKind.original,
        );
        expect(
          detectRecordingVersion('Cruel Summer (Live from Paris)'),
          RecordingVersionKind.live,
        );
        expect(
          detectRecordingVersion('Lover (Remix)'),
          RecordingVersionKind.remix,
        );
        expect(
          detectRecordingVersion('Bohemian Rhapsody - Remastered 2011'),
          RecordingVersionKind.remastered,
        );
        expect(
          detectRecordingVersion('Lover (Instrumental)'),
          RecordingVersionKind.instrumental,
        );
        expect(
          detectRecordingVersion('Hallelujah (Cover)'),
          RecordingVersionKind.cover,
        );
      },
    );
  });

  group('Multi-format metadata extraction', () {
    test('extracts ID3 (MP3) tags accurately', () {
      final details = SongShareMetadataService.parseMetadataMap({
        'TIT2': 'Blinding Lights',
        'TPE1': 'The Weeknd',
        'TALB': 'After Hours',
        'TPE2': 'The Weeknd',
        'TSRC': 'US-UG1-19-04206',
        'TRCK': '9/14',
        'TPOS': '1/1',
        'TDRC': '2020-03-20',
        'TCON': 'Synth-pop',
        'TCOM': 'Abel Tesfaye',
        'TPUB': 'XO / Republic Records',
        'TCOP': '2020 The Weeknd XO, Inc.',
      }, fallback: const SongShareData(title: 'fallback', artist: 'fallback'));

      expect(details.title, 'Blinding Lights');
      expect(details.artist, 'The Weeknd');
      expect(details.album, 'After Hours');
      expect(details.albumArtist, 'The Weeknd');
      expect(details.isrc, 'USUG11904206');
      expect(details.hasVerifiedIsrc, isTrue);
      expect(details.instagramIsrcQuery, 'ISRC:USUG11904206');
      expect(details.trackNumber, '9/14');
      expect(details.discNumber, '1/1');
      expect(details.releaseYear, '2020');
      expect(details.genre, 'Synth-pop');
      expect(details.composer, 'Abel Tesfaye');
      expect(details.publisher, 'XO / Republic Records');
      expect(details.copyright, '2020 The Weeknd XO, Inc.');
    });

    test('extracts FLAC/Vorbis comments and MusicBrainz IDs', () {
      final details = SongShareMetadataService.parseMetadataMap({
        'TITLE': 'Time',
        'ARTIST': 'Pink Floyd',
        'ALBUM': 'The Dark Side of the Moon',
        'ISRC': 'GBN9Y1100079',
        'LABEL': 'Harvest',
        'MUSICBRAINZ_TRACKID': 'mb-rec-123',
        'MUSICBRAINZ_ALBUMID': 'mb-rel-456',
        'BARCODE': '5099902987620',
      }, fallback: const SongShareData(title: 'fallback'));

      expect(details.isrc, 'GBN9Y1100079');
      expect(details.recordLabel, 'Harvest');
      expect(details.musicBrainzRecordingId, 'mb-rec-123');
      expect(details.musicBrainzReleaseId, 'mb-rel-456');
      expect(details.otherIdentifiers['Barcode'], '5099902987620');
    });

    test(
      'extracts MP4/M4A atoms and reports unavailable when ISRC missing',
      () {
        final details = SongShareMetadataService.parseMetadataMap({
          '\u00a9nam': 'Local Demo Track',
          '\u00a9art': 'Indie Artist',
          'aART': 'Indie Artist',
          '\u00a9day': '2025',
          '\u00a9wrt': 'Composer Name',
        }, fallback: const SongShareData(title: 'Local Demo Track'));

        expect(details.isrc, isNull);
        expect(details.hasVerifiedIsrc, isFalse);
        expect(details.isrcStatus, IsrcVerificationStatus.unavailable);
        expect(details.instagramIsrcQuery, isNull);
        expect(details.alternativeSearchQuery, 'Indie Artist Local Demo Track');
        expect(details.releaseYear, '2025');
        expect(details.composer, 'Composer Name');
      },
    );
  });

  group('MusicBrainz ISRC matching accuracy', () {
    test(
      'rejects live and remix versions when target is original recording',
      () {
        const target = SongMetadataDetails(
          title: 'Cruel Summer',
          artist: 'Taylor Swift',
          album: 'Lover',
          versionKind: RecordingVersionKind.original,
        );

        final result = SongShareMetadataService.evaluateMusicBrainzResponse({
          'recordings': [
            {
              'id': 'mb-live',
              'title': 'Cruel Summer (Live)',
              'artist-credit': [
                {'name': 'Taylor Swift'},
              ],
              'isrcs': ['USUG12300001'],
            },
            {
              'id': 'mb-remix',
              'title': 'Cruel Summer (LP Giobbi Remix)',
              'artist-credit': [
                {'name': 'Taylor Swift'},
              ],
              'isrcs': ['USUG12300002'],
            },
            {
              'id': 'mb-orig',
              'title': 'Cruel Summer',
              'artist-credit': [
                {'name': 'Taylor Swift'},
              ],
              'releases': [
                {'title': 'Lover', 'date': '2019-08-23'},
              ],
              'isrcs': ['USUG11901472'],
            },
          ],
        }, target);

        expect(result.status, IsrcVerificationStatus.verifiedFromLookup);
        expect(result.verifiedMatch?.isrc, 'USUG11901472');
      },
    );

    test('asks user confirmation when multiple recordings tie', () {
      const target = SongMetadataDetails(
        title: 'Same Title',
        artist: 'Same Artist',
        versionKind: RecordingVersionKind.original,
      );

      final result = SongShareMetadataService.evaluateMusicBrainzResponse({
        'recordings': [
          {
            'id': 'mb-1',
            'title': 'Same Title',
            'artist-credit': [
              {'name': 'Same Artist'},
            ],
            'isrcs': ['USAAA2000001'],
          },
          {
            'id': 'mb-2',
            'title': 'Same Title',
            'artist-credit': [
              {'name': 'Same Artist'},
            ],
            'isrcs': ['USAAA2000002'],
          },
        ],
      }, target);

      expect(result.status, IsrcVerificationStatus.needsConfirmation);
      expect(result.candidates.length, 2);
    });

    test(
      'falls back to Deezer catalog using music metadata when MusicBrainz lacks ISRC',
      () async {
        final client = MockClient((request) async {
          if (request.url.host == 'musicbrainz.org') {
            return http.Response(jsonEncode({'recordings': <Object>[]}), 200);
          }
          if (request.url.host == 'api.deezer.com' &&
              request.url.path == '/search/track') {
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'id': 9001,
                    'title': 'Miss Americana & The Heartbreak Prince',
                    'duration': 234,
                    'artist': {'name': 'Taylor Swift'},
                    'album': {'title': 'Lover'},
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.host == 'api.deezer.com' &&
              request.url.path == '/track/9001') {
            return http.Response(
              jsonEncode({
                'id': 9001,
                'isrc': 'USUG11901476',
                'release_date': '2019-08-23',
                'duration': 234,
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });

        const target = SongMetadataDetails(
          title: 'Miss Americana & The Heartbreak Prince',
          artist: 'Taylor Swift',
          album: 'Lover',
          releaseYear: '2019',
          durationMs: 234000,
        );

        final result = await SongShareMetadataService.searchIsrcOnline(
          target,
          client: client,
        );
        expect(result.status, IsrcVerificationStatus.verifiedFromLookup);
        expect(result.verifiedMatch?.isrc, 'USUG11901476');
        expect(result.verifiedMatch?.source, 'Deezer');
      },
    );

    test('corroborating MusicBrainz and Deezer sources boost confidence', () {
      final result = SongShareMetadataService.consolidateCandidates(const [
        IsrcMatchCandidate(
          isrc: 'USUG11901476',
          title: 'Miss Americana & The Heartbreak Prince',
          artist: 'Taylor Swift',
          source: 'MusicBrainz',
          versionKind: RecordingVersionKind.original,
          score: 90,
        ),
        IsrcMatchCandidate(
          isrc: 'USUG11901476',
          title: 'Miss Americana & The Heartbreak Prince',
          artist: 'Taylor Swift',
          source: 'Deezer',
          versionKind: RecordingVersionKind.original,
          score: 90,
        ),
        IsrcMatchCandidate(
          isrc: 'USUG11909999',
          title: 'Miss Americana & The Heartbreak Prince',
          artist: 'Taylor Swift',
          source: 'MusicBrainz',
          versionKind: RecordingVersionKind.original,
          score: 90,
        ),
      ]);

      expect(result.status, IsrcVerificationStatus.verifiedFromLookup);
      expect(result.verifiedMatch?.isrc, 'USUG11901476');
      expect(result.verifiedMatch?.source, 'MusicBrainz + Deezer');
    });
  });

  group('Metadata website-reference sanitization', () {
    test(
      'strips download websites, URLs, and bitrate tags while preserving version',
      () {
        expect(
          sanitizeMetadataForSearch(
            'Blinding Lights [PagalWorld.com] (320kbps)',
          ),
          'Blinding Lights',
        );
        expect(
          sanitizeMetadataForSearch('Kesariya - www.MassTamilan.dev'),
          'Kesariya',
        );
        expect(
          sanitizeMetadataForSearch('Cruel Summer (Live) [DownloadMing.SE]'),
          'Cruel Summer (Live)',
        );
        expect(
          sanitizeMetadataForSearch(
            'Lover (Remix) (Official Audio) https://songs.example.com/123',
          ),
          'Lover (Remix)',
        );
        expect(
          sanitizeMetadataForSearch('Taylor Swift - SongsPK.info'),
          'Taylor Swift',
        );
      },
    );

    test(
      'online ISRC search strips website junk from title, artist, and album before querying',
      () async {
        final capturedQueries = <String>[];
        final client = MockClient((request) async {
          capturedQueries.add(request.url.toString());
          if (request.url.host == 'musicbrainz.org') {
            return http.Response(
              jsonEncode({
                'recordings': [
                  {
                    'id': 'mb-clean',
                    'title': 'Blinding Lights',
                    'artist-credit': [
                      {'name': 'The Weeknd'},
                    ],
                    'releases': [
                      {'title': 'After Hours', 'date': '2020-03-20'},
                    ],
                    'isrcs': ['USUG11904206'],
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'data': <Object>[]}), 200);
        });

        const dirty = SongMetadataDetails(
          title: 'Blinding Lights [PagalWorld.com] (320kbps)',
          artist: 'The Weeknd - www.SongsPK.info',
          album: 'After Hours [MassTamilan.dev]',
        );

        final result = await SongShareMetadataService.searchIsrcOnline(
          dirty,
          client: client,
        );
        expect(result.status, IsrcVerificationStatus.verifiedFromLookup);
        expect(result.verifiedMatch?.isrc, 'USUG11904206');
        expect(
          capturedQueries.any(
            (q) =>
                q.toLowerCase().contains('pagalworld') ||
                q.toLowerCase().contains('songspk') ||
                q.toLowerCase().contains('masstamilan'),
          ),
          isFalse,
        );
      },
    );
  });

  group('Metadata website-reference sanitization', () {
    test(
      'strips download websites, URLs, and bitrate tags while preserving version',
      () {
        expect(
          sanitizeMetadataForSearch(
            'Blinding Lights [PagalWorld.com] (320kbps)',
          ),
          'Blinding Lights',
        );
        expect(
          sanitizeMetadataForSearch('Kesariya - www.MassTamilan.dev'),
          'Kesariya',
        );
        expect(
          sanitizeMetadataForSearch('Cruel Summer (Live) [DownloadMing.SE]'),
          'Cruel Summer (Live)',
        );
        expect(
          sanitizeMetadataForSearch(
            'Lover (Remix) (Official Audio) https://songs.example.com/123',
          ),
          'Lover (Remix)',
        );
        expect(
          sanitizeMetadataForSearch('Taylor Swift - SongsPK.info'),
          'Taylor Swift',
        );
      },
    );

    test(
      'online ISRC search strips website junk from title, artist, and album before querying',
      () async {
        final capturedQueries = <String>[];
        final client = MockClient((request) async {
          capturedQueries.add(request.url.toString());
          if (request.url.host == 'musicbrainz.org') {
            return http.Response(
              jsonEncode({
                'recordings': [
                  {
                    'id': 'mb-clean',
                    'title': 'Blinding Lights',
                    'artist-credit': [
                      {'name': 'The Weeknd'},
                    ],
                    'releases': [
                      {'title': 'After Hours', 'date': '2020-03-20'},
                    ],
                    'isrcs': ['USUG11904206'],
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'data': <Object>[]}), 200);
        });

        const dirty = SongMetadataDetails(
          title: 'Blinding Lights [PagalWorld.com] (320kbps)',
          artist: 'The Weeknd - www.SongsPK.info',
          album: 'After Hours [MassTamilan.dev]',
        );

        final result = await SongShareMetadataService.searchIsrcOnline(
          dirty,
          client: client,
        );
        expect(result.status, IsrcVerificationStatus.verifiedFromLookup);
        expect(result.verifiedMatch?.isrc, 'USUG11904206');
        expect(
          capturedQueries.any(
            (q) =>
                q.toLowerCase().contains('pagalworld') ||
                q.toLowerCase().contains('songspk') ||
                q.toLowerCase().contains('masstamilan'),
          ),
          isFalse,
        );
      },
    );
  });

  group('Templates and customization', () {
    test(
      'SongShareStyle JSON round-trip preserves all customization fields',
      () {
        const custom = SongShareStyle(
          template: SongShareTemplate.frostedGlass,
          useBackgroundArtwork: false,
          backgroundBlur: 24.0,
          backgroundGradient: SongShareGradientPreset.vivid,
          cardAppearance: SongShareCardAppearance.frosted,
          artworkScale: 0.88,
          cardPosition: SongShareCardPosition.bottom,
          textAlign: TextAlign.center,
          showTitle: true,
          showArtist: true,
          showAlbum: true,
          showYear: true,
          showBranding: false,
          showTechnicalIds: true,
          typography: SongShareTypography.editorial,
          textColor: SongShareTextColor.light,
        );
        final restored = SongShareStyle.fromJson(custom.toJson());
        expect(restored.template, SongShareTemplate.frostedGlass);
        expect(restored.useBackgroundArtwork, isFalse);
        expect(restored.backgroundBlur, 24.0);
        expect(restored.backgroundGradient, SongShareGradientPreset.vivid);
        expect(restored.cardAppearance, SongShareCardAppearance.frosted);
        expect(restored.artworkScale, 0.88);
        expect(restored.cardPosition, SongShareCardPosition.bottom);
        expect(restored.textAlign, TextAlign.center);
        expect(restored.showAlbum, isTrue);
        expect(restored.showYear, isTrue);
        expect(restored.showBranding, isFalse);
        expect(restored.showTechnicalIds, isTrue);
        expect(restored.typography, SongShareTypography.editorial);
        expect(restored.textColor, SongShareTextColor.light);
      },
    );

    testWidgets(
      'hides ISRC on artwork by default and renders all 4 templates',
      (tester) async {
        tester.view.physicalSize = const Size(420, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const meta = SongMetadataDetails(
          title: 'Lover',
          artist: 'Taylor Swift',
          album: 'Lover',
          releaseYear: '2019',
          isrc: 'USUG11901472',
          isrcStatus: IsrcVerificationStatus.verifiedFromFile,
        );

        for (final template in SongShareTemplate.values) {
          final style = const SongShareStyle().applyTemplate(template);
          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Center(
                  child: SongShareCard(
                    data: const SongShareData(
                      title: 'Lover',
                      artist: 'Taylor Swift',
                    ),
                    metadata: meta,
                    style: style,
                    coverColor: const Color(0xFFF3B5C8),
                    artworkOverride: const ColoredBox(color: Color(0xFFF3B5C8)),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(find.text('ISRC USUG11901472'), findsNothing);
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}
