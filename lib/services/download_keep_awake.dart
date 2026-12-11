import 'package:flutter/foundation.dart';

/// Keeps the computer awake while the download queue runs: the desktop
/// counterpart of the Android foreground service and the iOS background
/// task. Failures are logged and never stop the queue.
abstract interface class DownloadKeepAwake {
  Future<void> begin();
  Future<void> end();
}

/// The backend sleep inhibitor on desktop; nothing on mobile.
class BackendDownloadKeepAwake implements DownloadKeepAwake {
  const BackendDownloadKeepAwake();

  @override
  Future<void> begin() async {
    return;
  }

  @override
  Future<void> end() async {
    return;
  }
}

DownloadKeepAwake _downloadKeepAwake = const BackendDownloadKeepAwake();

DownloadKeepAwake get downloadKeepAwake => _downloadKeepAwake;

@visibleForTesting
set debugDownloadKeepAwake(DownloadKeepAwake? value) =>
    _downloadKeepAwake = value ?? const BackendDownloadKeepAwake();
