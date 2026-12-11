import 'package:material_ui/material_ui.dart';
import 'package:muses/theme/app_motion.dart';

/// Builds a horizontal list that scrolls with [controller].
typedef DesktopScrollArrowsBuilder =
    Widget Function(BuildContext context, ScrollController controller);

/// Back and forward buttons over a horizontal list on desktop, shown while
/// the pointer is over it and more content lies in that direction.
///
/// A mouse wheel only scrolls vertically and mouse drags do not scroll, so
/// without them a mouse user cannot reach the rest of a shelf. Phones and
/// tablets get the list unchanged.
class DesktopScrollArrows extends StatefulWidget {
  const DesktopScrollArrows({super.key, required this.builder});

  final DesktopScrollArrowsBuilder builder;

  @override
  State<DesktopScrollArrows> createState() => _DesktopScrollArrowsState();
}

class _DesktopScrollArrowsState extends State<DesktopScrollArrows> {
  final _controller = ScrollController();
  // Hovering shows the arrows alone; the list and its cards keep their build.
  final _hovered = ValueNotifier<bool>(false);
  final _edges = ValueNotifier<(bool, bool)>((false, false));

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncEdges);
  }

  void _syncEdges() {
    final position = _controller.hasClients ? _controller.position : null;
    final ready = position != null && position.hasContentDimensions;
    final next = ready
        ? (position.extentBefore > 0, position.extentAfter > 0)
        : (false, false);
    if (_edges.value != next) _edges.value = next;
  }

  @override
  void dispose() {
    _controller.removeListener(_syncEdges);
    _edges.dispose();
    _hovered.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.builder(context, _controller);
    return list;
  }
}

/// Fades the arrows in and out with the pointer, building them only while
/// they show so a shelf at rest stays free of scroll listeners.
class _ArrowsFade extends StatefulWidget {
  const _ArrowsFade({
    required this.hovered,
    required this.child,
    required this.enter,
    required this.exit,
  });

  final bool hovered;
  final Widget child;
  final AppMotionSpec enter;
  final AppMotionSpec exit;

  @override
  State<_ArrowsFade> createState() => _ArrowsFadeState();
}

class _ArrowsFadeState extends State<_ArrowsFade> {
  late bool _shown = widget.hovered;

  @override
  void didUpdateWidget(_ArrowsFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hovered) _shown = true;
  }

  @override
  Widget build(BuildContext context) {
    // Reduced motion shows and hides at once. A zero-length fade would end
    // during this build and set state inside it.
    if (MediaQuery.disableAnimationsOf(context)) {
      _shown = widget.hovered;
      return widget.hovered ? widget.child : const SizedBox.shrink();
    }
    if (!_shown) return const SizedBox.shrink();
    final motion = widget.hovered ? widget.enter : widget.exit;
    return IgnorePointer(
      ignoring: !widget.hovered,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: widget.hovered ? 1 : 0),
        duration: motion.duration,
        curve: motion.curve,
        onEnd: () {
          if (!widget.hovered) setState(() => _shown = false);
        },
        builder: (context, opacity, child) =>
            Opacity(opacity: opacity, child: child),
        child: widget.child,
      ),
    );
  }
}
