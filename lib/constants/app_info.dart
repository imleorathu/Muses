import 'package:flutter/foundation.dart';

class AppInfo {
  static const String version = '1.2.0';
  static const String buildNumber = '2003';

  static const String gitCommit = String.fromEnvironment('GIT_COMMIT');
  static String get shortGitCommit =>
      gitCommit.length > 8 ? gitCommit.substring(0, 8) : gitCommit;

  /// The version shown to people; debug builds stay internal.
  static String get displayVersion => versionLabel();

  @visibleForTesting
  static String versionLabel({bool debug = kDebugMode}) =>
      debug ? 'Internal' : version;

  static const String appName = 'Muses';
  static const String packageName = 'com.musesapp.muses';
  static const String description =
      'A calm, tactile Android music, radio & podcast player';
  static const String license = 'GNU GPL v3.0 / LGPL-3.0-only';
  static const String copyright = '© 2026 Aanantharasa Rathursikan';

  static const String mobileAuthor = 'Aanantharasa Rathursikan';

  /// Configure these placeholders to enable standalone update/remote-config
  /// infrastructure for Muses. Left empty so Muses never contacts upstream
  /// Mornye servers.
  static const String githubRepo = '';
  static const String githubUrl = '';
  static const String desktopGithubRepo = '';
  static const String remoteConfigApiUrl = '';

  static const String kofiUrl = '';
  static const String githubSponsorsUrl = '';
}
