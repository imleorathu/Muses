import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:muses/controllers/clickable_metadata.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/muses_chrome.dart' show MusesGlassPanel;

Widget _app(
  Locale locale,
  void Function(BuildContext) onPressed, {
  bool muses = false,
}) => ProviderScope(
  child: MaterialApp(
    theme: muses ? MusesTheme.build(Brightness.light) : null,
    locale: locale,
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => onPressed(context),
          child: const Text('Open'),
        ),
      ),
    ),
  ),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('an album that cannot be found names it in the app language', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const Locale('es', 'ES'),
        (context) => navigateToAlbum(context, albumName: 'Example Album'),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Álbum información no disponible'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Go to artist on a song without an artist says so', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const Locale('en'),
        (context) => navigateToArtistCredits(context, artistNames: ' '),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Artist information not available'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the message uses the Muses glass in the Muses style', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const Locale('en'),
        (context) => navigateToArtistCredits(context, artistNames: ' '),
        muses: true,
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final message = find.text('Artist information not available');
    expect(message, findsOneWidget);
    expect(
      find.ancestor(of: message, matching: find.byType(MusesGlassPanel)),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
