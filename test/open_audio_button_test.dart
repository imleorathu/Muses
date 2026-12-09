import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muses/controllers/open_audio_controller.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/open_audio_button.dart';

class _EmptyFolder extends OpenAudioController {
  @override
  Future<void> pickFolder() async => throw const OpenAudioNoFilesException();
}

void main() {
  for (final muses in [false, true]) {
    testWidgets('a folder without audio says so in words (Muses: $muses)', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            openAudioControllerProvider.overrideWith(_EmptyFolder.new),
          ],
          child: MaterialApp(
            theme: muses
                ? MusesTheme.build(Brightness.dark)
                : ThemeData(useMaterial3: true),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () => pickOpenAudio(context, ref, folder: true),
                  child: const Text('Open folder'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open folder'));
      await tester.pump();
      expect(
        find.textContaining('No supported audio files found there'),
        findsOneWidget,
      );
      expect(find.textContaining('Cannot open file'), findsNothing);
      await tester.pumpAndSettle(const Duration(seconds: 5));
      expect(tester.takeException(), isNull);
    });
  }
}
