import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/models/unified_library_item.dart';
import 'package:muses/providers/library_directory_provider.dart';
import 'package:muses/services/library_database.dart';
import 'package:muses/services/library_directory_index.dart';
import 'package:muses/services/library_search.dart';
import 'package:muses/theme/app_tokens.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/app_bottom_sheet.dart';
import 'package:muses/widgets/app_icon.dart';
import 'package:muses/widgets/app_loading_indicator.dart';
import 'package:muses/widgets/cached_cover_image.dart';
import 'package:muses/widgets/track_card.dart';

/// Opens a Liquid Glass indexed search sheet scoped to [currentFolder] (and its
/// nested subfolders) with a one-tap toggle to search across all indexed music
/// folders. Never touches the filesystem on keystrokes.
Future<void> showFolderSearchSheet({
  required BuildContext context,
  required LibraryDirectoryIndex index,
  required LibraryDirectory currentFolder,
  required ValueChanged<LibraryDirectory> onOpenFolder,
  required ValueChanged<UnifiedLibraryItem> onPlaySong,
}) {
  return showAppBottomSheet<void>(
    context: context,
    builder: (_) => _FolderSearchSheet(
      index: index,
      currentFolder: currentFolder,
      onOpenFolder: onOpenFolder,
      onPlaySong: onPlaySong,
    ),
  );
}

class _FolderSearchSheet extends ConsumerStatefulWidget {
  const _FolderSearchSheet({
    required this.index,
    required this.currentFolder,
    required this.onOpenFolder,
    required this.onPlaySong,
  });

  final LibraryDirectoryIndex index;
  final LibraryDirectory currentFolder;
  final ValueChanged<LibraryDirectory> onOpenFolder;
  final ValueChanged<UnifiedLibraryItem> onPlaySong;

  @override
  ConsumerState<_FolderSearchSheet> createState() => _FolderSearchSheetState();
}

class _FolderSearchSheetState extends ConsumerState<_FolderSearchSheet> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  Timer? _debounce;
  int _generation = 0;

  bool _searchAll = false;
  bool _loading = false;
  List<LibraryDirectory> _folderResults = const [];
  List<UnifiedLibraryItem> _songResults = const [];

  bool get _isAtRoot => widget.currentFolder.key == widget.index.root.key;

  @override
  void initState() {
    super.initState();
    _searchAll = _isAtRoot;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _generation++;
      setState(() {
        _loading = false;
        _folderResults = const [];
        _songResults = const [];
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 180), () {
      unawaited(_runSearch(trimmed));
    });
  }

  Future<void> _runSearch(String query) async {
    final gen = ++_generation;
    final scope = _searchAll ? widget.index.root : widget.currentFolder;
    final lower = query.toLowerCase();

    final folders = widget.index.searchFolders(query, scope: scope, limit: 40);
    if (!mounted || gen != _generation) return;
    setState(() {
      _folderResults = folders;
      _loading = true;
    });

    // 1. Collect all track IDs in scope and match audio filenames immediately.
    final scopeTracksById = <String, LibraryDirectoryTrack>{};
    final matchedTracks = <LibraryDirectoryTrack>[];
    final seenIds = <String>{};
    for (final track in scope.allTracks) {
      scopeTracksById[track.itemId] = track;
      if (track.fileName.toLowerCase().contains(lower) &&
          seenIds.add(track.itemId) &&
          matchedTracks.length < 80) {
        matchedTracks.add(track);
      }
    }

    // 2. Query indexed title / artist / album metadata from SQLite FTS and
    //    intersect with the active folder scope.
    try {
      final dbMatches = await LibraryDatabase.instance.searchLibrary(
        query: query,
        kind: LibrarySearchKind.songs,
        includeLocal: true,
        limit: 120,
        isCancelled: () => !mounted || gen != _generation,
      );
      if (!mounted || gen != _generation) return;
      for (final hit in dbMatches) {
        final itemId = hit.source == 'local' ? 'local_${hit.id}' : 'dl_${hit.id}';
        final track = scopeTracksById[itemId];
        if (track != null &&
            seenIds.add(itemId) &&
            matchedTracks.length < 80) {
          matchedTracks.add(track);
        }
      }
    } catch (_) {
      // Keep filename matches if SQLite search fails.
    }

    if (!mounted || gen != _generation) return;
    List<UnifiedLibraryItem> loadedSongs = const [];
    if (matchedTracks.isNotEmpty) {
      try {
        loadedSongs = await ref.read(libraryDirectoryItemsLoaderProvider)(
          matchedTracks,
        );
      } catch (_) {
        loadedSongs = const [];
      }
    }

    if (!mounted || gen != _generation) return;
    setState(() {
      _songResults = loadedSongs;
      _loading = false;
    });
  }

  void _toggleScope(bool all) {
    if (_searchAll == all) return;
    setState(() => _searchAll = all);
    final query = _controller.text.trim();
    if (query.isNotEmpty) {
      unawaited(_runSearch(query));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final tokens = context.tokens;
    final muses = context.isMuses;
    final query = _controller.text.trim();
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final screenHeight = MediaQuery.sizeOf(context).height;

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: (screenHeight * 0.82).clamp(320.0, 720.0),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                tokens.gapLg,
                tokens.gapSm,
                tokens.gapLg,
                tokens.gapSm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      focusNode: _focusNode,
                      textInputAction: TextInputAction.search,
                      onChanged: _onQueryChanged,
                      decoration: InputDecoration(
                        hintText: _searchAll
                            ? 'Search all folders and songs...'
                            : 'Search in ${widget.currentFolder.name}...',
                        prefixIcon: Icon(
                          muses ? CupertinoIcons.search : Icons.search,
                          size: 20,
                        ),
                        suffixIcon: query.isEmpty
                            ? null
                            : IconButton(
                                icon: Icon(
                                  muses
                                      ? CupertinoIcons.clear_circled_solid
                                      : Icons.clear,
                                  size: 18,
                                ),
                                onPressed: () {
                                  _controller.clear();
                                  _onQueryChanged('');
                                },
                              ),
                        filled: true,
                        fillColor: colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.55),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (!_isAtRoot)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  tokens.gapLg,
                  0,
                  tokens.gapLg,
                  tokens.gapSm,
                ),
                child: Row(
                  children: [
                    ChoiceChip(
                      label: Text(widget.currentFolder.name),
                      selected: !_searchAll,
                      onSelected: (_) => _toggleScope(false),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('All Folders'),
                      selected: _searchAll,
                      onSelected: (_) => _toggleScope(true),
                    ),
                  ],
                ),
              ),
            Flexible(
              child: query.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      child: Text(
                        'Search by folder name, song title, filename, artist, or album',
                        textAlign: TextAlign.center,
                        style: textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : _loading && _folderResults.isEmpty && _songResults.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(child: AppLoadingIndicator()),
                    )
                  : _folderResults.isEmpty && _songResults.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      child: Text(
                        'No matching folders or songs',
                        style: textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : CustomScrollView(
                      shrinkWrap: true,
                      slivers: [
                        if (_folderResults.isNotEmpty) ...[
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                tokens.gapLg,
                                tokens.gapSm,
                                tokens.gapLg,
                                tokens.gapXs,
                              ),
                              child: Text(
                                context.l10n.libraryFolders,
                                style: textTheme.labelLarge?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          SliverList.builder(
                            itemCount: _folderResults.length,
                            itemBuilder: (context, i) {
                              final dir = _folderResults[i];
                              return ListTile(
                                leading: AppIcon(
                                  muses
                                      ? CupertinoIcons.folder_fill
                                      : Icons.folder_rounded,
                                  color: colorScheme.primary,
                                ),
                                title: Text(
                                  dir.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  '${dir.path} · ${context.l10n.queueTrackCount(dir.trackCount)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 20,
                                ),
                                onTap: () {
                                  Navigator.of(context).pop();
                                  widget.onOpenFolder(dir);
                                },
                              );
                            },
                          ),
                        ],
                        if (_songResults.isNotEmpty) ...[
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                tokens.gapLg,
                                tokens.gapMd,
                                tokens.gapLg,
                                tokens.gapXs,
                              ),
                              child: Text(
                                context.l10n.searchSongs,
                                style: textTheme.labelLarge?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          SliverList.builder(
                            itemCount: _songResults.length,
                            itemBuilder: (context, i) {
                              final item = _songResults[i];
                              final coverSource =
                                  item.localCoverPath?.isNotEmpty == true
                                  ? item.localCoverPath
                                  : item.coverUrl;
                              return TrackCard(
                                title: item.trackName,
                                subtitle: Text(
                                  item.artistName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                leading: CachedCoverImage(
                                  imageUrl: coverSource ?? '',
                                  width: 46,
                                  height: 46,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                onTap: () {
                                  Navigator.of(context).pop();
                                  widget.onPlaySong(item);
                                },
                              );
                            },
                          ),
                        ],
                        const SliverToBoxAdapter(child: SizedBox(height: 20)),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
