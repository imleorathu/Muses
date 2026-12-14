import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Hides the status bar for the app's setting and for screens that ask, so
/// neither brings it back while the other still wants it hidden.
abstract final class AppStatusBar {
  static const _channel = OptionalMethodChannel(
    'com.musesapp.muses/system_bars',
  );

  static bool _always = false;
  static int _holds = 0;
  static int _reveals = 0;
  static bool _sent = false;

  /// A screen that reveals the bar wins over the setting and the holds.
  static bool get hidden => (_always || _holds > 0) && _reveals == 0;

  /// The setting: hidden in every screen.
  static void setAlwaysHidden(bool value) {
    _always = value;
    _apply();
  }

  /// A screen hides the bar until it calls [release].
  static void hold() {
    _holds++;
    _apply();
  }

  static void release() {
    if (_holds > 0) _holds--;
    _apply();
  }

  /// A screen shows the bar until it calls [endReveal], whatever the
  /// setting. Android keyboards draw their own status bar background at the
  /// top of their full-screen window; with the bar hidden that strip shows
  /// over the app while the keyboard is up, so a text entry screen keeps the
  /// real bar above it.
  static void reveal() {
    _reveals++;
    _apply();
  }

  static void endReveal() {
    if (_reveals > 0) _reveals--;
    _apply();
  }

  static void _apply() {
    final hide = hidden;
    if (hide == _sent) return;
    _sent = hide;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        // Android's own call keeps the page edge to edge, which Flutter's
        // overlay switch gives up on Android 14 and older.
        unawaited(_channel.invokeMethod<void>('hideStatusBar', hide));
      case TargetPlatform.iOS:
        unawaited(
          hide
              ? SystemChrome.setEnabledSystemUIMode(
                  SystemUiMode.manual,
                  overlays: const [SystemUiOverlay.bottom],
                )
              : SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge),
        );
      default:
    }
  }

  @visibleForTesting
  static void reset() {
    _always = false;
    _holds = 0;
    _reveals = 0;
    _sent = false;
  }
}
