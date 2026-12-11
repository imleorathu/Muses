import 'package:material_ui/material_ui.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/models/settings.dart';
import 'package:muses/providers/settings_provider.dart';
import 'package:muses/utils/nav_bar_inset.dart';
import 'package:muses/widgets/settings_group.dart';
import 'package:muses/widgets/app_icon.dart';
import 'package:muses/widgets/app_sliver_header.dart';

class AppSettingsPage extends ConsumerWidget {
  const AppSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);

    return MusesSettingsTheme(
      child: PopScope(
        canPop: true,
        child: Scaffold(
          body: CustomScrollView(
            slivers: [
              AppSliverHeader.page(title: context.l10n.settingsApp),

              ...settingsSectionSlivers(
                title: context.l10n.sectionApp,
                connected: true,
                children: [
                  SettingsSegmentedRow(
                    icon: Icons.tab_outlined,
                    title: context.l10n.optionsStartupTab,
                    description: context.l10n.optionsStartupTabSubtitle,
                    labels: {
                      StartupTab.home.name: context.l10n.navHome,
                      StartupTab.search.name: context.l10n.musesSearch,
                      StartupTab.library.name: context.l10n.navLibrary,
                      if (settings.showsRadioTab)
                        StartupTab.radio.name: context.l10n.navRadio,
                    },
                    selected: settings.effectiveStartupTab.name,
                    onChanged: (name) => ref
                        .read(settingsProvider.notifier)
                        .setStartupTab(StartupTab.values.byName(name)),
                    showDivider: true,
                  ),
                  SettingsSwitchItem(
                    icon: Icons.system_update_outlined,
                    title: context.l10n.optionsCheckUpdates,
                    subtitle: context.l10n.optionsCheckUpdatesSubtitle,
                    value: settings.checkForUpdates,
                    onChanged: (v) => ref
                        .read(settingsProvider.notifier)
                        .setCheckForUpdates(v),
                    showDivider: settings.checkForUpdates,
                  ),
                  if (settings.checkForUpdates)
                    _UpdateChannelSelector(
                      currentChannel: settings.updateChannel,
                      onChanged: (v) => ref
                          .read(settingsProvider.notifier)
                          .setUpdateChannel(v),
                    ),
                ],
              ),

              ...settingsSectionSlivers(
                title: context.l10n.sectionDebug,
                children: [
                  SettingsSwitchItem(
                    icon: Icons.bug_report_outlined,
                    title: context.l10n.optionsDetailedLogging,
                    subtitle: settings.enableLogging
                        ? context.l10n.optionsDetailedLoggingOn
                        : context.l10n.optionsDetailedLoggingOff,
                    value: settings.enableLogging,
                    onChanged: (v) =>
                        ref.read(settingsProvider.notifier).setEnableLogging(v),
                    showDivider: false,
                  ),
                ],
              ),

              const SliverToBoxAdapter(child: SizedBox(height: 32)),
              const NavBarSliverSpacer(),
            ],
          ),
        ),
      ),
    );
  }
}

class _UpdateChannelSelector extends StatelessWidget {
  final String currentChannel;
  final ValueChanged<String> onChanged;
  const _UpdateChannelSelector({
    required this.currentChannel,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    // The shared row, so the title lines up with the rows around it.
    return SettingsSegmentedRow(
      icon: Icons.new_releases_outlined,
      title: context.l10n.optionsUpdateChannel,
      description: currentChannel == 'preview'
          ? context.l10n.optionsUpdateChannelPreview
          : context.l10n.optionsUpdateChannelStable,
      labels: {
        'stable': context.l10n.channelStable,
        'preview': context.l10n.channelPreview,
      },
      selected: currentChannel == 'preview' ? 'preview' : 'stable',
      onChanged: onChanged,
      footer: Row(
        children: [
          AppIcon(
            Icons.info_outline,
            size: 16,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.l10n.optionsUpdateChannelWarning,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
