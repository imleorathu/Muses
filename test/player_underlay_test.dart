import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/routes/now_playing_route.dart';
import 'package:muses/widgets/motion_header_banner.dart';
import 'package:muses/widgets/player_underlay.dart';
import 'package:muses/widgets/muses_page_sheet.dart';
import 'package:muses/theme/muses_theme.dart';

void main() {
  tearDown(() {
    NowPlayingRoute.moving.value = false;
    NowPlayingRoute.coverLanding.value = false;
    MotionHeaderBanner.activeVideoCount.value = 0;
  });

  SnapshotController picture(WidgetTester tester) =>
      tester.widget<SnapshotWidget>(find.byType(SnapshotWidget)).controller;

  testWidgets(
    'sheet occlusion applies only at rest and releases before closing',
    (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: MusesTheme.build(Brightness.dark),
          home: PlayerUnderlay(
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showMusesPageSheet<void>(
                    context: context,
                    builder: (_) => const ColoredBox(color: Colors.white),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      final clip = tester.renderObject<RenderClipRect>(
        find
            .descendant(
              of: find.byType(PlayerUnderlay),
              matching: find.byType(ClipRect),
            )
            .first,
      );
      Rect painted() => clip.clipper!.getClip(clip.size);
      await tester.tap(find.text('Open'));
      await tester.pump();
      expect(painted().bottom, clip.size.height);
      await tester.pumpAndSettle();
      expect(painted().bottom, lessThan(clip.size.height));
      expect(painted().bottom, greaterThan(100));
      navigator.currentState!.pop();
      await tester.pump();
      expect(painted().bottom, clip.size.height);
      await tester.pumpAndSettle();
      expect(PlayerUnderlay.overlayMoving, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('covered pixels clip without changing layout or snapshot state', (
    tester,
  ) async {
    await tester.pumpWidget(
      const PlayerUnderlay(child: ColoredBox(color: Colors.blue)),
    );
    final box = tester.renderObject<RenderBox>(find.byType(SnapshotWidget));
    final size = box.size;
    final release = PlayerUnderlay.clipCoveredContent(() => 120);
    addTearDown(release);
    await tester.pump();
    final clip = tester.renderObject<RenderClipRect>(find.byType(ClipRect));
    expect(clip.clipper!.getClip(clip.size).bottom, 120);
    expect(box.size, size);
    expect(picture(tester).allowSnapshotting, isFalse);
    release();
    release();
    await tester.pump();
    expect(clip.clipper!.getClip(clip.size), Offset.zero & size);
  });

  testWidgets('overlapping covers use the upper edge until each is released', (
    tester,
  ) async {
    await tester.pumpWidget(
      const PlayerUnderlay(child: ColoredBox(color: Colors.blue)),
    );
    final first = PlayerUnderlay.clipCoveredContent(() => 200);
    final second = PlayerUnderlay.clipCoveredContent(() => 100);
    addTearDown(first);
    addTearDown(second);
    await tester.pump();
    final clip = tester.renderObject<RenderClipRect>(find.byType(ClipRect));
    expect(clip.clipper!.getClip(clip.size).bottom, 100);
    second();
    await tester.pump();
    expect(clip.clipper!.getClip(clip.size).bottom, 200);
    first();
    await tester.pump();
    expect(clip.clipper!.getClip(clip.size), Offset.zero & clip.size);
  });

  testWidgets('the page is a picture only while the player moves', (
    tester,
  ) async {
    await tester.pumpWidget(
      const PlayerUnderlay(child: ColoredBox(color: Colors.blue)),
    );
    expect(picture(tester).allowSnapshotting, isFalse);

    NowPlayingRoute.moving.value = true;
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isTrue);

    NowPlayingRoute.moving.value = false;
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a cover that starts or ends its landing takes a new picture', (
    tester,
  ) async {
    await tester.pumpWidget(
      const PlayerUnderlay(child: ColoredBox(color: Colors.blue)),
    );
    NowPlayingRoute.moving.value = true;
    await tester.pump();
    var retaken = 0;
    void count() => retaken++;
    final controller = picture(tester)..addListener(count);

    NowPlayingRoute.coverLanding.value = true;
    expect(retaken, 1);
    await tester.pump();
    NowPlayingRoute.coverLanding.value = false;
    expect(retaken, 2);
    await tester.pump();
    controller.removeListener(count);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a page whose mini player dips is live for the rest of the '
      'move', (tester) async {
    addTearDown(() => NowPlayingRoute.landingDip.value = 0);
    await tester.pumpWidget(
      const PlayerUnderlay(child: ColoredBox(color: Colors.blue)),
    );
    NowPlayingRoute.moving.value = true;
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isTrue);

    NowPlayingRoute.landingDip.value = 4;
    expect(picture(tester).allowSnapshotting, isFalse);
    NowPlayingRoute.landingDip.value = 0;
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isFalse);

    NowPlayingRoute.moving.value = false;
    NowPlayingRoute.moving.value = true;
    expect(picture(tester).allowSnapshotting, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a touched page is live for the rest of the move', (
    tester,
  ) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: PlayerUnderlay(child: ColoredBox(color: Colors.blue)),
      ),
    );
    NowPlayingRoute.moving.value = true;
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isTrue);

    final touch = await tester.startGesture(const Offset(100, 100));
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isFalse);
    await touch.up();
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isFalse);

    // The next move takes a picture again.
    NowPlayingRoute.moving.value = false;
    await tester.pump();
    NowPlayingRoute.moving.value = true;
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a touch on a resting page changes nothing', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: PlayerUnderlay(child: ColoredBox(color: Colors.blue)),
      ),
    );
    await tester.tapAt(const Offset(100, 100));
    await tester.pump();
    NowPlayingRoute.moving.value = true;
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a disabled underlay always paints the live page', (
    tester,
  ) async {
    await tester.pumpWidget(
      const PlayerUnderlay(
        enabled: false,
        child: ColoredBox(color: Colors.blue),
      ),
    );
    NowPlayingRoute.moving.value = true;
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isFalse);

    await tester.pumpWidget(
      const PlayerUnderlay(child: ColoredBox(color: Colors.blue)),
    );
    expect(picture(tester).allowSnapshotting, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('overlapping overlay motions keep the underlay snapshotted until '
      'every overlay settles', (tester) async {
    await tester.pumpWidget(
      const PlayerUnderlay(child: ColoredBox(color: Colors.blue)),
    );
    expect(picture(tester).allowSnapshotting, isFalse);

    final releaseFirst = PlayerUnderlay.beginOverlayMotion();
    final releaseSecond = PlayerUnderlay.beginOverlayMotion();
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isTrue);

    // Idempotent duplicate release must not underflow the ref count.
    releaseFirst();
    releaseFirst();
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isTrue);

    releaseSecond();
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isFalse);
  });

  testWidgets('an active motion video banner keeps the underlay live', (
    tester,
  ) async {
    await tester.pumpWidget(
      const PlayerUnderlay(child: ColoredBox(color: Colors.blue)),
    );
    final release = PlayerUnderlay.beginOverlayMotion();
    addTearDown(release);
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isTrue);

    MotionHeaderBanner.activeVideoCount.value = 1;
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isFalse);

    MotionHeaderBanner.activeVideoCount.value = 0;
    await tester.pump();
    expect(picture(tester).allowSnapshotting, isTrue);
  });
}
