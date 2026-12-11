import 'dart:ui' as ui;

final Map<String, Future<ui.FragmentProgram>> _loads =
    <String, Future<ui.FragmentProgram>>{};

/// Loads the [ui.FragmentProgram] for [assetKey] once, however many callers
/// ask for it at the same time.
///
/// [ui.FragmentProgram.fromAsset] only remembers a program once it has been
/// built, so two calls in the same frame each build their own. Impeller names
/// a program's pipelines by its asset, and registering the second program
/// drops the pipelines the first one made while render passes already
/// recorded with them still wait to be encoded. On OpenGL ES those passes are
/// encoded later, and one that reaches a dropped pipeline aborts the raster
/// thread ("Color attachment is too complicated for a legacy renderer").
/// Sharing one load per asset keeps a single program, and so a single set of
/// pipelines, for each shader.
Future<ui.FragmentProgram> loadFragmentProgram(String assetKey) {
  final pending = _loads[assetKey];
  if (pending != null) return pending;
  final load = Future.sync(() => ui.FragmentProgram.fromAsset(assetKey));
  _loads[assetKey] = load;
  // A failed load may be retried, for example with a test asset path.
  load.then<void>(
    (_) {},
    onError: (Object _) {
      _loads.remove(assetKey);
    },
  );
  return load;
}
