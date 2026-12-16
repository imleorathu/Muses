import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

/// Classification of external metadata provider failures for compliant retry
/// and provider-specific cooldown handling.
enum ProviderFailureKind {
  /// HTTP 429 Too Many Requests: respect Retry-After and fall back immediately.
  http429,

  /// HTTP 5xx Server Error: exponential backoff per provider.
  http5xx,

  /// Transient network/timeout error: short retry interval.
  networkError,

  /// Provider returned no matching recording: short negative cache (15m).
  noMatch,

  /// Provider returned malformed/mismatched data: immediate fallback.
  invalidMetadata,

  /// Authentication or config failure: pause provider until config changes.
  authOrConfigError,
}

/// Per-provider cooldown and rate-limit state.
class ProviderHealthState {
  const ProviderHealthState({
    this.cooldownUntilMs = 0,
    this.consecutiveFailures = 0,
    this.pausedUntilConfigChange = false,
    this.lastFailureKind,
    this.lastRequestAtMs = 0,
  });

  final int cooldownUntilMs;
  final int consecutiveFailures;
  final bool pausedUntilConfigChange;
  final ProviderFailureKind? lastFailureKind;
  final int lastRequestAtMs;

  bool isAvailableAt(int nowMs) =>
      !pausedUntilConfigChange && nowMs >= cooldownUntilMs;

  ProviderHealthState copyWith({
    int? cooldownUntilMs,
    int? consecutiveFailures,
    bool? pausedUntilConfigChange,
    ProviderFailureKind? lastFailureKind,
    int? lastRequestAtMs,
  }) => ProviderHealthState(
    cooldownUntilMs: cooldownUntilMs ?? this.cooldownUntilMs,
    consecutiveFailures: consecutiveFailures ?? this.consecutiveFailures,
    pausedUntilConfigChange:
        pausedUntilConfigChange ?? this.pausedUntilConfigChange,
    lastFailureKind: lastFailureKind ?? this.lastFailureKind,
    lastRequestAtMs: lastRequestAtMs ?? this.lastRequestAtMs,
  );
}

/// Cached track-level lookup outcome (positive or short negative cache).
class CachedTrackLookup {
  const CachedTrackLookup({
    required this.isPositive,
    required this.expiresAtMs,
    required this.storedAtMs,
    this.providerId,
    this.payload,
  });

  final bool isPositive;
  final int expiresAtMs;
  final int storedAtMs;
  final String? providerId;
  final Map<String, dynamic>? payload;

  bool isFreshAt(int nowMs) => nowMs < expiresAtMs;

  Map<String, Object?> toJson() => {
    'p': isPositive,
    'e': expiresAtMs,
    's': storedAtMs,
    'pr': providerId,
    'd': payload,
  };

  factory CachedTrackLookup.fromJson(Map<String, dynamic> map) =>
      CachedTrackLookup(
        isPositive: map['p'] == true,
        expiresAtMs: (map['e'] as num?)?.toInt() ?? 0,
        storedAtMs: (map['s'] as num?)?.toInt() ?? 0,
        providerId: map['pr']?.toString(),
        payload: map['d'] is Map
            ? Map<String, dynamic>.from(map['d'] as Map)
            : null,
      );
}

/// Intelligent provider reliability manager with:
/// - Compliant per-provider rate limiting & Retry-After handling (HTTP 429)
/// - Exponential backoff for HTTP 5xx
/// - Short retry interval for transient network failures (20s)
/// - Short negative cache for no-match lookups (15m, never 24h)
/// - Immediate fallback on invalid metadata
/// - Config-pause for auth/config failures until configuration changes
/// - 7-day positive cache with offline read & online revalidation
/// - In-flight request deduplication
class ProviderReliabilityPolicy {
  ProviderReliabilityPolicy({int Function()? nowMs})
    : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  static final ProviderReliabilityPolicy instance = ProviderReliabilityPolicy();

  static const _cachePrefsKey = 'muses_provider_reliability_cache_v1';
  static const positiveCacheTtl = Duration(days: 7);
  static const noMatchCacheTtl = Duration(minutes: 15);
  static const networkRetryDelay = Duration(seconds: 20);
  static const default429RetryDelay = Duration(seconds: 60);
  static const max429RetryDelay = Duration(minutes: 15);
  static const minProviderSpacing = Duration(milliseconds: 250);

  final int Function() _nowMs;
  final Map<String, ProviderHealthState> _providerHealth = {};
  final Map<String, CachedTrackLookup> _lookupCache = {};
  final Map<String, Future<Object?>> _inFlight = {};
  bool _loaded = false;

  /// Classifies an arbitrary error object into a [ProviderFailureKind].
  static ({ProviderFailureKind kind, Duration? retryAfter}) classifyError(
    Object error,
  ) {
    final text = error.toString().toLowerCase();
    if (text.contains('429') ||
        text.contains('rate limit') ||
        text.contains('too many requests')) {
      final match = RegExp(r'retry-after[:\s=]+(\d+)').firstMatch(text);
      final seconds = match != null ? int.tryParse(match.group(1)!) : null;
      return (
        kind: ProviderFailureKind.http429,
        retryAfter: seconds != null
            ? Duration(seconds: seconds.clamp(5, max429RetryDelay.inSeconds))
            : default429RetryDelay,
      );
    }
    if (RegExp(r'\b50[0-9]\b').hasMatch(text) ||
        text.contains('internal server error') ||
        text.contains('bad gateway') ||
        text.contains('service unavailable')) {
      return (kind: ProviderFailureKind.http5xx, retryAfter: null);
    }
    if (text.contains('401') ||
        text.contains('403') ||
        text.contains('unauthorized') ||
        text.contains('invalid api key') ||
        text.contains('not configured')) {
      return (kind: ProviderFailureKind.authOrConfigError, retryAfter: null);
    }
    if (text.contains('format') ||
        text.contains('invalid json') ||
        text.contains('parse')) {
      return (kind: ProviderFailureKind.invalidMetadata, retryAfter: null);
    }
    return (kind: ProviderFailureKind.networkError, retryAfter: null);
  }

  /// Whether [providerId] can be queried right now without violating cooldowns.
  bool canQueryProvider(String providerId) {
    final state = _providerHealth[providerId];
    if (state == null) return true;
    return state.isAvailableAt(_nowMs());
  }

  ProviderHealthState? healthOf(String providerId) =>
      _providerHealth[providerId];

  /// Enforces compliant per-provider minimum request spacing.
  Future<void> respectRateLimit(String providerId) async {
    final now = _nowMs();
    final state = _providerHealth[providerId];
    if (state != null && state.lastRequestAtMs > 0) {
      final elapsed = now - state.lastRequestAtMs;
      final waitMs = minProviderSpacing.inMilliseconds - elapsed;
      if (waitMs > 0) {
        await Future<void>.delayed(Duration(milliseconds: waitMs));
      }
    }
    _providerHealth[providerId] = (state ?? const ProviderHealthState())
        .copyWith(lastRequestAtMs: _nowMs());
  }

  /// Records a successful response from [providerId], resetting backoff state.
  void recordProviderSuccess(String providerId) {
    final current = _providerHealth[providerId];
    _providerHealth[providerId] = ProviderHealthState(
      cooldownUntilMs: 0,
      consecutiveFailures: 0,
      pausedUntilConfigChange: false,
      lastFailureKind: null,
      lastRequestAtMs: current?.lastRequestAtMs ?? _nowMs(),
    );
  }

  /// Records a provider failure and applies the exact retry/cooldown policy.
  void recordProviderFailure(
    String providerId,
    ProviderFailureKind kind, {
    Duration? retryAfter,
  }) {
    final now = _nowMs();
    final prev = _providerHealth[providerId] ?? const ProviderHealthState();
    final failures = prev.consecutiveFailures + 1;

    switch (kind) {
      case ProviderFailureKind.http429:
        final wait = retryAfter ?? default429RetryDelay;
        final clamped = wait > max429RetryDelay ? max429RetryDelay : wait;
        _providerHealth[providerId] = prev.copyWith(
          cooldownUntilMs: now + clamped.inMilliseconds,
          consecutiveFailures: failures,
          lastFailureKind: kind,
        );
      case ProviderFailureKind.http5xx:
        // Exponential backoff: 30s, 2m, 8m, capped at 30m.
        final seconds = (30 * math.pow(4, (failures - 1).clamp(0, 3))).toInt();
        final cappedMs = math.min(seconds, 1800) * 1000;
        _providerHealth[providerId] = prev.copyWith(
          cooldownUntilMs: now + cappedMs,
          consecutiveFailures: failures,
          lastFailureKind: kind,
        );
      case ProviderFailureKind.networkError:
        _providerHealth[providerId] = prev.copyWith(
          cooldownUntilMs: now + networkRetryDelay.inMilliseconds,
          consecutiveFailures: failures,
          lastFailureKind: kind,
        );
      case ProviderFailureKind.authOrConfigError:
        _providerHealth[providerId] = prev.copyWith(
          pausedUntilConfigChange: true,
          consecutiveFailures: failures,
          lastFailureKind: kind,
        );
      case ProviderFailureKind.noMatch:
      case ProviderFailureKind.invalidMetadata:
        // Do not block the provider globally for single-track no-match or
        // malformed metadata; continue to other providers immediately.
        _providerHealth[providerId] = prev.copyWith(lastFailureKind: kind);
    }
  }

  /// Clears auth/config pauses after provider configuration changes.
  void resetConfigFailures() {
    for (final entry in _providerHealth.entries.toList()) {
      if (entry.value.pausedUntilConfigChange) {
        _providerHealth[entry.key] = const ProviderHealthState();
      }
    }
  }

  /// Deduplicates concurrent identical requests across UI and background queue.
  Future<T> deduplicate<T>(String key, Future<T> Function() work) async {
    final existing = _inFlight[key];
    if (existing != null) {
      return await existing as T;
    }
    final future = work();
    _inFlight[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
      }
    }
  }

  /// Reads cached lookup for [trackKey]. When [allowStaleOffline] is true,
  /// returns even expired positive entries so offline lookups still work.
  Future<CachedTrackLookup?> getCachedLookup(
    String trackKey, {
    bool allowStaleOffline = false,
  }) async {
    await _ensureLoaded();
    final entry = _lookupCache[trackKey];
    if (entry == null) return null;
    if (entry.isFreshAt(_nowMs())) return entry;
    if (allowStaleOffline && entry.isPositive) return entry;
    return null;
  }

  Future<void> cachePositive(
    String trackKey, {
    required String providerId,
    required Map<String, dynamic> payload,
  }) async {
    await _ensureLoaded();
    final now = _nowMs();
    _lookupCache[trackKey] = CachedTrackLookup(
      isPositive: true,
      storedAtMs: now,
      expiresAtMs: now + positiveCacheTtl.inMilliseconds,
      providerId: providerId,
      payload: payload,
    );
    await _persist();
  }

  Future<void> cacheNoMatch(String trackKey) async {
    await _ensureLoaded();
    final now = _nowMs();
    _lookupCache[trackKey] = CachedTrackLookup(
      isPositive: false,
      storedAtMs: now,
      expiresAtMs: now + noMatchCacheTtl.inMilliseconds,
    );
    await _persist();
  }

  void clearMemory() {
    _providerHealth.clear();
    _lookupCache.clear();
    _inFlight.clear();
    _loaded = false;
  }

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cachePrefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      for (final entry in decoded.entries) {
        if (entry.value is Map<String, dynamic>) {
          _lookupCache[entry.key] = CachedTrackLookup.fromJson(
            entry.value as Map<String, dynamic>,
          );
        }
      }
    } catch (_) {}
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final trimmed = _lookupCache.entries.take(300);
      final jsonMap = <String, Object?>{
        for (final e in trimmed) e.key: e.value.toJson(),
      };
      await prefs.setString(_cachePrefsKey, jsonEncode(jsonMap));
    } catch (_) {}
  }
}
