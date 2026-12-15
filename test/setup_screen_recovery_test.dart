import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/models/library_database_models.dart';
import 'package:muses/models/settings.dart';
import 'package:muses/providers/local_library_provider.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/screens/setup_screen.dart';

const _backend = MethodChannel('com.musesapp.muses/backend');
const _permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
const _uri =
    'content://com.android.externalstorage.documents/tree/ABCD%3AMusic';
const _selection =
    '{"tree_uri":"$_uri","display_name":"Card music",'
    '"volume_id":"ABCD","is_removable":true}';

// Durable state survives replacing the ProviderScope, like the database and
// preferences survive an Android process restart. Gates expose commit ordering.
class _Storage {
  final sources = <String, LocalLibrarySource>{};
  AppSettings settings = const AppSettings();
  Completer<void>? sourceGate;
  Completer<void>? preferencesGate;
  bool failSource = false;
  bool failPreferences = false;
  int adds = 0;
  int scans = 0;
}

class _Library extends LocalLibraryNotifier {
  _Library(this.storage);
  final _Storage storage;

  @override
  LocalLibraryState build() =>
      LocalLibraryState(sources: storage.sources.values.toList());

  @override
  Future<LocalLibrarySource> addSource({
    required String path,
    required String displayName,
    String? bookmark,
    String? volumeId,
    bool isRemovable = false,
  }) async {
    storage.adds++;
    await storage.sourceGate?.future;
    if (storage.failSource) throw StateError('Database unavailable');
    final source = storage.sources.putIfAbsent(
      path,
      () => LocalLibrarySource(
        id: 'source-${storage.sources.length}',
        path: path,
        displayName: displayName,
        volumeId: volumeId,
        isRemovable: isRemovable,
      ),
    );
    if (ref.mounted) {
      state = LocalLibraryState(sources: storage.sources.values.toList());
    }
    return source;
  }

  @override
  Future<void> scanAllSources({
    bool forceFullScan = false,
    bool notify = true,
  }) async => storage.scans++;
}

class _Settings extends SettingsNotifier {
  _Settings(this.storage);
  final _Storage storage;

  @override
  AppSettings build() => storage.settings;
  @override
  Future<void> ensureLoaded() async {}
  @override
  void setLocalLibraryEnabled(bool enabled) =>
      state = state.copyWith(localLibraryEnabled: enabled);
  @override
  void setTutorialComplete() =>
      state = state.copyWith(hasCompletedTutorial: true);
  @override
  Future<void> flushPendingWrites() async {
    await storage.preferencesGate?.future;
    if (storage.failPreferences) throw StateError('Preferences unavailable');
    storage.settings = state;
  }

  @override
  Future<void> setFirstLaunchComplete() async {
    await flushPendingWrites();
    state = state.copyWith(isFirstLaunch: false);
    await flushPendingWrites();
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  late _Storage storage;
  String? retained;
  Completer<String?>? picker;
  Completer<String?>? readGate;
  var picks = 0;
  var reads = 0;
  var acknowledgements = 0;
  var permissionRequests = 0;
  var failAcknowledgement = false;

  setUp(() {
    storage = _Storage();
    retained = null;
    picker = readGate = null;
    picks = reads = acknowledgements = permissionRequests = 0;
    failAcknowledgement = false;
    messenger.setMockMethodCallHandler(_permissions, (call) async {
      permissionRequests++;
      throw StateError('SAF setup must not request broad permissions');
    });
    messenger.setMockMethodCallHandler(_backend, (call) async {
      switch (call.method) {
        case 'pickSafTree':
          expect(call.arguments, {'for_setup': true});
          picks++;
          picker = Completer<String?>();
          return picker!.future;
        case 'readSetupFolderSelection':
          reads++;
          final gate = readGate;
          readGate = null;
          return gate == null ? retained : gate.future;
        case 'acknowledgeSetupFolderSelection':
          final payload = (call.arguments as Map)['payload'] as String;
          if ((jsonDecode(payload) as Map).isNotEmpty) {
            expect(storage.sources, contains(_uri));
            expect(storage.settings.localLibraryEnabled, isTrue);
          }
          if (failAcknowledgement) throw StateError('Native write failed');
          acknowledgements++;
          if (retained == payload) retained = null;
          return null;
        default:
          throw StateError('Unexpected setup native call: ${call.method}');
      }
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_backend, null);
    messenger.setMockMethodCallHandler(_permissions, null);
  });

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: '/setup',
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('Ready')),
        GoRoute(path: '/setup', builder: (_, _) => const SetupScreen()),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          settingsProvider.overrideWith(() => _Settings(storage)),
          localLibraryProvider.overrideWith(() => _Library(storage)),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> event(WidgetTester tester) async {
    final done = Completer<void>();
    // Exercise the actual native-to-Dart channel handler, not a widget helper.
    // ignore: deprecated_member_use
    messenger.handlePlatformMessage(
      _backend.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('setupFolderSelectionChanged'),
      ),
      (_) => done.complete(),
    );
    await done.future;
    await tester.pump();
    await tester.pump();
  }

  Future<void> pick(WidgetTester tester) async {
    await tester.tap(find.text('Select Music Folder'));
    await tester.pump();
    await tester.pump();
    expect(picks, 1);
  }

  testWidgets('normal setup picker persists removable metadata before ack', (
    tester,
  ) async {
    await mount(tester);
    await pick(tester);
    retained = _selection;
    picker!.complete(_selection);
    await tester.pumpAndSettle();
    expect(storage.sources[_uri]!.volumeId, 'ABCD');
    expect(storage.sources[_uri]!.isRemovable, isTrue);
    expect(storage.adds, 1);
    expect(retained, isNull);
    expect(acknowledgements, 1);
    expect(storage.settings.isFirstLaunch, isTrue);
    expect(find.text('Card music'), findsOneWidget);
    expect(permissionRequests, 0);
  });

  testWidgets('startup recovers a retained native result', (tester) async {
    retained = _selection;
    await mount(tester);
    await tester.pumpAndSettle();
    expect(storage.sources.length, 1);
    expect(retained, isNull);
    expect(storage.settings.isFirstLaunch, isTrue);
  });

  testWidgets('process recreation recovers when original reply is lost', (
    tester,
  ) async {
    await mount(tester);
    await pick(tester);
    await tester.pumpWidget(const SizedBox());
    retained = _selection;
    await mount(tester);
    await tester.pumpAndSettle();
    expect(storage.sources.length, 1);
    expect(find.text('Card music'), findsOneWidget);
    picker!.complete(_selection);
    await tester.pumpAndSettle();
    expect(storage.adds, 1);
  });

  testWidgets('late native event and duplicate reply share one pending write', (
    tester,
  ) async {
    await mount(tester);
    await pick(tester);
    storage.sourceGate = Completer<void>();
    retained = _selection;
    await event(tester);
    picker!.complete(_selection);
    await event(tester);
    expect(storage.adds, 1);
    expect(acknowledgements, 0);
    storage.sourceGate!.complete();
    await tester.pumpAndSettle();
    expect(storage.sources.length, 1);
    expect(retained, isNull);
    expect(storage.adds, 1);
  });

  testWidgets('ack waits for source and preference commits', (tester) async {
    storage.sourceGate = Completer<void>();
    storage.preferencesGate = Completer<void>();
    retained = _selection;
    await mount(tester);
    expect(acknowledgements, 0);
    storage.sourceGate!.complete();
    await tester.pump();
    await tester.pump();
    expect(storage.sources.length, 1);
    expect(acknowledgements, 0);
    storage.preferencesGate!.complete();
    await tester.pumpAndSettle();
    expect(acknowledgements, 1);
  });

  testWidgets('event during an older read schedules another read', (
    tester,
  ) async {
    final gate = readGate = Completer<String?>();
    await mount(tester);
    retained = _selection;
    await event(tester);
    gate.complete(null);
    await tester.pumpAndSettle();
    expect(reads, greaterThanOrEqualTo(2));
    expect(storage.sources.length, 1);
    expect(retained, isNull);
  });

  testWidgets('resume recovers a result without a channel notification', (
    tester,
  ) async {
    await mount(tester);
    retained = _selection;
    await tester.runAsync(() async {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(storage.sources.length, 1);
    expect(retained, isNull);
  });

  testWidgets('cancelled retained picker is acknowledged and can be retried', (
    tester,
  ) async {
    await mount(tester);
    await pick(tester);
    retained = '{}';
    picker!.complete(null);
    await tester.pumpAndSettle();
    expect(storage.sources, isEmpty);
    expect(retained, isNull);
    await tester.tap(find.text('Select Music Folder'));
    await tester.pumpAndSettle();
    expect(picks, 2);
    picker!.complete(null);
    await tester.pumpAndSettle();
    expect(permissionRequests, 0);
  });

  testWidgets(
    'database failure retains selection and retry saves before a new picker',
    (tester) async {
      storage.failSource = true;
      retained = _selection;
      await mount(tester);
      await tester.pumpAndSettle();
      expect(retained, _selection);
      expect(acknowledgements, 0);
      expect(
        find.text("Couldn't save your setup. Please try again."),
        findsOneWidget,
      );
      storage.failSource = false;
      await tester.tap(find.text('Select Music Folder'));
      await tester.pumpAndSettle();
      expect(retained, isNull);
      expect(storage.sources.length, 1);
      expect(picks, 1);
      picker!.complete(null);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('preference failure retains selection across recreation', (
    tester,
  ) async {
    storage.failPreferences = true;
    retained = _selection;
    await mount(tester);
    await tester.pumpAndSettle();
    expect(storage.sources.length, 1);
    expect(retained, _selection);
    expect(acknowledgements, 0);
    await tester.pumpWidget(const SizedBox());
    storage.failPreferences = false;
    await mount(tester);
    await tester.pumpAndSettle();
    expect(storage.sources.length, 1);
    expect(retained, isNull);
  });

  testWidgets(
    'failed native ack retries without duplicating the saved source',
    (tester) async {
      failAcknowledgement = true;
      retained = _selection;
      await mount(tester);
      await tester.pumpAndSettle();
      expect(storage.adds, 1);
      expect(retained, _selection);
      failAcknowledgement = false;
      await event(tester);
      await tester.pumpAndSettle();
      expect(storage.adds, 1);
      expect(retained, isNull);
    },
  );

  for (final payload in [
    '[]',
    '{"tree_uri":"file:///music"}',
    'invalid json',
  ]) {
    testWidgets('malformed selection stays unacknowledged: $payload', (
      tester,
    ) async {
      retained = payload;
      await mount(tester);
      await tester.pumpAndSettle();
      expect(storage.sources, isEmpty);
      expect(acknowledgements, 0);
      expect(retained, payload);
      expect(
        find.text("Couldn't save your setup. Please try again."),
        findsOneWidget,
      );
    });
  }

  testWidgets('cold start displays saved sources and continue scans them', (
    tester,
  ) async {
    retained = _selection;
    await mount(tester);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await mount(tester);
    await tester.pumpAndSettle();
    expect(find.text('Card music'), findsOneWidget);
    await tester.tap(find.text('Continue to Muses'));
    await tester.pumpAndSettle();
    expect(storage.settings.isFirstLaunch, isFalse);
    expect(storage.scans, 1);
    expect(find.text('Ready'), findsOneWidget);
    expect(permissionRequests, 0);
  });

  testWidgets('skip finishes without requiring a library or broad permission', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.text('Skip for now'));
    await tester.pumpAndSettle();
    expect(storage.settings.isFirstLaunch, isFalse);
    expect(storage.scans, 0);
    expect(picks, 0);
    expect(permissionRequests, 0);
    expect(find.text('Ready'), findsOneWidget);
  });

  testWidgets('active picker disables repeated picks and completion', (
    tester,
  ) async {
    await mount(tester);
    await pick(tester);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    expect(
      tester.widget<TextButton>(find.byType(TextButton)).onPressed,
      isNull,
    );
    expect(storage.settings.isFirstLaunch, isTrue);
    picker!.complete(null);
    await tester.pumpAndSettle();
  });
}
