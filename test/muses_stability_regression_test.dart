import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muses/screens/now_playing_screen.dart';
import 'package:muses/utils/lyrics_parser.dart';
import 'package:muses/utils/raster_snapshots.dart';
import 'package:muses/widgets/decorative_phase.dart';
import 'package:muses/widgets/lyric_blur.dart';
import 'package:muses/widgets/muses_album_pick.dart';
import 'package:muses/widgets/muses_mix_banner.dart';

void main() {
  tearDown(() {
    DecorativePhase.debugResetClock();
    RasterSnapshots.debugReset();
  });

  group('DecorativePhase VSync clock stability', () {
    testWidgets('starts, advances on frames, pauses cleanly, and disposes', (
      tester,
    ) async {
      final phase = DecorativePhase(const Duration(seconds: 2));
      expect(DecorativePhase.debugClockRunning, isFalse);

      var notifications = 0;
      phase.addListener(() => notifications++);
      phase.start();
      expect(DecorativePhase.debugClockRunning, isTrue);

      await tester.binding.delayed(const Duration(milliseconds: 120));
      expect(notifications, greaterThan(0));
      expect(phase.value, greaterThan(0));

      final frozen = phase.value;
      phase.stop();
      expect(DecorativePhase.debugClockRunning, isFalse);

      await tester.binding.delayed(const Duration(milliseconds: 120));
      expect(phase.value, equals(frozen));

      phase.dispose();
      expect(DecorativePhase.debugClockRunning, isFalse);
    });
  });

  group('Zero-size / empty-bounds GPU render-pass safety', () {
    testWidgets('LyricBlur handles zero-size child without crashing', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 0,
              height: 0,
              child: LyricBlur(
                sigma: 6.0,
                settled: true,
                child: SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('MusesMixBanner handles zero-size constraints safely', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 0,
              height: 0,
              child: MusesMixBanner(
                seed: 42,
                width: 0,
                eyebrow: 'Mix',
                title: 'Test Mix',
                subtitle: 'Subtitle',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'MusesAlbumPick survives rapid pause/resume lifecycle without faulting',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MusesAlbumPick(
                artUri: null,
                width: 160,
                eyebrow: 'Album',
                title: 'Album',
                subtitle: 'Artist',
              ),
            ),
          ),
        );
        await tester.pump();

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();

        MusesAlbumPick.clearSoftCache();
        NowPlayingScreen.clearCoverDimCache();
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Word-by-word local lyrics format parsers (YRC, QRC, ASS, LRC)', () {
    test('parses YRC with genuine word-level timestamps', () {
      const yrc = '''
{"t":0,"c":[{"tx":"Title"}]}
[1000,3000](1000,500,0)Hello (1500,800,0)world
[4500,2000](4500,1000,0)Next (5500,1000,0)line
''';
      final parsed = LyricsParser.parse(yrc);
      expect(parsed.synced, isTrue);
      expect(parsed.wordSynced, isTrue);
      expect(parsed.lines, hasLength(2));
      expect(parsed.lines[0].text, 'Hello world');
      expect(parsed.lines[0].words, hasLength(2));
      expect(parsed.lines[0].words[0].time, const Duration(milliseconds: 1000));
      expect(parsed.lines[0].words[0].end, const Duration(milliseconds: 1500));
      expect(parsed.lines[0].words[1].text, 'world');
      expect(parsed.lines[0].words[1].time, const Duration(milliseconds: 1500));
      expect(parsed.lines[0].words[1].end, const Duration(milliseconds: 2300));
    });

    test('parses XML-wrapped QRC with genuine word-level timestamps', () {
      const qrc =
          '<QrcInfos><LyricInfo><Lyric_1 LyricType="1" LyricContent="[2000,1800]Sing(2000,600) along(2600,1200)"/></LyricInfo></QrcInfos>';
      final parsed = LyricsParser.parse(qrc);
      expect(parsed.synced, isTrue);
      expect(parsed.wordSynced, isTrue);
      expect(parsed.lines, hasLength(1));
      expect(parsed.lines[0].text, 'Sing along');
      expect(parsed.lines[0].words, hasLength(2));
      expect(parsed.lines[0].words[0].time, const Duration(milliseconds: 2000));
      expect(parsed.lines[0].words[0].end, const Duration(milliseconds: 2600));
      expect(parsed.lines[0].words[1].time, const Duration(milliseconds: 2600));
      expect(parsed.lines[0].words[1].end, const Duration(milliseconds: 3800));
    });

    test('parses ASS karaoke tags into genuine word-level timestamps', () {
      const ass = '''
[Script Info]
Title: Test
[Events]
Dialogue: 0,0:00:05.00,0:00:08.00,Default,,0,0,0,,{\\kf100}One {\\kf200}two
Dialogue: 0,0:00:09.00,0:00:11.00,Default,,0,0,0,,Plain line without karaoke
''';
      final parsed = LyricsParser.parse(ass);
      expect(parsed.synced, isTrue);
      expect(parsed.wordSynced, isTrue);
      expect(parsed.lines, hasLength(2));
      expect(parsed.lines[0].text, 'One two');
      expect(parsed.lines[0].words, hasLength(2));
      expect(parsed.lines[0].words[0].time, const Duration(milliseconds: 5000));
      expect(parsed.lines[0].words[0].end, const Duration(milliseconds: 6000));
      expect(parsed.lines[0].words[1].time, const Duration(milliseconds: 6000));
      expect(parsed.lines[0].words[1].end, const Duration(milliseconds: 8000));
      expect(parsed.lines[1].text, 'Plain line without karaoke');
      expect(parsed.lines[1].words, isEmpty);
    });

    test('standard line-level LRC does not fabricate word timestamps', () {
      const lrc = '[00:05.00]Line one\n[00:10.00]Line two';
      final parsed = LyricsParser.parse(lrc);
      expect(parsed.synced, isTrue);
      expect(parsed.wordSynced, isFalse);
      expect(parsed.lines[0].words, isEmpty);
    });
  });
}
