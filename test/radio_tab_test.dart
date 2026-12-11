import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/features/radio/presentation/radio_tab.dart';
import 'package:muses/theme/app_theme.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/muses_chrome.dart';
import 'package:muses/features/radio/presentation/widgets/radio_tab_toolbar.dart';

/// A stand-in page that scrolls like the real ones, led by a computer's
/// toolbar with [buttons] and [search] where the tab gives one.
Widget _page(String name, {List<Widget> buttons = const [], Widget? search}) =>
    Builder(
      builder: (context) => CustomScrollView(
        slivers: [
          ?radioTabHeader(context, buttons: buttons, search: search),
          SliverList.builder(
            itemCount: 30,
            itemBuilder: (_, index) => ListTile(title: Text('$name $index')),
          ),
        ],
      ),
    );

/// A stand-in page that records each time it is created.
class _CountedPage extends StatefulWidget {
  const _CountedPage(this.name, this.created);

  final String name;
  final List<String> created;

  @override
  State<_CountedPage> createState() => _CountedPageState();
}

class _CountedPageState extends State<_CountedPage> {
  @override
  void initState() {
    super.initState();
    widget.created.add(widget.name);
  }

  @override
  Widget build(BuildContext context) => _page(widget.name);
}

Future<AppLocalizations> _pump(
  WidgetTester tester, {
  required bool muses,
  List<Widget>? pages,
}) async {
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() => radioTabPage.value = RadioTabPage.stations);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: muses ? MusesTheme.build(Brightness.dark) : AppTheme.light(),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RadioTab(
          pages: pages ?? [_page('station'), _page('show'), _page('book')],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return AppLocalizations.of(tester.element(find.byType(RadioTab)));
}

void main() {
  for (final muses in [false, true]) {
    final style = muses ? 'Muses' : 'Material';

    testWidgets('Radio switches between its three pages ($style)', (
      tester,
    ) async {
      final l10n = await _pump(tester, muses: muses);
      final switcher = muses
          ? find.byType(MusesSegmentedControl)
          : find.byType(TabBar);
      expect(switcher, findsOneWidget);
      expect(find.byType(muses ? TabBar : MusesSegmentedControl), findsNothing);
      expect(find.text(l10n.navRadio), findsWidgets);
      expect(find.text('station 0'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: switcher,
          matching: find.text(l10n.libraryPodcasts),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('show 0'), findsOneWidget);
      expect(find.text('station 0'), findsNothing);
      expect(radioTabPage.value, RadioTabPage.podcasts);

      // A link that opens a book picks the page first.
      radioTabPage.value = RadioTabPage.audiobooks;
      await tester.pumpAndSettle();
      expect(find.text('book 0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Muses pages follow a swipe, and the selection moves as the '
      'page passes halfway', (tester) async {
    await _pump(tester, muses: true);
    int selected() => tester
        .widget<MusesSegmentedControl>(find.byType(MusesSegmentedControl))
        .selectedIndex;
    final finger = await tester.startGesture(
      tester.getCenter(find.text('station 2')),
    );
    await finger.moveBy(const Offset(-40, 0));
    await finger.moveBy(const Offset(-100, 0));
    await tester.pump();
    // Both pages show under the finger, the new one beside the old.
    expect(find.text('station 2'), findsOneWidget);
    expect(find.text('show 2'), findsOneWidget);
    expect(selected(), 0);
    await finger.moveBy(const Offset(-120, 0));
    await tester.pump();
    expect(selected(), 1);
    expect(radioTabPage.value, RadioTabPage.stations);
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.text('station 2'), findsNothing);
    expect(radioTabPage.value, RadioTabPage.podcasts);
    expect(selected(), 1);

    // The page swiped to scrolls with the header, as one opened by a tap.
    await tester.drag(find.text('show 6'), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('show 0'), findsNothing);
    await tester.fling(find.text('show 14'), const Offset(300, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('station 2'), findsOneWidget);
    expect(radioTabPage.value, RadioTabPage.stations);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a short Muses swipe goes back to the page it left', (
    tester,
  ) async {
    await _pump(tester, muses: true);
    await tester.drag(find.text('station 2'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('station 2'), findsOneWidget);
    expect(find.text('show 2'), findsNothing);
    expect(radioTabPage.value, RadioTabPage.stations);
    expect(
      tester
          .widget<MusesSegmentedControl>(find.byType(MusesSegmentedControl))
          .selectedIndex,
      0,
    );
  });

  testWidgets('a Muses page left and returned to is not built again', (
    tester,
  ) async {
    final created = <String>[];
    final l10n = await _pump(
      tester,
      muses: true,
      pages: [
        for (final name in ['station', 'show', 'book'])
          _CountedPage(name, created),
      ],
    );
    Future<void> open(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await open(l10n.libraryPodcasts);
    await open(l10n.libraryLiveRadio);
    await open(l10n.libraryAudiobooks);
    await open(l10n.libraryPodcasts);
    expect(created, ['station', 'show', 'book']);
    expect(find.text('show 0'), findsOneWidget);
    expect(find.text('station 0'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a kept Muses page stays where it was scrolled', (tester) async {
    await _pump(tester, muses: true);
    // A link can open another page while the header is folded away.
    Future<void> open(RadioTabPage page) async {
      radioTabPage.value = page;
      await tester.pumpAndSettle();
    }

    await tester.drag(find.text('station 6'), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('station 0'), findsNothing);
    final left = tester.getTopLeft(find.text('station 12'));

    await open(RadioTabPage.podcasts);
    expect(find.text('show 0'), findsOneWidget);
    await tester.drag(find.text('show 6'), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('show 0'), findsNothing);

    await open(RadioTabPage.stations);
    expect(tester.getTopLeft(find.text('station 12')), left);
    await open(RadioTabPage.podcasts);
    expect(find.text('show 0'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Material pages also follow a swipe', (tester) async {
    await _pump(tester, muses: false);
    await tester.fling(find.text('station 2'), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('show 2'), findsOneWidget);
    expect(radioTabPage.value, RadioTabPage.podcasts);
  });
}
