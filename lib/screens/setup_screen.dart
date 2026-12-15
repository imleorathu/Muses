import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/constants/app_info.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/providers/local_library_provider.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/services/platform_bridge.dart';
import 'package:muses/widgets/app_snack_bar.dart';
import 'package:muses/utils/logger.dart';

final _log = AppLogger('Setup');

typedef _SetupFolder = ({
  String uri,
  String name,
  String? volumeId,
  bool isRemovable,
});

class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen>
    with WidgetsBindingObserver {
  bool _picking = false;
  bool _recovering = false;
  bool _finishing = false;
  bool _readRequested = false;
  Future<void>? _selectionRead;
  StreamSubscription<void>? _selectionEvents;
  Object? _reportedError;
  final _savedFolders = <String, _SetupFolder>{};
  final _savingFolders = <_SetupFolder, Future<void>>{};
  final List<({String uri, String name})> _selectedFolders = [];

  bool get _busy => _picking || _recovering || _finishing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectionEvents = PlatformBridge.setupFolderSelectionEvents().listen(
      (_) => _requestRecovery(),
    );
    _requestRecovery();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _requestRecovery();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_selectionEvents?.cancel());
    super.dispose();
  }

  void _reportFailure(Object error) {
    if (!mounted || identical(_reportedError, error)) return;
    _reportedError = error;
    _log.w('Could not save setup: $error');
    showAppSnackBar(context, content: Text(context.l10n.setupSaveFailed));
  }

  void _requestRecovery() {
    unawaited(_recoverSelection().catchError(_reportFailure));
  }

  Future<void> _recoverSelection() {
    if (!mounted) return Future.value();
    _readRequested = true;
    final pending = _selectionRead;
    if (pending != null) return pending;
    setState(() => _recovering = true);
    return _selectionRead = _drainSelections().whenComplete(() {
      _selectionRead = null;
      if (mounted) setState(() => _recovering = false);
    });
  }

  Future<void> _drainSelections() async {
    while (mounted && _readRequested) {
      _readRequested = false;
      final payload = await PlatformBridge.readSetupFolderSelection();
      if (!mounted) return;
      if (payload == null) continue;
      final decoded = jsonDecode(payload);
      if (decoded is! Map) throw const FormatException('Invalid setup folder');
      // An empty object records a cancelled picker. A real selection is not
      // acknowledged until the library owner and preference writes complete.
      if (decoded.isNotEmpty) {
        await _saveFolder(Map<String, dynamic>.from(decoded));
      }
      if (!mounted) return;
      await PlatformBridge.acknowledgeSetupFolderSelection(payload);
    }
  }

  Future<void> _saveFolder(Map<String, dynamic> picked) {
    final uri = picked['tree_uri']?.toString().trim() ?? '';
    final parsed = Uri.tryParse(uri);
    if (parsed == null ||
        parsed.scheme != 'content' ||
        parsed.authority.isEmpty) {
      throw const FormatException('Invalid setup folder URI');
    }
    final displayName = picked['display_name']?.toString().trim() ?? '';
    final folder = (
      uri: uri,
      name: displayName.isEmpty ? 'Music' : displayName,
      volumeId: picked['volume_id'] as String?,
      isRemovable: picked['is_removable'] == true,
    );
    if (_savedFolders[uri] == folder) return Future.value();
    return _savingFolders.putIfAbsent(
      folder,
      () => _persistFolder(folder).whenComplete(() {
        _savingFolders.remove(folder);
      }),
    );
  }

  Future<void> _persistFolder(_SetupFolder folder) async {
    await ref
        .read(localLibraryProvider.notifier)
        .addSource(
          path: folder.uri,
          displayName: folder.name,
          volumeId: folder.volumeId,
          isRemovable: folder.isRemovable,
        );
    if (!mounted) return;
    final settings = ref.read(settingsProvider.notifier);
    await settings.ensureLoaded();
    if (!mounted) return;
    settings.setLocalLibraryEnabled(true);
    await settings.flushPendingWrites();
    if (!mounted) return;
    setState(() {
      _savedFolders[folder.uri] = folder;
      _selectedFolders.removeWhere((item) => item.uri == folder.uri);
      _selectedFolders.add((uri: folder.uri, name: folder.name));
    });
  }

  Future<void> _selectMusicFolder() async {
    if (_busy) return;
    _reportedError = null;
    setState(() => _picking = true);
    try {
      // Do not let a new picker clear an earlier, unacknowledged selection.
      await _recoverSelection();
      if (!mounted) return;
      final picked = await PlatformBridge.pickSafTree(forSetup: true);
      if (!mounted) return;
      if (picked != null && picked.isNotEmpty) await _saveFolder(picked);
      if (mounted) await _recoverSelection();
    } catch (e) {
      _reportFailure(e);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _finishSetup() async {
    if (_busy) return;
    setState(() => _finishing = true);
    try {
      await _recoverSelection();
      if (!mounted) return;
      final settings = ref.read(settingsProvider.notifier);
      settings.setLocalLibraryEnabled(true);
      settings.setTutorialComplete();
      await settings.setFirstLaunchComplete();
      if (!mounted) return;
      if (_selectedFolders.isNotEmpty ||
          ref
              .read(localLibraryProvider)
              .sources
              .any((source) => source.enabled)) {
        unawaited(ref.read(localLibraryProvider.notifier).scanAllSources());
      }
      context.go('/');
    } catch (e) {
      _reportFailure(e);
    } finally {
      if (mounted) setState(() => _finishing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final sources = ref.watch(
      localLibraryProvider.select((state) => state.sources),
    );
    final selectedFolders = <String, String>{
      for (final source in sources)
        if (source.enabled) source.path: source.displayName,
      for (final folder in _selectedFolders) folder.uri: folder.name,
    }.entries.map((entry) => (uri: entry.key, name: entry.value)).toList();

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Spacer(),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(28),
                    child: Image.asset(
                      'assets/images/logo.png',
                      width: 104,
                      height: 104,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    'Welcome to ${AppInfo.appName}',
                    style: theme.textTheme.headlineMedium?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Your music. Your device. Your freedom.',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: const Color(0xFFA0A0A0),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (selectedFolders.isNotEmpty) ...[
                    const SizedBox(height: 28),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF141414),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFF292929)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Selected Music Folders',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: const Color(0xFFA0A0A0),
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (final folder in selectedFolders)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.folder_outlined,
                                    color: Colors.white,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      folder.name,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(color: Colors.white),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const Icon(
                                    Icons.check_circle,
                                    color: Colors.white,
                                    size: 18,
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const Spacer(),
                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: _busy ? null : _selectMusicFolder,
                      icon: const Icon(Icons.folder_open_rounded),
                      label: Text(
                        selectedFolders.isEmpty
                            ? 'Select Music Folder'
                            : 'Add Another Folder',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 16,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: selectedFolders.isNotEmpty
                        ? OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Color(0xFF3A3A3A)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            onPressed: _busy ? null : _finishSetup,
                            child: const Text(
                              'Continue to Muses',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          )
                        : TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: colorScheme.onSurfaceVariant,
                            ),
                            onPressed: _busy ? null : _finishSetup,
                            child: const Text('Skip for now'),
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
