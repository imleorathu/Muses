import 'muses_artwork_performance_test.dart' as artwork;
import 'muses_lyrics_performance_test.dart' as lyrics;
import 'muses_rendering_performance_test.dart' as rendering;
import 'muses_screens_performance_test.dart' as screens;
import 'performance_probe.dart';

void main() {
  PerformanceTestBinding.ensureInitialized();
  rendering.main();
  screens.main();
  artwork.main();
  lyrics.main();
}
