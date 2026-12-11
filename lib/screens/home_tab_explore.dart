part of 'home_tab.dart';

extension _HomeTabExploreUI on _HomeTabState {
  List<Widget> _buildExploreSections(
    List<ExploreSection> sections,
    ColorScheme colorScheme,
  ) {
    return [
      SliverList(
        delegate: SliverChildBuilderDelegate((context, index) {
          if (index < sections.length) {
            final section = sections[index];
            return KeyedSubtree(
              key: ValueKey('explore-section-${section.uri}-${section.title}'),
              child: _buildExploreSection(section, colorScheme),
            );
          }

          return const SizedBox(height: 24);
        }, childCount: sections.length + 1),
      ),
    ];
  }

  Widget _buildExploreSection(ExploreSection section, ColorScheme colorScheme) {
    if (section.isFeatured) {
      return ExploreFeaturedSection(
        section: section,
        onItemTap: _navigateToExploreItem,
      );
    }
    final sectionHeight = _exploreSectionHeight(context);
    final isTablet = _usesTabletSizes(context);
    if (section.isQuickPicks) {
      return _buildQuickPicksSection(section, colorScheme);
    }

    // Titles and the first card line up with the centered column on tablets;
    // the carousel itself still scrolls edge to edge.
    final inset = homeContentInset(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16 + inset, 20, 16 + inset, 12),
          child: Text(
            section.title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontSize: isTablet ? 20 : null,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        SizedBox(
          height: sectionHeight,
          child: DesktopScrollArrows(
            builder: (context, controller) => ListView.builder(
              controller: controller,
              scrollDirection: Axis.horizontal,
              itemExtent: _exploreCardSize(context),
              padding: EdgeInsets.symmetric(horizontal: 12 + inset),
              itemCount: section.items.length,
              itemBuilder: (context, index) {
                final item = section.items[index];
                return StaggeredListItem(
                  key: ValueKey(
                    'explore-item-${item.type}-${item.id}-${item.uri}',
                  ),
                  index: index,
                  staggerDelay: const Duration(milliseconds: 50),
                  child: Builder(
                    builder: (itemContext) =>
                        _buildExploreItem(itemContext, item, colorScheme),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  /// Skeleton mirroring [_buildExploreSection]'s album cards or artist
  /// circles while the home feed loads. Wrap in
  /// [ShimmerLoading] for the sweep effect.
  Widget _buildExploreSectionSkeleton({required bool isArtist}) {
    final cardSize = _exploreCardSize(context);
    final coverSize = _exploreCoverSize(context);
    final inset = homeContentInset(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16 + inset, 20, 16 + inset, 12),
          child: const SkeletonBox(width: 140, height: 20, borderRadius: 4),
        ),
        SizedBox(
          height: _exploreSectionHeight(context),
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            itemExtent: cardSize,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.symmetric(horizontal: 12 + inset),
            itemCount: 6,
            itemBuilder: (context, index) => SizedBox(
              width: cardSize,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Column(
                  crossAxisAlignment: isArtist
                      ? CrossAxisAlignment.center
                      : CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(
                      width: coverSize,
                      height: coverSize,
                      borderRadius: isArtist ? coverSize / 2 : 10,
                    ),
                    const SizedBox(height: 8),
                    SkeletonBox(
                      width: cardSize * (isArtist ? 0.6 : 0.85),
                      height: 14,
                      borderRadius: 4,
                    ),
                    if (!isArtist) ...[
                      const SizedBox(height: 6),
                      SkeletonBox(
                        width: cardSize * 0.5,
                        height: 12,
                        borderRadius: 4,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildQuickPicksSection(
    ExploreSection section,
    ColorScheme colorScheme,
  ) {
    const itemsPerPage = 5;
    final totalPages = (section.items.length / itemsPerPage).ceil();

    // Same column as the other sections' titles on tablets and desktop.
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: homeContentInset(context)),
      child: _QuickPicksPageView(
        section: section,
        colorScheme: colorScheme,
        itemsPerPage: itemsPerPage,
        totalPages: totalPages,
        onItemTap: _navigateToExploreItem,
        onItemMenu: _showTrackBottomSheet,
      ),
    );
  }

  Widget _buildExploreItem(
    BuildContext itemContext,
    ExploreItem item,
    ColorScheme colorScheme,
  ) {
    final isArtist = item.type == 'artist';
    final isTablet = _usesTabletSizes(context);
    final cardSize = _exploreCardSize(context);
    final coverSize = _exploreCoverSize(context);
    final iconSize = cardSize * 0.3;
    final coverRadius = BorderRadius.circular(isArtist ? coverSize / 2 : 10);

    return Semantics(
      button: true,
      label: context.l10n.a11yOpenItem(item.type, item.name),
      child: TvTapTarget(
        onTap: () => _navigateToExploreItem(item, itemContext),
        child: SizedBox(
          width: cardSize,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: MusesZoomSource(
              radius: 10,
              child: Column(
                crossAxisAlignment: isArtist
                    ? CrossAxisAlignment.center
                    : CrossAxisAlignment.start,
                children: [
                  DownloadableCover(
                    coverUrl: item.coverUrl,
                    baseName: item.artists.isEmpty
                        ? item.name
                        : '${item.artists} - ${item.name}',
                    child: Stack(
                      children: [
                        ClipRRect(
                          borderRadius: coverRadius,
                          child:
                              item.coverUrl != null && item.coverUrl!.isNotEmpty
                              ? CachedCoverImage(
                                  imageUrl: item.coverUrl!,
                                  width: coverSize,
                                  height: coverSize,
                                  fit: BoxFit.cover,
                                  placeholder: (context, url) => ShimmerLoading(
                                    child: Container(
                                      width: coverSize,
                                      height: coverSize,
                                      color:
                                          colorScheme.surfaceContainerHighest,
                                    ),
                                  ),
                                  errorWidget: (context, url, error) =>
                                      Container(
                                        width: coverSize,
                                        height: coverSize,
                                        color:
                                            colorScheme.surfaceContainerHighest,
                                        child: Icon(
                                          _getIconForType(item.type),
                                          color: colorScheme.onSurfaceVariant,
                                          size: iconSize,
                                        ),
                                      ),
                                )
                              : Container(
                                  width: coverSize,
                                  height: coverSize,
                                  color: colorScheme.surfaceContainerHighest,
                                  child: Icon(
                                    _getIconForType(item.type),
                                    color: colorScheme.onSurfaceVariant,
                                    size: iconSize,
                                  ),
                                ),
                        ),
                        DesktopCoverHover(borderRadius: coverRadius),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  ExplicitTrackTitle(
                    title: item.name,
                    explicit: item.explicit == true,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: isArtist ? TextAlign.center : TextAlign.start,
                    style:
                        (isTablet
                                ? Theme.of(context).textTheme.titleMedium
                                : Theme.of(context).textTheme.bodyMedium)
                            ?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onSurface,
                            ),
                  ),
                  if (item.artists.isNotEmpty && !isArtist)
                    ClickableArtistName(
                      artistName: item.artists,
                      coverUrl: item.coverUrl,
                      extensionId: item.providerId,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontSize: isTablet ? 14 : 12,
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

  IconData _getIconForType(String type) {
    switch (type) {
      case 'track':
        return Icons.music_note;
      case 'album':
        return Icons.album;
      case 'playlist':
        return Icons.playlist_play;
      case 'artist':
        return Icons.person;
      case 'station':
        return Icons.radio;
      default:
        return Icons.music_note;
    }
  }

  String? _providerIdForExploreItem(ExploreItem item) {
    final itemProviderId = item.providerId?.trim();
    if (itemProviderId != null && itemProviderId.isNotEmpty) {
      return itemProviderId;
    }

    final feedProviderId = ref.read(exploreProvider).providerId?.trim();
    if (feedProviderId != null && feedProviderId.isNotEmpty) {
      return feedProviderId;
    }

    return null;
  }

  void _showMissingExploreProviderMessage() {
    showAppSnackBar(
      context,
      content: Text(context.l10n.extensionsNoHomeFeedExtensions),
    );
  }

  void _navigateToExploreItem(
    ExploreItem item,
    BuildContext itemContext,
  ) async {
    final extensionId = _providerIdForExploreItem(item);

    switch (item.type) {
      case 'track':
        _showTrackBottomSheet(item, itemContext);
        return;
      case 'album':
        if (extensionId == null) {
          _showMissingExploreProviderMessage();
          return;
        }
        pushCardPage<void>(
          context,
          (context) => ExtensionAlbumScreen(
            extensionId: extensionId,
            albumId: item.id,
            albumName: item.name,
            coverUrl: item.coverUrl,
          ),
        );
        return;
      case 'playlist':
        if (extensionId == null) {
          _showMissingExploreProviderMessage();
          return;
        }
        pushCardPage<void>(
          context,
          (context) => ExtensionPlaylistScreen(
            extensionId: extensionId,
            playlistId: item.id,
            playlistName: item.name,
            coverUrl: item.coverUrl,
          ),
        );
        return;
      case 'artist':
        if (extensionId == null) {
          _showMissingExploreProviderMessage();
          return;
        }
        pushPage<void>(
          context,
          (context) => ExtensionArtistScreen(
            extensionId: extensionId,
            artistId: item.id,
            artistName: item.name,
            coverUrl: item.coverUrl,
          ),
        );
        return;
      default:
        showAppSnackBar(context, content: Text('${item.type}: ${item.name}'));
        return;
    }
  }

  void _showTrackBottomSheet(ExploreItem item, BuildContext itemContext) {
    if (context.isMuses) {
      final box = itemContext.findRenderObject();
      final anchor = box is RenderBox && box.hasSize
          ? box.localToGlobal(Offset.zero) & box.size
          : null;
      showMusesContextMenu<void>(
        context: itemContext,
        // Featured cards can exceed the menu helper's page-size heuristic.
        anchor: anchor,
        builder: (menuContext) => MusesContextMenu(
          groups: [
            [
              MusesMenuAction(
                icon: musesIconFor(Icons.download),
                label: menuContext.l10n.downloadTitle,
                onPressed: () {
                  Navigator.pop(menuContext);
                  _handleExploreTrackPrimaryAction(item);
                },
              ),
              MusesMenuAction(
                icon: musesIconFor(Icons.album),
                label: menuContext.l10n.homeGoToAlbum,
                onPressed: () {
                  Navigator.pop(menuContext);
                  _navigateToTrackAlbum(item);
                },
              ),
            ],
          ],
        ),
      );
      return;
    }

    final colorScheme = Theme.of(context).colorScheme;

    showAppModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppSheetHandle(),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  DownloadableCover(
                    coverUrl: item.coverUrl,
                    baseName: '${item.artists} - ${item.name}',
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: item.coverUrl != null && item.coverUrl!.isNotEmpty
                          ? CachedCoverImage(
                              imageUrl: item.coverUrl!,
                              width: 64,
                              height: 64,
                              fit: BoxFit.cover,
                            )
                          : Container(
                              width: 64,
                              height: 64,
                              color: colorScheme.surfaceContainerHighest,
                              child: Icon(
                                Icons.music_note,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ExplicitTrackTitle(
                          title: item.name,
                          explicit: item.explicit == true,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        ClickableArtistName(
                          artistName: item.artists,
                          coverUrl: item.coverUrl,
                          extensionId: item.providerId,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Material sheets separate the header by space alone.
            if (context.isMuses) const Divider(height: 1),
            AppSheetOptions(
              children: [
                ListTile(
                  leading: Icon(Icons.download, color: colorScheme.primary),
                  title: Text(context.l10n.downloadTitle),
                  onTap: () {
                    Navigator.pop(context);
                    _handleExploreTrackPrimaryAction(item);
                  },
                ),
                ListTile(
                  leading: Icon(
                    Icons.album,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  title: Text(context.l10n.homeGoToAlbum),
                  onTap: () {
                    Navigator.pop(context);
                    _navigateToTrackAlbum(item);
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _handleExploreTrackPrimaryAction(ExploreItem item) async {
    final settings = ref.read(settingsProvider);

    final track = Track(
      id: item.id,
      name: item.name,
      artistName: item.artists,
      albumName: item.albumName ?? '',
      albumId: item.albumId,
      duration: item.durationMs ~/ 1000,
      trackNumber: null,
      discNumber: null,
      totalDiscs: null,
      isrc: null,
      releaseDate: item.releaseDate,
      coverUrl: item.coverUrl,
      source: _providerIdForExploreItem(item),
      explicit: item.explicit,
    );

    if (settings.askQualityBeforeDownload || settings.allowQualityVariants) {
      DownloadServicePicker.show(
        context,
        trackName: track.name,
        artistName: track.artistName,
        coverUrl: track.coverUrl,
        onSelect: (quality, service) {
          ref
              .read(downloadQueueProvider.notifier)
              .addToQueue(track, service, qualityOverride: quality);
          showAddedToQueueSnackBar(context, track.name);
        },
      );
    } else {
      final extensionState = ref.read(extensionProvider);
      final service = resolveEffectiveDownloadService(
        settings.defaultService,
        extensionState,
      );
      if (service.isEmpty) {
        showAppSnackBar(
          context,
          content: Text(context.l10n.extensionsNoDownloadProvider),
        );
        return;
      }
      ref.read(downloadQueueProvider.notifier).addToQueue(track, service);
      showAddedToQueueSnackBar(context, track.name);
    }
  }

  Future<void> _navigateToTrackAlbum(ExploreItem item) async {
    if (item.albumId != null && item.albumId!.isNotEmpty) {
      final extensionId = _providerIdForExploreItem(item);
      if (extensionId == null) {
        _showMissingExploreProviderMessage();
        return;
      }

      pushPage<void>(
        context,
        (context) => ExtensionAlbumScreen(
          extensionId: extensionId,
          albumId: item.albumId!,
          albumName: item.albumName ?? 'Album',
          coverUrl: item.coverUrl,
        ),
      );
    } else {
      showAppSnackBar(
        context,
        content: Text(context.l10n.homeAlbumInfoUnavailable),
      );
    }
  }
}
