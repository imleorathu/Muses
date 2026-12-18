import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show databaseFactoryFfi, sqfliteFfiInit;
import 'package:muses/services/library_database.dart';
import 'package:muses/services/library_row_mapper.dart';
import 'package:muses/services/sqlite_helpers.dart' as sqlite;

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('library-converted-');
    sqfliteFfiInit();
    final previousFactory = databaseFactoryOrNull;
    databaseFactory = databaseFactoryFfi;
    messenger.setMockMethodCallHandler(paths, (_) async => root.path);
    addTearDown(() async {
      await LibraryDatabase.instance.close();
      messenger.setMockMethodCallHandler(paths, null);
      databaseFactory = previousFactory;
      await root.delete(recursive: true);
    });
    final db = await LibraryDatabase.instance.database;
    await db.insert('library_sources', {
      'id': 'music',
      'path': '/music',
      'display_name': 'music',
      'available': 1,
      'enabled': 1,
    });
    await db.insert(
      'library',
      LibraryRowMapper.encode(
        LocalLibraryItem(
          id: 'song',
          sourceId: 'music',
          trackName: 'Song',
          artistName: 'Band',
          albumName: 'LP',
          filePath: '/music/Song.flac',
          scannedAt: DateTime.utc(2026, 10, 1),
          format: 'flac',
          bitDepth: 24,
          sampleRate: 96000,
        ).toJson(),
      ),
    );
  });

  // A song opened from a list carries no folder, only the default one.
  LocalLibraryItem listed() => LocalLibraryItem(
    id: 'song',
    trackName: 'Song',
    artistName: 'Band',
    albumName: 'LP',
    filePath: '/music/Song.flac',
    scannedAt: DateTime.utc(2026, 10, 1),
    format: 'flac',
    bitDepth: 24,
    sampleRate: 96000,
  );

  test(
    'provider replacement keeps the indexed song in its original folder',
    () async {
      final library = LibraryDatabase.instance;
      final path = listed().filePath;
      await library.updateIndexedTags(
        path,
        {
          'title': 'Replacement',
          'artist': 'New artist',
          'lyrics': '[00:01.00]New lyrics',
          'composer': 'Composer',
          'isrc': 'USABC1234567',
        },
        coverPath: '/covers/new.png',
        replace: true,
      );
      final row = (await library.getPage(limit: 10)).single;
      expect(row['id'], 'song');
      expect(row['sourceId'], 'music');
      expect(row['filePath'], path);
      expect(row['trackName'], 'Replacement');
      expect(row['artistName'], 'New artist');
      expect(row['albumName'], '');
      expect(row['coverPath'], '/covers/new.png');
      expect(row['hasLyrics'], isTrue);
      expect(row['composer'], 'Composer');
      expect(row['sampleRate'], 96000);
      expect(row['bitDepth'], 24);
      expect(row['format'], 'flac');
      await library.updateIndexedTags(path, {'genre': 'Jazz'});
      final merged = (await library.getPage(limit: 10)).single;
      expect(merged['genre'], 'Jazz');
      expect(merged['trackName'], 'Replacement');
      expect(merged['hasLyrics'], isTrue);
      await library.updateIndexedTags(path, {
        'title': 'Next',
        'artist': 'Band',
      }, replace: true);
      final replaced = (await library.getPage(limit: 10)).single;
      expect(replaced['coverPath'], isNull);
      expect(replaced['hasLyrics'], isFalse);
      expect(replaced['isrc'], isNull);
      expect(replaced['composer'], isNull);
      expect(replaced['genre'], isNull);
      expect(replaced['sourceId'], 'music');
    },
  );

  test(
    'a direct SAF edit updates the indexed tree URI and lookup keys',
    () async {
      const provider = 'content://com.android.externalstorage.documents';
      const document = '/document/primary%3AMusic%2FSong.flac';
      const indexed = '$provider/tree/primary%3AMusic$document';
      final library = LibraryDatabase.instance;
      final db = await library.database;
      await db.update(
        'library',
        {'file_path': indexed},
        where: 'id = ?',
        whereArgs: ['song'],
      );
      final batch = db.batch();
      sqlite.putPathKeysInBatch(batch, 'library_path_keys', 'song', indexed);
      await batch.commit();
      final before = await library.getLookupIndex();
      await library.updateIndexedTags('$provider$document', {
        'title': 'Replacement',
        'artist': 'Artist',
        'isrc': 'USABC1234567',
      }, replace: true);
      final row = (await library.getPage(limit: 10)).single;
      expect(row['trackName'], 'Replacement');
      expect(row['filePath'], indexed);
      expect(row['sourceId'], 'music');
      final after = await library.getLookupIndex();
      expect(after.isrcs, contains('USABC1234567'));
      expect(after.matchKeys.intersection(before.matchKeys), isEmpty);
      expect(after.matchKeys, hasLength(1));
      expect(await library.getPhysicalFileIds([indexed]), ['song']);
    },
  );

  for (final keepOriginal in [true, false]) {
    test('a converted file stays in the folder of its original '
        '(keep original: $keepOriginal)', () async {
      final library = LibraryDatabase.instance;
      expect(listed().sourceId, LibraryDatabase.legacySourceId);

      await library.replaceWithConvertedItem(
        item: listed(),
        newFilePath: '/music/Song.m4a',
        targetFormat: 'ALAC',
        bitrate: '',
        sampleRate: 44100,
        keepOriginal: keepOriginal,
      );

      // The library only lists songs of a folder that is present.
      final rows = await library.getPage(limit: 10);
      expect(rows.map((row) => row['filePath']), {
        '/music/Song.m4a',
        if (keepOriginal) '/music/Song.flac',
      });
      final converted = rows.singleWhere(
        (row) => row['filePath'] == '/music/Song.m4a',
      );
      expect(converted['sourceId'], 'music');
      expect(converted['format'], 'alac');
      expect(converted['sampleRate'], 44100);
    });
  }
}
