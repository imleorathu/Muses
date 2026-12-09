import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/constants/app_info.dart';
import 'package:muses/providers/local_library_provider.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/services/platform_bridge.dart';
import 'package:muses/widgets/app_snack_bar.dart';

class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  bool _picking = false;
  final List<({String uri, String name})> _selectedFolders = [];

  Future<void> _selectMusicFolder() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picked = await PlatformBridge.pickSafTree();
      if (!mounted || picked == null) return;
      final uri = picked['tree_uri']?.toString() ?? '';
      if (uri.isEmpty) return;
      final name = picked['display_name']?.toString().trim().isNotEmpty == true
          ? picked['display_name'].toString().trim()
          : 'Music';
      final library = ref.read(localLibraryProvider.notifier);
      await library.addSource(path: uri, displayName: name);
      if (!mounted) return;
      ref.read(settingsProvider.notifier).setLocalLibraryEnabled(true);
      setState(() {
        if (!_selectedFolders.any((f) => f.uri == uri)) {
          _selectedFolders.add((uri: uri, name: name));
        }
      });
    } catch (e) {
      if (mounted) {
        showAppSnackBar(
          context,
          content: Text('Could not open folder picker: $e'),
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _finishSetup() async {
    final settings = ref.read(settingsProvider.notifier);
    settings.setLocalLibraryEnabled(true);
    settings.setTutorialComplete();
    await settings.setFirstLaunchComplete();
    if (_selectedFolders.isNotEmpty) {
      unawaited(ref.read(localLibraryProvider.notifier).scanAllSources());
    }
    if (mounted) context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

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
                  if (_selectedFolders.isNotEmpty) ...[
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
                          for (final folder in _selectedFolders)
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
                      onPressed: _picking ? null : _selectMusicFolder,
                      icon: const Icon(Icons.folder_open_rounded),
                      label: Text(
                        _selectedFolders.isEmpty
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
                    child: _selectedFolders.isNotEmpty
                        ? OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Color(0xFF3A3A3A)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            onPressed: _finishSetup,
                            child: const Text(
                              'Continue to Muses',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          )
                        : TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: colorScheme.onSurfaceVariant,
                            ),
                            onPressed: _finishSetup,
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
