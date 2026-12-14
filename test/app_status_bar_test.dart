import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/models/settings.dart';
import 'package:muses/providers/theme_provider.dart';
import 'package:muses/screens/settings/appearance_settings_page.dart';
import 'package:muses/services/app_status_bar.dart';
import 'package:muses/theme/dynamic_color_wrapper.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const bars = MethodChannel('com.musesapp.muses/system_bars');

  setUp(AppStatusBar.reset);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(bars, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('old settings keep the status bar and new ones save the choice', () {
    expect(AppSettings.fromJson({}).hideStatusBar, isFalse);
    const hidden = AppSettings(hideStatusBar: true);
    expect(AppSettings.fromJson(hidden.toJson()).hideStatusBar, isTrue);
  });

  test('Android hides the bar once for the setting and a screen', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final sent = <Object?>[];
    messenger.setMockMethodCallHandler(bars, (call) async {
      expect(call.method, 'hideStatusBar');
      sent.add(call.arguments);
      return null;
    });

    AppStatusBar.setAlwaysHidden(true);
    AppStatusBar.hold();
    expect(sent, [true]);
    // The setting goes off while the screen still asks.
    AppStatusBar.setAlwaysHidden(false);
    expect(AppStatusBar.hidden, isTrue);
    expect(sent, [true]);
    AppStatusBar.release();
    expect(sent, [true, false]);
    // A screen leaving does not show a bar the setting hides.
    AppStatusBar.hold();
    AppStatusBar.setAlwaysHidden(true);
    AppStatusBar.release();
    expect(sent, [true, false, true]);
  });

  test('a revealing screen shows the bar over the setting until it ends',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final sent = <Object?>[];
    messenger.setMockMethodCallHandler(bars, (call) async {
      sent.add(call.arguments);
      return null;
    });

    AppStatusBar.setAlwaysHidden(true);
    expect(sent, [true]);
    AppStatusBar.reveal();
    expect(AppStatusBar.hidden, isFalse);
    expect(sent, [true, false]);
    // A screen asking to hide meanwhile does not cover the revealing one.
    AppStatusBar.hold();
    expect(sent, [true, false]);
    AppStatusBar.release();
    AppStatusBar.endReveal();
    expect(AppStatusBar.hidden, isTrue);
    expect(sent, [true, false, true]);
    // Ending a reveal that never began changes nothing.
    AppStatusBar.endReveal();
    expect(sent, [true, false, true]);
  });

  test('iOS hides the bar through the system overlays', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });

    AppStatusBar.hold();
    expect(calls.single.method, 'SystemChrome.setEnabledSystemUIOverlays');
    expect(calls.single.arguments, ['SystemUiOverlay.bottom']);
    AppStatusBar.release();
    expect(calls.last.method, 'SystemChrome.setEnabledSystemUIMode');
    expect(calls.last.arguments, 'SystemUiMode.edgeToEdge');
  });

  Future<void> openAppearance(WidgetTester tester) async {
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialThemeSettingsProvider.overrideWithValue(
            loadBootstrapThemeSettings(prefs),
          ),
        ],
        child: DynamicColorWrapper(
          builder: (light, dark, mode) => MaterialApp(
            theme: light,
            darkTheme: dark,
            themeMode: mode,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const MusesSettingsTheme(child: AppearanceSettingsPage()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Appearance saves the choice on a phone', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await openAppearance(tester);
    final row = find.byKey(const ValueKey('hide-status-bar'));
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('app_settings'), contains('"hideStatusBar":true'));
    expect(tester.takeException(), isNull);
  });
}
