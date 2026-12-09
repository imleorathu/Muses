import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/providers/runtime_profile_provider.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/widgets/settings_group.dart';
import 'package:muses/widgets/app_sliver_header.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/utils/nav_bar_inset.dart';
import 'package:muses/widgets/lyrics_size_setting.dart';

class LyricsSettingsPage extends ConsumerWidget {
  const LyricsSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);

    return PopScope(
      canPop: true,
      child: Scaffold(
        body: CustomScrollView(
          slivers: [
            AppSliverHeader.page(title: context.l10n.settingsLyrics),

            ...settingsSectionSlivers(
              title: context.l10n.sectionLyrics,
              connected: true,
              children: [
                const LyricsSizeSetting(),
                // Lyrics blur only where the player draws it.
                if (context.isMuses && ref.watch(musesLiquidGlassProvider))
                  const LyricsBlurSetting(),
                const LyricsOffsetSetting(),
                SettingsSwitchItem(
                  icon: Icons.light_mode_outlined,
                  title: context.l10n.lyricsKeepScreenOn,
                  subtitle: context.l10n.lyricsKeepScreenOnSubtitle,
                  value: settings.keepScreenOnLyrics,
                  onChanged: (value) => ref
                      .read(settingsProvider.notifier)
                      .setKeepScreenOnLyrics(value),
                ),
                if (Platform.isAndroid || Platform.isIOS)
                  SettingsSwitchItem(
                    icon: Icons.screen_lock_portrait_outlined,
                    title: context.l10n.lyricsLockScreen,
                    subtitle: Platform.isIOS
                        ? context.l10n.lyricsLockScreenSubtitleIos
                        : context.l10n.lyricsLockScreenSubtitle,
                    value: settings.lockScreenLyrics,
                    onChanged: (value) => ref
                        .read(settingsProvider.notifier)
                        .setLockScreenLyrics(value),
                  ),
                if (Platform.isAndroid || Platform.isIOS)
                  SettingsSwitchItem(
                    key: const ValueKey('lock-screen-lyrics-keep-title'),
                    icon: Icons.title_rounded,
                    title: context.l10n.lyricsLockScreenKeepTitle,
                    subtitle: [
                      context.l10n.lyricsLockScreenKeepTitleSubtitle,
                      if (!settings.lockScreenLyrics)
                        context.l10n.lyricsSettingNeedsSwitch(
                          context.l10n.lyricsLockScreen,
                        ),
                    ].join('\n\n'),
                    value: settings.lockScreenLyricsKeepTitle,
                    enabled: settings.lockScreenLyrics,
                    onChanged: (value) => ref
                        .read(settingsProvider.notifier)
                        .setLockScreenLyricsKeepTitle(value),
                  ),
                // iOS shows the line wherever Muses is in the background.
                if (Platform.isAndroid)
                  SettingsSwitchItem(
                    key: const ValueKey('lock-screen-lyrics-notification'),
                    icon: Icons.notifications_outlined,
                    title: context.l10n.lyricsLockScreenNotification,
                    subtitle: [
                      context.l10n.lyricsLockScreenNotificationSubtitle,
                      if (!settings.lockScreenLyrics)
                        context.l10n.lyricsSettingNeedsSwitch(
                          context.l10n.lyricsLockScreen,
                        ),
                    ].join('\n\n'),
                    value: settings.lockScreenLyricsInNotification,
                    enabled: settings.lockScreenLyrics,
                    onChanged: (value) => ref
                        .read(settingsProvider.notifier)
                        .setLockScreenLyricsInNotification(value),
                  ),
                if (Platform.isAndroid || Platform.isIOS)
                  SettingsSwitchItem(
                    key: const ValueKey('lock-screen-lyrics-widget'),
                    icon: Icons.widgets_outlined,
                    title: context.l10n.lyricsLockScreenWidget,
                    subtitle: [
                      context.l10n.lyricsLockScreenWidgetSubtitle,
                      if (!settings.lockScreenLyrics)
                        context.l10n.lyricsSettingNeedsSwitch(
                          context.l10n.lyricsLockScreen,
                        ),
                    ].join('\n\n'),
                    value: settings.lockScreenLyricsInWidget,
                    enabled: settings.lockScreenLyrics,
                    onChanged: (value) => ref
                        .read(settingsProvider.notifier)
                        .setLockScreenLyricsInWidget(value),
                  ),
                SettingsSwitchItem(
                  key: const ValueKey('lyric-snippet-preview'),
                  icon: Icons.lyrics_outlined,
                  title: context.l10n.lyricsPlayerPreview,
                  subtitle: context.l10n.lyricsPlayerPreviewSubtitle,
                  value: settings.playerShowLyricSnippet,
                  onChanged: (value) => ref
                      .read(settingsProvider.notifier)
                      .setPlayerShowLyricSnippet(value),
                ),
                SettingsSwitchItem(
                  key: const ValueKey('lyric-snippet-translation'),
                  icon: Icons.translate_rounded,
                  title: context.l10n.lyricsPlayerPreviewTranslation,
                  subtitle: [
                    context.l10n.lyricsPlayerPreviewTranslationSubtitle,
                    if (!settings.playerShowLyricSnippet)
                      context.l10n.lyricsSettingNeedsSwitch(
                        context.l10n.lyricsPlayerPreview,
                      ),
                  ].join('\n\n'),
                  value: settings.playerLyricSnippetTranslation,
                  enabled: settings.playerShowLyricSnippet,
                  onChanged: (value) => ref
                      .read(settingsProvider.notifier)
                      .setPlayerLyricSnippetTranslation(value),
                ),
                SettingsSwitchItem(
                  key: const ValueKey('lyrics-romanize'),
                  icon: Icons.record_voice_over_outlined,
                  title: context.l10n.lyricsRomanize,
                  subtitle: context.l10n.lyricsRomanizeSubtitle,
                  value: settings.lyricsRomanize,
                  onChanged: (value) => ref
                      .read(settingsProvider.notifier)
                      .setLyricsRomanize(value),
                ),
                SettingsSwitchItem(
                  key: const ValueKey('lyrics-romanized-main-line'),
                  icon: Icons.swap_vert_rounded,
                  title: context.l10n.lyricsRomanizedMainLine,
                  subtitle: context.l10n.lyricsRomanizedMainLineSubtitle,
                  value: settings.lyricsRomanizedMainLine,
                  onChanged: (value) => ref
                      .read(settingsProvider.notifier)
                      .setLyricsRomanizedMainLine(value),
                  showDivider: false,
                ),
              ],
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 32)),
            const NavBarSliverSpacer(),
          ],
        ),
      ),
    );
  }
}
