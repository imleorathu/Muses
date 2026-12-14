import 'package:flutter_test/flutter_test.dart';

import 'support/music_player_automix_harness.dart';

void main() {
  setUpMusicPlayerHarness();

  test(
    'caption reads use the selected engine and reject a different source',
    () async {
      await handler.setQueueAndPlay(testTracks);
      await waitUntil(() => native.playing.contains('music-player'));
      await handler.pause();
      // Native position changes independently of the last broadcast snapshot.
      native.positions['music-player'] = 12345;
      expect(
        await handler.readPositionForSource(testTracks.first.source),
        const Duration(milliseconds: 12345),
      );
      expect(await handler.readPositionForSource('/other.mp3'), isNull);
      await handler.seek(const Duration(milliseconds: 7123));
      expect(
        await handler.readPositionForSource(testTracks.first.source),
        const Duration(milliseconds: 7123),
      );
    },
  );
}
