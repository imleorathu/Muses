import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muses/services/autoplay_taste.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/autoplay_taste_fixture.dart';

Map<String, Object?> _model(AutoplayTasteModel model) => {
  'tokens': model.tokens,
  'vectors': model.vectors.toList(),
  'positives': model.positives,
  'through': model.through,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.musesapp.muses/backend');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'native training forwards history and preserves stored model shape',
    () async {
      final plays = autoplayTasteFixture(12);
      final expected = trainAutoplayTaste(plays);
      var called = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'runNativeDataJob');
        final arguments = call.arguments as Map;
        expect(
          jsonDecode(arguments['request_json'] as String),
          autoplayTasteFixtureRequest(plays),
        );
        called = true;
        return jsonEncode(_model(expected));
      });
      expect(
        _model(await trainAutoplayTasteInBackground(plays)),
        _model(expected),
      );
      expect(called, isTrue);
    },
  );

  test('learning from the stored log sends the native host the same request '
      'as its plays', () async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp('taste-rows-');
    addTearDown(() => directory.delete(recursive: true));
    final db = await AutoplayTaste.openWithFactory(
      databaseFactoryFfi,
      '${directory.path}/taste.db',
    );
    addTearDown(db.close);
    final batch = db.batch();
    for (final play in autoplayTasteFixture(80)) {
      batch.insert('plays', {
        'at': play.at.millisecondsSinceEpoch,
        'kind': play.kind.name,
        'reward': play.reward,
        'song': play.song,
        'artist': play.artist,
      });
    }
    await batch.commit(noResult: true);
    final taste = AutoplayTaste(open: () async => db);
    addTearDown(taste.dispose);
    final plays = await taste.readLog();
    final expected = trainAutoplayTaste(plays);
    Object? sent;
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent = jsonDecode((call.arguments as Map)['request_json'] as String);
      return jsonEncode(_model(expected));
    });
    await taste.train();
    expect(sent, autoplayTasteFixtureRequest(plays));
    expect(_model(taste.model!), _model(expected));
  });

  test('missing native host retains isolated compatibility trainer', () async {
    final plays = autoplayTasteFixture(12);
    expect(
      _model(await trainAutoplayTasteInBackground(plays)),
      _model(trainAutoplayTaste(plays)),
    );
  });

  test('native errors are not silently retrained by Dart', () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'data_job_error', message: 'cancelled');
    });
    await expectLater(
      trainAutoplayTasteInBackground([]),
      throwsA(isA<PlatformException>()),
    );
  });

  test('invalid native vectors are rejected', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => jsonEncode({
        'tokens': ['artist:a'],
        'vectors': [0.0],
        'positives': 1,
        'through': 1,
      }),
    );
    await expectLater(
      trainAutoplayTasteInBackground([]),
      throwsA(isA<FormatException>()),
    );
  });
}
