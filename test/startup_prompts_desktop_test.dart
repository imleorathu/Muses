import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoButton;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/services/app_remote_config_service.dart';
import 'package:muses/services/update_checker.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/utils/desktop_platform.dart';
import 'package:muses/widgets/app_announcement_dialog.dart';
import 'package:muses/widgets/desktop/desktop_alert_panel.dart';
import 'package:muses/widgets/desktop/desktop_push_button.dart';
import 'package:muses/widgets/muses_chrome.dart';
import 'package:muses/widgets/update_dialog.dart';

const _update = UpdateInfo(
  version: '9.0.0',
  changelog: '## Added\n- Faster library scans\n',
  downloadUrl: 'https://example.com/release',
);

const _notice = RemoteAnnouncement(
  id: 'notice',
  enabled: true,
  title: 'Service notice',
  message: 'Some sources are paused tonight.',
  ctaEnabled: true,
  ctaLabel: 'Read more',
  ctaUrl: 'https://example.com/notice',
);

Future<void> _open(
  WidgetTester tester, {
  required bool muses,
  required void Function(BuildContext context) show,
}) async {
  tester.view.physicalSize = const Size(1200, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: muses ? MusesTheme.build(Brightness.dark) : ThemeData(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => show(context),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Finder _push(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byType(DesktopPushButton),
);

void main() {
  setUp(() => debugDesktopPlatformOverride = true);
  tearDown(() => debugDesktopPlatformOverride = null);

  testWidgets('a Muses computer shows the update as an alert panel', (
    tester,
  ) async {
    var disabled = 0;
    await _open(
      tester,
      muses: true,
      show: (context) => showUpdateDialog(
        context,
        updateInfo: _update,
        onDisableUpdates: () => disabled++,
      ),
    );
    expect(find.byType(DesktopAlertPanel), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('Update Available')).style?.fontSize,
      13,
    );
    final install = _push('View Release');
    expect(tester.widget<DesktopPushButton>(install).accent, isTrue);
    expect(
      tester.getSize(
        find.descendant(of: install, matching: find.byType(CupertinoButton)),
      ),
      isA<Size>().having((size) => size.height, 'height', 28),
    );
    expect(_push('Later'), findsOneWidget);
    // The panel stays narrow, not a phone sheet across the window.
    expect(
      tester
          .getSize(
            find.descendant(
              of: find.byType(DesktopAlertPanel),
              matching: find.byType(MusesGlassPanel),
            ),
          )
          .width,
      desktopAlertPanelWidth,
    );
    await tester.tap(_push("Don't remind"));
    await tester.pumpAndSettle();
    expect(disabled, 1);
    expect(find.byType(UpdateDialog), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a required update offers no way to put it off', (tester) async {
    await _open(
      tester,
      muses: true,
      show: (context) => showUpdateDialog(
        context,
        updateInfo: const UpdateInfo(
          version: '9.0.0',
          changelog: '',
          downloadUrl: 'https://example.com/release',
          releasesBehind: 4,
        ),
        forced: true,
        onDisableUpdates: () => fail('Cannot disable a required update'),
      ),
    );
    expect(find.text('Update required'), findsOneWidget);
    expect(find.text('Later'), findsNothing);
    expect(find.text("Don't remind"), findsNothing);
    expect(_push('View Release'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a Muses computer closes a notice with a push button', (
    tester,
  ) async {
    var dismissals = 0;
    await _open(
      tester,
      muses: true,
      show: (context) => showAppAnnouncementDialog(
        context,
        announcement: _notice,
        onDismiss: () => dismissals++,
      ),
    );
    expect(find.byType(DesktopAlertPanel), findsOneWidget);
    expect(find.byType(IconButton), findsNothing);
    expect(tester.widget<DesktopPushButton>(_push('Read more')).accent, true);
    await tester.tap(_push('Close'));
    await tester.pumpAndSettle();
    expect(dismissals, 1);
    expect(find.byType(AppAnnouncementDialog), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final muses in [false, true]) {
    testWidgets('other layouts keep their dialogs (Muses: $muses)', (
      tester,
    ) async {
      // Material on a computer, or Muses on a phone.
      if (muses) debugDesktopPlatformOverride = false;
      await _open(
        tester,
        muses: muses,
        show: (context) => showUpdateDialog(
          context,
          updateInfo: _update,
          onDisableUpdates: () {},
        ),
      );
      expect(find.byType(DesktopAlertPanel), findsNothing);
      expect(find.byType(DesktopPushButton), findsNothing);
      expect(find.text('Later'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }
}
