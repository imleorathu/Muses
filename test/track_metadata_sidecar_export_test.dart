import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart'
    show FlutterSecureStorage;
import 'package:flutter_test/flutter_test.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/models/library_database_models.dart';
import 'package:muses/providers/extension_provider.dart';
import 'package:muses/screens/track_metadata_screen.dart';
import 'package:muses/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_icon_finder.dart';

class _Extensions extends ExtensionNotifier {
  @override
  ExtensionState build() => const ExtensionState(isInitialized: true);
}

Future<void> _settleIo(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  });
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a moved song with no saved cover offers lyrics only', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [extensionProvider.overrideWith(_Extensions.new)],
        child: MaterialApp(
          theme: AppTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: TrackMetadataScreen(
            localItem: LocalLibraryItem(
              id: 'moved-no-cover',
              trackName: 'Fixture Song',
              artistName: 'Fixture Artist',
              albumName: 'Fixture Album',
              filePath: '/missing/Moved.flac',
              scannedAt: DateTime.utc(2026),
              format: 'flac',
            ),
          ),
        ),
      ),
    );
    await _settleIo(tester);
    await tester.tap(findAppIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    expect(find.text('Save Cover Art'), findsNothing);
    expect(find.text('Save Lyrics (.lrc)'), findsOneWidget);
  });
}
