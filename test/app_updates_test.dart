import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/features/updates/application/update_provider.dart';
import 'package:muses/features/updates/presentation/app_updates.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/services/app_navigation_service.dart';
import 'package:muses/theme/muses_theme.dart';

const _available = <String, Object>{
  'current': '1.2.0',
  'version': '1.3.0',
  'title': 'Muses 1.3.0',
  'notes': '## Features\n- **Faster** search',
  'code': 4005,
  'targetCode': 4006,
  'available': true,
  'size': 1000,
  'automatic': true,
};

class _Controller extends UpdateController {
  _Controller(this.initial);
  final Map<String, Object> initial;
  final actions = <String>[];
  @override
  UpdateState build() => UpdateState(initial);
  @override
  Future<void> send(String action, [bool? enabled]) async {
    actions.add(action);
    if (action == 'dismiss') {
      state = UpdateState({...state.data, 'dismissed': true});
    }
    if (action == 'open') {
      state = UpdateState(state.data, state.tap + 1);
    }
  }
}

void main() {
  testWidgets('notification opens details once even after dismissal', (
    tester,
  ) async {
    final controller = _Controller({..._available, 'dismissed': true});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [updateProvider.overrideWith(() => controller)],
        child: MaterialApp(
          navigatorKey: AppNavigationService.rootNavigatorKey,
          localizationsDelegates: appLocalizationsDelegates,
          builder: (context, child) => UpdateLifecycle(child: child!),
          home: const Scaffold(body: UpdateBanner()),
        ),
      ),
    );
    expect(controller.actions, ['refresh']);
    expect(find.text('Later'), findsNothing);
    await controller.send('open');
    await tester.pumpAndSettle();
    await controller.send('open');
    await tester.pumpAndSettle();
    expect(find.byType(AppUpdatesPage, skipOffstage: false), findsOneWidget);
    AppNavigationService.rootNavigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byType(AppUpdatesPage), findsNothing);
  });
  test('release text is inert and links are stripped', () {
    expect(
      releaseText(
        '## Changes\n- **Fast** [search](https://example.com)<img src=x>',
      ),
      'Changes\n• Fast search',
    );
  });
  for (final muses in [false, true]) {
    for (final brightness in Brightness.values) {
      testWidgets('dismissible update banner, muses=$muses, $brightness', (
        tester,
      ) async {
        final controller = _Controller(_available);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [updateProvider.overrideWith(() => controller)],
            child: MaterialApp(
              localizationsDelegates: appLocalizationsDelegates,
              theme: muses
                  ? MusesTheme.build(brightness)
                  : ThemeData(brightness: brightness),
              home: const Scaffold(body: UpdateBanner()),
            ),
          ),
        );
        await tester.pump();
        expect(find.textContaining('1.3.0'), findsOneWidget);
        await tester.tap(find.text('Later'));
        await tester.pump();
        expect(find.byType(FilledButton), findsNothing);
        expect(controller.actions, ['dismiss']);
      });
    }
  }

  for (final (data, label, method) in <(Map<String, Object>, String, String)>[
    ({'phase': 'downloading', 'received': 500}, 'Cancel Download', 'cancel'),
    ({'ready': true}, 'Install Update', 'install'),
    ({'ready': true, 'error': 'denied'}, 'Open Settings', 'settings'),
    ({'ready': true, 'error': 'installCancelled'}, 'Install Update', 'install'),
    ({'ready': true, 'error': 'installFailed'}, 'Install Update', 'install'),
    ({'error': 'network'}, 'Retry Download', 'download'),
    ({'available': false, 'success': true}, 'Check for Updates', 'check'),
  ]) {
    testWidgets('update page $data', (tester) async {
      final controller = _Controller({..._available, ...data});
      await tester.pumpWidget(
        ProviderScope(
          overrides: [updateProvider.overrideWith(() => controller)],
          child: MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            home: const AppUpdatesPage(),
          ),
        ),
      );
      await tester.pump();
      if (method == 'cancel') {
        expect(find.textContaining('50%'), findsOneWidget);
      }
      if (method == 'check') {
        expect(find.text('Update successful'), findsOneWidget);
      }
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pump();
      expect(controller.actions, [method]);
    });
  }
}
