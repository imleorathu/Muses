import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/models/ffmpeg_models.dart';
import 'package:muses/screens/track_metadata_screen.dart';
import 'package:muses/theme/app_theme.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/utils/desktop_platform.dart';
import 'package:muses/widgets/desktop/desktop_push_button.dart';
import 'package:muses/widgets/expressive_button.dart';

final _tracks = [
  for (var i = 1; i <= 3; i++)
    CueSplitTrackInfo(
      number: i,
      title: 'Track $i',
      artist: '',
      isrc: '',
      composer: '',
      startSec: (i - 1) * 100.0,
      endSec: i * 100.0,
    ),
];

void main() {
  tearDown(() => debugDesktopPlatformOverride = null);

  Future<int> pumpSheet(
    WidgetTester tester, {
    required bool desktop,
    required bool muses,
  }) async {
    debugDesktopPlatformOverride = desktop;
    var splits = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: muses ? MusesTheme.build(Brightness.dark) : AppTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: CueSplitSheet(
            album: 'Album',
            artist: 'Artist',
            tracks: _tracks,
            onSplit: () => splits++,
          ),
        ),
      ),
    );
    await tester.pump();
    return splits;
  }

  testWidgets('a Muses computer lists plain rows over capsule buttons', (
    tester,
  ) async {
    await pumpSheet(tester, desktop: true, muses: true);
    expect(find.byKey(const ValueKey('cue-split-desktop')), findsOneWidget);
    expect(find.byType(CircleAvatar), findsNothing);
    expect(find.byType(ExpressiveButton), findsNothing);
    final title = tester.widget<Text>(find.text('Track 1'));
    expect(title.style?.fontSize, 13);
    // The number sits in a quiet gray column, not in a filled disc.
    final number = tester.widget<Text>(find.text('1'));
    expect(number.style?.fontSize, 11);
    final buttons = find.byType(DesktopPushButton);
    expect(buttons, findsNWidgets(2));
    expect(tester.widget<DesktopPushButton>(buttons.last).accent, isTrue);
    expect(tester.getSize(buttons.last).height, 28);
    expect(
      tester.getTopRight(buttons.last).dx,
      greaterThan(tester.getTopRight(buttons.first).dx),
    );
  });

  for (final (desktop, muses) in [(false, true), (true, false)]) {
    testWidgets('desktop: $desktop, muses: $muses keeps the full-width '
        'button and numbered discs', (tester) async {
      await pumpSheet(tester, desktop: desktop, muses: muses);
      expect(find.byKey(const ValueKey('cue-split-desktop')), findsNothing);
      expect(find.byType(CircleAvatar), findsNWidgets(3));
      expect(find.byType(ExpressiveButton), findsOneWidget);
      expect(find.byType(DesktopPushButton), findsNothing);
    });
  }
}
