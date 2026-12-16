import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/app_bottom_sheet.dart';
import 'package:muses/widgets/player_underlay.dart';

int _contentBuilds = 0;

class _CountedContent extends StatelessWidget {
  const _CountedContent();

  @override
  Widget build(BuildContext context) {
    _contentBuilds++;
    return const SizedBox(key: Key('content'), height: 200);
  }
}

Future<void> _open(
  WidgetTester tester,
  Brightness brightness, {
  Widget? content,
  bool useSafeArea = false,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: MusesTheme.build(brightness),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAppBottomSheet<void>(
                context: context,
                useSafeArea: useSafeArea,
                // Not const, as most sheets: a rebuild of the sheet reaches it.
                // ignore: prefer_const_constructors
                builder: (_) => content ?? _CountedContent(),
              ),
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

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('keyboard frames do not rebuild sheet content ($brightness)', (
      tester,
    ) async {
      addTearDown(tester.view.resetViewInsets);
      await _open(tester, brightness);
      final before = _contentBuilds;
      // The keyboard rises over several frames, each with a new inset.
      for (final bottom in [120.0, 360.0, 600.0, 820.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
        await tester.pump();
      }
      expect(_contentBuilds, before);
    });
  }

  testWidgets('a sheet rests on the keyboard, lifted once', (tester) async {
    addTearDown(tester.view.resetViewInsets);
    await _open(tester, Brightness.dark);
    const keyboard = 600.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
    await tester.pumpAndSettle();
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    final bottom = tester.getBottomLeft(find.byKey(const Key('content'))).dy;
    final keyboardTop = screen.height - keyboard / tester.view.devicePixelRatio;
    expect(bottom, moreOrLessEquals(keyboardTop, epsilon: 1));
  });

  testWidgets('a safe-area sheet stays below the status bar', (tester) async {
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.view.resetPadding);
    tester.view.padding = const FakeViewPadding(top: 90);
    await _open(
      tester,
      Brightness.dark,
      content: const SizedBox(key: Key('tall'), height: 2000),
      useSafeArea: true,
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    await tester.pumpAndSettle();
    final statusBar = 90 / tester.view.devicePixelRatio;
    final sheet = find.ancestor(
      of: find.byKey(const Key('tall')),
      matching: find.byType(AppBottomSheet),
    );
    expect(tester.getTopLeft(sheet).dy, greaterThanOrEqualTo(statusBar));
  });

  testWidgets('a sheet inside the underlay never holds it', (tester) async {
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: MusesTheme.build(Brightness.dark),
          builder: (context, child) => PlayerUnderlay(child: child!),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAppBottomSheet<void>(
                  context: context,
                  useRootNavigator: true,
                  builder: (_) => const SizedBox(height: 200),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    // Drawn inside the underlay: this sheet would freeze itself.
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(PlayerUnderlay.overlayMoving, isFalse);
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(SizedBox).last)).pop();
    await tester.pumpAndSettle();
  });

  testWidgets('a sheet above the underlay holds it only while it moves', (
    tester,
  ) async {
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: MusesTheme.build(Brightness.dark),
          home: PlayerUnderlay(
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showAppBottomSheet<void>(
                    context: context,
                    builder: (_) => const SizedBox(key: Key('s'), height: 200),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(PlayerUnderlay.overlayMoving, isTrue);
    await tester.pumpAndSettle();
    expect(PlayerUnderlay.overlayMoving, isFalse);

    // The keyboard moves the sheet; the page is live once it stops.
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    await tester.pump();
    expect(PlayerUnderlay.overlayMoving, isTrue);
    await tester.pump(const Duration(milliseconds: 200));
    expect(PlayerUnderlay.overlayMoving, isFalse);

    Navigator.of(tester.element(find.byKey(const Key('s')))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(PlayerUnderlay.overlayMoving, isTrue);
    await tester.pumpAndSettle();
    expect(PlayerUnderlay.overlayMoving, isFalse);
  });
}
