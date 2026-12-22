import 'package:flutter/foundation.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/glass_window_space.dart';

/// One bounded surface of the glass package at its premium quality. Callers
/// decide whether the device and the user's settings allow it.
class MusesLiquidBackdrop extends StatelessWidget {
  const MusesLiquidBackdrop({
    super.key,
    required this.borderRadius,
    required this.child,
    this.tint,
    this.blurSigma,
    this.density = 1,
    this.veil = 1,
    this.interaction = false,
    this.progress = 1,
    this.refractionDepth = 0.30,
    this.refractiveIndex,
    this.chromaticAberration,
    this.pinch = 0,
    this.smoothCorners = false,
    this.highlightIntensity = 1,
  });

  /// True Liquid Glass 2.0 material: maximum optical transparency, smooth edge
  /// refraction, Fresnel edge reflection, subtle chromatic rim, and
  /// single-pass zero-frost rendering for faster GPU rasterization.
  ///
  /// The bend is a wide bevel at a low index. A higher index over a narrower
  /// bevel folds the backdrop in a sharp corner and crushes it at the rim, and
  /// on short bars it runs into the shader's reach limit and folds back again.
  static LiquidGlassSettings material(Brightness brightness) =>
      brightness == Brightness.dark ? _dark : _light;

  static final _dark = LiquidGlassSettings.ios27Dark.copyWith(
    glassColor: const Color(0x16FFFFFF),
    saturation: 1.65,
    blur: 1.6,
    frost: 0.0,
    frostOpacity: 0.0,
    thickness: 60,
    refractiveIndex: 1.12,
    lightIntensity: 0.34,
    fresnelStrength: 0.45,
    chromaticAberration: 0.16,
    rimLight: 1.45,
    bodyShade: 0.42,
  );

  static final _light = LiquidGlassSettings.ios27Light.copyWith(
    glassColor: const Color(0x52F8F8F8),
    saturation: 2.2,
    blur: 1.6,
    frost: 0.0,
    frostOpacity: 0.0,
    thickness: 60,
    refractiveIndex: 1.12,
    lightIntensity: 0.36,
    fresnelStrength: 0.48,
    chromaticAberration: 0.16,
    rimLight: 1.38,
  );

  /// The package keeps Windows and Linux off its refracting shaders, which
  /// their graphics layers compile slowly or not at all.
  static GlassQuality get quality => switch (defaultTargetPlatform) {
    TargetPlatform.windows || TargetPlatform.linux => GlassQuality.standard,
    _ => GlassQuality.premium,
  };

  final BorderRadius borderRadius;

  /// Muses's own color for the glass, laid over the backdrop exactly as
  /// given. Null keeps the material's color and body.
  final Color? tint;

  /// Null keeps the material's blur.
  final double? blurSigma;

  /// How much of the material's frost stays: 1 is the material as calibrated,
  /// less is clearer glass and 0 is glass with no frost at all.
  final double density;

  /// How much of the material's own color stays when there is no [tint].
  final double veil;
  final Widget child;

  /// A lens held over other glass, such as a selection under a finger. It
  /// comes in with [progress] and is absent at zero.
  final bool interaction;
  final double progress;
  final double refractionDepth;

  /// Null keeps the material's refractive index.
  final double? refractiveIndex;

  /// Colour fringes along the bend of a lens. Null keeps the material's.
  final double? chromaticAberration;

  /// How far a held lens draws its backdrop in from its ends, from 0 to 1.
  final double pinch;
  final bool smoothCorners;
  final double highlightIntensity;

  @override
  Widget build(BuildContext context) {
    if (interaction && progress <= 0) return child;
    final effect = interaction ? progress.clamp(0.0, 1.0) : 1.0;
    final base = interaction
        ? LiquidGlassSettings.ios27Indicator
        : material(Theme.of(context).brightness);
    final rim = MusesTheme.glassOutlinesOf(context) ? highlightIntensity : 0.0;
    final tint = this.tint;
    return GlassWindowSpace(
      builder: (context, scale) {
        final radius = borderRadius.topLeft.x * scale;
        final settings = base.copyWith(
          visibility: effect,
          glassColor:
              tint ??
              (veil < 1
                  ? base.glassColor.withValues(alpha: base.glassColor.a * veil)
                  : null),
          // The adaptive body keeps the backdrop's brightness under a
          // tint, which would undo the dimming that keeps labels readable.
          bodyMode: tint == null && veil > 0
              ? base.bodyMode
              : GlassBodyMode.clear,
          bodyShade: base.bodyShade * veil,
          saturation: 1 + (base.saturation - 1) * veil,
          whitenStrength: base.whitenStrength * veil,
          blur: (blurSigma ?? base.blur) * scale,
          frost: base.frost * density * scale,
          thickness: base.thickness * scale * refractionDepth / 0.30,
          refractiveIndex: refractiveIndex,
          chromaticAberration: chromaticAberration,
          rimLight: base.rimLight * rim,
          rimShade: base.rimShade * rim,
          // The caller draws one shadow for every glass level.
          shadow: const [],
        );
        // The caller has already weighed contrast against the user's settings.
        return GlassAccessibilityScope(
          reduceMotion: MusesTheme.glassReduceMotionOf(context),
          reduceTransparency: false,
          child: AdaptiveGlass(
            quality: quality,
            shape: smoothCorners
                ? LiquidRoundedSuperellipse(borderRadius: radius)
                : LiquidRoundedRectangle(borderRadius: radius),
            // The package's own switch pinches its lens the same way.
            settings: pinch > 0 ? settings.copyWithPinch(pinch) : settings,
            child: GlassWindowSpace.content(child: child),
          ),
        );
      },
    );
  }
}
