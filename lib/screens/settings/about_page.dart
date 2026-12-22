import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:muses/features/updates/presentation/app_updates.dart';
import 'package:muses/constants/app_info.dart';
import 'package:muses/l10n/l10n.dart';
import 'package:muses/services/platform_bridge.dart';
import 'package:muses/theme/muses_theme.dart';
import 'package:muses/utils/adaptive_layout.dart';
import 'package:muses/utils/nav_bar_inset.dart';
import 'package:muses/widgets/app_sliver_header.dart';
import 'package:muses/widgets/app_snack_bar.dart';
import 'package:muses/widgets/settings_group.dart';
import 'package:url_launcher/url_launcher.dart';

class _SocialLink {
  const _SocialLink({
    required this.label,
    required this.handle,
    required this.url,
    required this.icon,
  });

  final String label;
  final String handle;
  final String url;
  final IconData icon;
}

class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  static const List<_SocialLink> _socialLinks = [
    _SocialLink(
      label: 'LinkedIn',
      handle: 'in/anantharasa-rathursikan',
      url: 'https://www.linkedin.com/in/anantharasa-rathursikan-178591392/',
      icon: Icons.work_outline_rounded,
    ),
    _SocialLink(
      label: 'Instagram',
      handle: '@imleorathu',
      url: 'https://www.instagram.com/imleorathu/',
      icon: Icons.camera_alt_outlined,
    ),
    _SocialLink(
      label: 'Facebook',
      handle: '@leo.rathu',
      url: 'https://www.facebook.com/leo.rathu',
      icon: Icons.public_rounded,
    ),
    _SocialLink(
      label: 'GitHub',
      handle: 'imleorathu',
      url: 'https://github.com/imleorathu',
      icon: Icons.code_rounded,
    ),
  ];

  static String? _cachedVersion;
  static String? _cachedBuildNumber;

  String _version = _cachedVersion ?? AppInfo.version;
  String _buildNumber = _cachedBuildNumber ?? AppInfo.buildNumber;

  @override
  void initState() {
    super.initState();
    if (_cachedVersion == null) {
      unawaited(_loadAppVersion());
    }
  }

  Future<void> _loadAppVersion() async {
    final info = await PlatformBridge.getAppVersionInfo();
    if (info == null) return;
    final version = (info['version'] as String?)?.trim();
    final build = (info['buildNumber'] as String?)?.trim();
    if (version != null && version.isNotEmpty) {
      _cachedVersion = version;
    }
    if (build != null && build.isNotEmpty) {
      _cachedBuildNumber = build;
    }
    if (!mounted) return;
    setState(() {
      if (_cachedVersion != null) _version = _cachedVersion!;
      if (_cachedBuildNumber != null) _buildNumber = _cachedBuildNumber!;
    });
  }

  String get _displayVersion =>
      _buildNumber.isNotEmpty ? '$_version ($_buildNumber)' : _version;

  Future<void> _openExternalLink(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && mounted) {
        showAppSnackBar(context, content: Text('Could not open $url'));
      }
    } catch (_) {
      if (mounted) {
        showAppSnackBar(context, content: Text('Could not open $url'));
      }
    }
  }

  void _openLicenses() {
    showLicensePage(
      context: context,
      applicationName: AppInfo.appName,
      applicationVersion: _displayVersion,
      applicationLegalese: AppInfo.copyright,
      applicationIcon: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Image.asset(
            'assets/images/logo.png',
            width: 56,
            height: 56,
            cacheWidth: 168,
            cacheHeight: 168,
          ),
        ),
      ),
    );
  }

  Widget _buildHeroCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isMuses = context.isMuses;

    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Column(
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: colorScheme.outlineVariant.withValues(alpha: 0.3),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(19),
              child: Image.asset(
                'assets/images/logo.png',
                width: 76,
                height: 76,
                cacheWidth: 228,
                cacheHeight: 228,
                fit: BoxFit.cover,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            AppInfo.appName,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            AppInfo.description,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16 + wideListInset(context),
        16,
        16 + wideListInset(context),
        8,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isMuses
              ? colorScheme.surfaceContainerHigh.withValues(alpha: 0.72)
              : colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(isMuses ? 22 : 20),
          border: Border.all(
            color: colorScheme.outlineVariant.withValues(
              alpha: isMuses ? 0.25 : 0.4,
            ),
          ),
        ),
        child: content,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isMuses = context.isMuses;

    Widget trailingValue(String text) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 190),
      child: Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.end,
      ),
    );

    return PopScope(
      canPop: true,
      child: Scaffold(
        body: CustomScrollView(
          slivers: [
            AppSliverHeader.page(title: context.l10n.aboutTitle),
            SliverToBoxAdapter(child: _buildHeroCard(context)),
            ...settingsSectionSlivers(
              title: 'Application',
              children: [
                SettingsItem(
                  icon: Icons.system_update_rounded,
                  title: context.l10n.apkTitle,
                  onTap: () => AppUpdatesPage.open(context),
                ),
                SettingsItem(
                  icon: isMuses
                      ? CupertinoIcons.info_circle
                      : Icons.info_outline_rounded,
                  title: 'Version',
                  trailing: trailingValue(_displayVersion),
                ),
                SettingsItem(
                  icon: isMuses
                      ? CupertinoIcons.person
                      : Icons.person_outline_rounded,
                  title: 'Author',
                  trailing: trailingValue(AppInfo.mobileAuthor),
                ),
                SettingsItem(
                  icon: isMuses
                      ? CupertinoIcons.doc_text
                      : Icons.description_outlined,
                  title: 'License',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      trailingValue(AppInfo.license),
                      const SizedBox(width: 4),
                      Icon(
                        isMuses
                            ? CupertinoIcons.chevron_forward
                            : Icons.chevron_right_rounded,
                        size: 18,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                  onTap: _openLicenses,
                  showDivider: false,
                ),
              ],
            ),
            ...settingsSectionSlivers(
              title: 'Social Media',
              children: [
                for (var i = 0; i < _socialLinks.length; i++)
                  SettingsItem(
                    icon: _socialLinks[i].icon,
                    title: _socialLinks[i].label,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        trailingValue(_socialLinks[i].handle),
                        const SizedBox(width: 4),
                        Icon(
                          isMuses
                              ? CupertinoIcons.chevron_forward
                              : Icons.chevron_right_rounded,
                          size: 18,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                    onTap: () => _openExternalLink(_socialLinks[i].url),
                    showDivider: i < _socialLinks.length - 1,
                  ),
              ],
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  20 + wideListInset(context),
                  16,
                  20 + wideListInset(context),
                  28,
                ),
                child: Text(
                  AppInfo.copyright,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            const NavBarSliverSpacer(),
          ],
        ),
      ),
    );
  }
}
