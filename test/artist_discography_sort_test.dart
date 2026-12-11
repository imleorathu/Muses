import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/models/track.dart';
import 'package:muses/providers/track_provider.dart';
import 'package:muses/screens/artist_screen.dart';
import 'package:muses/services/platform_bridge.dart';
import 'package:muses/theme/app_theme.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

ArtistAlbum _album(String id, String date, {String type = 'album'}) =>
    ArtistAlbum(
      id: id,
      name: id,
      releaseDate: date,
      totalTracks: 1,
      albumType: type,
      artists: 'Example Artist',
      providerId: 'example-provider',
    );

const _topTracks = [
  Track(
    id: 'example-song',
    name: 'Example Song',
    artistName: 'Example Artist',
    albumName: 'Example Album',
    duration: 180,
  ),
];

Map<String, dynamic> _metadata(ArtistAlbum album) => {
  'id': album.id,
  'name': album.name,
  'release_date': album.releaseDate,
  'total_tracks': album.totalTracks,
  'album_type': album.albumType,
  'artists': album.artists,
};

Future<void> _pumpArtist(
  WidgetTester tester, {
  required bool muses,
  required String artistId,
  List<ArtistAlbum>? albums,
  Future<Object?> Function(MethodCall)? backend,
}) async {
  SharedPreferences.setMockInitialValues({});
  await tester.binding.setSurfaceSize(const Size(430, 932));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  const channel = MethodChannel('com.musesapp.muses/backend');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, backend ?? (_) async => null);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  await PlatformBridge.clearTrackCache();
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: muses ? MusesTheme.build(Brightness.light) : AppTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ArtistScreen(
          artistId: artistId,
          artistName: 'Example Artist',
          extensionId: 'example-provider',
          albums: albums,
          topTracks: _topTracks,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.byKey(const ValueKey('artist-albums')),
    240,
    scrollable: find
        .descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
}

Finder _shelf(String section) => find.descendant(
  of: find.byKey(ValueKey('artist-$section')),
  matching: find.byType(ListView),
);

List<String> _shelfIds(WidgetTester tester, String section) {
  final shelf = _shelf(section);
  final delegate =
      tester.widget<ListView>(shelf).childrenDelegate
          as SliverChildBuilderDelegate;
  return [
    for (var i = 0; i < delegate.childCount!; i++)
      ((delegate.builder(tester.element(shelf), i) as KeyedSubtree).key!
              as ValueKey<String>)
          .value,
  ];
}

Future<void> _disposeArtist(WidgetTester tester) async {
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
  await PlatformBridge.clearTrackCache();
}

void main() {
  for (final muses in [false, true]) {
    final variant =
        'mobile '
        '${muses ? 'Muses' : 'Material'}';
    testWidgets('$variant: each artist shelf is newest first', (tester) async {
      await _pumpArtist(
        tester,
        muses: muses,
        artistId: 'supplied-false-$muses',
        albums: [
          _album('old-album', '2010'),
          _album('new-single', '2026-09', type: 'single'),
          _album('unknown-album', ''),
          _album('new-album', '2026-10-27'),
          _album('old-single', '2019-01-01', type: 'ep'),
          _album('middle-album', '2023-12-31'),
          _album('old-compilation', '2005', type: 'compilation'),
          _album('new-compilation', '2024', type: 'compilation'),
        ],
      );
      expect(_shelfIds(tester, 'albums'), [
        'new-album',
        'middle-album',
        'old-album',
        'unknown-album',
      ]);
      await tester.ensureVisible(find.byKey(const ValueKey('artist-singles')));
      await tester.pumpAndSettle();
      expect(_shelfIds(tester, 'singles'), ['new-single', 'old-single']);
      await tester.ensureVisible(
        find.byKey(const ValueKey('artist-compilations')),
      );
      await tester.pumpAndSettle();
      expect(_shelfIds(tester, 'compilations'), [
        'new-compilation',
        'old-compilation',
      ]);
      await _disposeArtist(tester);
    });

    testWidgets('$variant: later pages merge by date without duplicates', (
      tester,
    ) async {
      final artistId = 'fetched-false-$muses';
      final next = '$artistId-page-2';
      final calls = <String>[];
      await _pumpArtist(
        tester,
        muses: muses,
        artistId: artistId,
        backend: (call) async {
          if (call.method != 'getProviderMetadata') return null;
          final args = call.arguments as Map<Object?, Object?>;
          // Muses's newest album card also reads that album's note.
          if (args['resource_type'] != 'artist') return null;
          final id = args['resource_id'] as String;
          calls.add(id);
          final albums = id == artistId
              ? [_album('old', '2010'), _album('middle', '2020')]
              : [_album('new', '2026'), _album('middle', '2020-12-31')];
          return {
            'albums': albums.map(_metadata).toList(),
            'artist_info': {'albums_next': id == artistId ? next : ''},
            'top_tracks': [
              {'id': 'example-song', 'name': 'Example Song'},
            ],
          };
        },
      );
      if (calls.length == 1) {
        expect(_shelfIds(tester, 'albums'), ['middle', 'old']);
        final shelf = _shelf('albums');
        final notification = ScrollUpdateNotification(
          metrics: FixedScrollMetrics(
            minScrollExtent: 0,
            maxScrollExtent: 100,
            pixels: 90,
            viewportDimension: 430,
            axisDirection: AxisDirection.right,
            devicePixelRatio: 1,
          ),
          context: tester.element(shelf),
          scrollDelta: 10,
        );
        tester
            .widget<NotificationListener<ScrollNotification>>(
              find
                  .descendant(
                    of: find.byKey(const ValueKey('artist-albums')),
                    matching: find.byType(
                      NotificationListener<ScrollNotification>,
                    ),
                  )
                  .first,
            )
            .onNotification!(notification);
        tester.binding.scheduleFrame();
        await tester.pump();
        await tester.pumpAndSettle();
      }
      expect(calls, [artistId, next]);
      expect(_shelfIds(tester, 'albums'), ['new', 'middle', 'old']);
      await _disposeArtist(tester);
    });
  }

  test('a discography fetch keeps its failure with the outcome', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(
      discographyFetchMessage(l10n, failedAlbums: 0),
      'No albums available',
    );
    expect(
      discographyFetchMessage(l10n, failedAlbums: 3),
      'Could not load these albums. Try again.',
    );
    expect(
      discographyFetchMessage(l10n, failedAlbums: 1, outcome: 'Added'),
      'Added\nFailed to fetch some albums',
    );
    expect(
      discographyFetchMessage(l10n, failedAlbums: 0, outcome: 'Added'),
      'Added',
    );
    expect(
      discographyFetchMessage(
        lookupAppLocalizations(const Locale('id')),
        failedAlbums: 2,
      ),
      'Album ini tidak dapat dimuat. Coba lagi.',
    );
  });
}
