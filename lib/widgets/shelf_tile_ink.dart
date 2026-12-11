import 'package:material_ui/material_ui.dart';

/// The ink of a tile in a shelf of covers. The reference app's desktop
/// shelves change nothing under a hover or a held press and open on
/// release, so a Muses computer draws no fill and skips [onLongPress];
/// its tiles keep their menus on a right click.
class ShelfTileInk extends StatelessWidget {
  const ShelfTileInk({
    super.key,
    required this.onTap,
    required this.borderRadius,
    required this.child,
    this.onLongPress,
  });

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderRadius borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: borderRadius,
      hoverColor: null,
      highlightColor: null,
      splashFactory: null,
      child: child,
    );
  }
}
