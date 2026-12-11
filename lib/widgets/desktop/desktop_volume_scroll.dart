import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Scrolls the desktop app's output volume over a speaker or volume slider.
class DesktopVolumeScroll extends ConsumerWidget {
  const DesktopVolumeScroll({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return child;
    // Volume steps once per notch, so the wheel smoother leaves it alone.
  }
}
