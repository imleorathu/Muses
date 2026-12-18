import 'dart:io';

import 'package:muses/services/ffmpeg_metadata.dart';
import 'package:muses/services/metadata_cover_resources.dart';
import 'package:muses/services/network_file_editor.dart';
import 'package:muses/services/platform_bridge.dart';
import 'package:muses/services/source_metadata_events.dart';
import 'package:muses/utils/artist_utils.dart';

enum MetadataSaveFailure {
  backend,
  ffmpeg,
  storage,
  noCover,
  resize,
  unexpected,
}

class MetadataSaveResult {
  final MetadataSaveFailure? failure;
  final Object? error;

  const MetadataSaveResult.saved() : failure = null, error = null;
  const MetadataSaveResult.failed(
    MetadataSaveFailure this.failure, [
    this.error,
  ]);
}

class MetadataSaveRequest {
  final String filePath;
  final Map<String, String> metadata;
  final String artistTagMode;
  final String? selectedCoverPath;
  final String? currentCoverPath;
  final int? coverMaxDimension;
  final bool preserveUnspecifiedTags;
  final bool replaceAllTags;

  MetadataSaveRequest({
    required this.filePath,
    required Map<String, String> metadata,
    required this.artistTagMode,
    this.selectedCoverPath,
    this.currentCoverPath,
    this.coverMaxDimension,
    this.preserveUnspecifiedTags = false,
    this.replaceAllTags = false,
  }) : assert(!replaceAllTags || !preserveUnspecifiedTags),
       metadata = Map.unmodifiable(metadata);
}

enum MetadataSaveCodec { mp3, m4a, opus, flac }

typedef MetadataEmbed =
    Future<String?> Function(
      MetadataSaveCodec codec,
      String path,
      String? coverPath,
      Map<String, String> metadata,
      String artistTagMode,
    );

/// Writes tags without widget state, and owns resources until every writer ends.
class MetadataPersistenceService {
  final MetadataCoverResources covers;
  final Future<Map<String, dynamic>> Function(String, Map<String, String>) edit;
  final Future<Map<String, dynamic>> Function(String) read;
  final MetadataEmbed embed;
  final Future<bool> Function(String, String) writeBack;
  final NetworkFileEditor? networkEditor;

  const MetadataPersistenceService({
    required this.covers,
    this.edit = PlatformBridge.editFileMetadata,
    this.read = PlatformBridge.readFileMetadata,
    this.embed = _embed,
    this.writeBack = PlatformBridge.writeTempToSaf,
    this.networkEditor,
  });

  Future<MetadataSaveResult> save(MetadataSaveRequest request) async {
    final releaseLease = covers.retain();
    try {
      if (request.filePath.startsWith('network://')) {
        return await (networkEditor ?? NetworkFileEditor.instance).edit(
          request.filePath,
          (path) => _saveLocal(
            MetadataSaveRequest(
              filePath: path,
              metadata: request.metadata,
              artistTagMode: request.artistTagMode,
              selectedCoverPath: request.selectedCoverPath,
              currentCoverPath: request.currentCoverPath,
              coverMaxDimension: request.coverMaxDimension,
              preserveUnspecifiedTags: request.preserveUnspecifiedTags,
              replaceAllTags: request.replaceAllTags,
            ),
          ),
          succeeded: (result) => result.failure == null,
        );
      }
      final saved = await _saveLocal(request);
      if (saved.failure == null &&
          (request.replaceAllTags || request.metadata.containsKey('lyrics'))) {
        await SourceMetadataEvents.instance.publishWithTags(
          request.filePath,
          replacement: request.replaceAllTags
              ? {
                  ...request.metadata,
                  'cover_path': request.selectedCoverPath ?? '',
                }
              : null,
        );
      }
      return saved;
    } catch (error) {
      return MetadataSaveResult.failed(MetadataSaveFailure.unexpected, error);
    } finally {
      await releaseLease();
    }
  }

  Future<MetadataSaveResult> _saveLocal(MetadataSaveRequest request) async {
    String? resizedCoverDir;
    String? extractedCoverDir;
    String? stagedPath;
    try {
      var coverPath = request.selectedCoverPath;
      if (request.coverMaxDimension case final dimension?) {
        final source = coverPath ?? request.currentCoverPath;
        if (source == null || source.trim().isEmpty) {
          return const MetadataSaveResult.failed(MetadataSaveFailure.noCover);
        }
        try {
          final resized = await covers.resize(source, dimension);
          resizedCoverDir = resized.tempDir;
          coverPath = resized.path;
        } catch (error) {
          return MetadataSaveResult.failed(MetadataSaveFailure.resize, error);
        }
      }

      final metadata = {
        ...request.metadata,
        if (request.replaceAllTags) 'replace_all_tags': '1',
        'artist_tag_mode': request.artistTagMode,
        'cover_path': coverPath ?? '',
      };
      final result = await edit(request.filePath, metadata);
      stagedPath = result['temp_path'] as String?;
      if (result['error'] case final error?) {
        final code = result['error_code']?.toString() ?? '';
        return MetadataSaveResult.failed(
          MetadataSaveFailure.backend,
          code.isNotEmpty ? '$code: $error' : error,
        );
      }
      if (result['success'] == false) {
        return const MetadataSaveResult.failed(MetadataSaveFailure.backend);
      }
      if (result['method'] != 'ffmpeg') {
        if (request.replaceAllTags && result['success'] != true) {
          return const MetadataSaveResult.failed(MetadataSaveFailure.backend);
        }
        return const MetadataSaveResult.saved();
      }

      // Editing a temporary file alone never updates a phone document.
      final safUri = result['saf_uri'] as String?;
      final document = request.filePath.startsWith('content://');
      if (document || stagedPath != null || safUri != null) {
        if (stagedPath == null ||
            stagedPath.isEmpty ||
            stagedPath == request.filePath ||
            safUri == null ||
            !safUri.startsWith('content://') ||
            (document && safUri != request.filePath)) {
          return const MetadataSaveResult.failed(MetadataSaveFailure.storage);
        }
      }
      final target = stagedPath ?? request.filePath;
      final tags = _fallbackTags(
        metadata,
        preserveUnspecified: request.preserveUnspecifiedTags,
      );
      var existingCover = coverPath;
      if (!request.replaceAllTags) {
        try {
          final existing = await read(target);
          for (final key in const [
            'REPLAYGAIN_TRACK_GAIN',
            'REPLAYGAIN_TRACK_PEAK',
            'REPLAYGAIN_ALBUM_GAIN',
            'REPLAYGAIN_ALBUM_PEAK',
          ]) {
            final value = existing[key.toLowerCase()]?.toString() ?? '';
            if (value.isNotEmpty) tags[key] = value;
          }
        } catch (_) {
          // Computed ReplayGain tags are preserved when the reader is available.
        }
        existingCover ??= request.currentCoverPath;
        if (existingCover == null || existingCover.isEmpty) {
          final extracted = await covers.extract(target);
          existingCover = extracted?.path;
          extractedCoverDir = extracted?.tempDir;
        }
      }
      final codec = _codec(target) ?? _codec(request.filePath);
      final artistMode =
          codec == MetadataSaveCodec.opus || codec == MetadataSaveCodec.flac
          ? request.artistTagMode
          : artistTagModeJoined;
      final output = codec == null
          ? null
          : identical(embed, _embed)
          ? await _embedWithPreserve(
              codec,
              target,
              existingCover,
              tags,
              artistMode,
              preserveMetadata: request.preserveUnspecifiedTags,
            )
          : await embed(codec, target, existingCover, tags, artistMode);
      if (output == null) {
        return const MetadataSaveResult.failed(MetadataSaveFailure.ffmpeg);
      }
      if (safUri != null && !await writeBack(output, safUri)) {
        return const MetadataSaveResult.failed(MetadataSaveFailure.storage);
      }
      // Notify Android MediaStore so external apps & system indexers
      // immediately reflect the rewritten tags and album art on disk.
      final localPath = (result['local_path'] as String?) ?? request.filePath;
      if (!localPath.startsWith('content://')) {
        await PlatformBridge.scanMediaFile(localPath);
      }
      return const MetadataSaveResult.saved();
    } catch (error) {
      return MetadataSaveResult.failed(MetadataSaveFailure.unexpected, error);
    } finally {
      // Android also deletes on writeback; failed FFmpeg never reaches it.
      if (stagedPath != null && stagedPath != request.filePath) {
        try {
          await File(stagedPath).delete();
        } catch (_) {}
      }
      await covers.release(extractedCoverDir);
      await covers.release(resizedCoverDir);
    }
  }

  static MetadataSaveCodec? _codec(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.mp3')) return MetadataSaveCodec.mp3;
    if (lower.endsWith('.m4a') || lower.endsWith('.aac')) {
      return MetadataSaveCodec.m4a;
    }
    if (lower.endsWith('.opus') || lower.endsWith('.ogg')) {
      return MetadataSaveCodec.opus;
    }
    if (lower.endsWith('.flac')) return MetadataSaveCodec.flac;
    return null;
  }

  static Map<String, String> _fallbackTags(
    Map<String, String> metadata, {
    required bool preserveUnspecified,
  }) {
    String index(String key) {
      final number = metadata['${key}_number'] ?? '';
      final total = metadata['${key}_total'] ?? '';
      if (number.isEmpty || number == '0') return '';
      return total.isEmpty || total == '0' ? number : '$number/$total';
    }

    // Full editor saves clear empty fields; partial saves keep unspecified tags.
    return {
      for (final entry in const {
        'TITLE': 'title',
        'ARTIST': 'artist',
        'ALBUM': 'album',
        'ALBUMARTIST': 'album_artist',
        'DATE': 'date',
        'GENRE': 'genre',
        'ISRC': 'isrc',
        'LYRICS': 'lyrics',
        'UNSYNCEDLYRICS': 'lyrics',
        'ORGANIZATION': 'label',
        'COPYRIGHT': 'copyright',
        'COMPOSER': 'composer',
        'COMMENT': 'comment',
        'ITUNESADVISORY': 'explicit',
        'RELEASETYPE': 'album_type',
        'BARCODE': 'upc',
        'COMPILATION': 'compilation',
      }.entries)
        if (!preserveUnspecified || metadata.containsKey(entry.value))
          entry.key: metadata[entry.value] ?? '',
      if (!preserveUnspecified || metadata.containsKey('track_number'))
        'TRACKNUMBER': index('track'),
      if (!preserveUnspecified || metadata.containsKey('disc_number'))
        'DISCNUMBER': index('disc'),
    };
  }

  static Future<String?> _embed(
    MetadataSaveCodec codec,
    String path,
    String? coverPath,
    Map<String, String> metadata,
    String artistTagMode,
  ) => _embedWithPreserve(
    codec,
    path,
    coverPath,
    metadata,
    artistTagMode,
    preserveMetadata: true,
  );

  static Future<String?> _embedWithPreserve(
    MetadataSaveCodec codec,
    String path,
    String? coverPath,
    Map<String, String> metadata,
    String artistTagMode, {
    required bool preserveMetadata,
  }) => switch (codec) {
    MetadataSaveCodec.mp3 => FFmpegMetadata.embedMetadataToMp3(
      mp3Path: path,
      coverPath: coverPath,
      metadata: metadata,
      preserveMetadata: preserveMetadata,
    ),
    MetadataSaveCodec.m4a => FFmpegMetadata.embedMetadataToM4a(
      m4aPath: path,
      coverPath: coverPath,
      metadata: metadata,
      preserveMetadata: preserveMetadata,
    ),
    MetadataSaveCodec.opus => FFmpegMetadata.embedMetadataToOpus(
      opusPath: path,
      coverPath: coverPath,
      metadata: metadata,
      artistTagMode: artistTagMode,
      preserveMetadata: preserveMetadata,
    ),
    MetadataSaveCodec.flac => FFmpegMetadata.embedMetadata(
      flacPath: path,
      coverPath: coverPath,
      metadata: metadata,
      artistTagMode: artistTagMode,
      preserveMetadata: preserveMetadata,
    ),
  };
}
