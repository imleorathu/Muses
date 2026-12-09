import 'package:material_ui/material_ui.dart';
import 'package:muses/constants/app_info.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/utils/adaptive_layout.dart';
import 'package:muses/utils/nav_bar_inset.dart';
import 'package:muses/widgets/app_sliver_header.dart';
import 'package:muses/widgets/settings_group.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return PopScope(
      canPop: true,
      child: Scaffold(
        body: CustomScrollView(
          slivers: [
            AppSliverHeader.page(title: context.l10n.aboutTitle),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  16 + wideListInset(context),
                  24,
                  16 + wideListInset(context),
                  16,
                ),
                child: Column(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: Image.asset(
                        'assets/images/logo.png',
                        width: 88,
                        height: 88,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      AppInfo.appName,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Version ${AppInfo.version}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Your music. Your device. Your freedom.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
            ...settingsSectionSlivers(
              title: 'Legal',
              children: [
                SettingsItem(
                  icon: Icons.description_outlined,
                  title: 'Open-Source Licenses',
                  subtitle: AppInfo.license,
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: AppInfo.appName,
                    applicationVersion: AppInfo.version,
                    applicationLegalese: AppInfo.copyright,
                    applicationIcon: Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.asset(
                          'assets/images/logo.png',
                          width: 56,
                          height: 56,
                        ),
                      ),
                    ),
                  ),
                ),
                SettingsItem(
                  icon: Icons.info_outline,
                  title: 'Attribution',
                  subtitle:
                      '${AppInfo.copyright}. Includes Flutter, Rust, Media3, Oboe, libFLAC, WavPack, and FFmpeg.',
                  trailing: const SizedBox.shrink(),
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
