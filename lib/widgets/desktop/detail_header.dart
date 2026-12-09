import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/theme/app_motion.dart';
import 'package:muses/theme/app_tokens.dart';
import 'package:muses/theme/cover_palette.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/theme/player_artwork_theme.dart';
import 'package:muses/utils/adaptive_layout.dart';
import 'package:muses/utils/image_cache_utils.dart';
import 'package:muses/widgets/album_detail_header.dart';
import 'package:muses/widgets/app_icon.dart';
import 'package:muses/widgets/app_icon_button.dart';
import 'package:muses/widgets/desktop/context_menu.dart';
import 'package:muses/widgets/desktop/track_table.dart';
import 'package:muses/widgets/sliver_layout_info_builder.dart';

/// Space below a desktop detail page, so its last rows clear the floating
/// player.
const double desktopDetailBottomInset = 90;

const double _toolbarHeight = 52;

/// The largest Muses header artwork, and its distance from the pane's edge,
/// the album list's own.
const double _musesArtworkMaxSize = 270;
const double _musesInset = TrackTableLayout.albumListInset;

/// The height of the Muses toolbar's back button and capsule.
const double _musesToolbarExtent = 36;

/// The header artwork side for a content column: about a third of it, from
/// 200 to 300 (270 in Muses).
double desktopDetailArtworkSize(double contentWidth, {bool muses = false}) =>
    (contentWidth * 0.32).clamp(
      200.0,
      muses ? _musesArtworkMaxSize : desktopDetailArtworkMaxSize,
    );

/// The artist line under a desktop detail title, large and in the accent color.
///
/// Pass a [context] inside the header (a `Builder` around the subtitle), so
/// a Material header takes the accent of its artwork scheme.
TextStyle desktopDetailSubtitleStyle(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  return context.isMuses
      ? (textTheme.headlineSmall ?? const TextStyle()).copyWith(
          color: scheme.primary,
          fontSize: 26,
          fontWeight: FontWeight.w400,
          height: 1.2,
        )
      : (textTheme.titleLarge ?? const TextStyle()).copyWith(
          color: scheme.primary,
          fontWeight: FontWeight.w500,
        );
}

/// The desktop header of album, playlist, folder and artist pages.
///
/// The artwork sits on the left edge of the list below, with the title,
/// [subtitle] and [meta] beside it (centered in Material, from the top in
/// Muses) and [actions] along its bottom edge. The page background stays
/// plain. Muses floats a glass back button and a capsule of
/// [appBarActions] over the pane; Material keeps a toolbar that shows the
/// title once the header scrolls away. [moreMenu] adds a "More" button that
/// opens those groups as a menu.
///
/// In Material, the artwork and details take the scheme of [paletteSource]
/// (a cover URL or local path) through [PlayerArtworkTheme] and
/// [HeaderPalette]; the toolbar and the page below keep the app scheme.
///
/// Without [artwork] the details and [actions] stack at the list's inset,
/// as a page of files rather than an album.
///
/// A Muses header with artwork sets [description] just over [actions];
/// the header grows past the artwork when the two need more room.
List<Widget> desktopDetailHeaderSlivers(
  BuildContext context, {
  required String title,
  required Widget Function(BuildContext context, double size)? artwork,
  String? paletteSource,
  bool circularArtwork = false,
  Widget? subtitle,
  Widget? meta,
  Widget? description,
  Widget? actions,
  List<Widget>? appBarActions,
  List<List<ContextMenuAction>> Function()? moreMenu,
  String? appBarTitle,
  Widget? leading,
  Color? backgroundColor,
  double? compactArtworkSize,
}) {
  final theme = Theme.of(context);
  final muses = context.isMuses;
  // A Muses info page's smaller header: the cover at this side, a smaller
  // title, and the details from the cover's top.
  final compact = muses ? compactArtworkSize : null;
  // Lines the artwork up with the description and track table below.
  final inset = wideListInset(context) + (muses ? _musesInset : 20);
  final more = moreMenu == null ? null : HeaderMoreButton(groups: moreMenu);
  final trailing = [...?appBarActions, ?more];

  Widget details(BuildContext context, BoxConstraints constraints) {
    final side =
        compact ??
        desktopDetailArtworkSize(constraints.maxWidth, muses: muses);
    final gap = compact != null ? 20.0 : (muses ? 32.0 : 28.0);
    final textWidth = (constraints.maxWidth - side - gap).clamp(
      0.0,
      double.infinity,
    );
    final radius = circularArtwork
        ? side / 2
        : (compact != null ? 6.0 : (muses ? 8.0 : 20.0));
    // Muses uses continuous corners on rectangular covers.
    final continuous = muses && !circularArtwork;
    final corners = BorderRadius.circular(radius);
    final shadows = [
      muses
          ? BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: compact != null ? 12 : 24,
              offset: Offset(0, compact != null ? 4 : 8),
            )
          : BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
    ];
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          // Measured: the title and artist are 26pt with capitals 18.5pt
          // tall, one line apart, the details' baseline 22 under the artist.
          style: muses
              ? Theme.of(context).textTheme.headlineMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontSize: compact != null ? 22 : 26,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                )
              // The text theme keeps the app's on-surface color, so the
              // title reads the header scheme directly.
              : Theme.of(context).textTheme.headlineMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
        ),
        if (subtitle != null) ...[
          SizedBox(height: compact != null ? 2 : (muses ? 0 : 2)),
          subtitle,
        ],
        if (meta != null) ...[
          SizedBox(height: compact != null ? 4 : (muses ? 2 : 8)),
          meta,
        ],
      ],
    );
    if (artwork == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          text,
          if (actions != null) ...[const SizedBox(height: 18), actions],
        ],
      );
    }
    // Muses sets the details from the artwork's top, Material centers them.
    final textAlignment = muses
        ? AlignmentDirectional.topStart
        : AlignmentDirectional.centerStart;
    final cover = Container(
      width: side,
      height: side,
      decoration: continuous
          ? ShapeDecoration(
              shape: RoundedSuperellipseBorder(borderRadius: corners),
              shadows: shadows,
            )
          : BoxDecoration(borderRadius: corners, boxShadow: shadows),
      child: continuous
          ? ClipRSuperellipse(
              borderRadius: corners,
              child: artwork(context, side),
            )
          : ClipRRect(borderRadius: corners, child: artwork(context, side)),
    );
    // The notes end 22 pt over the actions, as measured; the details keep
    // at least 12 pt above them.
    if (description != null && muses && compact == null) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          cover,
          SizedBox(width: gap),
          Expanded(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: side),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 39.5, bottom: 12),
                    child: text,
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      description,
                      if (actions != null) ...[
                        const SizedBox(height: 22),
                        actions,
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    return SizedBox(
      height: side,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          cover,
          SizedBox(width: gap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      top: compact != null ? 2 : (muses ? 39.5 : 0),
                    ),
                    child: Align(
                      alignment: textAlignment,
                      // Large text scales down instead of overflowing the
                      // artwork's height.
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: textAlignment,
                        child: SizedBox(width: textWidth, child: text),
                      ),
                    ),
                  ),
                ),
                if (actions != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: actions,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  final back =
      leading ??
      (Navigator.canPop(context)
          ? (muses
                ? HeaderCircleButton(
                    icon: CupertinoIcons.back,
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    buttonSize: _musesToolbarExtent,
                    iconSize: 18,
                    onPressed: () => Navigator.maybePop(context),
                  )
                : AppIconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    icon: const AppIcon(Icons.arrow_back),
                    onPressed: () => Navigator.maybePop(context),
                  ))
          : null);
  // The bar's title fades on the fast effects spring of the style.
  final titleFade = AppMotion.effectsFast(
    context,
    AppMotionSpec(context.tokens.motionFast, Curves.linear),
  );

  return [
    SliverLayoutInfoBuilder(
      select: (constraints) =>
          appBarTitle != null || (!muses && constraints.scrollOffset > 200),
      builder: (context, showTitle) {
        return SliverAppBar(
          pinned: true,
          automaticallyImplyLeading: false,
          toolbarHeight: _toolbarHeight,
          // Muses controls float over the pane.
          backgroundColor: muses
              ? Colors.transparent
              : backgroundColor ?? theme.colorScheme.surface,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: muses ? 0 : null,
          titleSpacing: 0,
          title: AnimatedOpacity(
            opacity: showTitle ? 1 : 0,
            duration: titleFade.duration,
            curve: titleFade.curve,
            child: Text(
              appBarTitle ?? title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          leadingWidth: _toolbarHeight + 12,
          leading: back == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: EdgeInsetsDirectional.only(start: muses ? 8 : 16),
                  child: Align(
                    alignment: muses
                        ? AlignmentDirectional.centerStart
                        : Alignment.center,
                    child: back,
                  ),
                ),
          actionsPadding: EdgeInsetsDirectional.only(end: muses ? 8 : 16),
          actions: trailing.isEmpty
              ? null
              : muses
              ? [
                  MusesActionCapsule(
                    extent: _musesToolbarExtent,
                    children: trailing,
                  ),
                ]
              : trailing,
        );
      },
    ),
    SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          inset,
          muses ? 0 : 4,
          inset,
          compact != null ? 24 : 28,
        ),
        child: muses
            ? LayoutBuilder(builder: details)
            // Kept without a source too, so artwork that arrives later
            // moves the scheme instead of rebuilding the header.
            : PlayerArtworkTheme(
                artUri: paletteSource,
                child: Builder(
                  builder: (context) => HeaderPalette(
                    scheme: Theme.of(context).colorScheme,
                    child: LayoutBuilder(builder: details),
                  ),
                ),
              ),
      ),
    ),
  ];
}
