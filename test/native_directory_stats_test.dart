import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muses/services/cache_maintenance_service.dart';
import 'package:muses/services/cover_cache_manager.dart';

import 'support/directory_stats_reference.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.musesapp.muses/backend');
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('directory-stats-');
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(paths, null);
    await root.delete(recursive: true);
  });

  test(
    'native statistics receive a path and link policy without reading Dart files',
    () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'runNativeDataJob');
        final request = jsonDecode(
          (call.arguments as Map)['request_json'] as String,
        );
        expect(request, {
          'operation': 'directory_stats',
          'path': root.absolute.path,
          'follow_links': false,
        });
        calls++;
        return {'file_count': 12, 'total_size_bytes': 345};
      });
      final actual = await CacheMaintenanceService.scanDirectory(root);
      expect(actual.fileCount, 12);
      expect(actual.totalSizeBytes, 345);
      expect(calls, 1);
    },
  );

  test(
    'cover cache shares the native scan and retains link-following policy',
    () async {
      messenger.setMockMethodCallHandler(paths, (_) async => root.path);
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'runNativeDataJob');
        final request = jsonDecode(
          (call.arguments as Map)['request_json'] as String,
        );
        expect(request, {
          'operation': 'directory_stats',
          'path': '${root.absolute.path}/cover_cache',
          'follow_links': true,
        });
        return {'file_count': 2, 'total_size_bytes': 10};
      });
      final actual = await CoverCacheManager.getStats();
      expect(actual.fileCount, 2);
      expect(actual.totalSizeBytes, 10);
    },
  );

  test(
    'missing plugin uses isolated traversal with unchanged counts',
    () async {
      await createDirectoryStatsFixture(root, 100);
      for (final follow in [false, true]) {
        final expected = await scanDirectoryReference(
          root,
          followLinks: follow,
        );
        final actual = await CacheMaintenanceService.scanDirectory(
          root,
          followLinks: follow,
        );
        expect(actual.fileCount, expected.fileCount);
        expect(actual.totalSizeBytes, expected.totalSizeBytes);
      }
      final missing = await CacheMaintenanceService.scanDirectory(
        Directory('${root.path}/missing'),
      );
      expect(missing.fileCount, 0);
      expect(missing.totalSizeBytes, 0);
    },
  );

  test(
    'symlink policy and cycles match the original traversal',
    () async {
      await Directory('${root.path}/nested').create();
      await File('${root.path}/nested/file').writeAsString('123');
      await Link('${root.path}/alias').create('${root.path}/nested');
      await Link('${root.path}/file-link').create('${root.path}/nested/file');
      await Link('${root.path}/nested/cycle').create(root.path);
      await Link('${root.path}/dangling').create('${root.path}/absent');
      for (final follow in [false, true]) {
        final expected = await scanDirectoryReference(
          root,
          followLinks: follow,
        );
        final actual = await CacheMaintenanceService.scanDirectory(
          root,
          followLinks: follow,
        );
        expect(actual.fileCount, expected.fileCount);
        expect(actual.totalSizeBytes, expected.totalSizeBytes);
      }
    },
    skip: Platform.isWindows
        ? 'Creating symlinks requires Windows developer permissions'
        : false,
  );

  test(
    'native errors are not hidden by the Dart compatibility route',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'CANCELLED'),
      );
      await expectLater(
        CacheMaintenanceService.scanDirectory(root),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'CANCELLED',
          ),
        ),
      );
    },
  );

  for (final invalid in [
    <String, Object>{},
    {'file_count': -1, 'total_size_bytes': 0},
    {'file_count': 0, 'total_size_bytes': -1},
    {'file_count': 1.5, 'total_size_bytes': 1},
    {'file_count': 1, 'total_size_bytes': '1'},
  ]) {
    test('rejects malformed native statistics: $invalid', () async {
      messenger.setMockMethodCallHandler(channel, (_) async => invalid);
      await expectLater(
        CacheMaintenanceService.scanDirectory(root),
        throwsStateError,
      );
    });
  }
}
