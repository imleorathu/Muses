import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/models/settings.dart';
import 'package:muses/models/theme_settings.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/screens/settings/playback_settings_page.dart';
import 'package:muses/screens/settings/settings_tab.dart';
import 'package:muses/services/app_remote_config_service.dart';
import 'package:muses/theme/app_theme.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _external = AppSettings(playerMode: 'external');
const _playerRow = ValueKey('settings-player-choice');

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required AppSettings settings,
  bool muses = false,
  bool asPage = false,
  Size size = const Size(400, 2400),
  Map<String, Object> prefs = const {},
  List<Override> overrides = const [],
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      initialSettingsProvider.overrideWithValue(settings),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: muses
            ? MusesTheme.build(Brightness.dark, accent: MusesAccent.blue)
            : AppTheme.light(),
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SettingsTab(
            asPage: asPage,
            remoteConfigService: AppRemoteConfigService(
              client: MockClient((_) async => http.Response('{}', 200)),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

AppLocalizations _l10n(WidgetTester tester) =>
    AppLocalizations.of(tester.element(find.byType(SettingsTab)));

double _top(WidgetTester tester, String title) =>
    tester.getTopLeft(find.text(title)).dy;

void main() {
  for (final muses in [false, true]) {
    final style = muses ? 'Muses' : 'Material';

    testWidgets('$style: another app puts the download pages first and the '
        'player choice in the list', (tester) async {
      await _pump(tester, settings: _external, muses: muses);
      final l10n = _l10n(tester);

      expect(
        _top(tester, l10n.settingsDownload),
        lessThan(_top(tester, l10n.settingsLocalLibrary)),
      );
      expect(
        _top(tester, l10n.settingsLyrics),
        lessThan(_top(tester, l10n.settingsLocalLibrary)),
      );
      expect(
        _top(tester, l10n.settingsLocalLibrary),
        lessThan(_top(tester, l10n.settingsAppearance)),
      );
      expect(find.byKey(_playerRow), findsOneWidget);
      expect(find.text(l10n.libraryExternalPlayer), findsOneWidget);
      expect(find.text(l10n.libraryPlayback), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$style: the built-in player keeps the usual list', (
      tester,
    ) async {
      await _pump(tester, settings: const AppSettings(), muses: muses);
      final l10n = _l10n(tester);

      expect(
        _top(tester, l10n.settingsAppearance),
        lessThan(_top(tester, l10n.settingsDownload)),
      );
      expect(find.byKey(_playerRow), findsNothing);
      expect(find.text(l10n.libraryPlayback), findsOneWidget);
    });

    testWidgets('$style: the player row brings the built-in player back', (
      tester,
    ) async {
      final container = await _pump(tester, settings: _external, muses: muses);
      final l10n = _l10n(tester);

      await tester.tap(find.byKey(_playerRow));
      await tester.pumpAndSettle();
      // The choice opens over the list, not as a page.
      expect(find.byType(PlaybackSettingsPage), findsNothing);
      await tester.tap(find.text(l10n.libraryBuiltInPreviewPlayer));
      await tester.pumpAndSettle();

      expect(container.read(settingsProvider).playerMode, 'internal');
      expect(find.byKey(_playerRow), findsNothing);
      expect(find.text(l10n.libraryPlayback), findsOneWidget);
      expect(
        _top(tester, l10n.settingsAppearance),
        lessThan(_top(tester, l10n.settingsDownload)),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a search result for the player opens the choice too', (
    tester,
  ) async {
    await _pump(tester, settings: _external);
    final l10n = _l10n(tester);

    await tester.enterText(
      find.byType(TextField),
      l10n.libraryBuiltInPreviewPlayer,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(
        ValueKey(
          'settings-search:${l10n.libraryPlayback}:'
          '${l10n.libraryBuiltInPreviewPlayer}',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PlaybackSettingsPage), findsNothing);
    expect(find.text(l10n.libraryExternalPlayerSubtitle), findsOneWidget);
  });
}
