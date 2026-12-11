import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:muses/constants/app_info.dart';
import 'package:muses/screens/main_shell.dart';
import 'package:muses/screens/setup_screen.dart';
import 'package:muses/screens/tutorial_screen.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/providers/equalizer_provider.dart';
import 'package:muses/services/app_navigation_service.dart';
import 'package:muses/services/app_orientation.dart';
import 'package:muses/services/app_status_bar.dart';
import 'package:muses/theme/app_motion.dart';
import 'package:muses/theme/app_scroll_physics.dart';
import 'package:muses/theme/dynamic_color_wrapper.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/l10n/supported_locales.dart';
import 'package:muses/utils/adaptive_layout.dart';
import 'package:muses/utils/android_tv.dart';
import 'package:muses/utils/desktop_platform.dart';
import 'package:muses/widgets/android_keyboard_lifecycle.dart';
import 'package:muses/widgets/app_snack_bar.dart';
import 'package:muses/widgets/desktop/desktop_shortcuts.dart';
import 'package:muses/widgets/desktop/library_drop_target.dart';
import 'package:muses/widgets/muses_glass_preparation.dart';
import 'package:muses/widgets/playback_feedback.dart';
import 'package:muses/widgets/tv_navigation.dart';

String initialLocationForAppState({
  required bool isFirstLaunch,
  required bool hasCompletedTutorial,
}) {
  if (isFirstLaunch) return '/setup';
  if (!hasCompletedTutorial) return '/tutorial';
  return '/';
}

final _routerProvider = Provider<GoRouter>((ref) {
  final routingSettings = ref.watch(
    settingsProvider.select(
      (settings) => (
        isFirstLaunch: settings.isFirstLaunch,
        hasCompletedTutorial: settings.hasCompletedTutorial,
      ),
    ),
  );

  final initialLocation = initialLocationForAppState(
    isFirstLaunch: routingSettings.isFirstLaunch,
    hasCompletedTutorial: routingSettings.hasCompletedTutorial,
  );

  final router = GoRouter(
    navigatorKey: AppNavigationService.rootNavigatorKey,
    observers: [AppOrientationObserver()],
    initialLocation: initialLocation,
    routes: [
      GoRoute(path: '/', builder: (context, state) => const MainShell()),
      GoRoute(path: '/setup', builder: (context, state) => const SetupScreen()),
      GoRoute(
        path: '/tutorial',
        builder: (context, state) => const TutorialScreen(),
      ),
    ],
    // Safety net: if a deep link URL (e.g. Spotify/Deezer) somehow reaches
    // GoRouter, redirect to home instead of showing "Page Not Found".
    errorBuilder: (context, state) => const MainShell(),
  );
  ref.onDispose(router.dispose);
  return router;
});

/// iOS-style fluid scroll on mobile and macOS: momentum glide + bounce instead
/// of the Android clamping stop. With [androidGlide] the bounce stays and the
/// glide between the ends is Android's. Widgets that set explicit physics
/// (queue filter PageView, bottom sheets) are unaffected.
class _FluidScrollBehavior extends _VerticalScrollbarBehavior {
  const _FluidScrollBehavior({this.androidGlide = false});

  final bool androidGlide;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => androidGlide
      ? const AndroidGlideScrollPhysics(parent: AlwaysScrollableScrollPhysics())
      : const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  bool shouldNotify(_FluidScrollBehavior oldDelegate) =>
      androidGlide != oldDelegate.androidGlide;
}

/// Desktop scrollbars mark long vertical content only. Rows that scroll
/// sideways (carousels, shelves, recent cards) already show arrows and read
/// cleaner without a bar.
class _VerticalScrollbarBehavior extends MaterialScrollBehavior {
  const _VerticalScrollbarBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => axisDirectionToAxis(details.direction) == Axis.horizontal
      ? child
      : super.buildScrollbar(context, child, details);
}

/// Mobile and macOS use the fluid bounce. Windows and Linux keep Material's
/// desktop behavior: clamping physics with scrollbars. The Material style on
/// Android ([materialStyle]) bounces too, but a flick carries a list as far
/// as it does in Android's own lists.
@visibleForTesting
ScrollBehavior appScrollBehavior({
  required bool disableOverscrollEffects,
  bool materialStyle = false,
}) {
  if (disableOverscrollEffects) {
    return const _VerticalScrollbarBehavior().copyWith(overscroll: false);
  }
  if (isDesktopPlatform && defaultTargetPlatform != TargetPlatform.macOS) {
    return const _VerticalScrollbarBehavior();
  }
  return _FluidScrollBehavior(
    androidGlide:
        materialStyle && defaultTargetPlatform == TargetPlatform.android,
  );
}

/// Fades the app content in on phones and tablets after an orientation change
/// or a width change across the shell's rail breakpoint (fold/unfold,
/// split-screen resize). Flutter reflows the layout in a single frame, so
/// without this the new layout pops in. Desktop windows skip it: maximize,
/// Snap and edge drags would blink the whole window from opacity 0, and the
/// desktop shell does not use this breakpoint.
class _OrientationFade extends StatefulWidget {
  final Widget child;

  const _OrientationFade({required this.child});

  @override
  State<_OrientationFade> createState() => _OrientationFadeState();
}

class _OrientationFadeState extends State<_OrientationFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: 1,
  );
  late final _opacity = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOut,
  );
  Orientation? _lastOrientation;
  double? _lastWidth;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final orientation = MediaQuery.orientationOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final orientationChanged =
        _lastOrientation != null && orientation != _lastOrientation;
    final crossedRailBreakpoint =
        _lastWidth != null &&
        useNavigationRailForWidth(_lastWidth!) !=
            useNavigationRailForWidth(width);
    if (orientationChanged || crossedRailBreakpoint) {
      // The new layout fades in on the style's effects spring. It starts
      // from nothing on purpose: the layout under it has just changed.
      final fade = AppMotion.effects(
        context,
        const AppMotionSpec(Duration(milliseconds: 300), Curves.easeOut),
      );
      _controller.duration = fade.duration;
      _opacity.curve = fade.curve;
      _controller.forward(from: 0);
    }
    _lastOrientation = orientation;
    _lastWidth = width;
  }

  @override
  void dispose() {
    _opacity.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(opacity: _opacity, child: widget.child);
  }
}

/// The [MaterialApp.builder] of [MusesApp]: the app-wide layers around the
/// router's [child].
@visibleForTesting
Widget buildAppContent(
  BuildContext context,
  Widget? child, {
  required bool heroAnimationsEnabled,
}) {
  Widget appContent = AppScaffoldMessenger(
    child: PlaybackFeedback(
      child: DesktopLibraryDropTarget(child: child ?? const SizedBox.shrink()),
    ),
  );
  if (!isDesktopPlatform) {
    appContent = _OrientationFade(child: appContent);
  }
  // HeroMode only affects heroes below a *route* subtree. At this level it
  // sits above the router's Navigator, so the controller never encounters it
  // while collecting heroes. Removing the inherited controller disables
  // flights on the root Navigator.
  if (!heroAnimationsEnabled) {
    appContent = HeroControllerScope.none(child: appContent);
  }
  // Above the root navigator, so shortcuts and the macOS menu bar also reach
  // Now Playing, dialogs and pushed pages. It stays outside every conditional
  // wrapper: remounting it would mount a second macOS menu bar before the
  // first is gone.
  if (isDesktopPlatform) {
    appContent = DesktopShortcuts(child: appContent);
  }
  if (isAndroidTv) {
    appContent = ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        minimum: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
        child: TvNavigation(child: appContent),
      ),
    );
  }
  // The page paints behind both system bars. App bars still own the status
  // bar's band; at the bottom this annotation wins, keeping the navigation
  // bar transparent with icons that follow the theme.
  return AnnotatedRegion<SystemUiOverlayStyle>(
    value: appSystemOverlayStyle(context),
    child: AndroidKeyboardLifecycle(child: _AppMediaQuery(child: appContent)),
  );
}

/// The system bars for the app: transparent, with no contrast scrim, and
/// icons that follow the theme's brightness.
SystemUiOverlayStyle appSystemOverlayStyle(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final iconBrightness = dark ? Brightness.light : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarBrightness: dark ? Brightness.dark : Brightness.light,
    statusBarIconBrightness: iconBrightness,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: iconBrightness,
    systemNavigationBarContrastEnforced: false,
  );
}

/// Treats the display as one continuous surface so bottom sheets and dialogs
/// stay centered on large/foldable devices. The window metrics are read here
/// rather than in [buildAppContent], so a resize rebuilds only these layers
/// and passes the app content through unchanged. The Interface size setting
/// scales everything below it.
class _AppMediaQuery extends ConsumerWidget {
  final Widget child;

  const _AppMediaQuery({required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mediaQuery = MediaQuery.of(context);
    final interfaceScale = ref.watch(
      settingsProvider.select((settings) => settings.interfaceScale),
    );
    return MediaQuery(
      data: mediaQuery.copyWith(
        displayFeatures: const [],
        navigationMode: isAndroidTv
            ? NavigationMode.directional
            : mediaQuery.navigationMode,
      ),
      child: MusesGlassPreparation(
        child: AdaptiveUiScaler(userScale: interfaceScale, child: child),
      ),
    );
  }
}

class MusesApp extends ConsumerWidget {
  final bool disableOverscrollEffects;

  const MusesApp({super.key, this.disableOverscrollEffects = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keeps the equalizer loaded for the app's lifetime without rebuilding.
    ref.listen(equalizerProvider, (_, _) {});
    // The status bar follows its setting from the first frame on.
    AppStatusBar.setAlwaysHidden(ref.read(settingsProvider).hideStatusBar);
    ref.listen(
      settingsProvider.select((s) => s.hideStatusBar),
      (_, hidden) => AppStatusBar.setAlwaysHidden(hidden),
    );
    final router = ref.watch(_routerProvider);
    final localeString = ref.watch(settingsProvider.select((s) => s.locale));
    final heroAnimationsEnabled = ref.watch(
      settingsProvider.select((s) => s.heroAnimationsEnabled),
    );
    // The motion presets read the pace as each animation starts.
    MotionPace.speed = ref.watch(
      settingsProvider.select((s) => s.animationSpeed),
    );
    final locale = localeFromSetting(localeString);

    return DynamicColorWrapper(
      builder: (lightTheme, darkTheme, themeMode) {
        final isMuses = lightTheme.extension<MusesTheme>() != null;
        final reduceMotion =
            MediaQuery.maybeDisableAnimationsOf(context) ?? false;
        final themeMotion = isMuses
            ? MusesMotion.effects
            : AppMotionSpec(
                MotionPace.duration(const Duration(milliseconds: 250)),
                Easing.standard,
              );
        return MaterialApp.router(
          title: AppInfo.appName,
          debugShowCheckedModeBanner: false,
          theme: lightTheme,
          darkTheme: darkTheme,
          themeMode: themeMode,
          scrollBehavior: appScrollBehavior(
            disableOverscrollEffects: disableOverscrollEffects,
            materialStyle: !isMuses,
          ),
          themeAnimationDuration: reduceMotion
              ? Duration.zero
              : themeMotion.duration,
          themeAnimationCurve: themeMotion.curve,
          builder: (context, child) => buildAppContent(
            context,
            child,
            heroAnimationsEnabled: heroAnimationsEnabled,
          ),
          routerConfig: router,
          locale: locale,
          localeResolutionCallback: (deviceLocale, supportedLocales) {
            return resolveSupportedLocale(
              locale ?? deviceLocale,
              supportedLocales,
            );
          },
          localizationsDelegates: appLocalizationsDelegates,
          // ARB files below the translation threshold remain bundled so
          // translators can test them, but production users should only be
          // offered locales selected by the completion checker.
          supportedLocales: filteredSupportedLocales,
        );
      },
    );
  }
}
