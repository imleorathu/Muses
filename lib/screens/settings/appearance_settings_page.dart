import 'package:material_ui/material_ui.dart';
import 'package:muses/widgets/app_bottom_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/constants/language_choices.dart';
import 'package:muses/controllers/clickable_metadata.dart';
import 'package:muses/models/settings.dart';
import 'package:muses/providers/runtime_profile_provider.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/providers/theme_provider.dart';
import 'package:muses/screens/settings/home_layout_page.dart';
import 'package:muses/models/theme_settings.dart';
import 'package:muses/theme/app_tokens.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/app_slider.dart';
import 'package:muses/widgets/muses_chrome.dart';
import 'package:muses/utils/adaptive_layout.dart';
import 'package:muses/utils/desktop_platform.dart';
import 'package:muses/utils/nav_bar_inset.dart';
import 'package:muses/widgets/settings_choice_item.dart';
import 'package:muses/widgets/settings_form.dart';
import 'package:muses/widgets/settings_form_choice.dart';
import 'package:muses/widgets/settings_group.dart';
import 'package:muses/widgets/settings_percent_slider.dart';
import 'package:muses/widgets/app_icon.dart';
import 'package:muses/widgets/app_sliver_header.dart';
import 'package:muses/widgets/custom_font_setting.dart';
import 'package:muses/widgets/desktop/desktop_window_controls.dart';

part 'appearance_settings_page_widgets.dart';

class AppearanceSettingsPage extends ConsumerWidget {
  const AppearanceSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeSettings = ref.watch(themeProvider);
    final settings = ref.watch(settingsProvider);

    return PopScope(
      canPop: true,
      child: Scaffold(
        body: CustomScrollView(
          slivers: [
            AppSliverHeader.page(title: context.l10n.appearanceTitle),

            if (isDesktopPlatform)
              const SliverToBoxAdapter(
                child: SettingsGroup(children: [DesktopWindowModeSetting()]),
              ),

            // The preview draws a phone's tab bar, which the desktop window
            // does not have, so a computer's Settings leaves it out.
            if (!MusesSettingsForm.of(context) &&
                !MusesSettingsTheme.desktopList(context))
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 16 + wideListInset(context),
                    vertical: 8,
                  ),
                  child: _ThemePreviewCard(),
                ),
              ),

            ...settingsSectionSlivers(
              title: context.l10n.sectionColor,
              children: [
                _MusesAccentPicker(
                  selected: themeSettings.musesAccent,
                  onChanged: ref.read(themeProvider.notifier).setMusesAccent,
                ),
                const _MusesGlassClaritySlider(),
                SettingsSwitchItem(
                  key: const ValueKey('muses-glass-outlines'),
                  icon: Icons.rounded_corner,
                  title: context.l10n.appearanceGlassOutlines,
                  subtitle: context.l10n.appearanceGlassOutlinesSubtitle,
                  value: themeSettings.musesGlassOutlines,
                  onChanged: ref
                      .read(themeProvider.notifier)
                      .setMusesGlassOutlines,
                  showDivider: false,
                ),
              ],
            ),

            ...settingsSectionSlivers(
              title: context.l10n.sectionTheme,
              connected: true,
              children: [
                _ThemeModeSelector(
                  currentMode: themeSettings.themeMode,
                  onChanged: (mode) =>
                      ref.read(themeProvider.notifier).setThemeMode(mode),
                ),
                // Muses phones are black in the dark already; a Muses
                // computer is graphite unless this is on.
                if ((themeSettings.style == AppThemeStyle.material ||
                        isDesktopPlatform) &&
                    Theme.of(context).brightness == Brightness.dark)
                  SettingsSwitchItem(
                    icon: Icons.brightness_2,
                    title: context.l10n.appearanceAmoledDark,
                    subtitle: context.l10n.appearanceAmoledDarkSubtitle,
                    value: themeSettings.useAmoled,
                    onChanged: (value) =>
                        ref.read(themeProvider.notifier).setUseAmoled(value),
                    showDivider: false,
                  ),
              ],
            ),

            SliverToBoxAdapter(
              child: SettingsGroup(
                connected: true,
                children: [
                  SettingsSwitchItem(
                    icon: Icons.font_download_outlined,
                    title: context.l10n.appearanceUseSystemFont,
                    subtitle: context.l10n.appearanceUseSystemFontSubtitle,
                    value: themeSettings.useSystemFont,
                    onChanged: ref
                        .read(themeProvider.notifier)
                        .setUseSystemFont,
                  ),
                  SettingsSwitchItem(
                    icon: Icons.animation,
                    title: context.l10n.appearanceHeroAnimations,
                    subtitle: context.l10n.appearanceHeroAnimationsSubtitle,
                    value: settings.heroAnimationsEnabled,
                    onChanged: (value) => ref
                        .read(settingsProvider.notifier)
                        .setHeroAnimationsEnabled(value),
                  ),
                  const _AnimationSpeedSlider(),
                  const CustomFontSetting(),
                  SettingsSwitchItem(
                    icon: Icons.blur_on,
                    title: context.l10n.appearanceForceBlur,
                    subtitle: context.l10n.appearanceForceBlurSubtitle,
                    value: settings.forceBackdropBlur,
                    onChanged: (value) => ref
                        .read(settingsProvider.notifier)
                        .setForceBackdropBlur(value),
                    showDivider: false,
                  ),
                ],
              ),
            ),

            ...settingsSectionSlivers(
              title: context.l10n.sectionLanguage,
              connected: true,
              children: [
                _LanguageSelector(
                  currentLocale: settings.locale,
                  onChanged: (locale) =>
                      ref.read(settingsProvider.notifier).setLocale(locale),
                ),
              ],
            ),

            ...settingsSectionSlivers(
              title: context.l10n.sectionLayout,
              connected: true,
              children: [
                const _InterfaceSizeSlider(),
                // A desktop window has no status bar.
                if (!isDesktopPlatform)
                  SettingsSwitchItem(
                    key: const ValueKey('hide-status-bar'),
                    icon: Icons.fullscreen,
                    title: context.l10n.appearanceHideStatusBar,
                    subtitle: context.l10n.appearanceHideStatusBarSubtitle,
                    value: settings.hideStatusBar,
                    onChanged: ref
                        .read(settingsProvider.notifier)
                        .setHideStatusBar,
                  ),
                _HistoryViewSelector(
                  currentMode: settings.historyViewMode,
                  onChanged: (mode) => ref
                      .read(settingsProvider.notifier)
                      .setHistoryViewMode(mode),
                ),
                // Only Muses on a computer has the striped Songs table.
                if (isDesktopPlatform && context.isMuses)
                  SettingsSwitchItem(
                    key: const ValueKey('desktop-songs-table'),
                    icon: Icons.table_rows_outlined,
                    title: context.l10n.appearanceDesktopSongsTable,
                    subtitle: context.l10n.appearanceDesktopSongsTableSubtitle,
                    value: settings.desktopSongsTable,
                    onChanged: ref
                        .read(settingsProvider.notifier)
                        .setDesktopSongsTable,
                  ),
                if (settings.usesBuiltInPlayer)
                  SettingsSwitchItem(
                    key: const ValueKey('home-continue-listening'),
                    icon: Icons.play_circle_outline,
                    title: context.l10n.homeContinueListening,
                    subtitle: context.l10n.appearanceContinueListeningSubtitle,
                    value: settings.homeContinueListening,
                    onChanged: ref
                        .read(settingsProvider.notifier)
                        .setHomeContinueListening,
                  ),
                SettingsSwitchItem(
                  key: const ValueKey('home-recommendations'),
                  icon: Icons.auto_awesome_outlined,
                  title: context.l10n.homeRecommendedForYou,
                  subtitle: context.l10n.appearanceRecommendationsSubtitle,
                  value: settings.homeRecommendations,
                  onChanged: ref
                      .read(settingsProvider.notifier)
                      .setHomeRecommendations,
                ),
                SettingsItem(
                  key: const ValueKey('home-edit'),
                  icon: Icons.tune,
                  title: context.l10n.homeEdit,
                  subtitle: context.l10n.homeEditSubtitle,
                  onTap: () =>
                      pushPage<void>(context, (_) => const HomeLayoutPage()),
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
