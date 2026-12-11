import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muses/theme/app_motion.dart';
import 'package:muses/theme/app_theme.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/cached_cover_image.dart';
import 'package:muses/widgets/desktop/hover_play_button.dart';

const _url = 'https://covers.example.com/cover.jpg';
const _placeholderKey = ValueKey('placeholder');
const _artKey = ValueKey('art');

Widget _app(Widget child, {bool muses = false, bool reduced = false}) =>
    MaterialApp(
      theme: muses ? MusesTheme.build(Brightness.light) : AppTheme.light(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    );

Widget _cover({Duration? fadeInDuration}) => CachedCoverImage(
  imageUrl: _url,
  width: 100,
  height: 100,
  memCacheWidth: 100,
  fadeInDuration: fadeInDuration,
  placeholder: (_, _) => const ColoredBox(
    key: _placeholderKey,
    color: Colors.grey,
    child: SizedBox.square(dimension: 100),
  ),
);

/// Seeds the memory cache entry the cover above resolves to, so no network
/// or disk cache is involved.
Object _cacheKey() {
  late Object key;
  ResizeImage(
    cachedCoverImageProvider(_url),
    width: 100,
  ).obtainKey(ImageConfiguration.empty).then((value) => key = value);
  return key;
}

double? _placeholderOpacity(WidgetTester tester) {
  final placeholder = find.byKey(_placeholderKey);
  if (placeholder.evaluate().isEmpty) return null;
  final fades = find.ancestor(
    of: placeholder,
    matching: find.byType(FadeTransition),
  );
  if (fades.evaluate().isEmpty) return 1;
  return tester.widget<FadeTransition>(fades.first).opacity.value;
}

void main() {
  late ui.Image image;

  setUpAll(() async {
    image = await createTestImage(width: 4, height: 4);
  });

  tearDown(() {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  group('network cover fade', () {
    Future<Completer<ImageInfo>> seedPending() async {
      final pending = Completer<ImageInfo>();
      PaintingBinding.instance.imageCache.putIfAbsent(
        _cacheKey(),
        () => OneFrameImageStreamCompleter(pending.future),
      );
      return pending;
    }

    testWidgets('dissolves the placeholder once the cover decodes', (
      tester,
    ) async {
      final pending = await seedPending();
      await tester.pumpWidget(_app(_cover()));
      expect(_placeholderOpacity(tester), 1);

      pending.complete(ImageInfo(image: image.clone()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final opacity = _placeholderOpacity(tester)!;
      expect(opacity, greaterThan(0));
      expect(opacity, lessThan(1));
      // The cover underneath is already opaque, so the page never shows.
      final cover = find.ancestor(
        of: find.byType(RawImage),
        matching: find.byType(FadeTransition),
      );
      expect(tester.widget<FadeTransition>(cover.first).opacity.value, 1);

      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(_placeholderKey), findsNothing);
    });

    testWidgets('a cover in the memory cache shows without a fade', (
      tester,
    ) async {
      PaintingBinding.instance.imageCache.putIfAbsent(
        _cacheKey(),
        () => OneFrameImageStreamCompleter(
          SynchronousFuture(ImageInfo(image: image.clone())),
        ),
      );
      await tester.pumpWidget(_app(_cover()));
      expect(find.byType(RawImage), findsOneWidget);
      expect(find.byKey(_placeholderKey), findsNothing);
      // Only the route's own transitions sit above it, all at rest.
      final fades = tester.widgetList<FadeTransition>(
        find.ancestor(
          of: find.byType(RawImage),
          matching: find.byType(FadeTransition),
        ),
      );
      expect(fades.map((fade) => fade.opacity.value), everyElement(1));
    });

    testWidgets('each style fades on its own effects spring', (tester) async {
      await tester.pumpWidget(_app(_cover()));
      var widget = tester.widget<CachedNetworkImage>(
        find.byType(CachedNetworkImage),
      );
      final material = AppMotion.effectsFast(
        tester.element(find.byType(CachedCoverImage)),
        const AppMotionSpec(Duration.zero, Curves.linear),
      );
      expect(material.duration, greaterThan(Duration.zero));
      expect(widget.fadeOutDuration, material.duration);
      expect(widget.fadeOutCurve, material.curve);
      expect(widget.fadeInDuration, Duration.zero);

      await tester.pumpWidget(_app(_cover(), muses: true));
      // Let the app's theme animation reach the Muses theme.
      await tester.pump(const Duration(seconds: 1));
      widget = tester.widget(find.byType(CachedNetworkImage));
      expect(widget.fadeOutDuration, MusesMotion.effectsFast.duration);
      expect(widget.fadeOutCurve, MusesMotion.effectsFast.curve);
    });

    testWidgets('reduced motion and an explicit zero cut the cover in', (
      tester,
    ) async {
      await tester.pumpWidget(_app(_cover(), reduced: true));
      var widget = tester.widget<CachedNetworkImage>(
        find.byType(CachedNetworkImage),
      );
      expect(widget.fadeInDuration, Duration.zero);
      expect(widget.fadeOutDuration, Duration.zero);

      await tester.pumpWidget(_app(_cover(fadeInDuration: Duration.zero)));
      widget = tester.widget(find.byType(CachedNetworkImage));
      expect(widget.fadeInDuration, Duration.zero);
      expect(widget.fadeOutDuration, Duration.zero);
    });
  });

  group('desktop cover hover', () {
    Widget tile({bool muses = false, bool reduced = false}) => _app(
      SizedBox.square(
        dimension: 160,
        child: GestureDetector(
          onTap: () {},
          child: Stack(
            children: [
              const Positioned.fill(
                child: ColoredBox(key: _artKey, color: Colors.grey),
              ),
              DesktopCoverHover(borderRadius: BorderRadius.circular(10)),
            ],
          ),
        ),
      ),
      muses: muses,
      reduced: reduced,
    );

    testWidgets('phones show no hover', (tester) async {
      await tester.pumpWidget(tile());
      expect(find.byKey(const ValueKey('desktop-hover-layer')), findsNothing);
    });
  });
}
