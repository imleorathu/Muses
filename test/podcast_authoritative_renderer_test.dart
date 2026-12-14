import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/providers/music_player_provider.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/utils/lyrics_parser.dart';
import 'package:muses/widgets/player_lyrics.dart';

void main() {
  testWidgets(
    'podcast captions follow raw position without timers or backward smoothing',
    (tester) async {
      final raw = ValueNotifier(const Duration(seconds: 2));
      final preview = ValueNotifier<Duration?>(null);
      final theme = MusesTheme.build(Brightness.dark);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackStateProvider.overrideWith(
              (ref) => Stream.value(
                PlaybackState(
                  playing: true,
                  processingState: AudioProcessingState.ready,
                  updatePosition: const Duration(seconds: 40),
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: theme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SyncedLyricsView(
                lyrics: const ParsedLyrics(
                  synced: true,
                  wordSynced: false,
                  plainText: '',
                  lines: [
                    LyricLine(
                      time: Duration(seconds: 1),
                      end: Duration(seconds: 4),
                      text: 'First caption',
                    ),
                    LyricLine(
                      time: Duration(seconds: 4),
                      end: Duration(seconds: 8),
                      text: 'Second caption',
                    ),
                  ],
                ),
                seekPreview: preview,
                colorScheme: theme.colorScheme,
                isActive: true,
                showPronunciation: false,
                showTranslation: false,
                authoritativePosition: raw,
                captionIndexAt: (position) =>
                    position >= const Duration(seconds: 4) ? 1 : 0,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      double emphasis(String phrase) => tester
          .widget<AnimatedOpacity>(
            find.ancestor(
              of: find.text(phrase),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity;
      expect(emphasis('First caption'), 1);
      await tester.pump(const Duration(seconds: 5));
      expect(
        emphasis('First caption'),
        1,
      ); // Wall time cannot advance captions.
      raw.value = const Duration(milliseconds: 4010);
      await tester.pump();
      expect(emphasis('Second caption'), 1);
      raw.value = const Duration(milliseconds: 3999);
      await tester.pump();
      expect(
        emphasis('First caption'),
        1,
      ); // Even an 11ms backward seek is honored.
      expect(emphasis('Second caption'), lessThan(1));
      await tester.pumpWidget(const SizedBox.shrink());
      raw.dispose();
      preview.dispose();
      expect(tester.takeException(), isNull);
    },
  );
}
