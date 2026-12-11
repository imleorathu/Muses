import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:muses/services/album_hero_artwork_selector.dart';

Uint8List _fakeJpeg(int seed, {int extraBytes = 100}) {
  final data = Uint8List(extraBytes + 16);
  data[0] = 0xFF;
  data[1] = 0xD8;
  data[2] = 0xFF;
  data[3] = 0xE0;
  for (var i = 4; i < data.length; i++) {
    data[i] = (seed + i * 31) & 0xFF;
  }
  return data;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    AlbumHeroArtworkSelector.clearCache();
    tempDir = await Directory.systemTemp.createTemp('muses_album_hero_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'groups identical artwork by content hash across different file paths',
    () async {
      final artABytes = _fakeJpeg(1);
      final artBBytes = _fakeJpeg(2);
      final artCBytes = _fakeJpeg(3);

      // 8 tracks with identical Artwork A stored in different paths
      final paths = <String>[];
      for (var i = 0; i < 8; i++) {
        final f = File('${tempDir.path}/a_$i.jpg')..writeAsBytesSync(artABytes);
        paths.add(f.path);
      }
      // 3 tracks with Artwork B
      for (var i = 0; i < 3; i++) {
        final f = File('${tempDir.path}/b_$i.jpg')..writeAsBytesSync(artBBytes);
        paths.add(f.path);
      }
      // 2 tracks with Artwork C
      for (var i = 0; i < 2; i++) {
        final f = File('${tempDir.path}/c_$i.jpg')..writeAsBytesSync(artCBytes);
        paths.add(f.path);
      }

      final winner = await AlbumHeroArtworkSelector.resolve(
        explicitCover: paths.last, // Artwork C
        trackCovers: paths,
      );
      expect(winner, isNotNull);
      expect(winner, contains('a_'));
    },
  );

  test('ignores missing and corrupted artwork files', () async {
    final corrupt = File('${tempDir.path}/corrupt.jpg')
      ..writeAsBytesSync(Uint8List.fromList(List.filled(120, 0x00)));
    final valid = File('${tempDir.path}/valid.jpg')
      ..writeAsBytesSync(_fakeJpeg(9));

    final winner = AlbumHeroArtworkSelector.selectSync(
      trackCovers: [
        '${tempDir.path}/does_not_exist.jpg',
        corrupt.path,
        corrupt.path,
        corrupt.path,
        valid.path,
      ],
    );
    expect(winner, valid.path);
  });

  test(
    'breaks ties deterministically using explicit cover then higher quality',
    () async {
      final small = File('${tempDir.path}/small.jpg')
        ..writeAsBytesSync(_fakeJpeg(10, extraBytes: 100));
      final large = File('${tempDir.path}/large.jpg')
        ..writeAsBytesSync(_fakeJpeg(20, extraBytes: 800));

      // Equal count (1 vs 1), no explicit match -> larger file wins
      final byQuality = AlbumHeroArtworkSelector.selectSync(
        trackCovers: [small.path, large.path],
      );
      expect(byQuality, large.path);

      // Equal count (1 vs 1), explicit matches small -> explicit wins
      final byExplicit = AlbumHeroArtworkSelector.selectSync(
        explicitCover: small.path,
        trackCovers: [large.path, small.path],
      );
      expect(byExplicit, small.path);
    },
  );
}
