import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassAccessibilityScope, LiquidGlassWidgets;
import 'package:muses/controllers/muses_glass_warmup.dart';
import 'package:muses/providers/runtime_profile_provider.dart';
import 'package:muses/theme/muses_theme.dart';

/// Starts the one-time preparation when the full glass theme is enabled,
/// including switching to Muses or enabling blur after the app has started.
class MusesGlassPreparation extends ConsumerWidget {
  const MusesGlassPreparation({super.key, required this.child});

  final Widget child;

  static bool _scheduled = false;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contrastBlocked = ref.watch(
      musesGlassContrastBlockedProvider(MediaQuery.highContrastOf(context)),
    );
    if (!_scheduled &&
        !MusesGlassWarmup.isReady &&
        context.isMuses &&
        ref.watch(musesGlassLevelProvider) == MusesGlassLevel.liquid &&
        MusesTheme.glassClarityOf(context) > 0.2 &&
        !contrastBlocked) {
      final view = View.maybeOf(context);
      if (view != null) {
        _scheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(
            Future<void>.delayed(
              const Duration(milliseconds: 400),
              () => MusesGlassWarmup.prepare(view),
            ),
          );
        });
      }
    }
    // The glass package follows the app's theme rather than the system's,
    // and the app's own rule for when contrast turns glass off.
    return LiquidGlassWidgets.wrap(
      brightnessResolver: Theme.maybeBrightnessOf,
      child: GlassAccessibilityScope(
        reduceMotion: MusesTheme.glassReduceMotionOf(context),
        reduceTransparency: contrastBlocked,
        child: child,
      ),
    );
  }
}
