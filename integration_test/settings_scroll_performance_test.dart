import 'package:flutter_test/flutter_test.dart';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/models/theme_settings.dart';
import 'package:muses/providers/theme_provider.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/providers/runtime_profile_provider.dart';
import 'package:muses/screens/settings/appearance_settings_page.dart';
import 'package:muses/screens/settings/playback_settings_page.dart';
import 'package:muses/screens/settings/lyrics_settings_page.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/muses_chrome.dart';
import 'package:muses/widgets/muses_glass_preparation.dart';
import 'package:muses/widgets/muses_page_sheet.dart';
import 'package:muses/widgets/player_underlay.dart';

import '../test/support/fixed_settings.dart';
import 'performance_probe.dart';

class _Theme extends ThemeNotifier {
  @override
  ThemeSettings build() => const ThemeSettings(musesGlassClarity: 1);
}

void main() {
  final binding = PerformanceTestBinding.ensureInitialized();
  for (final (name, page) in <(String, Widget)>[
    ('appearance', const AppearanceSettingsPage()),
    ('playback', const PlaybackSettingsPage()),
    ('lyrics', const LyricsSettingsPage()),
  ]) {
    testWidgets('full glass Settings scrolling: $name', (tester) async {
      final probe = PerformanceProbe(binding, tester, suite: 'settings_$name');
      final button = GlobalKey();
      final capture = GlobalKey();
      addTearDown(() => PlayerUnderlay.debugSetCoveredClipping(true));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(FixedSettingsNotifier.new),
            themeProvider.overrideWith(_Theme.new),
            musesGlassLevelProvider.overrideWithValue(MusesGlassLevel.liquid),
            musesBlurEnabledProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            theme: MusesTheme.build(Brightness.dark, glassClarity: 1),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (_, child) => RepaintBoundary(
              key: capture,
              child: MusesGlassPreparation(child: child!),
            ),
            home: PlayerUnderlay(
              child: Scaffold(
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Color(0xff524584), Color(0xffaa6858)],
                        ),
                      ),
                    ),
                    const Positioned(
                      left: 20,
                      right: 20,
                      bottom: 20,
                      child: MusesGlassPanel(child: SizedBox(height: 60)),
                    ),
                    const Positioned(
                      left: 20,
                      right: 20,
                      bottom: 100,
                      child: MusesGlassPanel(child: SizedBox(height: 60)),
                    ),
                    Center(
                      child: Builder(
                        builder: (context) => TextButton(
                          key: button,
                          onPressed: () => showMusesPageSheet<void>(
                            context: context,
                            builder: (_) => MusesSettingsTheme(child: page),
                          ),
                          child: const Text('Open settings'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await probe.wait(const Duration(milliseconds: 800));
      await tester.tap(find.byKey(button));
      await probe.wait(const Duration(milliseconds: 900));
      final scrollable = find.byType(Scrollable).hitTestable().first;
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(0), reason: name);
      for (final optimized in [false, true]) {
        PlayerUnderlay.debugSetCoveredClipping(optimized);
        await probe.measure(
          optimized ? 'optimized_scroll' : 'original_scroll',
          () async {
            await position.animateTo(
              position.maxScrollExtent,
              duration: const Duration(milliseconds: 1600),
              curve: Curves.linear,
            );
            await position.animateTo(
              0,
              duration: const Duration(milliseconds: 1600),
              curve: Curves.linear,
            );
          },
          repetitions: 2,
        );
      }
      expect(tester.takeException(), isNull);
      Future<List<int>> pixels() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(capture),
        );
        final image = await boundary.toImage(
          pixelRatio: tester.view.devicePixelRatio,
        );
        try {
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          return data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
        } finally {
          image.dispose();
        }
      }

      PlayerUnderlay.debugSetCoveredClipping(false);
      await probe.wait(const Duration(milliseconds: 250));
      final original = await pixels();
      PlayerUnderlay.debugSetCoveredClipping(true);
      await probe.wait(const Duration(milliseconds: 250));
      final clipped = await pixels();
      var changed = 0;
      for (var i = 0; i < original.length; i++) {
        if (original[i] != clipped[i]) changed++;
      }
      expect(changed, 0, reason: 'Occlusion must preserve every visible pixel');
      await probe.finish(metadata: {'occlusion_changed_bytes': changed});
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
