import 'package:audio_service/audio_service.dart';
import 'package:muses/services/media_kind.dart';

/// Presentation only; every transport action still uses the audio handler.
class PlaybackNotification {
  static const favoriteAction = 'muses.favorite';
  static const shuffleAction = 'muses.shuffle';

  final bool muses;
  final String? mediaId;
  final String? source;
  final bool loved;
  final String favoriteLabel;
  final String unfavoriteLabel;
  final String shuffleOnLabel;
  final String shuffleOffLabel;

  const PlaybackNotification({
    this.muses = false,
    this.mediaId,
    this.source,
    this.loved = false,
    this.favoriteLabel = 'Favorite',
    this.unfavoriteLabel = 'Remove from favorites',
    this.shuffleOnLabel = 'Shuffle on',
    this.shuffleOffLabel = 'Shuffle off',
  });

  String get favoriteActionLabel => loved ? unfavoriteLabel : favoriteLabel;

  PlaybackNotification withFavorite(MediaItem item, bool loved) =>
      PlaybackNotification(
        muses: muses,
        mediaId: item.id,
        source: item.extras?['source']?.toString(),
        loved: loved,
        favoriteLabel: favoriteLabel,
        unfavoriteLabel: unfavoriteLabel,
        shuffleOnLabel: shuffleOnLabel,
        shuffleOffLabel: shuffleOffLabel,
      );

  /// The controls the compact notification shows, as indices into
  /// [controls] for the same [item].
  List<int> compactIndices(MediaItem? item) =>
      mediaKindOf(item).isSong ? const [1, 2, 3] : const [0, 1, 2];

  /// A song's controls: favorite, previous, play or pause, next, shuffle.
  /// An episode or audiobook file skips by seconds around play or pause,
  /// then next; a station has previous, play or pause and next.
  List<MediaControl> controls({
    required bool playing,
    required MediaItem? item,
    bool shuffle = false,
  }) {
    final current = item?.id == mediaId && item?.extras?['source'] == source;
    final playPause = playing ? MediaControl.pause : MediaControl.play;
    final kind = mediaKindOf(item);
    if (!kind.isSong) {
      return [
        if (kind.isSpoken) MediaControl.rewind else _previous,
        _playPause(playing),
        if (kind.isSpoken) MediaControl.fastForward,
        _next,
      ];
    }
    return [
      MediaControl.custom(
        name: favoriteAction,
        androidIcon: current && loved
            ? 'drawable/ic_notification_star_filled'
            : 'drawable/ic_notification_star',
        label: current && loved ? unfavoriteLabel : favoriteLabel,
      ),
      muses
          ? MediaControl.skipToPrevious.copyWith(
              androidIcon: 'drawable/ic_widget_previous',
            )
          : MediaControl.skipToPrevious,
      muses
          ? playPause.copyWith(
              androidIcon: playing
                  ? 'drawable/ic_widget_pause'
                  : 'drawable/ic_widget_play',
            )
          : playPause,
      muses
          ? MediaControl.skipToNext.copyWith(
              androidIcon: 'drawable/ic_widget_next',
            )
          : MediaControl.skipToNext,
      MediaControl.custom(
        name: shuffleAction,
        androidIcon: shuffle
            ? 'drawable/ic_notification_shuffle_on'
            : 'drawable/ic_notification_shuffle',
        label: shuffle ? shuffleOnLabel : shuffleOffLabel,
      ),
    ];
  }

  MediaControl get _previous => muses
      ? MediaControl.skipToPrevious.copyWith(
          androidIcon: 'drawable/ic_widget_previous',
        )
      : MediaControl.skipToPrevious;

  MediaControl get _next => muses
      ? MediaControl.skipToNext.copyWith(androidIcon: 'drawable/ic_widget_next')
      : MediaControl.skipToNext;

  MediaControl _playPause(bool playing) {
    final control = playing ? MediaControl.pause : MediaControl.play;
    if (!muses) return control;
    return control.copyWith(
      androidIcon: playing
          ? 'drawable/ic_widget_pause'
          : 'drawable/ic_widget_play',
    );
  }
}
