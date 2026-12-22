import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muses/features/updates/application/update_provider.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/services/app_navigation_service.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/app_sliver_header.dart';
import 'package:muses/widgets/muses_chrome.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

String releaseText(String source) => source
    .replaceAll(RegExp(r'<[^>]*>'), '')
    .replaceAllMapped(RegExp(r'!?\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
    .replaceAll(RegExp(r'^[#>]+\s*', multiLine: true), '')
    .replaceAll(RegExp(r'^[-*] ', multiLine: true), '• ')
    .replaceAll('**', '')
    .replaceAll(String.fromCharCode(96), '')
    .replaceAll(RegExp(r'[\u202a-\u202e\u2066-\u2069]'), '')
    .trim();

class UpdateLifecycle extends ConsumerStatefulWidget {
  const UpdateLifecycle({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<UpdateLifecycle> createState() => _UpdateLifecycleState();
}

class _UpdateLifecycleState extends ConsumerState<UpdateLifecycle> {
  late final AppLifecycleListener lifecycle;
  void refresh() {
    if (mounted) unawaited(ref.read(updateProvider.notifier).send('refresh'));
  }

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: refresh);
    WidgetsBinding.instance.addPostFrameCallback((_) => refresh());
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(updateProvider.select((s) => s.tap), (previous, next) {
      final navigator = AppNavigationService.rootNavigatorKey.currentState;
      if (navigator != null) AppUpdatesPage.open(navigator.context);
    });
    return widget.child;
  }
}

class UpdateBanner extends ConsumerWidget {
  const UpdateBanner({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(updateProvider);
    if (!s.showBanner) return const SizedBox.shrink();
    final l = context.l10n;
    final notes = releaseText(
      s.text('notes'),
    ).split('\n').where((line) => line.trim().length > 8).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: MusesGlassPanel.overlay(
        radius: 26,
        highlightBorder: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.system_update_rounded),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      "${s.flag('critical') ? l.apkCritical : l.updateAvailable} · v${s.text('version')}",
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                s.flag('unsupported')
                    ? l.apkUnsupported
                    : notes.skip(1).firstOrNull ??
                          notes.firstOrNull ??
                          l.updateNewVersionReady,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 4,
                children: [
                  TextButton(
                    onPressed: () =>
                        ref.read(updateProvider.notifier).send('dismiss'),
                    child: Text(l.updateLater),
                  ),
                  TextButton(
                    onPressed: () => AppUpdatesPage.open(context),
                    child: Text(l.updateWhatsNew),
                  ),
                  FilledButton(
                    onPressed: () {
                      AppUpdatesPage.open(context);
                      if (!s.ready && !s.busy) {
                        unawaited(
                          ref.read(updateProvider.notifier).send('download'),
                        );
                      }
                    },
                    child: Text(
                      s.ready
                          ? l.apkReady
                          : s.busy
                          ? l.apkProgress
                          : l.apkNow,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AppUpdatesPage extends ConsumerWidget {
  const AppUpdatesPage({super.key});
  static bool _showing = false;
  static Future<void> open(BuildContext context) async {
    if (_showing) return;
    _showing = true;
    try {
      final navigator =
          AppNavigationService.rootNavigatorKey.currentState ??
          Navigator.of(context, rootNavigator: true);
      await navigator.push<void>(
        MaterialPageRoute(builder: (_) => const AppUpdatesPage()),
      );
    } finally {
      _showing = false;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(updateProvider);
    final send = ref.read(updateProvider.notifier).send;
    final l = context.l10n;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toString();
    final last = s.number('last');
    final date = DateTime.tryParse(s.text('date'))?.toLocal();
    final error = s.text('error');
    final downloading = s.text('phase') == 'downloading';
    final permission = error == 'permission' || error == 'denied';
    final size = s.number('size');
    String mb(int n) => '${(n / 1048576).toStringAsFixed(1)} MiB';
    final status = switch (s.text('phase')) {
      'checking' => l.apkCheck,
      'downloading' => l.updateDownloading,
      'verifying' => l.apkVerify,
      _ when s.ready => l.apkReady,
      _ when s.available => l.updateAvailable,
      _ when s.flag('success') => l.apkSuccess,
      _ when last > 0 && error.isEmpty => l.apkCurrent,
      _ => '',
    };
    final message = switch (error) {
      'permission' || 'denied' => l.apkPermission,
      'storage' => l.apkStorage,
      'invalid' || 'signature' => l.apkInvalid,
      'incompatible' => l.apkIncompatible,
      'network' => l.apkNetwork,
      'rate' => l.apkRate,
      'installCancelled' => l.apkCancelled,
      'cancelled' || '' => '',
      _ => l.apkFailed,
    };
    return Scaffold(
      body: SafeArea(
        top: false,
        child: CustomScrollView(
          slivers: [
            AppSliverHeader.page(title: l.apkTitle),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 96),
              sliver: SliverList.list(
                children: [
                  MusesGlassPanel(
                    radius: 28,
                    highlightBorder: context.isMuses,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: Image.asset(
                              'assets/images/logo.png',
                              height: 72,
                              width: 72,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            status,
                            style: theme.textTheme.titleLarge,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            "${l.updateCurrent} · ${s.text('current')} (${s.number('code')})",
                          ),
                          if (s.text('version').isNotEmpty)
                            Text(
                              "${s.available ? l.apkVersion : l.updateViewRelease} · v${s.text('version')}${s.available ? ' (${s.number('targetCode')})' : ''}",
                            ),
                          if (date != null)
                            Text(DateFormat.yMMMd(locale).format(date)),
                          if (size > 0 && !downloading) Text(mb(size)),
                          if (s.flag('unsupported')) Text(l.apkUnsupported),
                          if (s.flag('critical')) Text(l.apkCritical),
                          if (message.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Text(
                                message,
                                style: TextStyle(
                                  color: theme.colorScheme.error,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          const SizedBox(height: 14),
                          if (s.busy)
                            TweenAnimationBuilder<double>(
                              duration: const Duration(milliseconds: 220),
                              tween: Tween(end: s.fraction),
                              builder: (_, value, _) => LinearProgressIndicator(
                                semanticsLabel: l.apkProgress,
                                value: downloading ? value : null,
                              ),
                            ),
                          if (downloading) ...[
                            const SizedBox(height: 8),
                            Text(
                              "${(s.fraction * 100).floor()}% · ${mb(s.number('received'))} / ${mb(size)}",
                            ),
                            if (s.number('speed') > 0)
                              Text("${mb(s.number('speed'))}/s"),
                            TextButton(
                              onPressed: () => send('cancel'),
                              child: Text(l.apkCancel),
                            ),
                          ] else if (!s.busy && s.available)
                            FilledButton.icon(
                              icon: Icon(
                                s.ready
                                    ? Icons.system_update_rounded
                                    : Icons.download_rounded,
                              ),
                              onPressed: () => send(
                                permission
                                    ? 'settings'
                                    : s.ready
                                    ? 'install'
                                    : 'download',
                              ),
                              label: Text(
                                permission
                                    ? l.setupOpenSettings
                                    : s.ready
                                    ? l.apkInstall
                                    : error.isEmpty
                                    ? l.apkDownload
                                    : l.apkRetry,
                              ),
                            ),
                          TextButton.icon(
                            onPressed: s.busy ? null : () => send('check'),
                            icon: const Icon(Icons.refresh_rounded),
                            label: Text(l.apkCheck),
                          ),
                          if (last > 0)
                            Text(
                              '${l.apkLast} · ${DateFormat.yMMMd(locale).add_jm().format(DateTime.fromMillisecondsSinceEpoch(last))}',
                              style: theme.textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile.adaptive(
                    title: Text(l.apkAuto),
                    value: s.flag('automatic'),
                    onChanged: (v) => send('automatic', v),
                  ),
                  SwitchListTile.adaptive(
                    title: Text(l.apkAlerts),
                    value: s.flag('notifications') && s.flag('granted'),
                    onChanged: (v) async {
                      if (v) {
                        final result = await Permission.notification.request();
                        if (!result.isGranted) {
                          if (result.isPermanentlyDenied) {
                            await openAppSettings();
                          }
                          return;
                        }
                      }
                      await send('notifications', v);
                    },
                  ),
                  if (s.text('title').isNotEmpty) ...[
                    const Divider(height: 32),
                    Text(
                      l.updateWhatsNew,
                      style: theme.textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      releaseText(s.text('title')),
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      releaseText(s.text('notes')),
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                    ),
                  ],
                  TextButton.icon(
                    onPressed: s.text('url').isEmpty
                        ? null
                        : () async {
                            try {
                              await launchUrl(
                                Uri.parse(s.text('url')),
                                mode: LaunchMode.externalApplication,
                              );
                            } on Exception {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(l.apkNetwork)),
                                );
                              }
                            }
                          },
                    icon: const Icon(Icons.open_in_new),
                    label: Text('GitHub · ${l.updateViewRelease}'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
