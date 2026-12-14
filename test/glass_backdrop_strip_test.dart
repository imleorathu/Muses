// ignore_for_file: implementation_imports
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/src/engine/liquid_glass_layer.dart';
import 'package:liquid_glass_widgets/src/engine/liquid_glass_settings.dart';
import 'package:liquid_glass_widgets/src/engine/rendering/liquid_glass_render_object.dart';
import 'package:liquid_glass_widgets/src/renderer/glass_backdrop_group_boundary.dart';
import 'package:liquid_glass_widgets/src/renderer/glass_backdrop_strip.dart';

void main() {
  group('canReplayBackdrop', () {
    const strip = Rect.fromLTRB(0, 600, 400, 800);
    BackdropFilterLayer read() =>
        BackdropFilterLayer(filter: ui.ImageFilter.blur(sigmaX: 2, sigmaY: 2));

    test('a page of pictures, clips and fades is drawn again', () {
      final page = OffsetLayer()
        ..append(
          ClipRectLayer(clipRect: const Rect.fromLTRB(0, 0, 400, 800))
            ..append(OpacityLayer(alpha: 120)..append(OffsetLayer())),
        );
      expect(canReplayBackdrop(page, strip), isTrue);
    });

    test('a filter without a clip, or clipped into the strip, is not', () {
      expect(canReplayBackdrop(OffsetLayer()..append(read()), strip), isFalse);
      final low = OffsetLayer()
        ..append(
          OffsetLayer(offset: const Offset(0, 580))..append(
            ClipRectLayer(clipRect: const Rect.fromLTRB(0, 0, 400, 60))
              ..append(read()),
          ),
        );
      expect(canReplayBackdrop(low, strip), isFalse);
      final stretch = OffsetLayer()
        ..append(
          ImageFilterLayer(
            imageFilter: ui.ImageFilter.blur(sigmaX: 2, sigmaY: 2),
          ),
        );
      expect(canReplayBackdrop(stretch, strip), isFalse);
    });

    test('a filter clipped away from the strip does not matter', () {
      final page = OffsetLayer()
        ..append(
          OffsetLayer(offset: const Offset(0, 100))..append(
            ClipRectLayer(clipRect: const Rect.fromLTRB(0, 0, 400, 60))
              ..append(read()),
          ),
        );
      expect(canReplayBackdrop(page, strip), isTrue);
      // The same page, scrolled so far down that the filter meets the strip.
      expect(
        canReplayBackdrop(
          page,
          strip,
          transform: Matrix4.translationValues(0, 500, 0),
        ),
        isFalse,
      );
    });

    test('a platform view is not', () {
      final page = OffsetLayer()
        ..append(PlatformViewLayer(rect: Rect.zero, viewId: 1));
      expect(canReplayBackdrop(page, strip), isFalse);
    });
  });

  group('GlassBackdropStrip', () {
    setUp(() => GlassBackdropStrip.debugSupported = true);
    tearDown(() => GlassBackdropStrip.debugSupported = null);

    Future<RenderGlassBackdropStrip> pump(
      WidgetTester tester, {
      bool enabled = true,
      bool scoped = true,
    }) async {
      final body = Stack(
        textDirection: TextDirection.ltr,
        children: [
          const Positioned.fill(
            child: GlassBackdropSource(
              child: ColoredBox(color: Color(0xFF112233)),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 100,
            child: GlassBackdropStrip(
              enabled: enabled,
              child: const ColoredBox(color: Color(0x44FFFFFF)),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        MediaQuery.fromView(
          view: tester.view,
          child: scoped
              ? GlassBackdropStripScope(
                  color: const Color(0xFF000000),
                  child: body,
                )
              : body,
        ),
      );
      expect(tester.takeException(), isNull);
      return tester.renderObject(find.byType(GlassBackdropStrip));
    }

    testWidgets('opens a pass on the blur grid above the bar', (tester) async {
      final strip = await pump(tester);
      final top =
          strip.localToGlobal(strip.passRect!.topLeft).dy *
          tester.view.devicePixelRatio;
      expect(top.floor() % 16, 0);
      expect(strip.passRect!.top, lessThanOrEqualTo(-64));
      expect(opensRenderPassBelow(strip), isTrue);
    });

    testWidgets('only paints its child when off or outside a scope', (
      tester,
    ) async {
      for (final (enabled, scoped) in [(false, true), (true, false)]) {
        final strip = await pump(tester, enabled: enabled, scoped: scoped);
        expect(strip.passRect, isNull);
        expect(opensRenderPassBelow(strip), isFalse);
      }
      expect((await pump(tester)).passRect, isNotNull);
    });

    testWidgets('only paints its child on other platforms', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final strip = await pump(tester);
      debugDefaultTargetPlatformOverride = null;
      expect(strip.passRect, isNull);
    });
  });

  test('only glass at rest draws with the resting shader', () {
    const rest = LiquidGlassSettings(
      chromaticAberration: 0,
      lightIntensity: 0,
      ambientStrength: 0,
      ambientRim: 0,
      fresnelStrength: 0,
      lensModel: GlassLensModel.paraxial,
    );
    final glass = RenderLiquidGlassLayer(
      renderShader: null,
      devicePixelRatio: 1,
      settings: rest,
      shadows: const [],
      link: GeometryRenderLink(),
    );
    expect(glass.restsAtFixedUniforms, isTrue);
    for (final other in [
      rest.copyWith(chromaticAberration: 0.01),
      rest.copyWith(lightIntensity: 0.5),
      rest.copyWith(ambientStrength: 0.1),
    ]) {
      glass.settings = other;
      expect(glass.restsAtFixedUniforms, isFalse);
    }
    glass.settings = rest;
    glass.setTouchSpecular(const Offset(1, 1), 0.4);
    expect(glass.restsAtFixedUniforms, isFalse);
  });
}
