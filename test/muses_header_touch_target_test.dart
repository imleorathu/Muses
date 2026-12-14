import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/models/settings.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/app_icon_button.dart';
import 'package:muses/widgets/app_sliver_header.dart';

import 'support/fixed_settings.dart';

void main() {
  for (final brightness in Brightness.values) {
    for (final direction in TextDirection.values) {
      testWidgets('Back keeps its glass geometry with a larger touch target '
          '($brightness, $direction)', (tester) async {
        tester.view.physicalSize = const Size(412, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final semantics = tester.ensureSemantics();
        try {
          final boundaryKey = GlobalKey();
          var presses = 0;
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                settingsProvider.overrideWith(
                  () => FixedSettingsNotifier(const AppSettings()),
                ),
              ],
              child: MaterialApp(
                theme: MusesTheme.build(brightness),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                builder: (_, child) =>
                    Directionality(textDirection: direction, child: child!),
                home: Scaffold(
                  body: RepaintBoundary(
                    key: boundaryKey,
                    child: CustomScrollView(
                      slivers: [
                        AppSliverHeader.page(
                          title: 'Settings',
                          onBack: () => presses++,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final button = tester.getRect(find.byType(AppIconButton));
          expect(
            button,
            Rect.fromLTWH(direction == TextDirection.ltr ? 16 : 352, 6, 44, 44),
          );
          final target = tester.getSemantics(find.bySemanticsLabel('Back'));
          expect(target.rect.width, greaterThanOrEqualTo(48));
          expect(target.rect.height, greaterThanOrEqualTo(48));
          final edge = direction == TextDirection.ltr
              ? Offset(button.left - 1, button.center.dy)
              : Offset(button.right + 1, button.center.dy);
          await tester.tapAt(edge);
          await tester.pumpAndSettle();
          expect(presses, 1);
          await tester.tapAt(button.center);
          await tester.pumpAndSettle();
          expect(
            presses,
            2,
            reason: 'inner and outer gestures must not double-fire',
          );

          if (const bool.fromEnvironment('MUSES_WRITE_REVIEW_IMAGES')) {
            await tester.runAsync(() async {
              final boundary =
                  boundaryKey.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final image = await boundary.toImage();
              try {
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                final file = File(
                  'output/releases/v1.0.0/visual-review/'
                  'header-${brightness.name}-${direction.name}.png',
                );
                await file.parent.create(recursive: true);
                await file.writeAsBytes(bytes!.buffer.asUint8List());
              } finally {
                image.dispose();
              }
            });
          }
        } finally {
          semantics.dispose();
        }
      });
    }
  }
}
