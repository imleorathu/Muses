import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/muses_page_sheet.dart';

int _pageBuilds = 0;

class _CountedPage extends StatelessWidget {
  const _CountedPage();

  @override
  Widget build(BuildContext context) {
    _pageBuilds++;
    return const Scaffold(body: TextField());
  }
}

void main() {
  testWidgets('keyboard frames do not rebuild the page in a page sheet', (
    tester,
  ) async {
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      MaterialApp(
        theme: MusesTheme.build(Brightness.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showMusesPageSheet<void>(
                context: context,
                // Not const, as most pages: a forced page rebuild reaches it.
                // ignore: prefer_const_constructors
                builder: (_) => _CountedPage(),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(_CountedPage), findsOneWidget);

    final before = _pageBuilds;
    // The keyboard rises over several frames, each with a new inset.
    for (final bottom in [120.0, 360.0, 600.0, 820.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: bottom);
      await tester.pump();
    }
    expect(_pageBuilds, before);
  });
}
