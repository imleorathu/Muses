import 'package:muses/utils/logger.dart';
import 'package:muses/services/library_database.dart';

/// Confirmed tag changes, shared by playback and already-open details.
/// A failed reader must not turn a successful file edit into a failed job.
class SourceMetadataEvents {
  static final instance = SourceMetadataEvents();
  final _listeners =
      <Object, Future<void> Function(String, Map<String, String>?)>{};

  void Function() subscribe(Future<void> Function(String) listener) =>
      subscribeWithTags((source, _) => listener(source));

  /// A full replacement carries the exact committed tags, including omissions
  /// that a file probe cannot distinguish from unchanged fields.
  void Function() subscribeWithTags(
    Future<void> Function(String, Map<String, String>?) listener,
  ) {
    final token = Object();
    _listeners[token] = listener;
    return () => _listeners.remove(token);
  }

  Future<void> publish(String source) => publishWithTags(source);

  Future<void> publishWithTags(
    String source, {
    Map<String, String>? replacement,
  }) async {
    try {
      await LibraryDatabase.instance.invalidateLyricsSearch(source);
    } catch (error) {
      AppLogger('SourceMetadata').w('Could not refresh lyrics search: $error');
    }
    for (final entry in Map.of(_listeners).entries) {
      if (!_listeners.containsKey(entry.key)) continue;
      try {
        await entry.value(source, replacement);
      } catch (error) {
        AppLogger('SourceMetadata').w('Could not refresh changed tags: $error');
      }
    }
  }
}
