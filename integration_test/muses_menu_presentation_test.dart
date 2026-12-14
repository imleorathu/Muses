import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:muses/providers/runtime_profile_provider.dart';
import 'package:muses/services/custom_font_service.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/muses_chrome.dart';
import 'package:muses/widgets/muses_context_menu.dart';
import 'package:muses/widgets/muses_glass_preparation.dart';

import 'performance_probe.dart';

void main() {
  final binding = PerformanceTestBinding.ensureInitialized();
  for (final (brightness, clear) in [
    for (final brightness in Brightness.values)
      for (final clear in [false, true]) (brightness, clear),
  ]) {
    testWidgets(
      'anchored squircle glass with imported font ($brightness, clear: $clear)',
      (tester) async {
        final probe = PerformanceProbe(
          binding,
          tester,
          suite: 'menu_650_${brightness.name}_${clear ? 'clear' : 'tinted'}',
        );
        final capture = GlobalKey();
        final button = GlobalKey();
        final temporary = await (await getTemporaryDirectory()).createTemp(
          'font-ui-test-',
        );
        addTearDown(() => temporary.delete(recursive: true));
        final fonts = CustomFontService(directory: () async => temporary);
        final bytes = await rootBundle.load('assets/fonts/InterVariable.ttf');
        final id = await fonts.import(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
        final family = await fonts.restore(id);
        expect(family, isNotNull);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              musesGlassLevelProvider.overrideWithValue(MusesGlassLevel.liquid),
              musesBlurEnabledProvider.overrideWithValue(true),
            ],
            child: MaterialApp(
              theme: MusesTheme.build(
                brightness,
                glassClarity: 1,
                fontFamily: family,
              ),
              builder: (_, child) => RepaintBoundary(
                key: capture,
                child: MusesGlassPreparation(child: child!),
              ),
              home: Scaffold(
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color(0xff524584),
                            Color(0xffaa6858),
                            Color(0xff355e65),
                          ],
                        ),
                      ),
                    ),
                    const Center(
                      child: Text(
                        'Your music\nYour library',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 48,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 120,
                      right: 24,
                      child: Builder(
                        builder: (context) => IconButton(
                          key: button,
                          icon: const Icon(Icons.more_horiz),
                          onPressed: () => showMusesContextMenu<void>(
                            context: context,
                            anchor: musesMenuAnchor(button.currentContext!),
                            builder: (menuContext) => MusesContextMenu(
                              clearGlass: clear,
                              quickActions: [
                                MusesMenuAction(
                                  icon: Icons.favorite_border,
                                  label: 'Favorite',
                                  onPressed: () {},
                                ),
                                MusesMenuAction(
                                  icon: Icons.share_outlined,
                                  label: 'Share',
                                  onPressed: () {},
                                ),
                              ],
                              groups: [
                                [
                                  MusesMenuAction(
                                    icon: Icons.queue_music,
                                    label: 'Add to playlist',
                                    onPressed: () {},
                                  ),
                                  MusesMenuAction(
                                    icon: Icons.album_outlined,
                                    label: 'Go to album',
                                    subtitle: 'Example album',
                                    onPressed: () {},
                                  ),
                                  MusesMenuAction(
                                    icon: Icons.person_outline,
                                    label: 'Go to artist',
                                    onPressed: () {},
                                  ),
                                ],
                                [
                                  MusesMenuAction(
                                    icon: Icons.close,
                                    label: 'Close',
                                    onPressed: () => Navigator.pop(menuContext),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await probe.wait(const Duration(milliseconds: 500));

        Future<void> captureMenu(String phase) async {
          await tester.runAsync(() async {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(capture),
            );
            final image = await boundary.toImage(
              pixelRatio: tester.view.devicePixelRatio,
            );
            try {
              final png = (await image.toByteData(
                format: ui.ImageByteFormat.png,
              ))!;
              final file = File(
                '${(await getTemporaryDirectory()).path}/menu-$phase-${brightness.name}-${clear ? 'clear' : 'tinted'}.png',
              );
              await file.writeAsBytes(
                png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
              );
              debugPrint('MENU_PRESENTATION: ${file.path}');
            } finally {
              image.dispose();
            }
          });
        }

        Future<void> open({bool captureOpening = false}) async {
          await tester.tap(find.byKey(button));
          if (captureOpening) {
            await probe.wait(const Duration(milliseconds: 64));
            final menu = tester.renderObject<RenderBox>(
              find.byType(MusesGlassPanel),
            );
            final width =
                (menu.localToGlobal(Offset(menu.size.width, 0)) -
                        menu.localToGlobal(Offset.zero))
                    .dx;
            final resting = tester
                .renderObject<RenderBox>(find.byType(MusesContextMenu))
                .size
                .width;
            expect(width, lessThan(resting));
            expect(
              tester
                  .widget<MusesGlassPanel>(find.byType(MusesGlassPanel))
                  .glassProgress,
              1,
            );
            await captureMenu('opening');
          }
          await probe.wait(const Duration(milliseconds: 1000));
          expect(find.byType(MusesContextMenu), findsOneWidget);
        }

        Future<void> close() async {
          await tester.tap(find.text('Close'));
          await probe.wait(const Duration(milliseconds: 450));
          expect(find.byType(MusesContextMenu), findsNothing);
        }

        await probe.measure('open_close', () async {
          await open();
          await close();
        });
        await open(captureOpening: true);
        final menuContext = tester.element(find.byType(MusesContextMenu));
        expect(Theme.of(menuContext).textTheme.bodyLarge?.fontFamily, family);
        await captureMenu('settled');
        await close();
        await probe.finish(metadata: {'clear_glass': clear});
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
