import 'dart:async';
import 'dart:io';
import 'package:muses/services/audio_file_open_service.dart';
import 'package:audio_service/audio_service.dart' show AudioService;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart'
    show SystemChrome, SystemUiMode, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:muses/app/app.dart';
import 'package:muses/constants/app_info.dart';
import 'package:muses/l10n/supported_locales.dart';
import 'package:muses/models/theme_settings.dart';
import 'package:muses/providers/local_library_provider.dart';
import 'package:muses/providers/media_kinds_wiring.dart';
import 'package:muses/providers/runtime_profile_provider.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/providers/theme_provider.dart';
import 'package:muses/services/notification_service.dart';
import 'package:muses/services/platform_bridge.dart';
import 'package:muses/services/cover_cache_manager.dart';
import 'package:muses/services/ffmpeg_probe.dart';
import 'package:muses/services/sqlite_helpers.dart' show shrinkAllAppDatabases;
import 'package:muses/services/track_artwork_folder.dart';
import 'package:muses/theme/cover_palette.dart';
import 'package:muses/widgets/muses_album_pick.dart';
import 'package:muses/services/app_state_database.dart';
import 'package:muses/services/app_navigation_service.dart';
import 'package:muses/services/app_orientation.dart';
import 'package:muses/services/activity_attachment.dart';
import 'package:muses/services/app_crash_service.dart';
import 'package:muses/services/background_favorites.dart';
import 'package:muses/services/desktop_deep_links.dart';
import 'package:muses/services/desktop_diagnostics.dart';
import 'package:muses/services/media_kit_playback_deck.dart';
import 'package:muses/services/music_player_service.dart';
import 'package:muses/services/playback_notification.dart';
import 'package:muses/services/player_widget_service.dart';
import 'package:muses/screens/now_playing_screen.dart';
import 'package:muses/utils/desktop_platform.dart';
import 'package:muses/utils/android_tv.dart';
import 'package:muses/utils/local_library_scan_prefs.dart';
import 'package:muses/utils/logger.dart';
import 'package:muses/utils/raster_snapshots.dart';
import 'package:muses/utils/view_display.dart';
import 'package:muses/widgets/desktop/desktop_inspector.dart'
    show bindDesktopFullScreenLyrics;
import 'package:muses/widgets/desktop/desktop_wheel_smoother.dart';
import 'package:muses/widgets/desktop/desktop_window.dart'
    show listenDesktopWindowFullScreen;

final _log = AppLogger('Main');
_StartupBenchmark? _startupBenchmark;

/// Desktop binding: eases mouse wheel notches before they reach the
/// scrollables (see [DesktopWheelSmoother]).
class _DesktopBinding extends WidgetsFlutterBinding {
  static _DesktopBinding? _instance;

  static WidgetsBinding ensureInitialized() => _instance ??= _DesktopBinding();

  late final _wheel = DesktopWheelSmoother.forBinding(
    this,
    dispatch: _handlePointerEvent,
  );

  void _handlePointerEvent(PointerEvent event) =>
      super.handlePointerEvent(event);

  @override
  void handlePointerEvent(PointerEvent event) {
    if (_wheel.handlePointerEvent(event)) return;
    super.handlePointerEvent(event);
  }
}

void main() {
  if (const bool.fromEnvironment('CORE_BACKEND_STARTUP_BENCHMARK')) {
    _startupBenchmark = _StartupBenchmark();
  }
  // Catch uncaught Dart errors so a failing async path is logged, not fatal.
  // Native backend crashes still can't be caught here.
  runZonedGuarded(
    () async {
      final binding = isDesktopPlatform && kDesktopWheelSmoothing
          ? _DesktopBinding.ensureInitialized()
          : WidgetsFlutterBinding.ensureInitialized();
      // Route Flutter framework errors and uncaught platform-dispatcher errors
      // into centralized local diagnostics without suppressing error details.
      final previousFlutterErrorHandler = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        _log.e(
          'FlutterError: ${details.exceptionAsString()}',
          details.exception,
          details.stack,
        );
        unawaited(
          AppCrashService.recordRuntimeError(details.exception, details.stack),
        );
        if (previousFlutterErrorHandler != null) {
          previousFlutterErrorHandler(details);
        } else {
          FlutterError.presentError(details);
        }
      };
      PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
        _log.e('Uncaught PlatformDispatcher error: $error', error, stack);
        unawaited(AppCrashService.recordRuntimeError(error, stack));
        return true;
      };
      // The preferences plugin answers without an Activity, so on Android
      // the load overlaps the Activity's creation.
      final preferences = SharedPreferences.getInstance();
      // Desktop: log files and the unclean-exit marker.
      unawaited(DesktopDiagnostics.initialize());
      Future<(InstallationState?, Object?)>? installMarker;
      if (Platform.isAndroid) {
        // A media service can start the engine before MainActivity registers
        // the backend and platform channels. Calls made earlier would fail or
        // never be answered, leaving extensions uninitialized. Playback has
        // its channels on the engine, so a car's media browser that started
        // the app can browse and play at once.
        if (!isActivityAttached(binding)) {
          unawaited(_startBackgroundPlayback());
        }
        await waitForActivityAttachment(binding);
        unawaited(RasterSnapshots.start());
        // Overlap the install marker IPC with preferences and orientation.
        installMarker = PlatformBridge.ensureInstallMarker()
            .then<(InstallationState?, Object?)>(
              (state) => (state, null),
              onError: (Object error) => (null, error),
            );
        // Android 15 and later enforce this; older versions stop the app
        // above the navigation bar, so no screen could reach the bottom edge.
        unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
      }
      // Avoid blocking runApp() on non-critical native IPCs:
      // - orientation, install marker, and device runtime profile run async.
      final orientation = _initializeOrientation()..ignore();
      unawaited(orientation);
      if (isDesktopPlatform) MediaKitPlaybackDeck.releaseOutputsOnExit();
      LicenseRegistry.addLicense(() async* {
        yield LicenseEntryWithLineBreaks(
          const [AppInfo.appName],
          '${AppInfo.copyright}\n\n${AppInfo.license}\n\n'
          '${await rootBundle.loadString('LICENSE')}\n\n'
          '${await rootBundle.loadString('COPYING')}',
        );
        yield LicenseEntryWithLineBreaks(const [
          'Inter',
        ], await rootBundle.loadString('assets/fonts/Inter-LICENSE.txt'));
        yield LicenseEntryWithLineBreaks(
          const ['Google Sans Flex'],
          await rootBundle.loadString(
            'assets/fonts/GoogleSansFlex-LICENSE.txt',
          ),
        );
        yield LicenseEntryWithLineBreaks(const [
          'libsmb2',
        ], await rootBundle.loadString('assets/licenses/libsmb2.txt'));
        yield LicenseEntryWithLineBreaks(const [
          'Material Color Utilities (native palette)',
          'Dart SDK (native Random compatibility)',
        ], await rootBundle.loadString('assets/licenses/native_palette.txt'));
        yield LicenseEntryWithLineBreaks(const [
          'rusqlite',
          'roxmltree',
        ], await rootBundle.loadString('assets/licenses/native_data_jobs.txt'));
        yield LicenseEntryWithLineBreaks(const [
          'Unihan (Unicode Han Database)',
          'phrase-pinyin-data',
        ], await rootBundle.loadString('assets/licenses/romanization.txt'));
        yield LicenseEntryWithLineBreaks(const [
          'FFmpeg',
        ], await rootBundle.loadString('assets/licenses/ffmpeg.txt'));
        // FFmpegKit (mobile) and the Linux and Windows FFmpeg builds.
        yield LicenseEntryWithLineBreaks(const [
          'FFmpeg',
          'FFmpegKit',
        ], await rootBundle.loadString('LICENSE'));
        if (Platform.isAndroid) {
          yield LicenseEntryWithLineBreaks(const [
            'libusb',
            'libusb1-sys',
          ], await rootBundle.loadString('assets/licenses/usb.txt'));
          yield LicenseEntryWithLineBreaks(const [
            'Oboe',
          ], await rootBundle.loadString('assets/licenses/oboe.txt'));
          yield LicenseEntryWithLineBreaks(const [
            'WavPack',
          ], await rootBundle.loadString('assets/licenses/wavpack.txt'));
          yield LicenseEntryWithLineBreaks(const [
            'libFLAC',
          ], await rootBundle.loadString('assets/licenses/flac.txt'));
        }
      });
      _startupBenchmark?.observeFirstFrame();

      final prefs = await preferences;
      final bootstrapSettings = loadBootstrapSettings(prefs);
      musicPlayerRuntime.configure(bootstrapSettings);
      if (Platform.isAndroid) {
        AudioService.setAndroidBrowserStartHandler(_startBrowserPlayback);
      }
      final bootstrapTheme = loadBootstrapThemeSettings(prefs);
      final runtimeProfile = _cachedRuntimeProfileSync(prefs);
      _configureImageCache(runtimeProfile);

      // Run non-critical install-marker & runtime profile checks after launch.
      unawaited(
        _prepareAndroidInstallationState(prefs, installMarker: installMarker),
      );
      unawaited(_resolveRuntimeProfile(prefs).then(_configureImageCache));

      runApp(
        ProviderScope(
          overrides: [
            lowEndDeviceProvider.overrideWithValue(
              runtimeProfile.disableOverscrollEffects,
            ),
            deviceSupportsBackdropBlurProvider.overrideWithValue(
              runtimeProfile.enableBackdropBlur,
            ),
            deviceSupportsLiquidGlassProvider.overrideWithValue(
              !Platform.isAndroid || runtimeProfile.enableBackdropBlur,
            ),
            initialSettingsProvider.overrideWithValue(bootstrapSettings),
            initialSafValidationProvider.overrideWithValue(null),
            initialThemeSettingsProvider.overrideWithValue(bootstrapTheme),
            initialDynamicColorsProvider.overrideWithValue(null),
          ],
          child: EagerInitialization(
            child: MusesApp(
              disableOverscrollEffects: runtimeProfile.disableOverscrollEffects,
            ),
          ),
        ),
      );
      musicPlayerRuntime.prepareCovers();
      if (Platform.isAndroid || Platform.isIOS) {
        unawaited(
          PlayerWidgetService.instance.initialize((command) async {
            await restorePersistedPlaybackSession();
            final handler = await initMusicPlayer();
            if (command == 'open') {
              await WidgetsBinding.instance.endOfFrame;
              final navigator =
                  AppNavigationService.rootNavigatorKey.currentState;
              if (navigator != null && handler.mediaItem.value != null) {
                unawaited(
                  navigator.push<void>(
                    NowPlayingRoute(child: const NowPlayingScreen()),
                  ),
                );
              }
            } else {
              await PlayerWidgetService.control(handler, command);
            }
          }),
        );
      }
    },
    (error, stack) {
      _log.e('Uncaught zone error: $error');
      unawaited(AppCrashService.recordRuntimeError(error, stack));
    },
  );
}

// Opt-in release measurement. The ordinary startup path owns initialization;
// reporting and validation happen after both measured boundaries are captured.
class _StartupBenchmark {
  void observeFirstFrame() {}
}

/// The player, its saved session and the media controls, from the stored
/// settings, for a media browser such as Android Auto that starts the app
/// without an Activity. The app shell takes the controls over once it opens.
Future<void> _startBackgroundPlayback() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    // An Activity that attached meanwhile runs the full startup instead.
    if (isActivityAttached(WidgetsBinding.instance)) return;
    final settings = loadBootstrapSettings(prefs);
    final runtime = musicPlayerRuntime
      ..configure(settings)
      ..prepareCovers();
    final l10n = appLocalizationsFor(settings.locale);
    runtime.updateStrings(
      unknownTitle: l10n.unknownTitle,
      unknownArtist: l10n.unknownArtist,
    );
    final dependencies = runtime.dependencies;
    runtime.configureBackgroundNotification(
      presentation: PlaybackNotification(
        muses: loadBootstrapThemeSettings(prefs).style == AppThemeStyle.muses,
        favoriteLabel: l10n.trackOptionAddToLoved,
        unfavoriteLabel: l10n.trackOptionRemoveFromLoved,
        shuffleOnLabel: l10n.nowPlayingShuffleOn,
        shuffleOffLabel: l10n.nowPlayingPlayInOrder,
      ),
      favorites: BackgroundFavorites(
        library: dependencies.libraryDatabase,
        history: dependencies.historyDatabase,
        collections: dependencies.collectionsDatabase,
        covers: dependencies.coverStore,
      ),
    );
    installMediaKindPlayback();
    AudioService.setAndroidBrowserStartHandler(_startBrowserPlayback);
    await _startBrowserPlayback();
  } catch (error, stack) {
    _log.e('Failed to start playback without the app open', error, stack);
  }
}

Future<void> _startBrowserPlayback() async {
  await musicPlayerRuntime.restoreSession();
  await musicPlayerRuntime.initialize();
}

/// Resolves Android TV, then the orientation, alongside the other startup
/// calls.
Future<void> _initializeOrientation() async {
  await initializeAndroidTv();
  // MainActivity.onCreate already asks phones for portrait and lets tablets
  // follow the device, as the request below would, and the router observer
  // repeats it on the first page. TV gets fixed landscape there and the user
  // landscape here.
  if (Platform.isAndroid && !isAndroidTv) return;
  await setAppOrientation();
}

const _runtimeProfileTierKey = 'runtime_profile_tier_v1';

/// Returns whether a restored-installation reset started, which may have
/// rewritten the stored settings.
Future<bool> _prepareAndroidInstallationState(
  SharedPreferences prefs, {
  Future<(InstallationState?, Object?)>? installMarker,
}) async {
  if (!Platform.isAndroid) return false;

  var resetStarted = false;
  try {
    final hasPersistedSettings = hasPersistedAppSettings(prefs);
    final InstallationState installState;
    if (installMarker != null) {
      final (state, error) = await installMarker;
      if (error != null) throw error;
      installState = state!;
    } else {
      installState = await PlatformBridge.ensureInstallMarker();
    }
    final shouldReset = shouldResetRestoredInstallation(
      hasPersistedSettings: hasPersistedSettings,
      installState: installState,
    );
    if (!shouldReset) return false;

    resetStarted = true;
    _log.w(
      'Android restored state into a fresh installation; resetting '
      'installation-bound settings',
    );
    await resetRestoredInstallationSettings(prefs);
    await prefs.remove(_runtimeProfileTierKey);
    await prefs.remove(localLibraryLastScannedAtKey);
    await AppStateDatabase.instance.clearPendingQueueAfterInstallationRestore();
  } catch (e) {
    // Startup SAF validation remains the second line of defense if an OEM or
    // bridge implementation prevents install-marker inspection.
    _log.w('Failed to inspect restored installation state: $e');
  }
  return resetStarted;
}

Future<_RuntimeProfile> _resolveRuntimeProfile(SharedPreferences prefs) async {
  final cachedTier = prefs.getString(_runtimeProfileTierKey);
  if (cachedTier != null) {
    final cached = _RuntimeProfile.fromTier(cachedTier);
    if (cached != null) return cached;
  }

  const defaults = _RuntimeProfile.standard();

  if (!Platform.isAndroid) {
    await prefs.setString(_runtimeProfileTierKey, defaults.tier);
    return defaults;
  }

  try {
    final androidInfo = await DeviceInfoPlugin().androidInfo;
    final isArm32Only = androidInfo.supported64BitAbis.isEmpty;
    final ramMb = androidInfo.physicalRamSize;
    final isLowRamDevice = androidInfo.isLowRamDevice || ramMb <= 3072;

    final _RuntimeProfile profile;
    if (isArm32Only || isLowRamDevice) {
      profile = const _RuntimeProfile.low();
    } else if (ramMb <= 4608) {
      profile = const _RuntimeProfile.mid();
    } else if (ramMb <= 6656) {
      profile = const _RuntimeProfile.standard();
    } else if (ramMb <= 10240) {
      profile = const _RuntimeProfile.high();
    } else {
      profile = const _RuntimeProfile.ultra();
    }
    await prefs.setString(_runtimeProfileTierKey, profile.tier);
    return profile;
  } catch (e) {
    debugPrint('Failed to resolve runtime profile: $e');
    return defaults;
  }
}

void _configureImageCache(_RuntimeProfile runtimeProfile) {
  final imageCache = PaintingBinding.instance.imageCache;
  // Keep memory cache bounded according to device RAM so cover-heavy pages
  // scroll smoothly without retaining excessive decoded bitmaps.
  imageCache.maximumSize = runtimeProfile.imageCacheMaximumSize;
  imageCache.maximumSizeBytes = runtimeProfile.imageCacheMaximumSizeBytes;
}

class _RuntimeProfile {
  final String tier;
  final int imageCacheMaximumSize;
  final int imageCacheMaximumSizeBytes;
  final bool disableOverscrollEffects;
  final bool enableBackdropBlur;

  const _RuntimeProfile._({
    required this.tier,
    required this.imageCacheMaximumSize,
    required this.imageCacheMaximumSizeBytes,
    required this.disableOverscrollEffects,
    required this.enableBackdropBlur,
  });

  // 2-3 GB / Android Go / 32-bit
  const _RuntimeProfile.low()
    : this._(
        tier: 'low',
        imageCacheMaximumSize: 80,
        imageCacheMaximumSizeBytes: 20 << 20,
        disableOverscrollEffects: true,
        enableBackdropBlur: true,
      );

  // 4 GB
  const _RuntimeProfile.mid()
    : this._(
        tier: 'mid',
        imageCacheMaximumSize: 140,
        imageCacheMaximumSizeBytes: 32 << 20,
        disableOverscrollEffects: false,
        enableBackdropBlur: true,
      );

  // 6 GB
  const _RuntimeProfile.standard()
    : this._(
        tier: 'standard',
        imageCacheMaximumSize: 180,
        imageCacheMaximumSizeBytes: 44 << 20,
        disableOverscrollEffects: false,
        enableBackdropBlur: true,
      );

  // 8 GB
  const _RuntimeProfile.high()
    : this._(
        tier: 'high',
        imageCacheMaximumSize: 220,
        imageCacheMaximumSizeBytes: 56 << 20,
        disableOverscrollEffects: false,
        enableBackdropBlur: true,
      );

  // 12 GB+
  const _RuntimeProfile.ultra()
    : this._(
        tier: 'ultra',
        imageCacheMaximumSize: 280,
        imageCacheMaximumSizeBytes: 72 << 20,
        disableOverscrollEffects: false,
        enableBackdropBlur: true,
      );

  static _RuntimeProfile? fromTier(String tier) => switch (tier) {
    'low' => const _RuntimeProfile.low(),
    'mid' => const _RuntimeProfile.mid(),
    'standard' => const _RuntimeProfile.standard(),
    'high' => const _RuntimeProfile.high(),
    'ultra' => const _RuntimeProfile.ultra(),
    _ => null,
  };
}

_RuntimeProfile _cachedRuntimeProfileSync(SharedPreferences prefs) {
  final cached = prefs.getString(_runtimeProfileTierKey);
  if (cached != null) {
    final parsed = _RuntimeProfile.fromTier(cached);
    if (parsed != null) return parsed;
  }
  return const _RuntimeProfile.standard();
}

class EagerInitialization extends ConsumerStatefulWidget {
  const EagerInitialization({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<EagerInitialization> createState() =>
      _EagerInitializationState();
}

class _EagerInitializationState extends ConsumerState<EagerInitialization>
    with WidgetsBindingObserver {
  ProviderSubscription<bool>? _localLibraryEnabledSub;
  Timer? _localLibraryWarmupTimer;
  bool _localLibraryWarmupScheduled = false;
  bool _autoScanTriggeredOnLaunch = false;
  DesktopDeepLinks? _desktopDeepLinks;
  ProviderSubscription<Object?>? _stationMovesSub;
  void Function()? _browserStartsUndo;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _logRefreshRate();
      unawaited(TrackArtworkFolder.instance.initialize());
      if (isDesktopPlatform) {
        _desktopDeepLinks = DesktopDeepLinks()..start();
        listenDesktopWindowFullScreen();
        bindDesktopFullScreenLyrics();
      }
      _initializeAppServices();
      _initializeDeferredProviders();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    CoverCacheManager.stopMaintenance();
    _localLibraryEnabledSub?.close();
    _localLibraryWarmupTimer?.cancel();
    unawaited(_desktopDeepLinks?.dispose());
    _stationMovesSub?.close();
    _browserStartsUndo?.call();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    _logRefreshRate();
    refreshAppOrientationForDisplay();
  }

  double? _loggedRefreshRate;

  /// Notes the refresh rate the device gives the app, each time it changes,
  /// so a report of choppy motion shows whether the phone held the app at
  /// 60 Hz.
  void _logRefreshRate() {
    if (!mounted) return;
    final rate = displayOf(View.maybeOf(context))?.refreshRate;
    if (rate == null || rate == _loggedRefreshRate) return;
    _loggedRefreshRate = rate;
    _log.i('Display refresh rate: ${rate.toStringAsFixed(0)} Hz');
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _logRefreshRate();
      if (TrackArtworkFolder.instance.enabled) {
        unawaited(TrackArtworkFolder.instance.refresh());
      }
      CoverCacheManager.scheduleMaintenance();
      _maybeAutoScanLocalLibrary();
      if (ref.read(localLibraryProvider.exists)) {
        unawaited(
          ref
              .read(localLibraryProvider.notifier)
              .refreshSourceAvailability(scanReconnected: true),
        );
      }
    } else if (state == AppLifecycleState.paused) {
      CoverCacheManager.stopMaintenance();
      MusesAlbumPick.clearSoftCache();
      PaintingBinding.instance.imageCache.clearLiveImages();
      unawaited(shrinkAllAppDatabases());
      unawaited(PlatformBridge.releaseNativeMemory());
    }
  }

  @override
  void didHaveMemoryPressure() {
    // OS memory pressure: drop decoded bitmaps and reconstructable caches
    // (disk caches stay intact) and ask native/SQLite backends to shrink.
    final imageCache = PaintingBinding.instance.imageCache;
    imageCache.clear();
    imageCache.clearLiveImages();
    MusesAlbumPick.clearSoftCache();
    NowPlayingScreen.clearCoverDimCache();
    CoverPalette.clearMemoryCache();
    FFmpegProbe.clearCache();
    if (CoverCacheManager.isInitialized) {
      CoverCacheManager.instance.store.emptyMemoryCache();
    }
    unawaited(shrinkAllAppDatabases());
    unawaited(PlatformBridge.releaseNativeMemory(underPressure: true));
  }

  void _initializeDeferredProviders() {
    _maybeScheduleLocalLibraryWarmup(
      ref.read(
        settingsProvider.select((settings) => settings.localLibraryEnabled),
      ),
    );

    _localLibraryEnabledSub = ref.listenManual<bool>(
      settingsProvider.select((settings) => settings.localLibraryEnabled),
      (previous, next) {
        if (next == true) {
          _maybeScheduleLocalLibraryWarmup(true);
        }
      },
    );
  }

  Timer _scheduleProviderWarmup(Duration delay, VoidCallback action) {
    return Timer(delay, () {
      if (!mounted) return;
      action();
    });
  }

  void _maybeScheduleLocalLibraryWarmup(bool enabled) {
    if (!enabled || _localLibraryWarmupScheduled) return;
    _localLibraryWarmupScheduled = true;
    // Load previously indexed local library immediately so Home & Library
    // show songs right away without blocking startup.
    ref.read(localLibraryProvider);
    if (!_autoScanTriggeredOnLaunch) {
      _autoScanTriggeredOnLaunch = true;
      _localLibraryWarmupTimer = _scheduleProviderWarmup(
        const Duration(seconds: 3),
        () {
          if (mounted) unawaited(_maybeAutoScanLocalLibrary());
        },
      );
    }
  }

  Future<void> _maybeAutoScanLocalLibrary() async {
    if (!mounted) return;

    final settings = ref.read(settingsProvider);
    if (!settings.localLibraryEnabled) return;
    if (settings.localLibraryAutoScan == 'off') return;

    final libraryState = ref.read(localLibraryProvider);
    if (libraryState.isScanning) return;

    final now = DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    final pendingSourceId = prefs.getString(localLibraryActiveScanSourceKey);
    if (pendingSourceId != null && pendingSourceId.trim().isNotEmpty) {
      await ref
          .read(localLibraryProvider.notifier)
          .startSourceScan(
            pendingSourceId.trim(),
            notify: prefs.getBool(localLibraryActiveScanNotifyKey) ?? true,
          );
      return;
    }
    final lastScanned = readLocalLibraryLastScannedAt(prefs);

    if (lastScanned != null) {
      final elapsed = now.difference(lastScanned);

      switch (settings.localLibraryAutoScan) {
        case 'on_open':
          if (elapsed.inMinutes < 10) return;
          break;
        case 'daily':
          if (elapsed.inHours < 24) return;
          break;
        case 'weekly':
          if (elapsed.inDays < 7) return;
          break;
        default:
          return;
      }
    }

    await ref.read(localLibraryProvider.notifier).scanAllSources(notify: false);
  }

  Future<void> _initializeAppServices() async {
    try {
      await Future.wait([
        NotificationService().initialize(),
        AudioFileOpenService.instance.initialize(),
      ]);
    } catch (e) {
      debugPrint('Failed to initialize app services: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
