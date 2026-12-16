import 'dart:async' show scheduleMicrotask;
import 'dart:math' as math;
import 'dart:ui' as ui show Image;
import 'dart:ui' show lerpDouble;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransition, CupertinoRouteTransitionMixin;
import 'package:flutter/gestures.dart' show HorizontalDragGestureRecognizer;
import 'package:flutter/physics.dart'
    show Simulation, SpringSimulation, Tolerance;
import 'package:material_ui/material_ui.dart';
import 'package:muses/theme/app_motion.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/theme/page_transitions.dart';
import 'package:muses/widgets/motion_header_banner.dart';

/// A card whose tap opens a page with [pushCardPage]. In the Muses style on
/// phones and tablets that page zooms out of this card.
class MusesZoomSource extends StatefulWidget {
  const MusesZoomSource({super.key, this.radius = 0, required this.child});

  /// The card's corner radius, which the opening page starts from.
  final double radius;

  final Widget child;

  @override
  State<MusesZoomSource> createState() => _MusesZoomSourceState();
}

class _MusesZoomSourceState extends State<MusesZoomSource> {
  /// The card a pointer was just lifted from, until the tap it ends has run.
  static _MusesZoomSourceState? _lifted;

  void _handlePointerUp(PointerUpEvent event) {
    _lifted = this;
    // A tap runs in the same event dispatch as the lift.
    scheduleMicrotask(() {
      if (identical(_lifted, this)) _lifted = null;
    });
  }

  /// The card's bounds on screen, or null once it is gone.
  Rect? get bounds {
    if (!mounted) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  @override
  Widget build(BuildContext context) =>
      Listener(onPointerUp: _handlePointerUp, child: widget.child);
}

/// The card just tapped, held for a page that opens after an await.
final class TappedCard {
  const TappedCard._(this._source);

  final _MusesZoomSourceState? _source;
}

/// Takes the [MusesZoomSource] just tapped, if any, so a page opened later
/// still zooms out of it.
TappedCard takeTappedCard() {
  final source = _MusesZoomSourceState._lifted;
  _MusesZoomSourceState._lifted = null;
  return TappedCard._(source);
}

/// The route a card opens its page on: a zoom out of the [MusesZoomSource]
/// just tapped (or [card]) in the Muses style on phones and tablets, and
/// the usual push elsewhere or when no card was tapped.
PageRoute<T> cardPageRoute<T>(
  NavigatorState navigator,
  WidgetBuilder builder, {
  TappedCard? card,
}) {
  final source = (card ?? takeTappedCard())._source;
  if (source == null ||
      source.bounds == null ||
      !source.context.isMuses ||
      !identical(Navigator.maybeOf(source.context), navigator)) {
    return SteadyPageRoute<T>(builder: builder);
  }
  return MusesZoomPageRoute<T>(
    builder: builder,
    cardBounds: () => source.bounds,
    cardRadius: source.widget.radius,
  );
}

/// Pushes [builder]'s page on [cardPageRoute].
Future<T?> pushCardPage<T>(
  BuildContext context,
  WidgetBuilder builder, {
  TappedCard? card,
}) {
  final navigator = Navigator.of(context);
  return navigator.push(cardPageRoute<T>(navigator, builder, card: card));
}

/// A page that zooms out of the card it was opened from, as the platform's
/// music app opens an album: the whole page, scaled to the card's width with
/// its top on the card's, grows to fill the screen on [MusesMotion]'s
/// standard spring while the page below dims. Closing shrinks it back onto
/// the card, and a back swipe shrinks it under the finger.
class MusesZoomPageRoute<T> extends PageRoute<T> with SteadyStartRoute<T> {
  MusesZoomPageRoute({
    required this.builder,
    required ValueGetter<Rect?> cardBounds,
    this.cardRadius = 0,
    super.settings,
  }) : _cardBounds = cardBounds;

  final WidgetBuilder builder;

  /// The card's corner radius.
  final double cardRadius;

  /// The card's bounds on screen, null once it is gone.
  final ValueGetter<Rect?> _cardBounds;
  Rect? _lastCard;

  /// How dark the page below gets.
  static const double _scrim = 0.2;

  /// How far along the opening page is solid, about 70 ms into the spring.
  static const double _solidAt = 0.35;

  /// How close to the card a closing page is gone, so its slow last stretch
  /// does not linger as a ghost over the cards below.
  static const double _goneAt = 0.1;

  /// The corner radius of a page on its way, at its roundest.
  static const double _roundest = 32;

  /// How much a full back swipe shrinks the page.
  static const double _swipeShrink = 0.4;

  static const Tolerance _settled = Tolerance(distance: 0.002, velocity: 0.02);

  bool _dragging = false;

  /// Where a back swipe let the page go, until it rests.
  double? _releasedAt;
  double _releaseVelocity = 0;

  /// The value of the route's animation for a system back swipe at
  /// [progress].
  static double backSwipeValue(double progress) => 1 - progress.clamp(0.0, 1.0);

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => MusesMotion.standard.duration;

  @override
  void install() {
    super.install();
    controller!.addStatusListener(_settle);
  }

  // A swipe's release ends where the page rests; a later close zooms again.
  void _settle(AnimationStatus status) {
    if (!status.isAnimating && !_dragging) _releasedAt = null;
  }

  @override
  Simulation? createSimulation({required bool forward}) {
    final velocity = _releaseVelocity;
    _releaseVelocity = 0;
    final end = forward ? 1.0 : 0.0;
    final context = navigator?.context;
    if (context != null &&
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      return _Settled(end);
    }
    return SpringSimulation(
      MusesMotion.standardSpring,
      controller!.value,
      end,
      velocity,
      snapToEnd: true,
      tolerance: _settled,
    );
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: builder(context),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _ZoomTransition(
    route: this,
    // A page pushed over this one moves it aside as it would any other.
    child: CupertinoPageTransition(
      primaryRouteAnimation: kAlwaysCompleteAnimation,
      secondaryRouteAnimation: secondaryAnimation,
      linearTransition: navigator?.userGestureInProgress ?? false,
      child: child,
    ),
  );

  // Only a page sliding in moves this one; a card zooming over it or the
  // player growing over it leaves it where it is.
  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) =>
      nextRoute is PageRoute &&
      !nextRoute.fullscreenDialog &&
      (nextRoute is MaterialRouteTransitionMixin ||
          nextRoute is CupertinoRouteTransitionMixin);

  @override
  bool didPop(T? result) {
    if (_dragging) {
      // Closed some other way mid-swipe: it leaves from where the finger was.
      _dragging = false;
      _releasedAt = controller!.value;
      navigator?.didStopUserGesture();
    }
    return super.didPop(result);
  }

  @override
  void handleStartBackGesture({double progress = 0}) {
    _startDrag();
    controller!.value = progress;
  }

  @override
  void handleUpdateBackGestureProgress({required double progress}) {
    if (_dragging && isCurrent) controller!.value = progress;
  }

  @override
  void handleCommitBackGesture() => _endDrag(pop: true);

  @override
  void handleCancelBackGesture() => _endDrag(pop: false);

  void _startDrag() {
    if (_dragging) return;
    _dragging = true;
    _releasedAt = null;
    navigator!.didStartUserGesture();
  }

  void _dragBy(double delta) {
    if (_dragging && isCurrent) controller!.value -= delta;
  }

  /// Ends an edge swipe let go at [velocity] screen widths a second toward
  /// closing, deciding as the system's page swipe does.
  void _release(double velocity) {
    if (!_dragging) return;
    _endDrag(
      pop: velocity.abs() >= 1 ? velocity > 0 : controller!.value < 0.5,
      velocity: -velocity,
    );
  }

  void _endDrag({required bool pop, double velocity = 0}) {
    if (!_dragging) return;
    _dragging = false;
    final navigator = this.navigator!;
    _releasedAt = controller!.value;
    if (pop && isCurrent) {
      _releaseVelocity = math.min(velocity, 0);
      navigator.pop();
    } else if (isActive) {
      _releaseVelocity = math.max(velocity, 0);
      controller!.animateWith(createSimulation(forward: true)!);
    }
    navigator.didStopUserGesture();
  }

  /// A swipe whose detector went away mid-drag gives its gesture back.
  void _abandonDrag() {
    if (!_dragging) return;
    _dragging = false;
    final navigator = this.navigator;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (navigator?.mounted ?? false) navigator!.didStopUserGesture();
    });
  }

  /// The card in [space]'s coordinates, kept from when it was last seen.
  Rect? _cardIn(RenderBox? space) {
    final card = _cardBounds() ?? _lastCard;
    _lastCard = card;
    if (card == null || space == null || !space.attached) return null;
    return Rect.fromPoints(
      space.globalToLocal(card.topLeft),
      space.globalToLocal(card.bottomRight),
    );
  }

  /// The whole page at the card's width, its top on the card's.
  _Pose _cardPose(Rect card, Size size) => _Pose(
    Rect.fromLTWH(
      card.left,
      card.top,
      card.width,
      size.height * card.width / size.width,
    ),
    cardRadius,
    0,
  );

  _Pose _zoomPose(double t, Rect card, Size size, {bool closing = false}) {
    final rect = Rect.lerp(_cardPose(card, size).rect, Offset.zero & size, t)!;
    // Rounder as it grows, and square where it meets the screen's edges.
    var inset = math.min(
      math.min(rect.left, rect.top),
      size.width - rect.right,
    );
    final below = size.height - rect.bottom;
    if (below >= 0) inset = math.min(inset, below);
    final radius = math.min(
      lerpDouble(cardRadius, _roundest, t)!,
      math.max(inset, cardRadius * (1 - t)),
    );
    final from = closing ? _goneAt : 0.0;
    return _Pose(
      rect,
      math.max(radius, 0),
      ((t - from) / (_solidAt - from)).clamp(0.0, 1.0),
    );
  }

  /// The page under a back swipe: smaller as the finger goes, its trailing
  /// edge on the screen's.
  _Pose _swipePose(double t, Size size, TextDirection direction) {
    final pulled = (1 - t).clamp(0.0, 1.0);
    final scale = 1 - _swipeShrink * pulled;
    final width = size.width * scale;
    final height = size.height * scale;
    return _Pose(
      Rect.fromLTWH(
        direction == TextDirection.ltr ? size.width - width : 0,
        (size.height - height) / 2,
        width,
        height,
      ),
      _roundest * (pulled * 10).clamp(0.0, 1.0),
      1,
    );
  }

  _Pose _pose(Size size, RenderBox? space, TextDirection direction) {
    final controller = this.controller!;
    final full = _Pose(Offset.zero & size, 0, 1);
    if (!_dragging && controller.isCompleted) return full;
    if (_dragging) return _swipePose(controller.value, size, direction);
    final t = controller.value.clamp(0.0, 1.0);
    final released = _releasedAt;
    if (released != null && controller.status == AnimationStatus.forward) {
      return _Pose.lerp(
        _swipePose(released, size, direction),
        full,
        released >= 1 ? 1 : ((t - released) / (1 - released)).clamp(0.0, 1.0),
      );
    }
    var card = _cardIn(space);
    // A card off the screen: the page shrinks toward the middle instead.
    if (card == null || !card.overlaps(Offset.zero & size)) {
      card = Rect.fromCenter(
        center: size.center(Offset.zero),
        width: size.width / 2,
        height: size.height / 2,
      );
    }
    if (released == null) {
      return _zoomPose(
        t,
        card,
        size,
        closing: controller.status == AnimationStatus.reverse,
      );
    }
    final swiped = _swipePose(released, size, direction);
    final way = released <= 0 ? 0.0 : (t / released).clamp(0.0, 1.0);
    final onCard = _cardPose(card, size);
    return _Pose(
      Rect.lerp(onCard.rect, swiped.rect, way)!,
      lerpDouble(onCard.radius, swiped.radius, way)!,
      (way / _solidAt).clamp(0.0, 1.0),
    );
  }
}

@immutable
class _Pose {
  const _Pose(this.rect, this.radius, this.opacity);

  final Rect rect;
  final double radius;
  final double opacity;

  static _Pose lerp(_Pose a, _Pose b, double t) => _Pose(
    Rect.lerp(a.rect, b.rect, t)!,
    lerpDouble(a.radius, b.radius, t)!,
    lerpDouble(a.opacity, b.opacity, t)!,
  );
}

/// A simulation already at its [end], for reduced motion.
class _Settled extends Simulation {
  _Settled(this.end);

  final double end;

  @override
  double x(double time) => end;

  @override
  double dx(double time) => 0;

  @override
  bool isDone(double time) => true;
}

/// The zooming page over a scrim, with the back swipe's edge above it.
class _ZoomTransition extends StatefulWidget {
  const _ZoomTransition({required this.route, required this.child});

  final MusesZoomPageRoute<dynamic> route;
  final Widget child;

  @override
  State<_ZoomTransition> createState() => _ZoomTransitionState();
}

class _ZoomTransitionState extends State<_ZoomTransition> {
  /// The edge a back swipe starts from, at least this wide.
  static const double _edge = 20;

  late final HorizontalDragGestureRecognizer _recognizer =
      HorizontalDragGestureRecognizer(debugOwner: this)
        ..onStart = _handleDragStart
        ..onUpdate = _handleDragUpdate
        ..onEnd = _handleDragEnd
        ..onCancel = _handleDragCancel;

  // A closing page holds still, so it shrinks as one picture taken as it
  // starts: redrawn whole each frame, its glass costs the raster thread most
  // of each frame. A playing video banner keeps it live.
  final SnapshotController _picture = SnapshotController();
  final _FadedPicture _fade = _FadedPicture();

  @override
  void dispose() {
    _recognizer.dispose();
    _picture.dispose();
    _fade.dispose();
    widget.route._abandonDrag();
    super.dispose();
  }

  double _logical(double value) =>
      Directionality.of(context) == TextDirection.rtl ? -value : value;

  void _handleDragStart(DragStartDetails details) => widget.route._startDrag();

  void _handleDragUpdate(DragUpdateDetails details) => widget.route._dragBy(
    _logical(details.primaryDelta! / context.size!.width),
  );

  void _handleDragEnd(DragEndDetails details) => widget.route._release(
    _logical(details.velocity.pixelsPerSecond.dx / context.size!.width),
  );

  void _handleDragCancel() => widget.route._release(0);

  void _handlePointerDown(PointerDownEvent event) {
    if (widget.route.popGestureEnabled) _recognizer.addPointer(event);
  }

  @override
  Widget build(BuildContext context) {
    final route = widget.route;
    final direction = Directionality.of(context);
    final padding = MediaQuery.paddingOf(context);
    final edge = direction == TextDirection.rtl ? padding.right : padding.left;
    return Stack(
      fit: StackFit.expand,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.biggest;
            final pose = route._pose(
              size,
              route.navigator?.overlay?.context.findRenderObject()
                  as RenderBox?,
              direction,
            );
            final scale = pose.rect.width / size.width;
            final still =
                !route._dragging &&
                route.animation!.status == AnimationStatus.reverse &&
                !MotionHeaderBanner.hasActiveVideo;
            _picture.allowSnapshotting = still;
            _fade.opacity = pose.opacity;
            return Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(
                  color: Colors.black.withValues(
                    alpha:
                        MusesZoomPageRoute._scrim *
                        route.animation!.value.clamp(0.0, 1.0),
                  ),
                ),
                Transform(
                  transform: Matrix4.diagonal3Values(scale, scale, 1)
                    ..setTranslationRaw(pose.rect.left, pose.rect.top, 0),
                  // Scaled as a picture: text redrawn at a new size every
                  // frame costs the raster thread its frames.
                  // A picture is drawn scaled with the same filter, and fades
                  // itself, without a layer for the whole page.
                  filterQuality: scale == 1 || still ? null : FilterQuality.low,
                  child: ClipRRect(
                    clipBehavior: pose.radius > 0 ? Clip.antiAlias : Clip.none,
                    borderRadius: BorderRadius.circular(pose.radius / scale),
                    child: Opacity(
                      opacity: still ? 1 : pose.opacity,
                      child: SnapshotWidget(
                        controller: _picture,
                        painter: _fade,
                        mode: SnapshotMode.permissive,
                        child: widget.child,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        PositionedDirectional(
          start: 0,
          width: math.max(edge, _edge),
          top: 0,
          bottom: 0,
          child: Listener(
            onPointerDown: _handlePointerDown,
            behavior: HitTestBehavior.translucent,
          ),
        ),
      ],
    );
  }
}

/// Draws a closing page's picture at [opacity] with the scaled page's filter.
class _FadedPicture extends SnapshotPainter {
  double _opacity = 1;
  double get opacity => _opacity;
  set opacity(double value) {
    if (value == _opacity) return;
    _opacity = value;
    notifyListeners();
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset,
    Size size,
    void Function(PaintingContext context, Offset offset) painter,
  ) => painter(context, offset);

  @override
  void paintSnapshot(
    PaintingContext context,
    Offset offset,
    Size size,
    ui.Image image,
    Size sourceSize,
    double pixelRatio,
  ) {
    if (_opacity <= 0) return;
    context.canvas.drawImageRect(
      image,
      Offset.zero & sourceSize,
      offset & size,
      Paint()
        ..filterQuality = FilterQuality.low
        ..color = Color.fromRGBO(0, 0, 0, _opacity),
    );
  }

  @override
  bool shouldRepaint(_FadedPicture oldPainter) => true;
}
