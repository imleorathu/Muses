import 'dart:math';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:muses/controllers/clickable_metadata.dart';
import 'package:muses/controllers/local_track_batch_actions.dart';
import 'package:muses/controllers/selection_mode_mixin.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/models/home_pin.dart';
import 'package:muses/models/library_database_models.dart';
import 'package:muses/models/unified_library_item.dart';
import 'package:muses/providers/library_directory_provider.dart';
import 'package:muses/providers/local_library_provider.dart';
import 'package:muses/providers/music_player_provider.dart';
import 'package:muses/providers/playback_provider.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/screens/library_directory_screen.dart';
import 'package:muses/screens/settings/library_settings_page.dart';
import 'package:muses/screens/track_metadata_screen.dart';
import 'package:muses/theme/page_transitions.dart';
import 'package:muses/widgets/folder_search_sheet.dart';
import 'package:muses/services/batch_track_actions.dart';
import 'package:muses/services/library_directory_index.dart';
import 'package:muses/services/local_track_redownload_service.dart';
import 'package:muses/services/playable_media.dart';
import 'package:muses/theme/app_tokens.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/utils/adaptive_layout.dart';
import 'package:muses/utils/file_access.dart';
import 'package:muses/utils/nav_bar_inset.dart';
import 'package:muses/widgets/album_detail_header.dart';
import 'package:muses/widgets/animation_utils.dart';
import 'package:muses/widgets/app_icon.dart';
import 'package:muses/widgets/app_icon_button.dart';
import 'package:muses/widgets/app_loading_indicator.dart';
import 'package:muses/widgets/app_refresh_indicator.dart';
import 'package:muses/widgets/app_sliver_header.dart';
import 'package:muses/widgets/app_snack_bar.dart';
import 'package:muses/widgets/cached_cover_image.dart';
import 'package:muses/widgets/track_artwork_thumbnail.dart';
import 'package:muses/widgets/desktop/context_menu.dart';
import 'package:muses/widgets/desktop/desktop_selection.dart';
import 'package:muses/widgets/desktop/library_track_menu.dart';
import 'package:muses/widgets/desktop/track_table.dart';
import 'package:muses/widgets/error_card.dart';
import 'package:muses/widgets/expressive_button.dart';
import 'package:muses/widgets/home_pin_action.dart';
import 'package:muses/widgets/library_selection_playback_actions.dart';
import 'package:muses/widgets/network_offline_actions.dart';
import 'package:muses/widgets/library_track_selection_bar.dart';
import 'package:muses/widgets/local_library_artwork_builder.dart';
import 'package:muses/widgets/playlist_picker_sheet.dart';
import 'package:muses/widgets/queue_swipe.dart';
import 'package:muses/widgets/selection_bottom_bar.dart';
import 'package:muses/widgets/song_row_tap.dart';
import 'package:muses/widgets/track_card.dart';

/// One Library folder: its path and counts, Play and Shuffle over every
/// song under it, the folders inside it, then its own songs. Without
/// [folderKey] it shows the folder the Folders index opens on.
///
/// Songs keep the Library's actions: long-press selection with the Library
/// selection bar on phones, the song table with click selection and the
/// right-click menu on desktop. Desktop also opens a folder under the album
/// pages' header and shows the folders inside it as a grid of covers;
/// Muses on a computer lists them as compact rows under a header without
/// artwork.
class LibraryDirectoryView extends ConsumerStatefulWidget {
  const LibraryDirectoryView({
    super.key,
    this.folderKey,
    this.showHeader = true,
  });

  final String? folderKey;

  /// False inside the Material Library pager, which has its own header.
  final bool showHeader;

  @override
  ConsumerState<LibraryDirectoryView> createState() =>
      _LibraryDirectoryViewState();
}

class _LibraryDirectoryViewState extends ConsumerState<LibraryDirectoryView>
    with SelectionModeMixin<LibraryDirectoryView> {
  final SelectionOverlayController _selectionOverlay =
      SelectionOverlayController();

  /// Hidden while a sheet or dialog opened from the bar is on screen.
  bool _suppressSelectionBar = false;

  /// The folder's own songs as last built, for the selection and the bar.
  List<UnifiedLibraryItem> _items = const [];

  /// The ids and the desktop table rows of the last song list, kept while
  /// the list (and for the rows the quality label mode) stays the same, so
  /// a click does not walk every song again.
  (List<UnifiedLibraryItem>, Set<String>)? _itemIds;

  bool _starting = false;

  @override
  void dispose() {
    _selectionOverlay.dispose();
    super.dispose();
  }

  List<UnifiedLibraryItem> get _selectedItems => [
    for (final item in _items)
      if (selectedIds.contains(item.id)) item,
  ];

  void _finishSelectionAction() {
    if (!mounted) return;
    _suppressSelectionBar = false;
    exitSelectionMode();
    ref.invalidate(libraryDirectoryIndexProvider);
  }

  void _hideSelectionBar() {
    _suppressSelectionBar = true;
    _selectionOverlay.hide();
  }

  Future<void> _restoreSelectionBar({Duration delay = Duration.zero}) async {
    // Wait out the sheet or dialog exit so the bar does not cover it.
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    _suppressSelectionBar = false;
    if (mounted) setState(() {});
  }

  void _syncSelectionBar() {
    if (!mounted) return;
    if (!showsSelectionBar || _suppressSelectionBar) {
      _selectionOverlay.hide();
      return;
    }
    _selectionOverlay.show(context, _buildSelectionBar);
  }

  Widget _buildSelectionBar(BuildContext _) {
    final items = _selectedItems;
    final allSelected = _items.isNotEmpty && items.length == _items.length;
    final flacEligible = items.every((item) => item.localItem != null)
        ? items
              .map((item) => item.localItem!)
              .where(LocalTrackRedownloadService.isFlacUpgradeEligible)
              .toList(growable: false)
        : const <LocalLibraryItem>[];
    return LibraryTrackSelectionBar(
      playbackActions: LibrarySelectionPlaybackActions(
        items: items,
        onClose: exitSelectionMode,
      ),
      selectedCount: items.length,
      allSelected: allSelected,
      onClose: exitSelectionMode,
      onToggleSelectAll: allSelected
          ? exitSelectionMode
          : () => selectAll(_items.map((item) => item.id)),
      bottomPadding: MediaQuery.paddingOf(context).bottom,
      flacEligibleCount: flacEligible.length,
      onQueueFlac: () => queueLocalTracksAsFlac(
        context,
        ref,
        flacEligible,
        isActive: () => mounted,
        onComplete: exitSelectionMode,
      ),
      onReEnrich: () => _reEnrich(items),
      onConvert: () => showBatchConvertSheet(
        context,
        ref,
        items,
        onExitSelectionMode: _finishSelectionAction,
        onSheetOpen: _hideSelectionBar,
        onSheetClosed: (_) =>
            _restoreSelectionBar(delay: const Duration(milliseconds: 260)),
      ),
      onReplayGain: ({required remove}) => runBatchReplayGain(
        context,
        items,
        remove: remove,
        onExitSelectionMode: exitSelectionMode,
        onConfirmOpen: _hideSelectionBar,
        onConfirmClosed: (confirmed) => _restoreSelectionBar(
          delay: confirmed ? Duration.zero : const Duration(milliseconds: 220),
        ),
      ),
      onDelete: () => _delete(items),
    );
  }

  Future<void> _reEnrich(List<UnifiedLibraryItem> items) =>
      reEnrichLibraryTracks(
        context,
        ref,
        items,
        isActive: () => mounted,
        onSelectionHide: () async => _hideSelectionBar(),
        onSelectionRestore: _restoreSelectionBar,
        onComplete: _finishSelectionAction,
      );

  Future<void> _delete(List<UnifiedLibraryItem> items) => deleteLibraryTracks(
    context,
    ref,
    items,
    isActive: () => mounted,
    onComplete: _finishSelectionAction,
  );

  PlaybackRowKey _playbackKey(UnifiedLibraryItem item) => (
    id: item.historyItem?.id ?? item.localItem?.id ?? item.id,
    path: item.filePath,
  );

  PlayableMedia _media(UnifiedLibraryItem item) => item.localItem != null
      ? playableFromLocal(item.localItem!)
      : playableFromHistory(item.historyItem!);

  /// Plays [items] from [start], or from the top, or shuffled. Another app
  /// would play a CUE track's whole audio file, so the external player
  /// leaves CUE tracks out until they are split.
  Future<void> _play(
    List<UnifiedLibraryItem> items, {
    UnifiedLibraryItem? start,
    bool shuffle = false,
  }) async {
    final external = ref.read(settingsProvider).playerMode != 'internal';
    bool refused(UnifiedLibraryItem item) =>
        external && isCueVirtualPath(item.filePath);
    if (start != null && refused(start)) {
      showAppSnackBar(
        context,
        content: Text(
          context.l10n.trackCueSplitFirst(context.l10n.cueSplitButton),
        ),
      );
      return;
    }
    final playable = items
        .where((item) => item.filePath.trim().isNotEmpty && !refused(item))
        .toList(growable: false);
    if (playable.isEmpty) {
      // A folder of CUE tracks alone would start nothing without a word.
      if (items.any(refused)) {
        showAppSnackBar(
          context,
          content: Text(
            context.l10n.trackCueSplitFirst(context.l10n.cueSplitButton),
          ),
        );
      }
      return;
    }
    final index = start != null
        ? max(0, playable.indexWhere((item) => item.id == start.id))
        : shuffle
        ? Random().nextInt(playable.length)
        : 0;
    try {
      if (start == null) {
        await ref.read(musicPlayerControllerProvider).setShuffle(shuffle);
      }
      await ref
          .read(playbackProvider.notifier)
          .playMediaQueue(
            playable.map(_media),
            startIndex: index,
            externalPath: playable[index].filePath,
          );
    } catch (error) {
      if (mounted) showCannotOpenFileSnackBar(context, error);
    }
  }

  /// Plays every song under [folder]: its own songs, then each folder below.
  Future<void> _playFolder(
    LibraryDirectory folder, {
    bool shuffle = false,
  }) async {
    if (_starting) return;
    _starting = true;
    try {
      final items = await ref.read(libraryDirectoryItemsLoaderProvider)(
        folder.allTracks,
      );
      if (mounted) await _play(items, shuffle: shuffle);
    } catch (error) {
      if (mounted) showCannotOpenFileSnackBar(context, error);
    } finally {
      _starting = false;
    }
  }

  /// Adds every song under [folder] to the playback queue.
  Future<void> _addFolderToQueue(LibraryDirectory folder) async {
    try {
      final items = await ref.read(libraryDirectoryItemsLoaderProvider)(
        folder.allTracks,
      );
      if (!mounted || items.isEmpty) return;
      final media = items
          .where((item) => item.filePath.trim().isNotEmpty)
          .map(_media)
          .toList(growable: false);
      if (media.isEmpty) return;
      await ref.read(musicPlayerControllerProvider).enqueueMedia(media);
      if (!mounted) return;
      showAppSnackBar(
        context,
        content: Text(context.l10n.queueTrackCount(media.length)),
      );
    } catch (error) {
      if (mounted) showCannotOpenFileSnackBar(context, error);
    }
  }

  void _openFolderSettings() {
    Navigator.of(
      context,
    ).push(SteadyPageRoute<void>(builder: (_) => const LibrarySettingsPage()));
  }

  Future<void> _rescanMusicFolders({bool forceFullScan = false}) async {
    final notifier = ref.read(localLibraryProvider.notifier);
    if (ref.read(localLibraryProvider).sources.isEmpty) {
      _openFolderSettings();
      return;
    }
    showAppSnackBar(
      context,
      content: Text(
        forceFullScan
            ? 'Rescanning all music folders...'
            : 'Refreshing music folders...',
      ),
    );
    await notifier.scanAllSources(forceFullScan: forceFullScan);
    if (!mounted) return;
    ref.invalidate(libraryDirectoryIndexProvider);
  }

  Future<void> _showFolderManagementMenu(
    BuildContext menuContext,
    LibraryDirectory? folder,
  ) async {
    final box = menuContext.findRenderObject() as RenderBox?;
    final position = box != null
        ? box.localToGlobal(Offset(box.size.width / 2, box.size.height))
        : const Offset(200, 80);
    final l10n = context.l10n;
    final hasTracks = folder != null && folder.trackCount > 0;
    await showContextMenu(
      context,
      position: position,
      groups: [
        if (hasTracks)
          [
            ContextMenuAction(
              icon: Icons.play_arrow_rounded,
              label: l10n.tooltipPlay,
              onSelected: () => _playFolder(folder),
            ),
            ContextMenuAction(
              icon: Icons.shuffle_rounded,
              label: l10n.actionShuffle,
              onSelected: () => _playFolder(folder, shuffle: true),
            ),
            ContextMenuAction(
              icon: Icons.queue_music_rounded,
              label: 'Add to Queue',
              onSelected: () => _addFolderToQueue(folder),
            ),
            ContextMenuAction(
              icon: Icons.playlist_add_rounded,
              label: 'Add to Playlist',
              onSelected: () => _addFolderToPlaylist(folder),
            ),
          ],
        [
          ContextMenuAction(
            icon: Icons.refresh_rounded,
            label: widget.folderKey == null
                ? 'Rescan All Music Folders'
                : 'Rescan Current Folder',
            onSelected: () => _rescanMusicFolders(forceFullScan: false),
          ),
          ContextMenuAction(
            icon: Icons.sync_rounded,
            label: 'Refresh Music Library',
            onSelected: () {
              ref.invalidate(libraryDirectoryIndexProvider);
              _rescanMusicFolders(forceFullScan: true);
            },
          ),
          ContextMenuAction(
            icon: Icons.create_new_folder_outlined,
            label: 'Manage Music Folders',
            onSelected: _openFolderSettings,
          ),
        ],
      ],
    );
  }

  Widget _buildBreadcrumbs(
    BuildContext context,
    LibraryDirectoryIndex index,
    LibraryDirectory folder,
  ) {
    final chain = index.ancestorsOf(folder.key);
    if (chain.length <= 1) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final gutter = context.tokens.gapLg;
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        itemCount: chain.length,
        separatorBuilder: (_, _) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Icon(
            Icons.chevron_right_rounded,
            size: 16,
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
          ),
        ),
        itemBuilder: (context, i) {
          final dir = chain[i];
          final isCurrent = i == chain.length - 1;
          final label = i == 0 && dir.key.isEmpty
              ? context.l10n.libraryFolders
              : dir.name;
          return InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: isCurrent
                ? null
                : () {
                    if (i == 0) {
                      Navigator.of(context).popUntil((route) => route.isFirst);
                    } else {
                      Navigator.of(context).pushReplacement(
                        SteadyPageRoute<void>(
                          builder: (_) =>
                              LibraryDirectoryScreen(folderKey: dir.key),
                        ),
                      );
                    }
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: isCurrent
                      ? colorScheme.onSurface
                      : colorScheme.primary,
                  fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Adds every song under [folder] to a playlist the user picks.
  Future<void> _addFolderToPlaylist(LibraryDirectory folder) async {
    try {
      final items = await ref.read(libraryDirectoryItemsLoaderProvider)(
        folder.allTracks,
      );
      if (!mounted || items.isEmpty) return;
      await showAddTracksToPlaylistSheet(
        Navigator.of(context, rootNavigator: true).context,
        ref,
        [for (final item in items) item.toTrack()],
      );
    } catch (error) {
      if (mounted) showCannotOpenFileSnackBar(context, error);
    }
  }

  void _openFolder(LibraryDirectory folder) {
    pushPage<void>(
      context,
      (_) => LibraryDirectoryScreen(folderKey: folder.key),
    );
  }

  Future<void> _openDetails(UnifiedLibraryItem item) async {
    final local = [for (final item in _items) ?item.localItem];
    final downloads = [for (final item in _items) ?item.historyItem];
    // The details pager steps through one kind of record.
    final localOnly = local.length == _items.length;
    final downloadsOnly = downloads.length == _items.length;
    await prepareTrackDetailsCover(
      context,
      item.filePath,
      fallback: item.localCoverPath ?? item.coverUrl,
    );
    if (!mounted) return;
    await pushPage<void>(
      context,
      (_) => TrackMetadataScreen(
        item: item.historyItem,
        localItem: item.localItem,
        localNavigationItems: localOnly ? local : null,
        historyNavigationItems: downloadsOnly ? downloads : null,
        navigationIndex: localOnly || downloadsOnly
            ? _items.indexWhere((entry) => entry.id == item.id)
            : null,
      ),
    );
  }

  Future<void> _showFolderMenu(LibraryDirectory folder, Offset position) async {
    final items = await ref.read(libraryDirectoryItemsLoaderProvider)(
      folder.allTracks,
    );
    if (!mounted) return;
    final l10n = context.l10n;
    final groups = libraryTrackMenuGroups(
      context,
      ref,
      items: items,
      onPlay: () => _play(items),
    );
    if (groups.isNotEmpty) {
      groups.first.insert(
        1,
        ContextMenuAction(
          icon: Icons.shuffle,
          label: l10n.actionShuffle,
          onSelected: () => _play(items, shuffle: true),
        ),
      );
    }
    await showContextMenu(
      context,
      position: position,
      groups: [
        [
          ContextMenuAction(
            icon: Icons.folder_open_outlined,
            label: l10n.desktopMenuOpen,
            onSelected: () => _openFolder(folder),
          ),
          homePinMenuAction(
            context,
            ref,
            HomePin.folder(
              key: folder.key,
              name: folder.name,
              path: folder.path,
              cover: folder.cover,
              coverFile: folder.coverFile,
            ),
          ),
        ],
        ...groups,
      ],
    );
  }

  Future<bool> _showSongMenu(UnifiedLibraryItem item, Offset position) {
    final items = _selectedItems;
    return showContextMenu(
      context,
      position: position,
      groups: libraryTrackMenuGroups(
        context,
        ref,
        items: items,
        onPlay: () => _play(_items, start: item),
        onOpenDetails: () => _openDetails(item),
        onDone: exitSelectionMode,
        onReEnrich: () => _reEnrich(items),
        onConvert: () => showBatchConvertSheet(
          context,
          ref,
          items,
          onExitSelectionMode: _finishSelectionAction,
        ),
        onDelete: () => _delete(items),
      ),
    );
  }

  String _summary(LibraryDirectory folder) => [
    if (folder.folders.isNotEmpty)
      context.l10n.libraryFolderCount(folder.folders.length),
    if (folder.trackCount > 0) context.l10n.queueTrackCount(folder.trackCount),
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    _showShuffle = ref.watch(playerUiEnabledProvider);
    final indexValue = ref.watch(libraryDirectoryIndexProvider);
    final index = indexValue.value;
    final key = widget.folderKey;
    final folder = index == null
        ? null
        : (key == null ? index.root : index[key]);
    final title = key == null || folder == null
        ? context.l10n.libraryFolders
        : folder.name;
    // A folder that lost its songs keeps no selectable rows.
    _items = const [];
    if (folder == null || folder.trackCount == 0) pruneSelection(const {});
    final List<Widget> body;
    if (folder != null && folder.trackCount > 0) {
      body = _buildFolder(context, folder, summary: true);
    } else if (index == null && indexValue.hasError) {
      body = [
        SliverFillRemaining(
          hasScrollBody: false,
          child: EmptyState(
            icon: Icons.error_outline,
            title: context.l10n.libraryFoldersLoadFailed,
            action: ExpressiveButton(
              text: true,
              icon: const Icon(Icons.refresh),
              onPressed: () => ref.invalidate(libraryDirectoryIndexProvider),
              child: Text(context.l10n.dialogRetry),
            ),
          ),
        ),
      ];
    } else if (index == null) {
      body = const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: AppLoadingIndicator()),
        ),
      ];
    } else {
      body = [
        SliverFillRemaining(
          hasScrollBody: false,
          child: key == null
              ? EmptyState(
                  icon: Icons.folder_outlined,
                  title: context.l10n.libraryFoldersEmptyTitle,
                  message: context.l10n.libraryFoldersEmptyMessage,
                )
              : EmptyState(
                  icon: Icons.folder_off_outlined,
                  title: context.l10n.libraryFolderMissing,
                ),
        ),
      ];
    }
    if (showsSelectionBar || _selectionOverlay.isVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncSelectionBar());
    }
    final scrollView = CustomScrollView(
      key: PageStorageKey('library-folder:${key ?? ''}'),
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (widget.showHeader)
          AppSliverHeader.page(
            title: title,
            actions: [
              if (index != null && folder != null)
                AppIconButton(
                  icon: Icon(
                    context.isMuses ? CupertinoIcons.search : Icons.search,
                  ),
                  tooltip: context.l10n.musesSearch,
                  onPressed: () => showFolderSearchSheet(
                    context: context,
                    index: index,
                    currentFolder: folder,
                    onOpenFolder: (dir) => Navigator.of(context).push(
                      SteadyPageRoute<void>(
                        builder: (_) =>
                            LibraryDirectoryScreen(folderKey: dir.key),
                      ),
                    ),
                    onPlaySong: (item) => _play([item], start: item),
                  ),
                ),
              Builder(
                builder: (menuCtx) => AppIconButton(
                  icon: Icon(
                    context.isMuses
                        ? CupertinoIcons.ellipsis_circle
                        : Icons.more_vert,
                  ),
                  tooltip: 'Folder options',
                  onPressed: () => _showFolderManagementMenu(menuCtx, folder),
                ),
              ),
            ],
          ),
        if (widget.showHeader &&
            widget.folderKey != null &&
            index != null &&
            folder != null)
          SliverToBoxAdapter(child: _buildBreadcrumbs(context, index, folder)),
        AppRefreshIndicator.sliver(),
        ...body,
        // Same reserve as the Library list, so the last rows can scroll
        // clear of the selection bar; desktop pages scroll under the
        // floating player.
        if (showsSelectionBar)
          const SliverToBoxAdapter(child: SizedBox(height: 100))
        else
          ...const [],
        const NavBarSliverSpacer(),
      ],
    );
    final items = _items;
    return PopScope(
      canPop: !isSelectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && isSelectionMode) exitSelectionMode();
      },
      child: DesktopListScope(
        onSelectAll: items.isEmpty
            ? null
            : () => selectAll(items.map((item) => item.id)),
        onClearSelection: isSelectionMode ? exitSelectionMode : null,
        onDelete: isSelectionMode ? () => _delete(_selectedItems) : null,
        onActivate: () {
          final anchor = items
              .where((item) => item.id == selectionAnchorId)
              .firstOrNull;
          if (anchor != null) _play(items, start: anchor);
        },
        child: AppRefreshIndicator(
          onRefresh: () async {
            ref.invalidate(libraryDirectoryIndexProvider);
            await ref.read(libraryDirectoryIndexProvider.future);
          },
          child: scrollView,
        ),
      ),
    );
  }

  /// Read in build: the header builds its actions in a layout callback.
  bool _showShuffle = true;

  /// Play, Shuffle and, on desktop, Add to Playlist over every song under
  /// [folder].
  Widget _playActions(LibraryDirectory folder) => AlbumPlayActions(
    playLabel: context.l10n.tooltipPlay,
    shuffleTooltip: context.l10n.actionShuffle,
    onPlay: () => _playFolder(folder),
    onShuffle: () => _playFolder(folder, shuffle: true),
    showShuffle: _showShuffle,
    onAddToPlaylist: () => _addFolderToPlaylist(folder),
    onDownload: !folder.key.startsWith('network://')
        ? null
        : () async {
            final items = await ref.read(libraryDirectoryItemsLoaderProvider)(
              folder.allTracks,
            );
            if (mounted) await saveNetworkOffline(context, ref, items);
          },
  );

  List<Widget> _buildFolder(
    BuildContext context,
    LibraryDirectory folder, {
    required bool summary,
  }) {
    final tokens = context.tokens;
    final muses = context.isMuses;
    final inset = wideListInset(context);
    // Desktop lines up with the detail header's artwork, Muses on a
    // computer with the song table's covers, as a playlist's headings do.
    final gutter = (muses ? 20.0 : tokens.gapLg) + inset;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final songsValue = folder.tracks.isEmpty
        ? null
        : ref.watch(libraryDirectoryTracksProvider(folder.key));
    final items = songsValue?.value ?? const <UnifiedLibraryItem>[];
    if (songsValue == null || songsValue.hasValue) {
      _items = items;
      slideSelectIds = [for (final item in items) item.id];
      pruneSelection(_idsOf(items));
    }
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (folder.key.isNotEmpty)
          Text(
            folder.path,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        Text(
          _summary(folder),
          style: textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    return [
      if (summary)
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              gutter,
              widget.showHeader ? 0 : tokens.gapMd,
              gutter,
              tokens.gapMd,
            ),
            // Desktop keeps the actions beside the path, as a toolbar.
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                details,
                SizedBox(height: tokens.gapMd),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: _playActions(folder),
                  ),
                ),
              ],
            ),
          ),
        ),

      if (folder.folders.isNotEmpty)
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          sliver: SliverList.builder(
            itemCount: folder.folders.length,
            itemBuilder: (context, index) => TrackCardSegment.at(
              key: ValueKey('folder:${folder.folders[index].key}'),
              index: index,
              count: folder.folders.length,
              child: _folderRow(folder, folder.folders[index]),
            ),
          ),
        ),
      if (folder.folders.isNotEmpty && folder.tracks.isNotEmpty)
        SliverToBoxAdapter(child: SizedBox(height: tokens.gapMd)),
      if (songsValue == null)
        const SliverToBoxAdapter(child: SizedBox.shrink())
      else if (!songsValue.hasValue && songsValue.hasError)
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: Column(
              children: [
                Text(
                  context.l10n.libraryFolderSongsLoadFailed,
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                SizedBox(height: tokens.gapSm),
                ExpressiveButton(
                  text: true,
                  icon: const Icon(Icons.refresh),
                  onPressed: () => ref.invalidate(
                    libraryDirectoryTracksProvider(folder.key),
                  ),
                  child: Text(context.l10n.dialogRetry),
                ),
              ],
            ),
          ),
        )
      else if (!songsValue.hasValue)
        SliverToBoxAdapter(
          child: TrackListSkeleton(
            itemCount: min(folder.tracks.length, 8),
            underHeader: false,
          ),
        )
      else
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          sliver: SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, index) => TrackCardSegment.at(
              key: ValueKey(items[index].id),
              index: index,
              count: items.length,
              child: slideSelectRow(
                items[index].id,
                _songRow(context, items, items[index]),
              ),
            ),
          ),
        ),
    ];
  }

  Widget _folderRow(LibraryDirectory parent, LibraryDirectory folder) {
    return TrackCard(
      style: collectionTrackCardStyle(context),
      leading: _FolderArtwork(folder: folder),
      leadingArtwork: folder.cover != null,
      // Top-level entries of several volumes read as their paths.
      title: parent.key.isEmpty ? folder.path : folder.name,
      subtitle: Text(
        _summary(folder),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const AppIcon.adaptive(Icons.chevron_right),
      onTap: isSelectionMode ? null : () => _openFolder(folder),
      onContextMenu: (position) => _showFolderMenu(folder, position),
    );
  }

  Widget _songRow(
    BuildContext context,
    List<UnifiedLibraryItem> items,
    UnifiedLibraryItem item,
  ) {
    return Consumer(
      builder: (context, ref, _) {
        final qualityMode = ref.watch(
          settingsProvider.select((s) => s.libraryQualityLabelMode),
        );
        final quality = item.qualityForMode(qualityMode);
        final playback = ref.watch(
          mediaItemPlaybackUiProvider(_playbackKey(item)),
        );
        final VoidCallback play = playback.isCurrent
            ? () => ref
                  .read(musicPlayerControllerProvider)
                  .togglePlayPause(playback.isPlaying)
            : () => _play(items, start: item);
        void openDetails() => _openDetails(item);
        return TrackCard(
          style: collectionTrackCardStyle(context),
          leading: LibrarySongArtwork(
            item: item,
            size: context.tokens.coverList,
          ),
          leadingArtwork: true,
          title: item.trackName,
          subtitle: Text(
            [item.artistName, ?quality].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          isCurrent: playback.isCurrent,
          isPlaying: playback.isPlaying,
          trailing: SongRowButton(
            playButton: AppIconButton(
              tooltip: playback.isPlaying
                  ? context.l10n.actionPause
                  : context.l10n.tooltipPlay,
              icon: Icon(
                playback.isPlaying
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
              ),
              onPressed: play,
            ),
            onOpenDetails: openDetails,
          ),
          isSelectionMode: isSelectionMode,
          isSelected: selectedIds.contains(item.id),
          onTap: isSelectionMode
              ? () => toggleSelection(item.id)
              : songRowTap(ref, openDetails: openDetails, play: play),
          onLongPress: () => holdToSelect(item.id),
          onContextMenu: (position) =>
              showSelectionMenu(item.id, () => _showSongMenu(item, position)),
          queueSwipe: libraryItemQueueSwipe(ref, item),
        );
      },
    );
  }

  Set<String> _idsOf(List<UnifiedLibraryItem> items) {
    final cached = _itemIds;
    if (cached != null && identical(cached.$1, items)) return cached.$2;
    final ids = {for (final item in items) item.id};
    _itemIds = (items, ids);
    return ids;
  }
}

/// The cover of the folder's first song, or a folder glyph for a folder
/// whose songs have none or that only holds folders.
class _FolderArtwork extends StatelessWidget {
  const _FolderArtwork({required this.folder});

  final LibraryDirectory folder;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final size = context.tokens.coverList;
    Widget glyph(BuildContext context) => ColoredBox(
      color: colorScheme.secondaryContainer,
      child: Center(
        child: AppIcon.adaptive(
          Icons.folder_outlined,
          size: min(size * 0.45, 72),
          color: colorScheme.onSecondaryContainer,
        ),
      ),
    );
    final cover = folder.cover;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox.square(
        dimension: size,
        child: cover == null
            ? glyph(context)
            : LocalOrNetworkCoverImage(
                url: cover,
                localCacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                    .round(),
                placeholder: glyph,
                songFile: folder.coverFile,
              ),
      ),
    );
  }
}

/// A folder of the Muses desktop file list: a 44 pt row with a 32 pt glyph
/// or cover, a 13 pt name, gray counts at the end, a hairline from the
/// name, and More dots that take the accent while the pointer is on the
/// row, as Up Next's. A click opens the folder; More or a right click
/// opens its menu.
class _DesktopFolderRow extends StatefulWidget {
  const _DesktopFolderRow({
    required this.gutter,
    required this.leading,
    required this.title,
    required this.counts,
    required this.onOpen,
    required this.onMenu,
  });

  // The song table's 32 pt covers and 10 pt gap, so names line up with
  // the song titles below.
  static const double height = 44;
  static const double cover = 32;
  static const double _coverGap = 10;

  /// The end gutter, as the Songs table's.
  static const double _endGutter = TrackTableLayout.libraryGutter;

  final double gutter;
  final Widget leading;
  final String title;
  final String counts;
  final VoidCallback onOpen;
  final ValueChanged<Offset> onMenu;

  @override
  State<_DesktopFolderRow> createState() => _DesktopFolderRowState();
}

class _DesktopFolderRowState extends State<_DesktopFolderRow> {
  final _moreKey = GlobalKey();
  bool _hovered = false;

  void _openFromMore() {
    final box = _moreKey.currentContext?.findRenderObject();
    if (box is! RenderBox) return;
    widget.onMenu(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = Theme.of(context).textTheme;
    final textStart =
        widget.gutter + _DesktopFolderRow.cover + _DesktopFolderRow._coverGap;
    return Semantics(
      button: true,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: DesktopContextMenuRegion(
          onContextMenu: widget.onMenu,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onOpen,
            child: SizedBox(
              height: _DesktopFolderRow.height,
              child: Stack(
                children: [
                  PositionedDirectional(
                    start: textStart,
                    end: _DesktopFolderRow._endGutter,
                    bottom: 0,
                    height: 1,
                    child: ColoredBox(
                      color: scheme.onSurface.withValues(alpha: 0.15),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: widget.gutter,
                      end: _DesktopFolderRow._endGutter - 8,
                    ),
                    child: Row(
                      children: [
                        SizedBox.square(
                          dimension: _DesktopFolderRow.cover,
                          child: widget.leading,
                        ),
                        const SizedBox(width: _DesktopFolderRow._coverGap),
                        Expanded(
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type.bodyMedium?.copyWith(
                              fontSize: 13,
                              height: 16 / 13,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Text(
                          widget.counts,
                          maxLines: 1,
                          style: type.bodySmall?.copyWith(
                            fontSize: 12,
                            height: 15 / 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          key: _moreKey,
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).showMenuTooltip,
                          style: IconButton.styleFrom(
                            fixedSize: const Size.square(28),
                            minimumSize: const Size.square(28),
                            padding: EdgeInsets.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            foregroundColor: _hovered
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                            overlayColor: Colors.transparent,
                          ),
                          icon: const Icon(CupertinoIcons.ellipsis, size: 17),
                          onPressed: _openFromMore,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A song's artwork: the download's cover, or the scanned file's thumbnail,
/// with its embedded artwork recovered when either cannot load.
class LibrarySongArtwork extends StatelessWidget {
  const LibrarySongArtwork({super.key, required this.item, required this.size});

  final UnifiedLibraryItem item;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    Widget placeholder(BuildContext context) => ColoredBox(
      color: colorScheme.surfaceContainerHighest,
      child: Center(
        child: AppIcon.adaptive(
          Icons.music_note,
          size: size * 0.45,
          color: colorScheme.onSurfaceVariant,
        ),
      ),
    );
    Widget image(String? cover, {String? songFile}) =>
        cover == null || cover.isEmpty
        ? placeholder(context)
        : LocalOrNetworkCoverImage(
            url: cover,
            localCacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                .round(),
            placeholder: placeholder,
            songFile: songFile,
          );
    final local = item.localItem;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size > 40 ? 8 : 4),
      child: SizedBox.square(
        dimension: size,
        child: TrackArtworkThumbnail(
          source: item.historyItem?.originFilePath ?? item.filePath,
          title: item.trackName,
          artist: item.artistName,
          album: item.albumName,
          size: size,
          child: local == null
              ? image(item.coverUrl, songFile: item.filePath)
              : LocalLibraryArtworkBuilder(
                  coverPath: local.coverPath,
                  filePath: local.filePath,
                  builder: (context, cover) => image(cover),
                ),
        ),
      ),
    );
  }
}
