import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/utils/raster_snapshots.dart';
import 'package:muses/widgets/muses_cover_glow.dart';

/// Run with cover_glow_lifecycle_driver.dart, which backgrounds the Activity
/// while its artwork request finishes, then restores the visible surface.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets('late artwork waits for the Android surface before readback', (
    tester,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final request = Completer<HttpRequest>();
    final subscription = server.listen((value) {
      if (!request.isCompleted) request.complete(value);
    });
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(const Color(0xffd02020), BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(32, 32);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    final key = GlobalKey();
    Future<void> until(bool Function() ready) async {
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (!ready()) {
        if (DateTime.now().isAfter(deadline)) {
          fail('Timed out waiting for artwork or the Activity surface');
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    try {
      await RasterSnapshots.start();
      await tester.pumpWidget(
        MaterialApp(
          theme: MusesTheme.build(Brightness.dark),
          home: MusesCoverGlow(
            key: key,
            artUri: 'http://127.0.0.1:${server.port}/late-cover.png',
            visible: true,
          ),
        ),
      );
      final response = (await request.future.timeout(
        const Duration(seconds: 30),
      )).response;
      // ignore: avoid_print
      print('GLOW_BACKGROUND_READY');
      await until(() => binding.lifecycleState == AppLifecycleState.paused);
      expect(RasterSnapshots.ready, isFalse);
      response.headers.contentType = ContentType('image', 'png');
      response.add(png!.buffer.asUint8List());
      await response.close();
      await until(() => MusesCoverGlow.debugHasArtwork(key));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final backgroundReads = MusesCoverGlow.debugReadbackCount(key);
      // ignore: avoid_print
      print('GLOW_RESUME_READY');
      await until(() => binding.lifecycleState == AppLifecycleState.resumed);
      await until(() => MusesCoverGlow.debugReadbackCount(key) > 0);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await tester.pump();
      binding.reportData = {
        'background_readbacks': backgroundReads,
        'foreground_readbacks': MusesCoverGlow.debugReadbackCount(key),
        'decoded_while_backgrounded': true,
      };
      expect(backgroundReads, 0);
      expect(MusesCoverGlow.debugReadbackCount(key), 1);
      expect(find.byType(RawImage), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      RasterSnapshots.debugReset();
      await subscription.cancel();
      await server.close(force: true);
    }
  }, skip: !Platform.isAndroid);
}
