import 'package:flutter/foundation.dart';
import 'package:muses/features/podcasts/data/imports/podcasty_models.dart';
import 'package:muses/services/sqlite_helpers.dart' as sqlite;
import 'package:sqflite/sqflite.dart';

/// Local SQLite database (`imported_podcasts.db`) for downloaded podcasts & captions
/// imported via the integrated Podcasty engine.
class ImportedPodcastDatabase {
  ImportedPodcastDatabase._() : _given = null;

  @visibleForTesting
  ImportedPodcastDatabase.withDatabase(Database db) : _given = db;

  static final instance = ImportedPodcastDatabase._();
  static const _version = 5;

  final Database? _given;
  final _database = sqlite.SingleFlightInitializer<Database>();

  Future<Database> _open() async =>
      _given ??
      await _database.getOrCreate(
        () => sqlite.openAppDatabase(
          'imported_podcasts.db',
          version: _version,
          onCreate: _create,
          onUpgrade: _upgrade,
        ),
      );

  static Future<void> _create(Database db, int version) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS imported_podcasts (
        episode_id TEXT PRIMARY KEY,
        podcast_id TEXT NOT NULL,
        title TEXT NOT NULL,
        channel_name TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        source_url TEXT NOT NULL,
        source_type TEXT NOT NULL DEFAULT 'youtube',
        media_type TEXT NOT NULL DEFAULT 'podcast',
        video_id TEXT,
        transcript_url TEXT,
        local_audio_path TEXT NOT NULL,
        artwork_path TEXT,
        duration_ms INTEGER NOT NULL DEFAULT 0,
        published_at_ms INTEGER NOT NULL DEFAULT 0,
        imported_at_ms INTEGER NOT NULL DEFAULT 0,
        audio_language TEXT,
        caption_language TEXT,
        caption_path TEXT,
        caption_format TEXT,
        source_audio_codec TEXT,
        final_mp3_bitrate INTEGER,
        audio_download_duration_ms INTEGER,
        caption_extraction_duration_ms INTEGER,
        original_audio_language TEXT,
        audio_track_id TEXT,
        audio_format_id TEXT,
        audio_track_kind TEXT,
        is_original_audio INTEGER,
        audio_selection_reason TEXT,
        source_audio_bitrate_kbps INTEGER,
        final_audio_codec TEXT,
        caption_cue_count INTEGER NOT NULL DEFAULT 0,
        caption_adjustment_us INTEGER NOT NULL DEFAULT 0,
        position_ms INTEGER NOT NULL DEFAULT 0,
        completed INTEGER NOT NULL DEFAULT 0,
        is_favourite INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_imported_podcasts_imported_at '
      'ON imported_podcasts(imported_at_ms DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_imported_podcasts_source_url '
      'ON imported_podcasts(source_url)',
    );
  }

  static Future<void> _upgrade(Database db, int oldVersion, int _) async {
    if (oldVersion < 5) {
      // Which source audio track was downloaded, so the original audio can
      // be verified after the import.
      for (final column in const [
        'original_audio_language TEXT',
        'audio_track_id TEXT',
        'audio_format_id TEXT',
        'audio_track_kind TEXT',
        'is_original_audio INTEGER',
        'audio_selection_reason TEXT',
        'source_audio_bitrate_kbps INTEGER',
        'final_audio_codec TEXT',
      ]) {
        await db.execute('ALTER TABLE imported_podcasts ADD COLUMN $column');
      }
    }
    if (oldVersion < 4) {
      await db.execute(
        'ALTER TABLE imported_podcasts ADD COLUMN caption_adjustment_us INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (oldVersion < 3) {
      await db.execute(
        'ALTER TABLE imported_podcasts ADD COLUMN source_audio_codec TEXT',
      );
      await db.execute(
        'ALTER TABLE imported_podcasts ADD COLUMN final_mp3_bitrate INTEGER',
      );
      await db.execute(
        'ALTER TABLE imported_podcasts ADD COLUMN audio_download_duration_ms INTEGER',
      );
      await db.execute(
        'ALTER TABLE imported_podcasts ADD COLUMN caption_extraction_duration_ms INTEGER',
      );
    }
    if (oldVersion < 2) {
      await db.execute(
        "ALTER TABLE imported_podcasts ADD COLUMN media_type TEXT NOT NULL DEFAULT 'podcast'",
      );
    }
  }

  Future<List<ImportedPodcastEpisode>> getAll() async {
    final db = await _open();
    final rows = await db.query(
      'imported_podcasts',
      orderBy: 'imported_at_ms DESC',
    );
    return [for (final row in rows) ImportedPodcastEpisode.fromRow(row)];
  }

  Future<ImportedPodcastEpisode?> findBySourceOrId({
    String? episodeId,
    String? sourceUrl,
    String? videoId,
  }) async {
    final db = await _open();
    if (episodeId != null && episodeId.isNotEmpty) {
      final rows = await db.query(
        'imported_podcasts',
        where: 'episode_id = ?',
        whereArgs: [episodeId],
        limit: 1,
      );
      if (rows.isNotEmpty) return ImportedPodcastEpisode.fromRow(rows.first);
    }
    if (videoId != null && videoId.isNotEmpty) {
      final rows = await db.query(
        'imported_podcasts',
        where: 'video_id = ?',
        whereArgs: [videoId],
        limit: 1,
      );
      if (rows.isNotEmpty) return ImportedPodcastEpisode.fromRow(rows.first);
    }
    if (sourceUrl != null && sourceUrl.isNotEmpty) {
      final rows = await db.query(
        'imported_podcasts',
        where: 'source_url = ?',
        whereArgs: [sourceUrl],
        limit: 1,
      );
      if (rows.isNotEmpty) return ImportedPodcastEpisode.fromRow(rows.first);
    }
    return null;
  }

  Future<void> upsert(ImportedPodcastEpisode episode) async {
    final db = await _open();
    await db.insert(
      'imported_podcasts',
      episode.toRow(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updatePlaybackProgress(
    String episodeId, {
    required int positionMs,
    required bool completed,
  }) async {
    final db = await _open();
    await db.update(
      'imported_podcasts',
      {'position_ms': positionMs, 'completed': completed ? 1 : 0},
      where: 'episode_id = ?',
      whereArgs: [episodeId],
    );
  }

  Future<void> setFavourite(String episodeId, bool favourite) async {
    final db = await _open();
    await db.update(
      'imported_podcasts',
      {'is_favourite': favourite ? 1 : 0},
      where: 'episode_id = ?',
      whereArgs: [episodeId],
    );
  }

  Future<void> updateCaptions(
    String episodeId, {
    required String captionPath,
    required String captionLanguage,
    required String captionFormat,
    required int captionCueCount,
  }) async {
    final db = await _open();
    await db.update(
      'imported_podcasts',
      {
        'caption_path': captionPath,
        'caption_language': captionLanguage,
        'caption_format': captionFormat,
        'caption_cue_count': captionCueCount,
      },
      where: 'episode_id = ?',
      whereArgs: [episodeId],
    );
  }

  Future<void> setArtwork(String episodeId, String path) async {
    await (await _open()).update(
      'imported_podcasts',
      {'artwork_path': path},
      where: 'episode_id = ?',
      whereArgs: [episodeId],
    );
  }

  Future<void> setCaptionAdjustment(String episodeId, int microseconds) async {
    RangeError.checkValueInInterval(
      microseconds,
      -30000000,
      30000000,
      'microseconds',
    );
    await (await _open()).update(
      'imported_podcasts',
      {'caption_adjustment_us': microseconds},
      where: 'episode_id = ?',
      whereArgs: [episodeId],
    );
  }

  Future<void> delete(String episodeId) async {
    final db = await _open();
    await db.delete(
      'imported_podcasts',
      where: 'episode_id = ?',
      whereArgs: [episodeId],
    );
  }
}
