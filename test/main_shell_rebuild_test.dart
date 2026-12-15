import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:muses/l10n/app_localizations.dart';
import 'package:muses/controllers/open_audio_controller.dart';
import 'package:muses/services/audio_file_open_service.dart';
import 'package:muses/services/platform_bridge.dart'
    show IosSecurityScopedAccess;
import 'package:muses/models/download_item.dart';
import 'package:muses/models/settings.dart';
import 'package:muses/models/track.dart';
import 'package:muses/providers/download_queue_provider.dart';
import 'package:muses/providers/explore_provider.dart';
import 'package:muses/providers/extension_provider.dart';
import 'package:muses/providers/library_collections_provider.dart';
import 'package:muses/providers/local_library_provider.dart';
import 'package:muses/providers/music_player_provider.dart';
import 'package:muses/providers/recent_access_provider.dart';
import 'package:muses/providers/repo_provider.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/providers/system_volume_provider.dart';
import 'package:muses/screens/home_tab.dart';
import 'package:muses/screens/main_shell.dart';
import 'package:muses/widgets/profile_avatar.dart';
import 'package:muses/features/podcasts/presentation/screens/podcast_show_screen.dart';
import 'package:muses/screens/queue_tab.dart';
import 'package:muses/screens/settings/settings_tab.dart';
import 'package:muses/services/share_intent_service.dart';
import 'package:muses/services/shell_navigation_service.dart';
import 'package:muses/theme/app_theme.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/theme/player_artwork_theme.dart';
import 'package:muses/widgets/desktop/desktop_commands.dart';
import 'package:muses/widgets/desktop/desktop_navigation.dart';
import 'package:muses/widgets/desktop/desktop_window.dart';
import 'package:muses/widgets/expressive_navigation_bar.dart';
import 'package:muses/widgets/mini_player.dart';
import 'package:muses/widgets/muses_bottom_bar.dart';
import 'package:muses/widgets/muses_page_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const backend = MethodChannel('com.musesapp.muses/backend');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late SchedulingStrategy schedulingStrategy;
  final opened = <List<String>>[];

  setUp(() {
    opened.clear();
    AudioFileOpenService.instance.takePending();
    schedulingStrategy = SchedulerBinding.instance.schedulingStrategy;
    // Idle tab preloads otherwise poll between frames under fake time.
    SchedulerBinding.instance.schedulingStrategy =
        ({required priority, required scheduler}) => true;
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(backend, (_) async => null);
    desktopSidebarCollapsed.value = false;
    desktopSidebarLink.value = null;
  });
  tearDown(() {
    SchedulerBinding.instance.schedulingStrategy = schedulingStrategy;
    messenger.setMockMethodCallHandler(backend, null);
    debugDesktopTitleBarInContentOverride = null;
    desktopSidebarCollapsed.value = false;
    desktopSidebarLink.value = null;
  });

  late _Queue queue;
  late _Repo repo;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> pumpShell(
    WidgetTester tester, {
    required bool desktop,
    required bool muses,
    Stream<MediaItem?>? items,
    ValueNotifier<bool>? style,
    AppSettings settings = const AppSettings(
      showRadioTab: false,
      searchProvider: 'example',
      hasSearchedBefore: true,
    ),
  }) async {
    // Whether the Muses style is on; a test may change it while it runs.
    final musesStyle = style ?? ValueNotifier(muses);
    if (style == null) addTearDown(musesStyle.dispose);
    debugDesktopTitleBarInContentOverride = false;
    tester.view.physicalSize = desktop
        ? const Size(1280, 800)
        : const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => const MainShell())],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialSettingsProvider.overrideWithValue(settings),
          settingsProvider.overrideWith(_Settings.new),
          openAudioControllerProvider.overrideWith(() => _OpenAudio(opened)),
          extensionProvider.overrideWith(_Extensions.new),
          exploreProvider.overrideWith(_Explore.new),
          downloadHistoryProvider.overrideWith(_History.new),
          recentAccessProvider.overrideWith(_Recent.new),
          localLibraryProvider.overrideWith(_Local.new),
          libraryCollectionsProvider.overrideWith(_Collections.new),
          downloadQueueProvider.overrideWith(() => queue = _Queue()),
          repoProvider.overrideWith(() => repo = _Repo()),
          currentMediaItemProvider.overrideWithBuild(
            (ref, notifier) => items ?? Stream.value(null),
          ),
          playbackStateProvider.overrideWith(
            (ref) => Stream.value(PlaybackState()),
          ),
          if (items != null)
            musicPlayerControllerProvider.overrideWithValue(_Controller()),
          systemVolumeProvider.overrideWith((ref) => Stream.value(0.5)),
          desktopSidebarPlaylistsProvider.overrideWithValue(const []),
          desktopSidebarProfileProvider.overrideWithValue(null),
        ],
        child: ValueListenableBuilder<bool>(
          valueListenable: musesStyle,
          builder: (context, muses, _) => MaterialApp.router(
            theme: muses ? MusesTheme.build(Brightness.dark) : AppTheme.dark(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
          ),
        ),
      ),
    );
    await tester.pump();
    await settle(tester);
  }

  for (final muses in [false, true]) {
    for (final (tab, key) in [
      (StartupTab.search, ShellNavigationService.homeTabNavigatorKey),
      (StartupTab.library, ShellNavigationService.libraryTabNavigatorKey),
      (StartupTab.radio, ShellNavigationService.radioTabNavigatorKey),
    ]) {
      testWidgets(
        'starts on ${tab.name} and stays there when the preference changes (Muses: $muses)',
        (tester) async {
          await pumpShell(
            tester,
            desktop: tab == StartupTab.library,
            muses: muses,
            settings: AppSettings(
              startupTab: tab,
              showExtensionStore: muses,
              showRadioTab: tab == StartupTab.radio || muses,
              searchProvider: 'example',
              hasSearchedBefore: true,
            ),
          );
          expect(key.currentState, isNotNull);
          expect(
            ShellNavigationService.activeTabNavigator(),
            same(key.currentState),
          );
          expect(
            tab == StartupTab.search
                ? find
                      .byWidgetPredicate(
                        (widget) =>
                            widget is HomeTab &&
                            widget.mode == HomeTabMode.search,
                      )
                      .hitTestable()
                : find.byKey(ValueKey('tab-${tab.name}')).last.hitTestable(),
            findsOneWidget,
          );
          expect(ShellNavigationService.canNavigateBack, isFalse);
          if (tab == StartupTab.search) {
            expect(key.currentState!.canPop(), isTrue);
          }
          // Muses ends Search's title line with the profile too.
          if (tab == StartupTab.search) {
            expect(find.byType(HomeProfileButton).hitTestable(), findsNothing);
          }

          final container = ProviderScope.containerOf(
            tester.element(find.byType(MainShell)),
          );
          await container
              .read(settingsProvider.notifier)
              .setStartupTab(StartupTab.home);
          await settle(tester);
          expect(
            ShellNavigationService.activeTabNavigator(),
            same(key.currentState),
          );
        },
      );
    }
  }

  for (final externalPlayer in [false, true]) {
    testWidgets(
      'a hidden Radio startup tab opens Home (external player: $externalPlayer)',
      (tester) async {
        await pumpShell(
          tester,
          desktop: false,
          muses: false,
          settings: AppSettings(
            startupTab: StartupTab.radio,
            showRadioTab: externalPlayer,
            playerMode: externalPlayer ? 'external' : 'internal',
            searchProvider: 'example',
            hasSearchedBefore: true,
          ),
        );
        expect(find.byKey(const ValueKey('tab-radio')), findsNothing);
        expect(
          find.byKey(const ValueKey('tab-home')).last.hitTestable(),
          findsOneWidget,
        );
        expect(ShellNavigationService.canNavigateBack, isFalse);
      },
    );
  }

  /// Opens Library, pushes a probe page there and returns to Home, so the
  /// Library tab is mounted, hidden and holds a pushed page.
  Future<List<int>> pushProbeInLibrary(WidgetTester tester) async {
    final builds = [0];
    ShellNavigationService.requestTab(ShellTab.library);
    await settle(tester);
    expect(find.byType(QueueTab), findsOneWidget);
    unawaited(
      ShellNavigationService.libraryTabNavigatorKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => _ProbePage(builds)),
      ),
    );
    await settle(tester);
    ShellNavigationService.requestTab(ShellTab.home);
    await settle(tester);
    expect(builds.single, greaterThan(0));
    expect(
      ShellNavigationService.activeTabNavigator(),
      same(ShellNavigationService.homeTabNavigatorKey.currentState),
    );
    expect(find.byType(_ProbePage, skipOffstage: false), findsOneWidget);
    return builds;
  }

  /// The widgets MainShell creates on every build (its tab navigators),
  /// the Navigators those build, and the tab root pages the routes build.
  /// An unchanged instance means its parent did not build again.
  List<Widget> shellAndPages(WidgetTester tester) => [
    for (final key in const ['tab-home', 'tab-library'])
      tester.widget(find.byKey(ValueKey(key), skipOffstage: false).last),
    ...tester.widgetList(find.byType(Navigator, skipOffstage: false)),
    ...tester.widgetList(find.byType(HomeTab, skipOffstage: false)),
    tester.widget(find.byType(QueueTab, skipOffstage: false)),
  ];

  void expectSameInstances(List<Widget> before, List<Widget> after) {
    expect(after, hasLength(before.length));
    for (var i = 0; i < before.length; i++) {
      expect(after[i], same(before[i]), reason: '${before[i]}');
    }
  }

  for (final desktop in [true, false]) {
    for (final muses in [false, true]) {
      final platform = desktop ? 'desktop' : 'phone';
      final style = muses ? 'Muses' : 'Material';

      testWidgets('resizing rebuilds no shell, route or page ($platform, '
          '$style)', (tester) async {
        await pumpShell(tester, desktop: desktop, muses: muses);
        final probeBuilds = await pushProbeInLibrary(tester);
        final builds = probeBuilds.single;
        final before = shellAndPages(tester);

        final start = tester.view.physicalSize;
        for (var frame = 1; frame <= 10; frame++) {
          tester.view.physicalSize = start + Offset(frame * 12, frame * -6);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await settle(tester);

        expect(probeBuilds.single, builds);
        expectSameInstances(before, shellAndPages(tester));
        expect(tester.takeException(), isNull);
      });

      testWidgets('switching tabs rebuilds no page of a tab ($platform, '
          '$style)', (tester) async {
        await pumpShell(tester, desktop: desktop, muses: muses);
        final probeBuilds = await pushProbeInLibrary(tester);
        final builds = probeBuilds.single;
        List<Widget> pages() => [
          ...tester.widgetList(find.byType(HomeTab, skipOffstage: false)),
          tester.widget(find.byType(_ProbePage, skipOffstage: false)),
        ];
        final before = pages();

        for (final tab in [
          ShellTab.library,
          ShellTab.settings,
          ShellTab.home,
        ]) {
          ShellNavigationService.requestTab(tab);
          await settle(tester);
        }

        expect(probeBuilds.single, builds);
        expectSameInstances(before, pages());
        expect(tester.takeException(), isNull);
      });

      for (final (badge, setCount) in <(String, void Function(int))>[
        ('download', (count) => queue.setQueued(count)),
        ('Store update', (count) => repo.setUpdates(count)),
      ]) {
        testWidgets(
          'a legacy $badge count change leaves Android navigation and pages unchanged '
          '($platform, $style)',
          (tester) async {
            await pumpShell(tester, desktop: desktop, muses: muses);
            final container = ProviderScope.containerOf(
              tester.element(find.byType(MainShell)),
            );
            container.read(repoProvider);
            container.read(downloadQueueProvider);
            final probeBuilds = await pushProbeInLibrary(tester);
            final builds = probeBuilds.single;
            final before = shellAndPages(tester);
            expect(find.text('3'), findsNothing);

            setCount(3);
            await settle(tester);
            expect(find.text('3'), findsNothing);

            setCount(2);
            await settle(tester);
            expect(find.text('3'), findsNothing);
            expect(find.text('2'), findsNothing);

            expect(probeBuilds.single, builds);
            expectSameInstances(before, shellAndPages(tester));
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final desktop in [true, false]) {
    for (final muses in [false, true]) {
      testWidgets('Library learns each switch to and from its tab '
          '(${desktop ? 'desktop' : 'phone'}, '
          '${muses ? 'Muses' : 'Material'})', (tester) async {
        await pumpShell(tester, desktop: desktop, muses: muses);
        bool libraryActive() => tester
            .widget<QueueTab>(find.byType(QueueTab, skipOffstage: false))
            .tabActive!
            .value;

        for (var round = 0; round < 2; round++) {
          ShellNavigationService.requestTab(ShellTab.library);
          await settle(tester);
          expect(libraryActive(), isTrue);
          ShellNavigationService.requestTab(ShellTab.home);
          await settle(tester);
          expect(libraryActive(), isFalse);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  /// The tab view's fade and the page it shows. The shell's PageView is the
  /// first in the tree; Library holds its own.
  Finder tabView() => find.byType(PageView).first;
  double tabOpacity(WidgetTester tester) => tester
      .widget<FadeTransition>(
        find
            .ancestor(of: tabView(), matching: find.byType(FadeTransition))
            .first,
      )
      .opacity
      .value;
  double? tabPage(WidgetTester tester) =>
      tester.widget<PageView>(tabView()).controller!.page;

  testWidgets(
    'Android file-open events use the existing player controller once',
    (tester) async {
      AudioFileOpenService.instance.receive(['content://audio/one.flac']);
      await pumpShell(tester, desktop: false, muses: true);
      expect(opened, [
        ['content://audio/one.flac'],
      ]);
      AudioFileOpenService.instance.receive([
        'content://audio/two.flac',
        'content://audio/three.flac',
      ]);
      await settle(tester);
      expect(opened.last, [
        'content://audio/two.flac',
        'content://audio/three.flac',
      ]);
      expect(opened.length, 2);
      ShellNavigationService.requestTab(ShellTab.library);
      await settle(tester);
      expect(opened.length, 2);
      await tester.pumpWidget(const SizedBox());
      AudioFileOpenService.instance.receive(['content://audio/four.flac']);
      await pumpShell(tester, desktop: false, muses: true);
      expect(opened, [
        ['content://audio/one.flac'],
        ['content://audio/two.flac', 'content://audio/three.flac'],
        ['content://audio/four.flac'],
      ]);
    },
  );

  testWidgets('a feed received before shell startup is consumed once', (
    tester,
  ) async {
    final shares = ShareIntentService();
    shares.injectUrl('https://example.com/show.xml');
    await pumpShell(tester, desktop: false, muses: true);
    await settle(tester);
    expect(
      tester.widget<PodcastShowScreen>(find.byType(PodcastShowScreen)).feedUrl,
      'https://example.com/show.xml',
    );
    expect(shares.consumePendingUrl(), isNull);
    await tester.pumpWidget(const SizedBox());
    await pumpShell(tester, desktop: false, muses: true);
    await settle(tester);
    expect(find.byType(PodcastShowScreen), findsNothing);
  });

  for (final muses in [false, true]) {
    testWidgets('a shared podcast feed opens its show on the open tab '
        '(${muses ? 'Muses' : 'Material'})', (tester) async {
      await pumpShell(tester, desktop: false, muses: muses);
      // The service keeps the link for a shell that starts later.
      addTearDown(ShareIntentService().consumePendingUrl);
      ShareIntentService().injectUrl('feed://example.com/show/rss');
      await settle(tester);
      await settle(tester);
      final show = tester.widget<PodcastShowScreen>(
        find.byType(PodcastShowScreen),
      );
      expect(show.feedUrl, 'http://example.com/show/rss');
      // Radio is off, so Home, the open tab, holds the page.
      expect(
        ShellNavigationService.homeTabNavigatorKey.currentState!.canPop(),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a desktop style change keeps the page of the marked '
      'destination', (tester) async {
    final style = ValueNotifier(true);
    addTearDown(style.dispose);
    await pumpShell(tester, desktop: true, muses: true, style: style);
    ShellNavigationService.requestTab(ShellTab.settings);
    await settle(tester);
    expect(find.byType(SettingsTab).hitTestable(), findsOneWidget);

    // Material builds its pager anew; it must open on Settings, not Home.
    style.value = false;
    await settle(tester);
    await settle(tester);
    expect(find.byType(SettingsTab).hitTestable(), findsOneWidget);
    expect(find.byType(HomeTab).hitTestable(), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('trying the Muses style on a phone and coming back returns to '
      'Settings', (tester) async {
    final style = ValueNotifier(false);
    addTearDown(style.dispose);
    await pumpShell(tester, desktop: false, muses: false, style: style);
    ShellNavigationService.requestTab(ShellTab.settings);
    await settle(tester);
    expect(find.byType(SettingsTab).hitTestable(), findsOneWidget);

    // Muses phones have no Settings destination, so Home shows meanwhile.
    style.value = true;
    await settle(tester);
    style.value = false;
    await settle(tester);
    await settle(tester);
    expect(find.byType(SettingsTab).hitTestable(), findsOneWidget);

    // A tab opened in between is where the person is; it stays.
    style.value = true;
    await settle(tester);
    ShellNavigationService.requestTab(ShellTab.library);
    await settle(tester);
    style.value = false;
    await settle(tester);
    await settle(tester);
    expect(find.byType(SettingsTab).hitTestable(), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final desktop in [true, false]) {
    final platform = desktop ? 'desktop' : 'phone';
    testWidgets('Material destinations fade through instead of sliding '
        '($platform)', (tester) async {
      await pumpShell(tester, desktop: desktop, muses: false);
      expect(tabOpacity(tester), 1);

      ShellNavigationService.requestTab(ShellTab.library);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      // The page shown fades out first.
      expect(tabPage(tester), 0.0);
      final leaving = tabOpacity(tester);
      expect(leaving, inExclusiveRange(0, 1));
      await tester.pump(const Duration(milliseconds: 32));
      expect(tabPage(tester), 0.0);
      expect(tabOpacity(tester), lessThan(leaving));
      // Then the new page fades in.
      await tester.pump(const Duration(milliseconds: 60));
      expect(tabPage(tester), 1.0);
      final entering = tabOpacity(tester);
      expect(entering, lessThan(1));
      await tester.pump(const Duration(milliseconds: 32));
      expect(tabPage(tester), 1.0);
      expect(tabOpacity(tester), greaterThan(entering));
      await settle(tester);
      expect(tabPage(tester), 1.0);
      expect(tabOpacity(tester), 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a destination change during the fade in fades out from '
        'where it is ($platform)', (tester) async {
      await pumpShell(tester, desktop: desktop, muses: false);
      ShellNavigationService.requestTab(ShellTab.library);
      await tester.pump();
      // Past the fade out and partly into the fade in.
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 48));
      expect(tabPage(tester), 1.0);
      final shown = tabOpacity(tester);
      expect(shown, inExclusiveRange(0.05, 1));

      ShellNavigationService.requestTab(ShellTab.home);
      await tester.pump();
      // The page does not start again from nothing, nor jump yet.
      expect(tabPage(tester), 1.0);
      expect(tabOpacity(tester), closeTo(shown, 0.001));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tabOpacity(tester), lessThan(shown));
      await settle(tester);
      expect(tabPage(tester), 0.0);
      expect(tabOpacity(tester), 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reduced motion switches Material destinations at once '
        '($platform)', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pumpShell(tester, desktop: desktop, muses: false);

      ShellNavigationService.requestTab(ShellTab.library);
      await tester.pump();
      expect(tabPage(tester), 1.0);
      expect(tabOpacity(tester), 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('rapid Material destination changes settle on the last one '
        '($platform)', (tester) async {
      await pumpShell(tester, desktop: desktop, muses: false);
      ShellNavigationService.requestTab(ShellTab.library);
      await settle(tester);
      final home = tester.state(find.byType(HomeTab, skipOffstage: false));
      final library = tester.state(find.byType(QueueTab, skipOffstage: false));

      // Two requests in one frame, then one per frame mid-fade.
      ShellNavigationService.requestTab(ShellTab.settings);
      ShellNavigationService.requestTab(ShellTab.home);
      await tester.pump();
      for (final tab in [ShellTab.library, ShellTab.settings, ShellTab.home]) {
        ShellNavigationService.requestTab(tab);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await settle(tester);

      expect(tabPage(tester), 0.0);
      expect(tabOpacity(tester), 1);
      // One page paints at rest; the others keep their state offstage.
      expect(find.byType(HomeTab), findsOneWidget);
      expect(find.byType(QueueTab), findsNothing);
      expect(
        tester.state(find.byType(HomeTab, skipOffstage: false)),
        same(home),
      );
      expect(
        tester.state(find.byType(QueueTab, skipOffstage: false)),
        same(library),
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final muses in [true, false]) {
    final opens = muses
        ? 'Muses opens a page sheet once'
        : 'Material switches to the tab';
    testWidgets('Settings on a phone: $opens', (tester) async {
      await pumpShell(tester, desktop: false, muses: muses);
      ShellNavigationService.requestTab(ShellTab.settings);
      await settle(tester);
      await settle(tester);
      if (muses) {
        expect(find.byType(MusesPageSheetHeader), findsOneWidget);
        // A second request while the sheet is open does nothing.
        ShellNavigationService.requestTab(ShellTab.settings);
        await settle(tester);
        expect(find.byType(MusesPageSheetHeader), findsOneWidget);
        expect(find.byType(SettingsTab), findsOneWidget);
      } else {
        expect(find.byType(MusesPageSheetHeader), findsNothing);
        expect(find.byType(SettingsTab), findsOneWidget);
        expect(find.byType(HomeTab), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the Radio tab takes the place of Settings on a Material phone '
      'and gives it back', (tester) async {
    await pumpShell(tester, desktop: false, muses: false);
    final bar = find.byType(ExpressiveNavigationBar);
    Finder destination(String label) =>
        find.descendant(of: bar, matching: find.text(label));
    final settings = ProviderScope.containerOf(
      tester.element(find.byType(MainShell)),
    ).read(settingsProvider.notifier);
    // Off by default: Settings is in the bar and Home has no profile button.
    expect(destination('Settings'), findsOneWidget);
    expect(destination('Radio'), findsNothing);
    expect(find.byType(HomeProfileButton), findsNothing);
    ShellNavigationService.requestTab(ShellTab.settings);
    await settle(tester);
    expect(find.byType(SettingsTab).hitTestable(), findsOneWidget);

    // Switched on from Settings: its tab is gone, so Home shows meanwhile.
    settings.setShowRadioTab(true);
    await settle(tester);
    await settle(tester);
    expect(destination('Settings'), findsNothing);
    expect(destination('Radio'), findsOneWidget);
    expect(find.byType(HomeTab).hitTestable(), findsOneWidget);
    expect(find.byType(HomeProfileButton), findsOneWidget);
    // Settings now opens as a page, once.
    ShellNavigationService.requestTab(ShellTab.settings);
    await settle(tester);
    ShellNavigationService.requestTab(ShellTab.settings);
    await settle(tester);
    expect(find.byType(SettingsTab).hitTestable(), findsOneWidget);
    expect(find.byType(HomeTab).hitTestable(), findsNothing);
    Navigator.of(tester.element(find.byType(SettingsTab))).pop();
    await settle(tester);

    // Switched off again without leaving Home: back on the Settings tab.
    settings.setShowRadioTab(false);
    await settle(tester);
    await settle(tester);
    expect(destination('Radio'), findsNothing);
    expect(find.byType(SettingsTab).hitTestable(), findsOneWidget);
    expect(find.byType(HomeProfileButton), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tab opened on purpose stays when Radio goes away', (
    tester,
  ) async {
    await pumpShell(tester, desktop: false, muses: false);
    final settings = ProviderScope.containerOf(
      tester.element(find.byType(MainShell)),
    ).read(settingsProvider.notifier);
    settings.setShowRadioTab(true);
    await settle(tester);
    ShellNavigationService.requestTab(ShellTab.search);
    await settle(tester);
    final search = ShellNavigationService.activeTabNavigator();
    expect(search, isNotNull);

    settings.setShowRadioTab(false);
    await settle(tester);
    await settle(tester);
    expect(ShellNavigationService.activeTabNavigator(), same(search));
    expect(find.byType(SettingsTab).hitTestable(), findsNothing);
    expect(tester.takeException(), isNull);
  });

  /// The widget [type]'s state built last; a new instance means its state
  /// built again.
  Widget builtBy(WidgetTester tester, Type type) {
    late Widget child;
    tester
        .element(find.byType(type, skipOffstage: false).first)
        .visitChildElements((element) => child = element.widget);
    return child;
  }

  for (final desktop in [true, false]) {
    for (final muses in [false, true]) {
      testWidgets('a switch of tab builds neither Home nor Library again '
          '(${desktop ? 'desktop' : 'phone'}, '
          '${muses ? 'Muses' : 'Material'})', (tester) async {
        await pumpShell(tester, desktop: desktop, muses: muses);
        ShellNavigationService.requestTab(ShellTab.library);
        await settle(tester);
        ShellNavigationService.requestTab(ShellTab.home);
        await settle(tester);
        final home = builtBy(tester, HomeTab);
        final library = builtBy(tester, QueueTab);

        for (final tab in [
          ShellTab.library,
          ShellTab.settings,
          ShellTab.home,
        ]) {
          ShellNavigationService.requestTab(tab);
          await settle(tester);
        }

        expect(builtBy(tester, HomeTab), same(home));
        expect(builtBy(tester, QueueTab), same(library));
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'Android tablet resizing preserves Home and hidden Library state',
    (tester) async {
      await pumpShell(tester, desktop: true, muses: false);
      ShellNavigationService.requestTab(ShellTab.library);
      await settle(tester);
      ShellNavigationService.requestTab(ShellTab.home);
      await settle(tester);
      final home = tester.state(find.byType(HomeTab, skipOffstage: false));
      final library = tester.state(find.byType(QueueTab, skipOffstage: false));
      final initialWidth = MediaQuery.sizeOf(tester.element(find.byType(HomeTab))).width;
    for (var frame = 1; frame <= 10; frame++) {
        tester.view.physicalSize = Size(1280.0 + frame * 12, 800.0 - frame * 4);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await settle(tester);
      expect(
        tester.state(find.byType(HomeTab, skipOffstage: false)),
        same(home),
      );
      expect(
        tester.state(find.byType(QueueTab, skipOffstage: false)),
        same(library),
      );
      ShellNavigationService.requestTab(ShellTab.library);
      await settle(tester);
      expect(tester.state(find.byType(QueueTab)), same(library));
      final size = MediaQuery.sizeOf(tester.element(find.byType(QueueTab)));
      expect(size.width, initialWidth + 120);
      expect(size.height, 760);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Android rejects removed desktop sidebar links without changing destination',
    (tester) async {
      await pumpShell(tester, desktop: true, muses: false);
      ShellNavigationService.requestTab(ShellTab.library);
      await settle(tester);
      final library = tester.state(find.byType(QueueTab));
      expect(
        ShellNavigationService.requestLibraryLink(
          DesktopSidebarLink.allPlaylistsId,
        ),
        isFalse,
      );
      await settle(tester);
      expect(tester.state(find.byType(QueueTab)), same(library));
      expect(find.byType(DesktopShellLayout), findsNothing);
      expect(tabOpacity(tester), 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final muses in [false, true]) {
    testWidgets('a phone turned into a tablet still swaps the bar for the '
        'rail (${muses ? 'Muses' : 'Material'})', (tester) async {
      await pumpShell(tester, desktop: false, muses: muses);
      unawaited(
        ShellNavigationService.homeTabNavigatorKey.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => _ProbePage([0])),
        ),
      );
      await settle(tester);
      final probe = tester.element(find.byType(_ProbePage));
      final bar = find.byType(muses ? MusesBottomBar : ExpressiveNavigationBar);
      expect(bar, findsOneWidget);
      expect(find.byType(ExpressiveNavigationRail), findsNothing);

      // Past both styles' rail breakpoints.
      tester.view.physicalSize = const Size(1500, 1000);
      await settle(tester);

      expect(find.byType(ExpressiveNavigationRail), findsOneWidget);
      expect(bar, findsNothing);
      // The tab pages moved with the tab view instead of starting over.
      expect(tester.element(find.byType(_ProbePage)), same(probe));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a song change swaps the Material bar scheme at once and fades '
      'only its fills', (tester) async {
    final a = ColorScheme.fromSeed(
      seedColor: Colors.teal,
      brightness: Brightness.dark,
    );
    final b = ColorScheme.fromSeed(
      seedColor: Colors.red,
      brightness: Brightness.dark,
    );
    PlayerArtworkTheme.debugPalette = _Palette({
      '/covers/a.jpg': a,
      '/covers/b.jpg': b,
    });
    addTearDown(() => PlayerArtworkTheme.debugPalette = null);
    final items = StreamController<MediaItem?>.broadcast();
    addTearDown(items.close);
    await pumpShell(tester, desktop: false, muses: false, items: items.stream);
    MediaItem song(String id) => MediaItem(
      id: id,
      title: 'Song $id',
      artist: 'Artist',
      duration: const Duration(minutes: 3),
      artUri: Uri.file('/covers/$id.jpg'),
    );
    items.add(song('a'));
    await settle(tester);

    final bar = find.byType(ExpressiveNavigationBar);
    final mini = find
        .descendant(of: find.byType(MiniPlayer), matching: find.byType(InkWell))
        .first;
    ColorScheme scheme() => Theme.of(tester.element(bar)).colorScheme;
    // The fills of the navigation bar and of the mini player above it.
    List<Color> fills() => [
      for (final part in [bar, mini])
        tester
            .widget<ColoredBox>(
              find
                  .descendant(
                    of: find
                        .ancestor(
                          of: part,
                          matching: find.byType(PlayerArtworkSurface),
                        )
                        .first,
                    matching: find.byType(ColoredBox),
                  )
                  .first,
            )
            .color,
    ];
    expect(scheme(), a);
    final from = fills();

    items.add(song('b'));
    // The first frame takes the new track, the next one builds with it.
    await tester.pump();
    await tester.pump();
    expect(scheme(), b);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(scheme(), b);
    }
    final moving = fills();
    await settle(tester);
    final to = fills();
    for (var i = 0; i < 2; i++) {
      expect(to[i], isNot(from[i]));
      expect(moving[i], isNot(from[i]));
      expect(moving[i], isNot(to[i]));
    }
    // At rest both are the dark group tint over the new cover's surface, at
    // the bar's opacity.
    final tinted = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.08),
      b.surface,
    );
    expect(to, everyElement(tinted.withValues(alpha: tinted.a * 0.72)));
    expect(tester.takeException(), isNull);
  });
}

/// Answers each cover's scheme at once, without decoding an image.
class _Palette extends PlayerArtworkPalette {
  const _Palette(this.schemes);

  final Map<String, ColorScheme> schemes;

  @override
  ColorScheme? peek(String source, Brightness brightness) => schemes[source];

  @override
  Future<ColorScheme?> resolve(String source, Brightness brightness) =>
      Future.value(schemes[source]);
}

class _Controller implements MusicPlayerController {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A page that reads neither the window size nor the download queue, so it
/// builds again only when something above forces it.
class _ProbePage extends StatelessWidget {
  const _ProbePage(this.builds);

  final List<int> builds;

  @override
  Widget build(BuildContext context) {
    builds[0]++;
    return const SizedBox.expand();
  }
}

class _OpenAudio extends OpenAudioController {
  _OpenAudio(this.opened);
  final List<List<String>> opened;
  @override
  bool build() => false;
  @override
  Future<void> open(
    Iterable<OpenAudioFile> inputs, {
    IosSecurityScopedAccess? access,
  }) async {
    opened.add([for (final file in inputs) file.source]);
  }
}

class _Settings extends SettingsNotifier {
  @override
  AppSettings build() => ref.read(initialSettingsProvider);
}

class _Extensions extends ExtensionNotifier {
  @override
  ExtensionState build() => const ExtensionState(isInitialized: true);
}

class _Explore extends ExploreNotifier {
  @override
  ExploreState build() => const ExploreState();
}

class _History extends DownloadHistoryNotifier {
  @override
  DownloadHistoryState build() => DownloadHistoryState();
}

class _Recent extends RecentAccessNotifier {
  @override
  RecentAccessState build() => const RecentAccessState(isLoaded: true);
}

class _Local extends LocalLibraryNotifier {
  @override
  LocalLibraryState build() => LocalLibraryState();
}

class _Collections extends LibraryCollectionsNotifier {
  @override
  LibraryCollectionsState build() => LibraryCollectionsState(isLoaded: true);
}

class _Queue extends DownloadQueueNotifier {
  @override
  DownloadQueueState build() => const DownloadQueueState();

  void setQueued(int count) => state = state.copyWith(
    items: [
      for (var i = 0; i < count; i++)
        DownloadItem(
          id: 'queued-$i',
          track: Track(
            id: 'track-$i',
            name: 'Song $i',
            artistName: 'Artist',
            albumName: 'Album',
            duration: 1000,
          ),
          service: 'example-provider',
          createdAt: DateTime(2026),
        ),
    ],
  );
}

class _Repo extends RepoNotifier {
  @override
  RepoState build() => const RepoState(isInitialized: true);

  @override
  Future<void> initialize(String cacheDir) async {}

  void setUpdates(int count) => state = state.copyWith(
    extensions: [
      for (var i = 0; i < count; i++)
        RepoExtension(
          id: 'extension-$i',
          name: 'extension-$i',
          displayName: 'Extension $i',
          version: '1.0.0',
          description: '',
          category: RepoCategory.metadata,
          updatedAt: '2026-01-01',
          isInstalled: true,
          hasUpdate: true,
        ),
    ],
  );
}
