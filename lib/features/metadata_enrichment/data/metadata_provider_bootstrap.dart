import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:muses/services/platform_bridge.dart';
import 'package:muses/utils/logger.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _log = AppLogger('MetadataProviderBootstrap');

/// Verified descriptor for a JavaScript-compatible metadata provider package
/// from the extension registry.
class RegistryMetadataProvider {
  const RegistryMetadataProvider({
    required this.id,
    required this.version,
    required this.downloadUrl,
    required this.sha256,
    this.minAppVersion,
  });

  final String id;
  final String version;
  final String downloadUrl;
  final String sha256;
  final String? minAppVersion;
}

/// Hidden backend bootstrap that verifies and loads JavaScript-compatible
/// `registry.json` metadata providers into Muses's existing extension runtime
/// in strict priority order: Apple Music #1, Spotify Web #2, YouTube Music #3,
/// Deezer #4, Tidal #5, Qobuz #6, Amazon Music #7, SoundCloud #8, JioSaavn #9,
/// followed by other compatible public metadata providers.
///
/// Metadata-only: never exposes any UI, never restores the Extensions page,
/// and keeps third-party download fallback disabled.
class MetadataProviderBootstrap {
  MetadataProviderBootstrap._();

  // Use the stable repository ID so renames do not break provider discovery.
  static const registryUrl =
      'https://api.github.com/repositories/1132936528/contents/registry.json?ref=main';

  static const _bootstrappedVersionKey =
      'muses_hidden_metadata_providers_v1_sig';

  /// Strict sequential provider priority order.
  static const List<String> providerPriority = [
    'apple-music',
    'spotify-web',
    'ytmusic-spotiflac',
    'deezer',
    'tidal-web',
    'qobuz-web',
    'amazon',
    'soundcloud',
    'jiosaavn',
    'beatport',
    'bugs-music',
    'melon-music',
    'genie-music',
  ];

  /// Providers that require private user server URLs or are non-catalog.
  static const Set<String> excludedProviders = {'jellyfin'};

  static Future<List<String>>? _inFlight;

  /// Ensures compatible metadata providers are installed, SHA-256 verified,
  /// enabled for metadata-only lookup, and ordered with Apple Music first.
  /// Returns the active ordered list of available provider IDs.
  static Future<List<String>> ensureReady({
    http.Client? client,
    bool forceRefresh = false,
  }) {
    return _inFlight ??= _bootstrap(
      client: client,
      forceRefresh: forceRefresh,
    ).whenComplete(() => _inFlight = null);
  }

  static Future<List<String>> _bootstrap({
    http.Client? client,
    required bool forceRefresh,
  }) async {
    if (!PlatformBridge.supportsCoreBackend) {
      return const [];
    }

    try {
      final appDir = await getApplicationSupportDirectory();
      final extDir = Directory('${appDir.path}/metadata_providers');
      if (!await extDir.exists()) {
        await extDir.create(recursive: true);
      }

      // Initialize the native extension runtime if not yet active.
      final dataDir = Directory('${appDir.path}/metadata_providers_data');
      if (!await dataDir.exists()) {
        await dataDir.create(recursive: true);
      }

      final installed = await _safeInstalledExtensions();
      final installedIds = <String, String>{
        for (final ext in installed)
          if (ext['id'] is String)
            (ext['id'] as String): (ext['version']?.toString() ?? ''),
      };

      final prefs = await SharedPreferences.getInstance();
      final alreadyDone =
          !forceRefresh &&
          prefs.getString(_bootstrappedVersionKey) ==
              providerPriority.join(',') &&
          installedIds.containsKey('apple-music') &&
          installedIds.containsKey('spotify-web');

      if (!alreadyDone) {
        final catalog = await fetchCompatibleCatalog(client: client);
        for (final entry in catalog) {
          if (installedIds[entry.id] == entry.version) continue;
          await _downloadVerifyAndLoad(entry, extDir, client: client);
        }
        await prefs.setString(
          _bootstrappedVersionKey,
          providerPriority.join(','),
        );
      }

      // Re-read installed providers, enable metadata-capable ones, enforce
      // strict Apple Music -> Spotify -> ... priority, and disable downloads.
      final current = await _safeInstalledExtensions();
      final metadataIds = <String>{};
      for (final ext in current) {
        final id = ext['id']?.toString() ?? '';
        if (id.isEmpty || excludedProviders.contains(id)) continue;
        final types = ext['types'] ?? ext['type'];
        final isMetadata =
            ext['has_metadata_provider'] == true ||
            ext['metadataProvider'] == true ||
            (types is List && types.contains('metadata_provider'));
        if (!isMetadata) continue;
        metadataIds.add(id);
        if (ext['enabled'] != true) {
          try {
            await PlatformBridge.setExtensionEnabled(id, true);
          } catch (_) {}
        }
      }

      final ordered = orderProvidersByPriority(metadataIds);
      if (ordered.isNotEmpty) {
        try {
          await PlatformBridge.setMetadataProviderPriority(ordered);
          // Metadata-only: never enable third-party audio download fallbacks.
          await PlatformBridge.setDownloadFallbackExtensionIds(const []);
        } catch (e) {
          _log.w('Failed to apply hidden metadata provider priority: $e');
        }
      }
      return ordered;
    } catch (e) {
      _log.w('Hidden metadata provider bootstrap deferred: $e');
      return const [];
    }
  }

  static Future<List<Map<String, dynamic>>> _safeInstalledExtensions() async {
    try {
      return await PlatformBridge.getInstalledExtensions();
    } catch (_) {
      return const [];
    }
  }

  /// Fetches and parses `registry.json`, filtering out non-catalog packages
  /// and sorting strictly by [providerPriority].
  @visibleForTesting
  static Future<List<RegistryMetadataProvider>> fetchCompatibleCatalog({
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      final resp = await httpClient
          .get(
            Uri.parse(registryUrl),
            headers: const {'Accept': 'application/vnd.github.raw+json'},
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) return const [];
      return parseRegistryCatalog(decoded);
    } catch (_) {
      return const [];
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  @visibleForTesting
  static List<RegistryMetadataProvider> parseRegistryCatalog(
    Map<String, dynamic> decoded,
  ) {
    final rawList = decoded['extensions'];
    if (rawList is! List) return const [];
    final byId = <String, RegistryMetadataProvider>{};
    for (final item in rawList.whereType<Map<String, dynamic>>()) {
      final id = item['id']?.toString().trim() ?? '';
      final version = item['version']?.toString().trim() ?? '';
      final url = item['download_url']?.toString().trim() ?? '';
      final sha = item['sha256']?.toString().trim().toLowerCase() ?? '';
      if (id.isEmpty ||
          version.isEmpty ||
          url.isEmpty ||
          sha.length != 64 ||
          excludedProviders.contains(id)) {
        continue;
      }
      byId[id] = RegistryMetadataProvider(
        id: id,
        version: version,
        downloadUrl: url,
        sha256: sha,
        minAppVersion: item['min_app_version']?.toString(),
      );
    }

    final orderedIds = orderProvidersByPriority(byId.keys.toSet());
    return [for (final id in orderedIds) byId[id]!];
  }

  /// Orders [availableIds] strictly according to [providerPriority], appending
  /// any additional compatible providers in alphabetical order.
  @visibleForTesting
  static List<String> orderProvidersByPriority(Set<String> availableIds) {
    final ordered = <String>[
      for (final id in providerPriority)
        if (availableIds.contains(id)) id,
    ];
    final rest =
        availableIds
            .where(
              (id) => !ordered.contains(id) && !excludedProviders.contains(id),
            )
            .toList()
          ..sort();
    return [...ordered, ...rest];
  }

  /// Verifies an `.sflx` package's SHA-256 digest and inspects its embedded
  /// `manifest.json` for `metadata_provider` capability and declared network
  /// permissions before allowing execution.
  @visibleForTesting
  static bool verifyPackageIntegrityAndManifest(
    Uint8List bytes, {
    required String expectedSha256,
  }) {
    final actualSha = sha256.convert(bytes).toString().toLowerCase();
    if (actualSha != expectedSha256.toLowerCase()) return false;
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final manifestFile = archive.findFile('manifest.json');
      if (manifestFile == null) return false;
      final manifestJson = jsonDecode(utf8.decode(manifestFile.content));
      if (manifestJson is! Map<String, dynamic>) return false;
      final types = manifestJson['type'] ?? manifestJson['types'];
      final supportsMetadata =
          manifestJson['metadataProvider'] == true ||
          (types is List && types.contains('metadata_provider'));
      if (!supportsMetadata) return false;
      final perms = manifestJson['permissions'];
      if (perms is Map<String, dynamic>) {
        final net = perms['network'];
        if (net is List && net.isEmpty) return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _downloadVerifyAndLoad(
    RegistryMetadataProvider entry,
    Directory extDir, {
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      final resp = await httpClient
          .get(Uri.parse(entry.downloadUrl))
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) return;
      final bytes = resp.bodyBytes;
      if (!verifyPackageIntegrityAndManifest(
        bytes,
        expectedSha256: entry.sha256,
      )) {
        _log.w(
          'Rejected metadata provider ${entry.id}: checksum/manifest mismatch',
        );
        return;
      }
      final file = File('${extDir.path}/${entry.id}.sflx');
      await file.writeAsBytes(bytes, flush: true);
      try {
        await PlatformBridge.upgradeExtension(file.path);
      } catch (_) {
        await PlatformBridge.loadExtensionFromPath(file.path);
      }
    } catch (e) {
      _log.d('Deferred provider ${entry.id}: $e');
    } finally {
      if (ownsClient) httpClient.close();
    }
  }
}
