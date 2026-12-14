import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

class PodcastyBridge {
  PodcastyBridge._();

  static final instance = PodcastyBridge._();

  static const _methodChannel = MethodChannel('com.musesapp.muses/podcasty');
  static const _eventChannel = EventChannel(
    'com.musesapp.muses/podcasty_progress',
  );

  Stream<Map<dynamic, dynamic>>? _progressStream;

  bool get isSupported => Platform.isAndroid;

  Stream<Map<dynamic, dynamic>> get progressEvents {
    if (!isSupported) return const Stream.empty();
    return _progressStream ??= _eventChannel
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .map((event) => event as Map<dynamic, dynamic>);
  }

  Future<Map<String, dynamic>?> analyzeUrl(String url) async {
    final raw = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'analyzeUrl',
      {'url': url.trim()},
    );
    return raw?.cast<String, dynamic>();
  }

  Future<Map<String, dynamic>?> analyzePlaylist(String url) async {
    final raw = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'analyzePlaylist',
      {'url': url.trim()},
    );
    return raw?.cast<String, dynamic>();
  }

  Future<String> startImport(Map<String, Object?> args) async {
    final raw = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'startImport',
      args,
    );
    return (raw?['jobId'] ?? args['jobId'] ?? '').toString();
  }

  Future<bool> cancelImport(String jobId) async {
    final cancelled = await _methodChannel.invokeMethod<bool>('cancelImport', {
      'jobId': jobId,
    });
    return cancelled == true;
  }

  Future<Map<dynamic, dynamic>> extractCaptions({
    required String localAudioPath,
    String? videoId,
    String? transcriptUrl,
    String? preferredLanguage,
    String? preferredTrackId,
  }) async {
    final raw = await _methodChannel
        .invokeMethod<Map<dynamic, dynamic>>('extractCaptions', {
          'localAudioPath': localAudioPath,
          'videoId': videoId,
          'transcriptUrl': transcriptUrl,
          'preferredLanguage': preferredLanguage,
          'preferredTrackId': preferredTrackId,
        });
    return raw ?? const {};
  }

  Future<void> deleteEpisodeFiles({
    String? localAudioPath,
    String? artworkPath,
    String? captionPath,
  }) async {
    if (!isSupported) return;
    await _methodChannel.invokeMethod<bool>('deleteEpisodeFiles', {
      'localAudioPath': localAudioPath,
      'artworkPath': artworkPath,
      'captionPath': captionPath,
    });
  }

  Future<String?> prepareArtwork(String artworkPath) async {
    if (!isSupported) return null;
    return _methodChannel.invokeMethod<String>('prepareEpisodeArtwork', {
      'artworkPath': artworkPath,
    });
  }

  Future<Map<String, dynamic>?> readCaptionDocument(
    String localAudioPath,
  ) async {
    if (!isSupported) return null;
    final result = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'readCaptionDocument',
      {'localAudioPath': localAudioPath},
    );
    return result?.cast<String, dynamic>();
  }

  Future<void> cleanTempFiles() async {
    if (!isSupported) return;
    await _methodChannel.invokeMethod<bool>('cleanTempFiles');
  }
}
