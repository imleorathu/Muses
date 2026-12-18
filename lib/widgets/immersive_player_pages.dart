part of 'immersive_music_player.dart';

/// One cover and one live header share one reversible animation. The
/// timeline and the two panels are stable children, independent of its ticks.
class _HeaderTransition extends StatelessWidget {
  const _HeaderTransition({
    required this.expanded,
    required this.compact,
    required this.titleCenter,
    required this.titleWidth,
    required this.side,
    required this.showPanel,
    required this.artwork,
    required this.thumbnail,
    required this.header,
    required this.shade,
    required this.panelBounds,
    required this.panel,
    required this.controls,
    required this.onReturn,
  });

  final Rect expanded, compact, panelBounds;
  final double titleCenter, titleWidth;
  final bool side, showPanel;
  final Widget artwork, header, shade, panel, controls;
  final Widget? thumbnail;
  final VoidCallback onReturn;

  @override
  Widget build(BuildContext context) {
    final motion = musesPlayerPanelMotion(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: showPanel ? 1 : 0),
      duration: motion.duration,
      curve: Curves.easeInOut,
      builder: (context, value, _) {
        final t = value.clamp(0.0, 1.0);
        // Make room for the title before it comes alongside the cover.
        final travel = t + .85 * t * (1 - t);
        final cover = Rect.lerp(expanded, compact, travel)!;
        final indent = (compact.width + 14) * travel + 24 * t * (1 - t);
        final center = ui.lerpDouble(titleCenter, compact.center.dy, t)!;
        final handoff = thumbnail == null
            ? 0.0
            : const Interval(.78, 1, curve: Curves.easeInOut).transform(t);
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fromRect(
              rect: cover,
              child: PlayerArtworkDragRegion(
                child: Semantics(
                  button: showPanel,
                  label: showPanel ? context.l10n.nowPlayingTabPlayer : null,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: showPanel ? onReturn : null,
                    child: ClipRRect(
                      key: const ValueKey('immersive-moving-cover'),
                      borderRadius: BorderRadius.circular(8 * travel),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Opacity(
                            // Keep the moving cover opaque until the thumbnail
                            // covers it, including during a quick reversal.
                            opacity: handoff == 1 ? 0 : 1,
                            child: _FadingCover(
                              side: side,
                              progress: travel,
                              child: artwork,
                            ),
                          ),
                          if (thumbnail != null && (showPanel || handoff > 0))
                            Opacity(opacity: handoff, child: thumbnail),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            shade,
            // The panel follows the header without relaying out the lyrics
            // or queue on each frame. Keep its bottom clipped above the edge.
            Positioned.fromRect(
              rect: panelBounds,
              child: ClipRect(
                child: Transform.translate(
                  offset: Offset(0, side ? 0 : center - compact.center.dy),
                  child: Opacity(
                    opacity: const Interval(
                      .62,
                      1,
                      curve: Curves.easeOut,
                    ).transform(t),
                    child: panel,
                  ),
                ),
              ),
            ),
            controls,
            Positioned(
              key: const ValueKey('immersive-moving-header'),
              left: compact.left - 8 + indent,
              top: center - compact.height / 2,
              width: titleWidth - indent,
              height: compact.height,
              child: header,
            ),
          ],
        );
      },
    );
  }
}

class _FadingCover extends StatelessWidget {
  const _FadingCover({
    required this.side,
    required this.progress,
    required this.child,
  });
  final bool side;
  final double progress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Keep the mask beyond the last artwork pixel to avoid a GLES seam.
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final height = box.maxHeight;
        return OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: width + (side ? 2 : 0),
          maxWidth: width + (side ? 2 : 0),
          minHeight: height + (side ? 0 : 2),
          maxHeight: height + (side ? 0 : 2),
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (_) => LinearGradient(
              begin: side ? Alignment.centerLeft : Alignment.topCenter,
              end: side ? Alignment.centerRight : Alignment.bottomCenter,
              colors: [
                for (final alpha in const [255, 255, 238, 204, 163, 101, 20, 0])
                  Colors.white.withAlpha(
                    ui.lerpDouble(alpha, 255, progress)!.round(),
                  ),
              ],
              stops: const [0, .46, .61, .75, .84, .90, .96, 1],
            ).createShader(Rect.fromLTWH(0, 0, width, height)),
            child: Padding(
              padding: side
                  ? const EdgeInsets.only(right: 2)
                  : const EdgeInsets.only(bottom: 2),
              child: ClipRect(
                child: FractionallySizedBox(
                  alignment: Alignment.topCenter,
                  heightFactor: side ? 1 : 1 + .075 * (1 - progress),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The Muses player's panel switch: fade and rise, keeping the outgoing
/// panel keyed until it leaves so the lyrics keep their scroll.
class _PageSwitcher extends StatelessWidget {
  const _PageSwitcher({required this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final motion = musesPlayerPanelMotion(context);
    return AnimatedSwitcher(
      duration: motion.duration,
      switchInCurve: motion.curve,
      switchOutCurve: motion.leaving,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, 0.035),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: StackFit.expand,
        children: [
          for (final child in [...previousChildren, ?currentChild])
            IgnorePointer(
              key: child.key,
              ignoring: child != currentChild,
              child: ExcludeSemantics(
                excluding: child != currentChild,
                child: child,
              ),
            ),
        ],
      ),
      child: child,
    );
  }
}

/// Lyrics or Up Next below the compact header. Lyrics run on under the
/// controls; the queue ends above them.
class _SecondaryPage extends StatelessWidget {
  const _SecondaryPage({
    super.key,
    required this.visibleHeight,
    required this.controlsHidden,
    required this.lyrics,
    required this.child,
  });

  final Widget child;
  final double visibleHeight;
  final bool controlsHidden, lyrics;

  @override
  Widget build(BuildContext context) {
    final visible = math.max(0.0, visibleHeight);
    if (!lyrics) {
      return Align(
        alignment: Alignment.topCenter,
        child: SizedBox(height: visible, child: child),
      );
    }
    return musesLyricsViewport(
      context,
      child,
      visibleHeight: visible,
      controlsHidden: controlsHidden,
    );
  }
}

/// Lyrics and Up Next mark their page as the Muses footer does.
class _PageButton extends StatelessWidget {
  const _PageButton({
    required this.tooltip,
    required this.selected,
    required this.icon,
    required this.size,
    required this.onPressed,
  });

  final String tooltip;
  final bool selected;
  final IconData icon;
  final double size;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    isSelected: selected,
    color: selected ? Colors.white : Colors.white70,
    style: IconButton.styleFrom(
      backgroundColor: selected
          ? Colors.white.withValues(alpha: .16)
          : Colors.transparent,
    ),
    icon: Icon(icon, size: size),
    onPressed: onPressed,
  );
}

/// Observe touches without competing with the route, sliders or track swipes.
class _TouchReveal extends StatefulWidget {
  const _TouchReveal({
    required this.content,
    required this.top,
    required this.handle,
  });
  final Widget content, handle;
  final double top;

  @override
  State<_TouchReveal> createState() => _TouchRevealState();
}

class _TouchRevealState extends State<_TouchReveal> {
  Timer? _idle;
  bool _visible = true;
  int _touches = 0;

  @override
  void initState() {
    super.initState();
    _scheduleHide();
  }

  void _scheduleHide() {
    _idle?.cancel();
    _idle = Timer(const Duration(milliseconds: 2500), () {
      setState(() => _visible = false);
    });
  }

  void _release(PointerEvent event) {
    if (--_touches == 0) _scheduleHide();
  }

  @override
  void dispose() {
    _idle?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible || MediaQuery.accessibleNavigationOf(context);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        _touches++;
        _idle?.cancel();
        if (!_visible) setState(() => _visible = true);
      },
      onPointerUp: _release,
      onPointerCancel: _release,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.content,
          Positioned(
            top: widget.top,
            left: 0,
            right: 0,
            child: Center(
              child: IgnorePointer(
                ignoring: !visible,
                child: AnimatedOpacity(
                  key: const ValueKey('immersive-dismiss-handle'),
                  opacity: visible ? 1 : 0,
                  curve: Curves.easeOut,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : Duration(milliseconds: visible ? 120 : 300),
                  child: widget.handle,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
