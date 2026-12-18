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
import 'package:muses/services/renderer_preference.dart';
import 'package:muses/widgets/app_alert_dialog.dart';
import 'package:muses/screens/settings/home_layout_page.dart';
import 'package:muses/models/theme_settings.dart';
import 'package:muses/theme/app_tokens.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/widgets/app_slider.dart';
import 'package:muses/widgets/muses_chrome.dart';
import 'package:muses/utils/adaptive_layout.dart';
import 'package:muses/utils/nav_bar_inset.dart';
import 'package:muses/widgets/settings_choice_item.dart';
import 'package:muses/widgets/settings_form.dart';
import 'package:muses/widgets/settings_form_choice.dart';
import 'package:muses/widgets/settings_group.dart';
import 'package:muses/widgets/settings_percent_slider.dart';
import 'package:muses/widgets/app_icon.dart';
import 'package:muses/widgets/app_sliver_header.dart';
import 'package:muses/widgets/custom_font_setting.dart';

part 'appearance_settings_page_widgets.dart';

/// Saves the renderer choice and offers the restart that applies it.
Future<void> _setLiquidGlassRenderer(
  BuildContext context,
  WidgetRef ref,
  bool enabled,
) async {
  final stored = await RendererPreference.setLiquidGlass(enabled);
  ref.invalidate(rendererStateProvider);
  if (!stored || !context.mounted) return;
  final l10n = context.l10n;
  final restart = await showAppConfirmDialog(
    context,
    title: l10n.appearanceRestartTitle,
    message: l10n.appearanceRestartMessage,
    confirmLabel: l10n.appearanceRestartNow,
    cancelLabel: l10n.appearanceRestartLater,
  );
  if (restart) await RendererPreference.restart();
}

class AppearanceSettingsPage extends ConsumerWidget {
  const AppearanceSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeSettings = ref.watch(themeProvider);
    final settings = ref.watch(settingsProvider);
    final rendererState =
        ref.watch(rendererStateProvider).value ?? RendererState.none;

    return PopScope(
      canPop: true,
      child: Scaffold(
        body: CustomScrollView(
          slivers: [
            AppSliverHeader.page(title: context.l10n.appearanceTitle),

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
                SettingsChoiceItem<FullScreenPlayerStyle>(
                  icon: Icons.music_video_rounded,
                  title: context.l10n.fullScreenMusicPlayerStyle,
                  selected: settings.fullScreenPlayerStyle,
                  choices: [
                    AppChoice(
                      FullScreenPlayerStyle.muses,
                      Icons.music_note_rounded,
                      context.l10n.musesMusicPlayer,
                    ),
                    AppChoice(
                      FullScreenPlayerStyle.immersive,
                      Icons.fullscreen_rounded,
                      context.l10n.newMusicPlayer,
                    ),
                  ],
                  onSelected: ref
                      .read(settingsProvider.notifier)
                      .setFullScreenPlayerStyle,
                  showDivider:
                      !context.isMuses &&
                      Theme.of(context).brightness == Brightness.dark,
                ),
                // Muses phones are black in the dark already; a Muses
                // computer is graphite unless this is on.
                if ((themeSettings.style == AppThemeStyle.material) &&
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
                    showDivider: rendererState.overridable,
                  ),
                  // Only where the device list put Muses on Skia.
                  if (rendererState.overridable)
                    SettingsSwitchItem(
                      key: const ValueKey('liquid-glass-renderer'),
                      icon: Icons.water_drop_outlined,
                      title: context.l10n.appearanceLiquidGlassRenderer,
                      subtitle:
                          context.l10n.appearanceLiquidGlassRendererSubtitle,
                      value: rendererState.liquidGlass,
                      onChanged: (value) =>
                          _setLiquidGlassRenderer(context, ref, value),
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
