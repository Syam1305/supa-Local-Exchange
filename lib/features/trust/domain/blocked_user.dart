import 'package:flutter/foundation.dart';

/// Client-side normalization and validation mirroring `public.block_counterparty`
/// and `public.unblock_counterparty` backend constraints.
class TrustValidator {
  const TrustValidator._();

  static const int maxReasonLength = 200;

  static final RegExp _publicIdPattern = RegExp(r'^LEX-[A-Z2-9]{6}$');
  static final RegExp _controlChars = RegExp(r'[\x00-\x1F\x7F]+');

  static String normalizePublicId(String raw) => raw.trim().toUpperCase();

  static bool isValidPublicId(String raw) =>
      _publicIdPattern.hasMatch(normalizePublicId(raw));

  static String? normalizeReason(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.replaceAll(_controlChars, ' ').trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  static String? validateReason(String? raw) {
    final normalized = normalizeReason(raw);
    if (normalized != null && normalized.length > maxReasonLength) {
      return 'Block reason cannot exceed $maxReasonLength characters.';
    }
    return null;
  }
}

/// Privacy-safe projection of a counterparty blocked by the signed-in user,
/// returned by `public.get_my_blocked_users`.
///
/// Internal `blockId` is retained only as an internal model key and must never
/// be rendered in user-facing UI.
@immutable
class BlockedUser {
  const BlockedUser({
    required this.blockId,
    required this.blockedPublicId,
    required this.blockedDisplayName,
    this.reason,
    required this.createdAt,
  });

  factory BlockedUser.fromJson(Map<String, dynamic> json) {
    final publicId = TrustValidator.normalizePublicId(
      json['blocked_public_id']?.toString() ?? '',
    );
    if (!TrustValidator.isValidPublicId(publicId)) {
      throw const FormatException(
        'Blocked user payload missing valid blocked_public_id.',
      );
    }

    final rawDisplayName = json['blocked_display_name']?.toString().trim();
    final displayName = (rawDisplayName == null || rawDisplayName.isEmpty)
        ? 'LocalExchange Peer'
        : rawDisplayName;

    final createdAt = DateTime.tryParse(json['created_at']?.toString() ?? '');
    if (createdAt == null) {
      throw const FormatException(
        'Blocked user payload missing valid created_at.',
      );
    }

    return BlockedUser(
      blockId: json['block_id']?.toString().trim() ?? '',
      blockedPublicId: publicId,
      blockedDisplayName: displayName,
      reason: TrustValidator.normalizeReason(json['reason']?.toString()),
      createdAt: createdAt,
    );
  }

  final String blockId;
  final String blockedPublicId;
  final String blockedDisplayName;
  final String? reason;
  final DateTime createdAt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BlockedUser &&
          runtimeType == other.runtimeType &&
          blockId == other.blockId &&
          blockedPublicId == other.blockedPublicId &&
          blockedDisplayName == other.blockedDisplayName &&
          reason == other.reason &&
          createdAt == other.createdAt;

  @override
  int get hashCode => Object.hash(
    blockId,
    blockedPublicId,
    blockedDisplayName,
    reason,
    createdAt,
  );
}

/// Response returned by `public.block_counterparty`.
@immutable
class BlockCounterpartyResult {
  const BlockCounterpartyResult({
    required this.blockId,
    required this.blockedPublicId,
    required this.blockedDisplayName,
    this.reason,
    required this.createdAt,
  });

  factory BlockCounterpartyResult.fromJson(Map<String, dynamic> json) {
    final blocked = BlockedUser.fromJson(json);
    return BlockCounterpartyResult(
      blockId: blocked.blockId,
      blockedPublicId: blocked.blockedPublicId,
      blockedDisplayName: blocked.blockedDisplayName,
      reason: blocked.reason,
      createdAt: blocked.createdAt,
    );
  }

  final String blockId;
  final String blockedPublicId;
  final String blockedDisplayName;
  final String? reason;
  final DateTime createdAt;

  BlockedUser toBlockedUser() => BlockedUser(
    blockId: blockId,
    blockedPublicId: blockedPublicId,
    blockedDisplayName: blockedDisplayName,
    reason: reason,
    createdAt: createdAt,
  );
}

/// Response returned by `public.unblock_counterparty`.
@immutable
class UnblockCounterpartyResult {
  const UnblockCounterpartyResult({
    required this.unblocked,
    required this.alreadyUnblocked,
    this.blockId,
    required this.counterpartyPublicId,
  });

  factory UnblockCounterpartyResult.fromJson(Map<String, dynamic> json) {
    final publicId = TrustValidator.normalizePublicId(
      json['counterparty_public_id']?.toString() ?? '',
    );
    if (!TrustValidator.isValidPublicId(publicId)) {
      throw const FormatException(
        'Unblock payload missing valid counterparty_public_id.',
      );
    }
    if (json['unblocked'] is! bool || json['already_unblocked'] is! bool) {
      throw const FormatException(
        'Unblock payload missing boolean status flags.',
      );
    }
    final rawBlockId = json['block_id']?.toString().trim();
    return UnblockCounterpartyResult(
      unblocked: json['unblocked'] as bool,
      alreadyUnblocked: json['already_unblocked'] as bool,
      blockId: (rawBlockId == null || rawBlockId.isEmpty) ? null : rawBlockId,
      counterpartyPublicId: publicId,
    );
  }

  final bool unblocked;
  final bool alreadyUnblocked;
  final String? blockId;
  final String counterpartyPublicId;
}
