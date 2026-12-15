// These tests pin the supported Android host's cross-language boundaries.
// The former iOS and generic native downloader hosts were removed. Their
// source paths must not be restored to satisfy an Android release check.
// Actual database migrations remain covered by history_schema_test.dart and
// the library schema suites; setup durability has Dart and Kotlin behavior tests.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _android(String name) => File(
  'android/app/src/main/kotlin/com/musesapp/muses/$name',
).readAsStringSync();

void main() {
  group('app state database migrations', () {
    final source = File(
      'lib/services/app_state_database.dart',
    ).readAsStringSync();
    test('current schema retains v4 playback queue and scalar state', () {
      expect(source, contains('const _dbVersion = 5;'));
      expect(source, contains('await _migratePlaybackSessionToV4(db);'));
      expect(source, contains('media_json TEXT NOT NULL'));
      expect(source, contains('position_ms INTEGER NOT NULL DEFAULT 0'));
      expect(source, contains('updatePlaybackSessionState'));
    });
  });

  group('Android background playback host', () {
    final activity = _android('MainActivity.kt');
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    test('activity reuses the audio service engine without destroying it', () {
      expect(
        activity,
        contains('return AudioServicePlugin.getFlutterEngine(context)'),
      );
      expect(
        activity,
        contains('return AudioServicePlugin.getFlutterEngineId()'),
      );
      expect(
        activity,
        contains('override fun shouldDestroyEngineWithHost(): Boolean = false'),
      );
      expect(
        activity,
        contains('.destroyEngineWithFragment(shouldDestroyEngineWithHost())'),
      );
    });
    test(
      'manifest keeps media playback, media buttons and background work',
      () {
        expect(manifest, contains('com.ryanheise.audioservice.AudioService'));
        expect(
          manifest,
          contains('android:foregroundServiceType="mediaPlayback"'),
        );
        expect(manifest, contains('android.intent.action.MEDIA_BUTTON'));
        expect(manifest, contains('.BackgroundWorkService'));
        expect(manifest, contains('android:foregroundServiceType="dataSync"'));
      },
    );
  });

  group('retained setup folder channel', () {
    final activity = _android('MainActivity.kt');
    final picker = _android('MainActivitySafTreePicker.kt');
    final store = _android('SetupFolderPickerStore.kt');
    final bridge = File('lib/services/platform_bridge.dart').readAsStringSync();
    final setup = File('lib/screens/setup_screen.dart').readAsStringSync();
    test('setup opts into retention on the existing picker channel', () {
      expect(setup, contains('pickSafTree(forSetup: true)'));
      expect(bridge, contains("'for_setup': true"));
      expect(picker, contains('call.argument<Boolean>("for_setup") == true'));
      expect(activity, contains('launchSafTreePicker(call, result)'));
    });
    test('native stores the result before notifying or replying to Dart', () {
      final complete = picker.indexOf(
        'setupFolderPickerStore.complete(payload)',
      );
      final event = picker.indexOf(
        'invokeMethod("setupFolderSelectionChanged"',
      );
      final reply = picker.indexOf('result?.success(payload)');
      expect(complete, greaterThanOrEqualTo(0));
      expect(event, greaterThan(complete));
      expect(reply, greaterThan(event));
      expect(store, contains('payload ?: "{}"'));
    });
    test('persisted tree grants and volume metadata reach Dart', () {
      expect(picker, contains('Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION'));
      expect(
        picker.indexOf('takePersistableUriPermission(uri, takeFlags)'),
        lessThan(picker.lastIndexOf('deliver(payload.toString())')),
      );
      for (final field in [
        'tree_uri',
        'display_name',
        'volume_id',
        'is_removable',
      ]) {
        expect(picker, contains('"$field"'));
        expect(setup, contains("['$field']"));
      }
    });
    test(
      'acknowledgement uses the exact retained payload and checked commit',
      () {
        expect(
          activity,
          contains('result.success(setupFolderPickerStore.read())'),
        );
        expect(
          activity,
          contains(
            'setupFolderPickerStore.acknowledge(call.argument<String>("payload") ?: "")',
          ),
        );
        expect(bridge, contains("'payload': payload"));
        expect(store, contains('if (read() == payload)'));
        expect(
          store,
          contains('check(preferences.edit().remove("result").commit())'),
        );
        expect(setup, contains('await settings.flushPendingWrites()'));
      },
    );
  });
}
