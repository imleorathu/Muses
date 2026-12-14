// ignore_for_file: public_member_api_docs, prefer_collection_literals
import 'dart:collection';
import 'dart:ui' as ui;

/// Reuses immutable shadow filters at their exact sigma, without quantization.
/// Animated values are bounded so a long transition cannot retain all samples.
class ShadowBlurCache {
  ShadowBlurCache({this.capacity = 16}) : assert(capacity > 0);

  final int capacity;
  final _filters = LinkedHashMap<double, ui.ImageFilter>();

  ui.ImageFilter resolve(double sigma) {
    final cached = _filters.remove(sigma);
    if (cached != null) {
      _filters[sigma] = cached;
      return cached;
    }
    final filter = ui.ImageFilter.blur(
      sigmaX: sigma,
      sigmaY: sigma,
      tileMode: ui.TileMode.decal,
    );
    if (_filters.length == capacity) _filters.remove(_filters.keys.first);
    _filters[sigma] = filter;
    return filter;
  }

  int get length => _filters.length;
}
