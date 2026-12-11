import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The renderer choice for devices that Muses starts on its compatibility
/// renderer (Skia), where Liquid Glass draws without refraction.
///
/// The engine reads the choice only when it starts, so a change applies after
/// [RendererPreference.restart].
class RendererState {
  const RendererState({required this.overridable, required this.liquidGlass});

  /// Whether this device is on Skia only because of the known-device list,
  /// which the user may override. False everywhere else.
  final bool overridable;

  /// Whether the user chose Impeller and its refractive Liquid Glass.
  final bool liquidGlass;

  static const none = RendererState(overridable: false, liquidGlass: false);
}

class RendererPreference {
  const RendererPreference._();

  static const _channel = MethodChannel('com.musesapp.muses/renderer');

  static Future<RendererState> state() async {
    if (!Platform.isAndroid) return RendererState.none;
    try {
      final map = await _channel.invokeMapMethod<String, Object?>('state');
      return RendererState(
        overridable: map?['overridable'] == true,
        liquidGlass: map?['liquidGlassOptIn'] == true,
      );
    } on MissingPluginException {
      return RendererState.none;
    } on PlatformException {
      return RendererState.none;
    }
  }

  /// Saves the choice for the next start. Returns whether it was stored.
  static Future<bool> setLiquidGlass(bool enabled) async =>
      await _channel.invokeMethod<bool>('setLiquidGlass', enabled) ?? false;

  /// Relaunches the app in a new process so the engine picks the renderer.
  static Future<void> restart() => _channel.invokeMethod<void>('restart');
}

final rendererStateProvider = FutureProvider<RendererState>(
  (ref) => RendererPreference.state(),
);
