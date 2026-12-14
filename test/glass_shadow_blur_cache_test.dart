import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/src/engine/shadow_blur_cache.dart';

void main() {
  test(
    'exact shadow sigmas reuse filters and animated entries are bounded',
    () {
      final cache = ShadowBlurCache(capacity: 2);
      final initial = cache.resolve(4);
      expect(identical(initial, cache.resolve(4)), isTrue);
      expect(identical(initial, cache.resolve(4.001)), isFalse);
      cache.resolve(4); // Keep the resting sigma most recently used.
      cache.resolve(8);
      expect(cache.length, 2);
      expect(identical(initial, cache.resolve(4)), isTrue);
      for (var i = 0; i < 1000; i++) {
        cache.resolve(i / 100);
      }
      expect(cache.length, 2);
    },
  );
}
