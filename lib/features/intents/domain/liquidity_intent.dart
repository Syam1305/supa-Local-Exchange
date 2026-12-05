import 'package:flutter/foundation.dart';

/// Opposite liquidity forms supported by LocalExchange.
enum LiquidityType {
  cash,
  upi;

  static LiquidityType fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'cash':
        return LiquidityType.cash;
      case 'upi':
        return LiquidityType.upi;
      default:
        throw FormatException('Unsupported liquidity type: $raw');
    }
  }

  String get dbValue => name;

  String get label {
    switch (this) {
      case LiquidityType.cash:
        return 'Physical Cash';
      case LiquidityType.upi:
        return 'UPI Balance';
    }
  }

  String get shortLabel {
    switch (this) {
      case LiquidityType.cash:
        return 'Cash';
      case LiquidityType.upi:
        return 'UPI';
    }
  }

  LiquidityType get opposite =>
      this == LiquidityType.cash ? LiquidityType.upi : LiquidityType.cash;
}

/// Canonical database lifecycle statuses for `public.liquidity_intents`.
enum IntentStatus {
  draft,
  active,
  paused,
  partiallyAllocated,
  fullyAllocated,
  completed,
  cancelled,
  expired;

  static IntentStatus fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'draft':
        return IntentStatus.draft;
      case 'active':
        return IntentStatus.active;
      case 'paused':
        return IntentStatus.paused;
      case 'partially_allocated':
        return IntentStatus.partiallyAllocated;
      case 'fully_allocated':
        return IntentStatus.fullyAllocated;
      case 'completed':
        return IntentStatus.completed;
      case 'cancelled':
        return IntentStatus.cancelled;
      case 'expired':
        return IntentStatus.expired;
      default:
        throw FormatException('Unsupported intent status: $raw');
    }
  }

  String get dbValue {
    switch (this) {
      case IntentStatus.draft:
        return 'draft';
      case IntentStatus.active:
        return 'active';
      case IntentStatus.paused:
        return 'paused';
      case IntentStatus.partiallyAllocated:
        return 'partially_allocated';
      case IntentStatus.fullyAllocated:
        return 'fully_allocated';
      case IntentStatus.completed:
        return 'completed';
      case IntentStatus.cancelled:
        return 'cancelled';
      case IntentStatus.expired:
        return 'expired';
    }
  }

  String get label {
    switch (this) {
      case IntentStatus.draft:
        return 'Draft';
      case IntentStatus.active:
        return 'Active';
      case IntentStatus.paused:
        return 'Paused';
      case IntentStatus.partiallyAllocated:
        return 'Partially Allocated';
      case IntentStatus.fullyAllocated:
        return 'Fully Allocated';
      case IntentStatus.completed:
        return 'Completed';
      case IntentStatus.cancelled:
        return 'Cancelled';
      case IntentStatus.expired:
        return 'Expired';
    }
  }

  bool get isTerminal =>
      this == IntentStatus.completed ||
      this == IntentStatus.cancelled ||
      this == IntentStatus.expired;

  bool get isEditable => !isTerminal;

  bool get canPause =>
      this == IntentStatus.active || this == IntentStatus.partiallyAllocated;

  bool get canResume => this == IntentStatus.paused;

  bool canCancel(int reservedAmountPaise) =>
      !isTerminal && reservedAmountPaise == 0;
}

/// Immutable status-change snapshot from `public.intent_status_history`.
@immutable
class IntentStatusHistoryEntry {
  const IntentStatusHistoryEntry({
    required this.id,
    required this.newStatus,
    required this.snapshotRequestedPaise,
    required this.snapshotReservedPaise,
    required this.snapshotCompletedPaise,
    required this.createdAt,
    this.previousStatus,
    this.reason,
  });

  factory IntentStatusHistoryEntry.fromJson(Map<String, dynamic> json) {
    return IntentStatusHistoryEntry(
      id: json['id']?.toString() ?? '',
      previousStatus: json['previous_status']?.toString(),
      newStatus: json['new_status']?.toString() ?? '',
      reason: json['reason']?.toString(),
      snapshotRequestedPaise:
          (json['snapshot_requested_paise'] as num?)?.toInt() ?? 0,
      snapshotReservedPaise:
          (json['snapshot_reserved_paise'] as num?)?.toInt() ?? 0,
      snapshotCompletedPaise:
          (json['snapshot_completed_paise'] as num?)?.toInt() ?? 0,
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  final String id;
  final String? previousStatus;
  final String newStatus;
  final String? reason;
  final int snapshotRequestedPaise;
  final int snapshotReservedPaise;
  final int snapshotCompletedPaise;
  final DateTime createdAt;
}

/// Immutable domain entity backed by `public.liquidity_intents`.
///
/// All monetary values use integer paise (`BIGINT`). Exact GPS coordinates are
/// never persisted or exposed.
@immutable
class LiquidityIntent {
  const LiquidityIntent({
    required this.id,
    required this.haveType,
    required this.needType,
    required this.requestedAmountPaise,
    required this.reservedAmountPaise,
    required this.completedAmountPaise,
    required this.remainingAmountPaise,
    required this.areaLabel,
    required this.approxGeohash,
    required this.discoveryRadiusMeters,
    required this.availableFrom,
    required this.availableUntil,
    required this.status,
    required this.version,
    required this.createdAt,
    required this.updatedAt,
    this.notes,
    this.statusHistory = const [],
  });

  factory LiquidityIntent.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    if (id.isEmpty) {
      throw const FormatException('Liquidity intent payload missing id.');
    }

    final rawHistory = json['status_history'];
    final history = rawHistory is List
        ? rawHistory
              .whereType<Map>()
              .map(
                (entry) => IntentStatusHistoryEntry.fromJson(
                  Map<String, dynamic>.from(entry),
                ),
              )
              .toList(growable: false)
        : const <IntentStatusHistoryEntry>[];

    final requested = (json['requested_amount_paise'] as num).toInt();
    final reserved = (json['reserved_amount_paise'] as num?)?.toInt() ?? 0;
    final completed = (json['completed_amount_paise'] as num?)?.toInt() ?? 0;
    final remaining =
        (json['remaining_amount_paise'] as num?)?.toInt() ??
        (requested - reserved - completed);

    return LiquidityIntent(
      id: id,
      haveType: LiquidityType.fromString(json['have_type']?.toString()),
      needType: LiquidityType.fromString(json['need_type']?.toString()),
      requestedAmountPaise: requested,
      reservedAmountPaise: reserved,
      completedAmountPaise: completed,
      remainingAmountPaise: remaining,
      areaLabel: json['area_label']?.toString() ?? '',
      approxGeohash: json['approx_geohash']?.toString() ?? '',
      discoveryRadiusMeters:
          (json['discovery_radius_meters'] as num?)?.toInt() ?? 3000,
      availableFrom: DateTime.parse(json['available_from'].toString()),
      availableUntil: DateTime.parse(json['available_until'].toString()),
      notes: json['notes']?.toString(),
      status: IntentStatus.fromString(json['status']?.toString()),
      version: (json['version'] as num?)?.toInt() ?? 1,
      createdAt: DateTime.parse(json['created_at'].toString()),
      updatedAt: DateTime.parse(json['updated_at'].toString()),
      statusHistory: history,
    );
  }

  final String id;
  final LiquidityType haveType;
  final LiquidityType needType;
  final int requestedAmountPaise;
  final int reservedAmountPaise;
  final int completedAmountPaise;
  final int remainingAmountPaise;
  final String areaLabel;
  final String approxGeohash;
  final int discoveryRadiusMeters;
  final DateTime availableFrom;
  final DateTime availableUntil;
  final String? notes;
  final IntentStatus status;
  final int version;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<IntentStatusHistoryEntry> statusHistory;

  bool get isLocalityLocked =>
      reservedAmountPaise > 0 || completedAmountPaise > 0;

  int get allocatedFloorPaise => reservedAmountPaise + completedAmountPaise;

  String get swapDirectionLabel =>
      'Have ${haveType.shortLabel} → Need ${needType.shortLabel}';
}
