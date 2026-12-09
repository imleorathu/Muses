import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/screens/settings/about_page.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/utils/desktop_platform.dart';
import 'package:muses/widgets/settings_form.dart';

void main() {
  setUp(() => debugDesktopPlatformOverride = true);
  tearDown(() => debugDesktopPlatformOverride = null);

  testWidgets('the form lists translators as names in two columns', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: MusesTheme.build(Brightness.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: MusesSettingsForm(
              child: Navigator(
                onGenerateRoute: (_) =>
                    MaterialPageRoute<void>(builder: (_) => const AboutPage()),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Plain 13 pt names, no chips: the first two share a line, side by
    // side.
    final first = find.text('Pedro Marcondes');
    final second = find.text('Credits 125');
    expect(tester.widget<Text>(first).style?.fontSize, 13);
    expect(tester.getTopLeft(first).dy, tester.getTopLeft(second).dy);
    expect(
      tester.getTopLeft(second).dx,
      greaterThan(tester.getTopRight(first).dx),
    );
    final scheme = Theme.of(tester.element(first)).colorScheme;
    expect(
      find.ancestor(
        of: first,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Material && widget.color == scheme.secondaryContainer,
        ),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}
