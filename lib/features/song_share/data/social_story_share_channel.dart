import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:muses/models/track.dart';
import 'package:path_provider/path_provider.dart';

/// Social destinations supported directly on Android alongside the system sheet.
enum SocialShareDestination {
  instagramStory,
  whatsapp,
  facebook,
  telegram,
  systemSheet,
}

/// Which social apps are currently installed on the Android device.
class AvailableSocialApps {
  const AvailableSocialApps({
    this.instagram = false,
    this.whatsapp = false,
    this.facebook = false,
    this.telegram = false,
  });

  final bool instagram;
  final bool whatsapp;
  final bool facebook;
  final bool telegram;
}

/// Metadata and artwork references for generating a social media song card.
class SongShareData {
  const SongShareData({
    required this.title,
    this.artist = '',
    this.album,
    this.artUri,
    this.songFile,
    this.releaseYear,
    this.isrc,
  });

  final String title;
  final String artist;
  final String? album;
  final String? artUri;
  final String? songFile;
  final String? releaseYear;
  final String? isrc;

  /// Resolves a writable local file path or SAF `content://` URI from [item].
  static String? resolveLocalFileFromMediaItem(MediaItem item) {
    final extras = item.extras;
    final candidates = <Object?>[
      extras?['source'],
      extras?['filePath'],
      extras?['localPath'],
      extras?['file_path'],
      item.id,
    ];
    for (final raw in candidates) {
      final value = raw?.toString().trim() ?? '';
      if (value.isEmpty) continue;
      final lower = value.toLowerCase();
      if (lower.startsWith('http://') ||
          lower.startsWith('https://') ||
          lower.startsWith('network://')) {
        continue;
      }
      if (lower.startsWith('file://')) {
        try {
          final filePath = Uri.parse(value).toFilePath();
          if (filePath.isNotEmpty) return filePath;
        } catch (_) {}
        continue;
      }
      if (value.startsWith('/') || value.startsWith('content://')) {
        return value;
      }
    }
    return null;
  }

  /// Builds share metadata from an active playback [MediaItem].
  factory SongShareData.fromMediaItem(MediaItem item) {
    final extras = item.extras;
    final rawYear = extras?['releaseYear'] ?? extras?['year'];
    final songFile = resolveLocalFileFromMediaItem(item);
    return SongShareData(
      title: item.title,
      artist: item.artist ?? '',
      album: item.album,
      artUri: item.artUri?.toString(),
      songFile: songFile,
      releaseYear: _extractYear(rawYear?.toString()),
      isrc: extras?['isrc']?.toString(),
    );
  }

  /// Builds share metadata from a library or search [Track].
  factory SongShareData.fromTrack(Track track, {String? songFile}) =>
      SongShareData(
        title: track.name,
        artist: track.artistName,
        album: track.albumName,
        artUri: track.coverUrl,
        songFile: songFile,
        releaseYear: _extractYear(track.releaseDate),
        isrc: track.isrc,
      );

  /// Plain text caption accompanying the shared image.
  String shareCaption() {
    final name = title.trim();
    final by = artist.trim();
    if (by.isEmpty) return name;
    return '$name - $by';
  }

  static String? _extractYear(String? raw) {
    if (raw == null) return null;
    final match = RegExp(r'\b(19|20)\d{2}\b').firstMatch(raw);
    return match?.group(0);
  }
}

/// Platform channel for native Android social app detection and sharing.
class SocialStoryShareChannel {
  SocialStoryShareChannel._();

  static const _channel = MethodChannel('com.musesapp.muses/social_share');
  static const filePrefix = 'muses_song_share_';

  /// Returns whether Instagram is installed on Android for direct Story shares.
  static Future<bool> isInstagramInstalled() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final installed = await _channel.invokeMethod<bool>(
        'isInstagramInstalled',
      );
      return installed ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Detects installed social apps using Android package visibility.
  static Future<AvailableSocialApps> getAvailableApps() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const AvailableSocialApps();
    }
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'getAvailableApps',
      );
      if (result == null) return const AvailableSocialApps();
      return AvailableSocialApps(
        instagram: result['instagram'] == true,
        whatsapp: result['whatsapp'] == true,
        facebook: result['facebook'] == true,
        telegram: result['telegram'] == true,
      );
    } on MissingPluginException {
      return const AvailableSocialApps();
    } on PlatformException {
      return const AvailableSocialApps();
    }
  }

  /// Launches Instagram Stories with [imageFile] using Android FileProvider.
  /// Returns false when unavailable so callers can fall back to the share sheet.
  static Future<bool> shareToInstagramStory(
    File imageFile, {
    Color? topBackgroundColor,
    Color? bottomBackgroundColor,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final launched = await _channel
          .invokeMethod<bool>('shareToInstagramStory', <String, Object?>{
            'filePath': imageFile.path,
            if (topBackgroundColor != null)
              'topBackgroundColor': _toHexRgb(topBackgroundColor),
            if (bottomBackgroundColor != null)
              'bottomBackgroundColor': _toHexRgb(bottomBackgroundColor),
          });
      return launched ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Shares [imageFile] directly to WhatsApp, Facebook, or Telegram using
  /// Android FileProvider content URIs. Returns false if unavailable.
  static Future<bool> shareToApp(
    SocialShareDestination destination,
    File imageFile, {
    String? caption,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    final target = switch (destination) {
      SocialShareDestination.whatsapp => 'whatsapp',
      SocialShareDestination.facebook => 'facebook',
      SocialShareDestination.telegram => 'telegram',
      _ => null,
    };
    if (target == null) return false;
    try {
      final launched = await _channel.invokeMethod<bool>(
        'shareToApp',
        <String, Object?>{
          'destination': target,
          'filePath': imageFile.path,
          'caption': ?caption,
        },
      );
      return launched ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Removes old temporary song share PNGs while keeping [keepPath] intact.
  static Future<void> cleanupStaleSongShareFiles({String? keepPath}) async {
    try {
      final dir = await getTemporaryDirectory();
      if (!await dir.exists()) return;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isEmpty
            ? ''
            : entity.uri.pathSegments.last;
        if (!name.startsWith(filePrefix) || !name.endsWith('.png')) continue;
        if (keepPath != null && entity.path == keepPath) continue;
        try {
          await entity.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  static String _toHexRgb(Color color) {
    final r = (color.r * 255).round().clamp(0, 255).toRadixString(16);
    final g = (color.g * 255).round().clamp(0, 255).toRadixString(16);
    final b = (color.b * 255).round().clamp(0, 255).toRadixString(16);
    return '#${r.padLeft(2, '0')}${g.padLeft(2, '0')}${b.padLeft(2, '0')}'
        .toUpperCase();
  }
}
