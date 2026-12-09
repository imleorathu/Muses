import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/models/track.dart';
import 'package:muses/providers/library_collections_provider.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/utils/desktop_platform.dart';
import 'package:muses/widgets/album_detail_header.dart';
import 'package:muses/widgets/expressive_button_group.dart';

/// Love all, download all and add to playlist buttons of a track collection
/// header, laid out for desktop, Muses or Material. All three are disabled
/// while [tracks] is empty.
class CollectionHeaderActions extends StatelessWidget {
  const CollectionHeaderActions({
    super.key,
    required this.tracks,
    required this.onLoveAll,
    required this.downloadIcon,
    required this.onDownloadAll,
    required this.addToPlaylistIcon,
    required this.onAddToPlaylist,
    this.tonalDownload = false,
  });

  final List<Track> tracks;
  final VoidCallback onLoveAll;

  /// The Material download glyph; Muses uses its filled arrow.
  final IconData downloadIcon;
  final VoidCallback onDownloadAll;
  final bool tonalDownload;
  final IconData addToPlaylistIcon;
  final VoidCallback onAddToPlaylist;

  @override
  Widget build(BuildContext context) {
    final enabled = tracks.isNotEmpty;
    final muses = context.isMuses;
    final love = Consumer(
      builder: (context, ref, _) {
        ref.watch(libraryCollectionsProvider.select((state) => state.loved));
        final collectionsState = ref.read(libraryCollectionsProvider);
        final allLoved =
            enabled && tracks.every((t) => collectionsState.isLoved(t));
        return HeaderCircleButton(
          icon: allLoved ? Icons.favorite : Icons.favorite_border,
          selected: allLoved,
          tonal: true,
          iconColor: allLoved ? Theme.of(context).colorScheme.error : null,
          tooltip: allLoved
              ? context.l10n.trackOptionRemoveFromLoved
              : context.l10n.tooltipLoveAll,
          onPressed: enabled ? onLoveAll : null,
        );
      },
    );
    final download = HeaderFilledButton(
      icon: muses ? CupertinoIcons.arrow_down_circle_fill : downloadIcon,
      tonal: tonalDownload,
      label: muses
          ? context.l10n.dialogDownload
          : context.l10n.downloadAllCount(tracks.length),
      onPressed: enabled ? onDownloadAll : null,
    );
    final addToPlaylist = HeaderCircleButton(
      icon: addToPlaylistIcon,
      tonal: true,
      tooltip: context.l10n.tooltipAddToPlaylist,
      onPressed: enabled ? onAddToPlaylist : null,
    );
    if (isDesktopPlatform) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: muses ? 12 : 10,
        children: [love, download, addToPlaylist],
      );
    }
    if (muses) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          love,
          const SizedBox(width: 16),
          Flexible(child: SizedBox(width: 172, child: download)),
          const SizedBox(width: 16),
          addToPlaylist,
        ],
      );
    }
    return ExpressiveButtonGroup(
      flexible: const {1},
      children: [love, download, addToPlaylist],
    );
  }
}
