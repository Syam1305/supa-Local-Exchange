import 'dart:convert';
import 'dart:math';

import '../errors/app_exception.dart';

/// Generates and caches in-memory idempotency UUIDv4 keys per logical client
/// operation so retries reuse the original key while parameter changes,
/// expired retention windows, or new logical operations receive fresh keys
/// without persisting sensitive data.
class IdempotencyKeyManager {
  IdempotencyKeyManager({
    Random? random,
    DateTime Function()? clock,
    this.keyTtl = defaultKeyTtl,
  }) : _random = random ?? Random.secure(),
       _clock = clock ?? DateTime.now;

  /// Matches slightly under the server's 24-hour idempotency replay window so
  /// stale keys are never assumed replay-safe or reused indefinitely.
  static const Duration defaultKeyTtl = Duration(hours: 23);

  final Random _random;
  final DateTime Function() _clock;
  final Duration keyTtl;
  final Map<String, _PendingOperationKey> _activeKeys =
      <String, _PendingOperationKey>{};

  /// Returns the active key for [scope] if [signature] matches and the key has
  /// not exceeded [keyTtl], otherwise creates a new key scoped to this operation.
  String resolveKey({
    required String scope,
    required String signature,
    String? explicitKey,
  }) {
    final trimmedExplicit = explicitKey?.trim();
    if (trimmedExplicit != null && trimmedExplicit.isNotEmpty) {
      return trimmedExplicit;
    }

    final now = _clock();
    final digest = _digestSignature(signature);
    final existing = _activeKeys[scope];
    if (existing != null &&
        existing.signatureDigest == digest &&
        now.difference(existing.createdAt) < keyTtl) {
      return existing.key;
    }

    final freshKey = _newUuidV4();
    _activeKeys[scope] = _PendingOperationKey(
      signatureDigest: digest,
      key: freshKey,
      createdAt: now,
    );
    return freshKey;
  }

  /// Clears the cached key after the server returns a definitive success so
  /// any future distinct operation starts with a new key.
  void completeSuccess(String scope) {
    _activeKeys.remove(scope);
  }

  /// Preserves the key across retryable/ambiguous network failures and clears
  /// it on definitive non-retryable validation or auth errors.
  void handleFailure(String scope, Object error) {
    if (error is ValidationException ||
        error is AuthFailureException ||
        error is ConfigurationException) {
      _activeKeys.remove(scope);
    }
  }

  /// Clears all cached keys (for example on sign-out, account switch, or dispose).
  void reset() {
    _activeKeys.clear();
  }

  int get activeKeyCount => _activeKeys.length;

  /// Non-reversible 64-bit two-lane digest so raw user descriptions or phones
  /// are never retained in memory alongside operation keys.
  static String _digestSignature(String input) {
    final bytes = utf8.encode(input);
    var h1 = 0x811c9dc5;
    var h2 = 0x01000193;
    for (final b in bytes) {
      h1 ^= b;
      h1 = (h1 * 0x01000193) & 0xffffffff;
      h2 ^= (b + 31) & 0xff;
      h2 = (h2 * 0x9e3779b1) & 0xffffffff;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}'
        '${h2.toRadixString(16).padLeft(8, '0')}';
  }

  String _newUuidV4() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    return '${hex(bytes[0])}${hex(bytes[1])}${hex(bytes[2])}${hex(bytes[3])}-'
        '${hex(bytes[4])}${hex(bytes[5])}-'
        '${hex(bytes[6])}${hex(bytes[7])}-'
        '${hex(bytes[8])}${hex(bytes[9])}-'
        '${hex(bytes[10])}${hex(bytes[11])}${hex(bytes[12])}'
        '${hex(bytes[13])}${hex(bytes[14])}${hex(bytes[15])}';
  }
}

class _PendingOperationKey {
  const _PendingOperationKey({
    required this.signatureDigest,
    required this.key,
    required this.createdAt,
  });

  final String signatureDigest;
  final String key;
  final DateTime createdAt;
}
