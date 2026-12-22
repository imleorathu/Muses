import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final updateProvider = NotifierProvider<UpdateController, UpdateState>(
  UpdateController.new,
);

class UpdateState {
  const UpdateState([this.data = const {}, this.tap = 0]);
  final Map<Object?, Object?> data;
  final int tap;
  String text(String key) => data[key] as String? ?? '';
  int number(String key) => data[key] as int? ?? 0;
  bool flag(String key) => data[key] == true;
  bool get available => flag('available');
  bool get ready => flag('ready');
  bool get showBanner => available && !flag('dismissed');
  bool get busy =>
      ['downloading', 'checking', 'verifying'].contains(text('phase'));
  double get fraction => number('size') == 0
      ? 0
      : (number('received') / number('size')).clamp(0.0, 1.0);
}

class UpdateController extends Notifier<UpdateState> {
  static const _channel = MethodChannel('com.musesapp.muses/updates');

  @override
  UpdateState build() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open') {
        state = UpdateState(state.data, state.tap + 1);
      } else if (call.method == 'state') {
        state = UpdateState(call.arguments as Map<Object?, Object?>, state.tap);
      }
    });
    ref.onDispose(() => _channel.setMethodCallHandler(null));
    return const UpdateState();
  }

  Future<void> send(String action, [bool? enabled]) async {
    try {
      await _channel.invokeMethod<void>(action, enabled);
    } on MissingPluginException {
      // The shared engine can outlive the Android activity.
    } on PlatformException {
      if (ref.mounted) {
        state = UpdateState({
          ...state.data,
          'error': 'installFailed',
        }, state.tap);
      }
    }
  }
}
