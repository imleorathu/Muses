import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/features/replay/application/all_time_replay_provider.dart';
import 'package:muses/features/replay/presentation/all_time_replay_card.dart';
import 'package:muses/features/replay/presentation/all_time_replay_screen.dart';
import 'package:muses/features/replay/presentation/all_time_replay_share_card.dart';
import 'package:muses/features/replay/presentation/all_time_replay_share_screen.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/services/library_database.dart';
import 'package:muses/services/listening_statistics.dart';
import 'package:muses/widgets/album_detail_header.dart' show AlbumPlayActions;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('All-Time Replay listening engine', () {
    test(
      'counts a play once at 30s for normal tracks, 50% for short tracks, and ignores skips',
      () async {
        var nowElapsed = Duration.zero;
        final writes = <ListeningDelta>[];
        final recorder = ListeningRecorder(
          write: (deltas) async => writes.addAll(deltas),
          elapsed: () => nowElapsed,
          now: () => DateTime(2026, 12, 15, 12, 0),
        );

        const normal = ListeningTrack(
          key: '/Music/a.mp3',
          title: 'Song A',
          artist: 'Artist A',
          album: 'Album A',
          durationMs: 200000,
        );
        // Quick skip (10s) -> 0 plays
        recorder.update(normal, playing: true);
        nowElapsed += const Duration(seconds: 10);
        recorder.update(null, playing: false);
        await recorder.flush();
        expect(writes.fold<int>(0, (s, d) => s + d.plays), 0);

        // Full 35s listen -> 1 play (not 2 even after 90s in same session)
        writes.clear();
        recorder.update(normal, playing: true);
        nowElapsed += const Duration(seconds: 35);
        recorder.checkpoint();
        nowElapsed += const Duration(seconds: 55);
        recorder.update(null, playing: false);
        await recorder.flush();
        expect(writes.fold<int>(0, (s, d) => s + d.plays), 1);

        // Short 24s track -> qualifies at 12s (50%)
        writes.clear();
        const shortTrack = ListeningTrack(
          key: '/Music/interlude.mp3',
          title: 'Interlude',
          artist: 'Artist B',
          album: 'Album B',
          durationMs: 24000,
        );
        recorder.update(shortTrack, playing: true);
        nowElapsed += const Duration(seconds: 13);
        recorder.update(null, playing: false);
        await recorder.flush();
        expect(writes.fold<int>(0, (s, d) => s + d.plays), 1);
      },
    );

    test(
      'readAllTimeListeningSnapshot ranks strictly by total play count and top artists',
      () async {
        final db = await ListeningStatisticsStore.openWithFactory(
          databaseFactoryFfi,
          inMemoryDatabasePath,
        );
        addTearDown(db.close);

        await writeListeningDeltas(db, [
          ListeningDelta(
            '2026-10-01',
            const ListeningTrack(
              key: '/Music/song1.mp3',
              title: 'Blinding Lights',
              artist: 'The Weeknd',
              album: 'After Hours',
            ),
            180000,
            2,
          ),
          ListeningDelta(
            '2026-12-15',
            const ListeningTrack(
              key: '/Music/song1.mp3',
              title: 'Blinding Lights',
              artist: 'The Weeknd',
              album: 'After Hours',
            ),
            240000,
            3,
          ),
          ListeningDelta(
            '2026-12-14',
            const ListeningTrack(
              key: '/Music/song2.mp3',
              title: 'Nee Korinaal',
              artist: 'Karthik',
              album: '180',
            ),
            600000,
            4,
          ),
          ListeningDelta(
            '2026-12-14',
            const ListeningTrack(
              key: '/Music/skipped.mp3',
              title: 'Skipped Track',
              artist: 'Nobody',
              album: 'None',
            ),
            5000,
            0,
          ),
        ]);

        final snap = await readAllTimeListeningSnapshot(db);
        expect(snap.tracks.length, 2);
        expect(snap.tracks[0].track.title, 'Blinding Lights');
        expect(snap.tracks[0].plays, 5);
        expect(snap.tracks[1].track.title, 'Nee Korinaal');
        expect(snap.tracks[1].plays, 4);
        expect(snap.topArtists, ['The Weeknd', 'Karthik']);
        expect(snap.totalPlays, 9);
      },
    );

    test(
      'buildAllTimeReplayState merges moved folder paths by stable song identity',
      () async {
        const snapshot = AllTimeListeningSnapshot(
          tracks: [
            AllTimeListeningTrackTotal(
              track: ListeningTrack(
                key: '/old/Music/blinding.mp3',
                title: 'Blinding Lights',
                artist: 'The Weeknd',
                album: 'After Hours',
              ),
              plays: 3,
              milliseconds: 300000,
              lastDay: '2026-11-01',
            ),
            AllTimeListeningTrackTotal(
              track: ListeningTrack(
                key: '/new/Music/blinding.mp3',
                title: 'Blinding Lights',
                artist: 'The Weeknd',
                album: 'After Hours',
              ),
              plays: 4,
              milliseconds: 400000,
              lastDay: '2026-12-15',
            ),
          ],
          topArtists: ['The Weeknd'],
          totalPlays: 7,
          totalMilliseconds: 700000,
        );

        final state = await buildAllTimeReplayState(
          snapshot,
          loadLibraryItems: () async => [
            LocalLibraryItem(
              id: 'lib-1',
              trackName: 'Blinding Lights',
              artistName: 'The Weeknd',
              albumName: 'After Hours',
              filePath: '/new/Music/blinding.mp3',
              fileModTime: 1700000000,
              scannedAt: DateTime(2026, 12, 15),
            ),
          ],
        );

        expect(state.songs.length, 1);
        expect(state.songs.first.plays, 7);
        expect(state.songs.first.playableSource, '/new/Music/blinding.mp3');
      },
    );
  });

  group('All-Time Replay UI widgets', () {
    testWidgets('Home card shows empty prompt with no fake data when empty', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            allTimeReplayProvider.overrideWith(
              (ref) async => const AllTimeReplayState(),
            ),
          ],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Center(child: AllTimeReplayHomeCard(width: 240)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('YOUR REPLAY'), findsOneWidget);
      expect(find.text('ALL\nTIME'), findsOneWidget);
      expect(
        find.text('Listen to music to build your All-Time Replay.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'Detail screen renders hero, Play/Shuffle, and ranked songs cleanly',
      (tester) async {
        const state = AllTimeReplayState(
          songs: [
            AllTimeReplaySong(
              rank: 1,
              trackKey: '/Music/1.mp3',
              title: 'I Drink Wine',
              artist: 'Adele',
              album: '30',
              plays: 18,
              milliseconds: 3600000,
              lastDay: '2026-12-15',
            ),
            AllTimeReplaySong(
              rank: 2,
              trackKey: '/Music/2.mp3',
              title: 'Blinding Lights',
              artist: 'The Weeknd',
              album: 'After Hours',
              plays: 12,
              milliseconds: 2400000,
              lastDay: '2026-12-14',
            ),
          ],
          topArtists: ['Adele', 'The Weeknd'],
          totalPlays: 30,
          totalMilliseconds: 6000000,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              allTimeReplayProvider.overrideWith((ref) async => state),
            ],
            child: const MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: AllTimeReplayScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('All Time'), findsOneWidget);
        expect(find.text('Replay All Time'), findsOneWidget);
        expect(find.text('Play'), findsOneWidget);
        expect(find.byType(AlbumPlayActions), findsOneWidget);
        expect(find.text('I Drink Wine'), findsOneWidget);
        expect(find.text('Blinding Lights'), findsOneWidget);
        expect(find.text('1'), findsOneWidget);
        expect(find.text('2'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'AllTimeReplayShareCard renders 9:16 framed reference with real play count and Muses branding',
      (tester) async {
        const song = AllTimeReplaySong(
          rank: 1,
          trackKey: '/Music/dawn.mp3',
          title: 'Blinding Lights',
          artist: 'The Weeknd',
          album: 'After Hours',
          plays: 58,
          milliseconds: 13680000, // 3.8 hours
          lastDay: '2026-12-15',
        );

        await tester.pumpWidget(
          const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Center(
                child: FittedBox(
                  child: AllTimeReplayShareCard(
                    song: song,
                    artworkOverride: ColoredBox(color: Colors.teal),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.getSize(find.byType(AllTimeReplayShareCard)),
          const Size(360, 640),
        );
        expect(find.text('Muses'), findsOneWidget);
        expect(find.text('REPLAY'), findsOneWidget);
        expect(find.text('58'), findsOneWidget);
        expect(
          find.text('Your most played song of all time is'),
          findsOneWidget,
        );
        expect(find.text('Blinding Lights'), findsOneWidget);
        expect(find.text('The Weeknd'), findsOneWidget);
        expect(find.text('58 Times'), findsOneWidget);
        expect(find.text('3.8 Hours listened'), findsOneWidget);
        expect(formatReplayBadgeCount(1250), '1.3K');
        expect(formatReplayDuration(13680000), '3.8 Hours');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'AllTimeReplayShareScreen displays preview, Save, Share, and Style controls',
      (tester) async {
        const song = AllTimeReplaySong(
          rank: 2,
          trackKey: '/Music/2.mp3',
          title: 'Nee Korinaal',
          artist: 'Karthik',
          album: '180',
          plays: 14,
          milliseconds: 2700000,
          lastDay: '2026-12-15',
        );

        await tester.pumpWidget(
          const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AllTimeReplayShareScreen(
              song: song,
              artworkOverride: ColoredBox(color: Colors.deepPurple),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Share Replay'), findsOneWidget);
        expect(find.text('14'), findsOneWidget);
        expect(find.text('Save'), findsOneWidget);
        expect(find.text('Share'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'isAllTimeReplayUnlocked stays hidden for 14 days after install and unlocks after two weeks',
      () {
        final installedAt = DateTime(2026, 12, 1, 10, 0);
        expect(
          isAllTimeReplayUnlocked(
            firstInstallTime: installedAt,
            now: installedAt,
          ),
          isFalse,
        );
        expect(
          isAllTimeReplayUnlocked(
            firstInstallTime: installedAt,
            now: installedAt.add(
              const Duration(days: 13, hours: 23, minutes: 59),
            ),
          ),
          isFalse,
        );
        expect(
          isAllTimeReplayUnlocked(
            firstInstallTime: installedAt,
            now: installedAt.add(const Duration(days: 14)),
          ),
          isTrue,
        );
        expect(
          isAllTimeReplayUnlocked(
            firstInstallTime: installedAt,
            now: installedAt.add(const Duration(days: 30)),
          ),
          isTrue,
        );
      },
    );

    test(
      'allTimeReplayUnlockedProvider hides card on fresh install and shows after 14 days',
      () async {
        SharedPreferences.setMockInitialValues({});
        final freshContainer = ProviderContainer();
        addTearDown(freshContainer.dispose);
        expect(
          await freshContainer.read(allTimeReplayUnlockedProvider.future),
          isFalse,
        );

        final twoWeeksAgoMs = DateTime.now()
            .subtract(const Duration(days: 14, minutes: 1))
            .millisecondsSinceEpoch;
        SharedPreferences.setMockInitialValues({
          'muses_first_install_time_ms': twoWeeksAgoMs,
        });
        final unlockedContainer = ProviderContainer();
        addTearDown(unlockedContainer.dispose);
        expect(
          await unlockedContainer.read(allTimeReplayUnlockedProvider.future),
          isTrue,
        );
      },
    );
  });
}
