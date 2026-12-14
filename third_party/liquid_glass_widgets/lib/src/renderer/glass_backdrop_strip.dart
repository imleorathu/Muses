import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Joins a [GlassBackdropSource] to the [GlassBackdropStrip] drawn over it.
///
/// Impeller reads a backdrop by ending the current render pass, copying it and
/// drawing it again into a new one, at the size of that pass. Glass drawn
/// straight over a page is in the root pass, so a bar along one edge copies
/// the whole screen for every read, and the root pass, having been read, is
/// drawn off screen and copied once more to show it.
///
/// Under this scope the strip draws the bar in a pass of its own that is only
/// as large as the bar, and starts that pass with the part of the page behind
/// it, drawn again from the page's own layers. The glass reads the same
/// pixels from a small pass, and nothing reads the root pass any more.
class GlassBackdropStripScope extends StatefulWidget {
  /// Creates the scope around a page and the glass over it.
  const GlassBackdropStripScope({
    required this.color,
    required this.child,
    super.key,
  });

  /// The opaque color painted under the page, such as the Scaffold's
  /// background.
  final Color color;

  /// Holds one [GlassBackdropSource] and, painted after it, its strip.
  final Widget child;

  @override
  State<GlassBackdropStripScope> createState() =>
      _GlassBackdropStripScopeState();
}

class _GlassBackdropStripScopeState extends State<GlassBackdropStripScope> {
  final _link = _StripLink();

  @override
  Widget build(BuildContext context) =>
      _StripLinkScope(link: _link, color: widget.color, child: widget.child);
}

class _StripLinkScope extends InheritedWidget {
  const _StripLinkScope({
    required this.link,
    required this.color,
    required super.child,
  });

  final _StripLink link;
  final Color color;

  static _StripLinkScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_StripLinkScope>();

  @override
  bool updateShouldNotify(_StripLinkScope oldWidget) =>
      link != oldWidget.link || color != oldWidget.color;
}

class _StripLink {
  _SourceLayer? layer;
}

/// The page behind a [GlassBackdropStrip]: everything painted under the strip,
/// other than the scope's [GlassBackdropStripScope.color], has to be in [child].
class GlassBackdropSource extends SingleChildRenderObjectWidget {
  /// Marks [child] as what the strip of the enclosing scope draws again.
  const GlassBackdropSource({required Widget super.child, super.key});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBackdropSource(_StripLinkScope.of(context)?.link);

  @override
  void updateRenderObject(
    BuildContext context,
    // ignore: library_private_types_in_public_api
    _RenderBackdropSource renderObject,
  ) {
    renderObject.link = _StripLinkScope.of(context)?.link;
  }
}

class _RenderBackdropSource extends RenderProxyBox {
  _RenderBackdropSource(this._link);

  _StripLink? _link;
  set link(_StripLink? value) {
    if (identical(_link, value)) return;
    _release();
    _link = value;
    markNeedsPaint();
  }

  void _release() {
    if (identical(_link?.layer, layer)) _link?.layer = null;
  }

  @override
  bool get isRepaintBoundary => true;

  @override
  OffsetLayer updateCompositedLayer({required OffsetLayer? oldLayer}) {
    final layer = oldLayer is _SourceLayer ? oldLayer : _SourceLayer();
    _link?.layer = layer;
    return layer;
  }

  @override
  void detach() {
    _release();
    super.detach();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    // The layer of an earlier attachment may be reused without a paint.
    if (layer case final _SourceLayer layer) _link?.layer = layer;
  }
}

class _SourceLayer extends OffsetLayer {
  ui.EngineLayer? get built => engineLayer;
}

/// Whether drawing [parent]'s children again inside [strip], in a pass of its
/// own, shows what they show now.
///
/// A filter inside the strip belongs to the pass it was recorded for: its
/// shader takes that pass's size and origin, and the stretch of an overscroll
/// follows the size of what it is applied to. One that its clips keep out of
/// the strip is never run there. A platform view exists only once.
/// [transform] maps [parent]'s children to the space of [strip], and [clip],
/// in that space, is what the layers above let through.
@visibleForTesting
bool canReplayBackdrop(
  ContainerLayer parent,
  Rect strip, {
  Matrix4? transform,
  Rect? clip,
}) {
  final base = transform ?? Matrix4.identity();
  for (var layer = parent.firstChild;
      layer != null;
      layer = layer.nextSibling) {
    if (layer is PlatformViewLayer) return false;
    if (layer is! ContainerLayer) continue;
    if ((layer is BackdropFilterLayer ||
            layer is ImageFilterLayer ||
            layer is ShaderMaskLayer) &&
        (clip == null || clip.overlaps(strip))) {
      return false;
    }
    final bounds = switch (layer) {
      ClipRectLayer(:final clipRect?) => clipRect,
      ClipRRectLayer(:final clipRRect?) => clipRRect.outerRect,
      ClipRSuperellipseLayer(:final clipRSuperellipse?) =>
        clipRSuperellipse.outerRect,
      ClipPathLayer(:final clipPath?) => clipPath.getBounds(),
      _ => null,
    };
    var inner = clip;
    if (bounds != null) {
      final mapped = MatrixUtils.transformRect(base, bounds);
      inner = clip == null ? mapped : clip.intersect(mapped);
    }
    var below = base;
    if (layer.firstChild case final child?) {
      below = base.clone();
      layer.applyTransform(child, below);
    }
    if (!canReplayBackdrop(layer, strip, transform: below, clip: inner)) {
      return false;
    }
  }
  return true;
}

/// Glass chrome drawn in a render pass of its own, see
/// [GlassBackdropStripScope]. Without a scope, or where it cannot help, it
/// only paints [child].
class GlassBackdropStrip extends SingleChildRenderObjectWidget {
  /// Creates a strip around [child].
  const GlassBackdropStrip({
    required Widget super.child,
    this.enabled = true,
    this.margin = 64,
    super.key,
  });

  /// Whether [child] reads its backdrop at all.
  final bool enabled;

  /// How far above [child] the pass reaches. Has to cover everything the
  /// glass reads and paints above its layout box: blur radii, shadows and
  /// overshooting animations. To the sides and below, the pass reaches the
  /// edges of the screen.
  final double margin;

  /// Host tests cannot run shader filters; this lets them build the strip.
  @visibleForTesting
  static bool? debugSupported;

  // Where the raster thread redraws only damaged regions, it tracks them per
  // layer and cannot follow one that is drawn twice. Android redraws whole
  // frames.
  _StripLinkScope? _scope(BuildContext context) => enabled &&
          defaultTargetPlatform == TargetPlatform.android &&
          (debugSupported ?? ui.ImageFilter.isShaderFilterSupported)
      ? _StripLinkScope.of(context)
      : null;

  @override
  RenderObject createRenderObject(BuildContext context) {
    final scope = _scope(context);
    return RenderGlassBackdropStrip._(
      scope?.link,
      scope?.color ?? const Color(0xFF000000),
      margin,
      MediaQuery.devicePixelRatioOf(context),
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    RenderGlassBackdropStrip renderObject,
  ) {
    final scope = _scope(context);
    renderObject
      ..link = scope?.link
      ..color = scope?.color ?? const Color(0xFF000000)
      ..margin = margin
      ..devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
  }
}

/// The render object of a [GlassBackdropStrip].
class RenderGlassBackdropStrip extends RenderProxyBox {
  RenderGlassBackdropStrip._(
    this._link,
    this._color,
    this._margin,
    this._devicePixelRatio,
  );

  /// Physical pixels the top of the pass is aligned to. A blur runs on a
  /// shrunken copy of the pass; keeping the pass on the grid of that copy
  /// keeps the blur's samples where they fall for a pass starting at the top
  /// of the screen.
  static const _grid = 16;

  _StripLink? _link;
  // ignore: library_private_types_in_public_api
  set link(_StripLink? value) {
    if (identical(_link, value)) return;
    final compositing = alwaysNeedsCompositing;
    _link = value;
    if (compositing != alwaysNeedsCompositing) {
      markNeedsCompositingBitsUpdate();
    }
    markNeedsPaint();
  }

  Color _color;
  set color(Color value) {
    if (_color == value) return;
    _color = value;
    markNeedsPaint();
  }

  double _margin;
  set margin(double value) {
    if (_margin == value) return;
    _margin = value;
    markNeedsPaint();
  }

  double _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  final _layer = LayerHandle<_StripLayer>();

  /// The pass this strip opened on its last paint, in local coordinates, or
  /// null while its child paints into the enclosing pass.
  Rect? get passRect => _passRect;
  Rect? _passRect;

  @override
  bool get alwaysNeedsCompositing => _link != null;

  Rect _resolvePassRect() {
    var top = -_margin;
    final transform = getTransformTo(null);
    if (MatrixUtils.getAsTranslation(transform) case final translation?) {
      final physical = (translation.dy + top) * _devicePixelRatio;
      final snapped = math.max(0, (physical / _grid).floor() * _grid);
      // A hair below the pixel edge, so that rounding outwards, here and in
      // the engine, gives this row and not the one above it.
      top = (snapped + 0.02) / _devicePixelRatio - translation.dy;
    }
    // Wide enough to be cut off by the screen on the other three sides.
    final reach = size.longestSide + 1000;
    return Rect.fromLTRB(-reach, top, reach, size.height + reach);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final link = _link;
    if (link == null || size.isEmpty) {
      _passRect = null;
      _layer.layer = null;
      super.paint(context, offset);
      return;
    }
    final rect = _resolvePassRect();
    _passRect = rect;
    final layer = (_layer.layer ??= _StripLayer(link))
      ..link = link
      ..clipRect = rect.shift(offset)
      ..color = _color;
    context.pushLayer(layer, super.paint, offset);
  }

  @override
  void detach() {
    _passRect = null;
    super.detach();
  }

  @override
  void dispose() {
    _layer.layer = null;
    super.dispose();
  }
}

class _StripLayer extends ContainerLayer {
  _StripLayer(this.link);

  _StripLink link;

  late Rect clipRect;

  Color? _color;
  ui.Picture? _base;
  Rect? _baseRect;
  set color(Color value) {
    if (_color == value) return;
    _color = value;
    _base?.dispose();
    _base = null;
  }

  /// Leaves the pass as it is. It only makes the pass start from the backdrop.
  static final _keep = ui.ImageFilter.matrix(
    Matrix4.diagonal3Values(1, 1, 2).storage,
    filterQuality: FilterQuality.none,
  );

  // The page may have changed without this layer knowing.
  @override
  bool get alwaysNeedsAddToScene => true;

  /// Opaque, and drawn with [BlendMode.src]: a layer holding that cannot be
  /// folded into the enclosing pass, where the glass inside would read it.
  ui.Picture _basePicture() {
    if (_base case final base? when _baseRect == clipRect) return base;
    _base?.dispose();
    _baseRect = clipRect;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      clipRect,
      Paint()
        ..color = _color!.withValues(alpha: 1)
        ..blendMode = BlendMode.src,
    );
    return _base = recorder.endRecording();
  }

  /// Maps the space [source] lies in to the space this layer lies in, or null
  /// when the two are not in one tree.
  Matrix4? _fromSource(_SourceLayer source) {
    if (identical(source.parent, parent)) return Matrix4.identity();
    (ContainerLayer, Matrix4) toRoot(Layer layer) {
      final chain = <Layer>[layer];
      for (var node = layer.parent; node != null; node = node.parent) {
        chain.add(node);
      }
      final transform = Matrix4.identity();
      for (var i = chain.length - 1; i > 0; i--) {
        (chain[i] as ContainerLayer).applyTransform(chain[i - 1], transform);
      }
      return (chain.last as ContainerLayer, transform);
    }

    if (source.parent == null) return null;
    final (ownRoot, own) = toRoot(this);
    final (sourceRoot, other) = toRoot(source);
    if (!identical(ownRoot, sourceRoot) || own.invert() == 0) return null;
    return own..multiply(other);
  }

  /// Where to draw the page again in this layer's pass, or null when that
  /// would not show the same page.
  Matrix4? _replayTransform() {
    final source = link.layer;
    // Debug builds check that a scene uses every layer once, so they always
    // take the other branch.
    if (kDebugMode || source == null || source.built == null) return null;
    final transform = _fromSource(source);
    if (transform == null) return null;
    final inside = transform.clone()
      ..translateByDouble(source.offset.dx, source.offset.dy, 0, 1);
    return canReplayBackdrop(source, clipRect, transform: inside)
        ? transform
        : null;
  }

  @override
  void addToScene(ui.SceneBuilder builder) {
    final replay = _replayTransform();
    if (replay != null) {
      engineLayer = builder.pushClipRect(
        clipRect,
        clipBehavior: Clip.antiAliasWithSaveLayer,
        oldLayer: engineLayer as ui.ClipRectEngineLayer?,
      );
      builder.addPicture(Offset.zero, _basePicture());
      final moved = !replay.isIdentity();
      if (moved) builder.pushTransform(replay.storage);
      builder.addRetained(link.layer!.built!);
      if (moved) builder.pop();
      addChildrenToScene(builder);
      builder.pop();
      return;
    }
    // The same pass, filled by a single read of the enclosing one.
    engineLayer = builder.pushClipRect(
      clipRect,
      clipBehavior: Clip.hardEdge,
      oldLayer: engineLayer as ui.ClipRectEngineLayer?,
    );
    builder.pushBackdropFilter(_keep);
    addChildrenToScene(builder);
    builder
      ..pop()
      ..pop();
  }

  @override
  void dispose() {
    _base?.dispose();
    _base = null;
    super.dispose();
  }
}
