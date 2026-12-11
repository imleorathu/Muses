import 'package:cached_network_image/cached_network_image.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/providers/extension_provider.dart';
import 'package:muses/providers/library_collections_provider.dart';
import 'package:muses/screens/artist_screen.dart';
import 'package:muses/screens/weekly_releases_screen.dart';
import 'package:muses/services/cover_cache_manager.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/utils/adaptive_layout.dart';
import 'package:muses/utils/nav_bar_inset.dart';
import 'package:muses/widgets/animation_utils.dart';
import 'package:muses/widgets/app_icon.dart';
import 'package:muses/widgets/app_icon_button.dart';
import 'package:muses/widgets/app_shape.dart';
import 'package:muses/widgets/app_sliver_header.dart';
import 'package:muses/widgets/app_snack_bar.dart';
import 'package:muses/widgets/desktop/context_menu.dart';
import 'package:muses/widgets/error_card.dart';
import 'package:muses/widgets/settings_group.dart';

class FavoriteArtistsScreen extends ConsumerWidget {
  const FavoriteArtistsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artists = ref.watch(
      libraryCollectionsProvider.select((state) => state.favoriteArtists),
    );
    // The subtitle names the extension, not its id.
    final extensionNames = {
      for (final extension in ref.watch(
        extensionProvider.select((state) => state.extensions),
      ))
        extension.id: extension.displayName,
    };
    final colorScheme = Theme.of(context).colorScheme;
    final muses = context.isMuses;

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          AppSliverHeader.page(title: context.l10n.collectionFavoriteArtists),
          SliverToBoxAdapter(
            child: SettingsGroup(
              children: [
                SettingsItem(
                  icon: Icons.new_releases_outlined,
                  showIconInMuses: true,
                  title: context.l10n.weeklyReleases,
                  subtitle: context.l10n.weeklyReleasesDescription,
                  showDivider: false,
                  onTap: () => Navigator.of(context).push(
                    slidePageRoute<void>(page: const WeeklyReleasesScreen()),
                  ),
                ),
              ],
            ),
          ),
          if (artists.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.favorite,
                title: context.l10n.collectionFavoriteArtistsEmptyTitle,
                message: context.l10n.collectionFavoriteArtistsEmptySubtitle,
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.symmetric(
                horizontal: wideListInset(context) + (muses ? 0 : 16),
              ),
              sliver: SliverList.separated(
                itemCount: artists.length,
                separatorBuilder: (_, _) => muses
                    ? const Divider(height: 1)
                    : const SizedBox(height: 2),
                itemBuilder: (context, index) {
                  final artist = artists[index];
                  final tile = ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    leading: _ArtistThumbnail(artist: artist),
                    title: Text(
                      artist.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle:
                        artist.providerId == null || artist.providerId!.isEmpty
                        ? null
                        : Text(
                            extensionNames[artist.providerId] ??
                                artist.providerId!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                    trailing: AppIconButton(
                      tooltip: context.l10n.artistOptionRemoveFromFavorites,
                      icon: Icon(Icons.favorite, color: colorScheme.error),
                      onPressed: () => _removeArtist(context, ref, artist),
                    ),
                    onTap: () => _openArtist(context, artist),
                  );
                  if (muses) return tile;
                  return Material(
                    color: settingsGroupColor(context),
                    clipBehavior: Clip.antiAlias,
                    borderRadius: connectedRowRadius(
                      context,
                      first: index == 0,
                      last: index == artists.length - 1,
                    ),
                    child: tile,
                  );
                },
              ),
            ),
          const NavBarSliverSpacer(),
        ],
      ),
    );
  }

  void _openArtist(BuildContext context, CollectionArtistEntry artist) {
    Navigator.of(context).push(
      slidePageRoute<void>(
        page: ArtistScreen(
          artistId: artist.artistId,
          artistName: artist.name,
          coverUrl: artist.imageUrl,
          extensionId:
              artist.providerId != null && artist.providerId!.isNotEmpty
              ? artist.providerId
              : null,
        ),
      ),
    );
  }

  Future<void> _removeArtist(
    BuildContext context,
    WidgetRef ref,
    CollectionArtistEntry artist,
  ) async {
    await ref
        .read(libraryCollectionsProvider.notifier)
        .removeFavoriteArtist(artist.key);
    if (!context.mounted) return;
    showAppSnackBar(
      context,
      content: Text(
        context.l10n.collectionRemovedFromFavoriteArtists(artist.name),
      ),
    );
  }
}

class _DesktopArtistTile extends StatefulWidget {
  const _DesktopArtistTile({
    required this.artist,
    required this.provider,
    required this.onOpen,
    required this.onRemove,
  });

  final CollectionArtistEntry artist;
  final String? provider;
  final VoidCallback onOpen;
  final VoidCallback onRemove;

  @override
  State<_DesktopArtistTile> createState() => _DesktopArtistTileState();
}

class _DesktopArtistTileState extends State<_DesktopArtistTile> {
  bool _hovered = false;

  void _showMenu(Offset position) => showContextMenu(
    context,
    position: position,
    groups: [
      [
        ContextMenuAction(
          icon: CupertinoIcons.star_slash,
          label: context.l10n.artistOptionRemoveFromFavorites,
          onSelected: widget.onRemove,
        ),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Dark grids set the name in white over a brighter gray, as the album
    // grid's captions.
    final dark = scheme.brightness == Brightness.dark;
    final removeLabel = context.l10n.artistOptionRemoveFromFavorites;
    return Semantics(
      button: true,
      customSemanticsActions: {
        CustomSemanticsAction(label: removeLabel): widget.onRemove,
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: DesktopContextMenuRegion(
          onContextMenu: _showMenu,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onOpen,
            child: Column(
              children: [
                AspectRatio(
                  aspectRatio: 1,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // The star sits on the photo's rim, 45 degrees down.
                      final rim = (constraints.maxWidth * 0.146 - 14).clamp(
                        0.0,
                        double.infinity,
                      );
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          ClipOval(child: _DesktopArtistPhoto(widget.artist)),
                          if (_hovered)
                            PositionedDirectional(
                              end: rim,
                              bottom: rim,
                              child: _RemoveStar(
                                tooltip: removeLabel,
                                onPressed: widget.onRemove,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  widget.artist.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    height: 16 / 13,
                    fontWeight: FontWeight.w500,
                    color: dark ? Colors.white : scheme.onSurface,
                  ),
                ),
                if (widget.provider case final provider?)
                  Text(
                    provider,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      height: 16 / 13,
                      color: dark
                          ? const Color(0xffa9a9a9)
                          : scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The filled star on a dark disc that removes the artist, shown under the
/// pointer.
class _RemoveStar extends StatelessWidget {
  const _RemoveStar({required this.tooltip, required this.onPressed});

  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    icon: const Icon(CupertinoIcons.star_fill),
    style: IconButton.styleFrom(
      fixedSize: const Size.square(28),
      minimumSize: const Size.square(28),
      padding: EdgeInsets.zero,
      iconSize: 15,
      foregroundColor: Colors.white,
      backgroundColor: Colors.black.withValues(alpha: 0.45),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      splashFactory: NoSplash.splashFactory,
      overlayColor: Colors.transparent,
    ),
  );
}

class _DesktopArtistPhoto extends StatelessWidget {
  const _DesktopArtistPhoto(this.artist);

  final CollectionArtistEntry artist;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = LayoutBuilder(
      builder: (context, constraints) => ColoredBox(
        color: Color.alphaBlend(
          scheme.onSurface.withValues(alpha: 0.06),
          scheme.surface,
        ),
        child: Center(
          child: AppIcon.adaptive(
            Icons.person,
            size: constraints.maxWidth * 0.36,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
    final imageUrl = artist.imageUrl;
    if (imageUrl == null || imageUrl.isEmpty) return placeholder;
    return CachedNetworkImage(
      imageUrl: imageUrl,
      fit: BoxFit.cover,
      memCacheWidth: 440,
      cacheManager: CoverCacheManager.instance,
      placeholder: (_, _) => placeholder,
      errorWidget: (_, _, _) => placeholder,
    );
  }
}

class _ArtistThumbnail extends StatelessWidget {
  final CollectionArtistEntry artist;

  const _ArtistThumbnail({required this.artist});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final imageUrl = artist.imageUrl;
    return AppShapeClip(
      kind: AppShapes.artist,
      child: imageUrl != null && imageUrl.isNotEmpty
          ? CachedNetworkImage(
              imageUrl: imageUrl,
              width: 56,
              height: 56,
              fit: BoxFit.cover,
              memCacheWidth: 112,
              memCacheHeight: 112,
              cacheManager: CoverCacheManager.instance,
              errorWidget: (_, _, _) => _placeholder(colorScheme),
            )
          : _placeholder(colorScheme),
    );
  }

  Widget _placeholder(ColorScheme colorScheme) {
    return Container(
      width: 56,
      height: 56,
      color: colorScheme.surfaceContainerHighest,
      child: AppIcon.adaptive(
        Icons.person,
        color: colorScheme.onSurfaceVariant,
      ),
    );
  }
}
