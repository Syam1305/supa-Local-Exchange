import '../../../core/money/paise_formatter.dart';
import 'liquidity_intent.dart';

/// Client-side validation mirroring PostgreSQL RPC checks for liquidity intents.
///
/// All monetary calculations use integer paise only.
class IntentValidator {
  const IntentValidator._();

  /// Minimum intent amount enforced by the schema (`requested_amount_paise >= 10000`).
  static const int minAmountPaise = 10000;

  static const int minRadiusMeters = 500;
  static const int maxRadiusMeters = 25000;

  static final RegExp _phoneLikePattern = RegExp(
    r'(\+?[0-9][0-9\s\-().]{5,}[0-9])',
  );
  static final RegExp _urlPattern = RegExp(
    r'(https?://|www\.|\.(com|in|org|net|io|co)\b)',
    caseSensitive: false,
  );
  static final RegExp _handlePattern = RegExp(r'@[A-Za-z0-9._-]+');

  static String normalizeSingleLine(String input) {
    return input.trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  static bool isValidPair(LiquidityType have, LiquidityType need) =>
      have != need;

  static String? validateAmountText(
    String? value, {
    int minAllocatedPaise = 0,
  }) {
    final raw = (value ?? '').trim();
    if (raw.isEmpty) {
      return 'Enter an exchange amount in INR.';
    }
    final paise = PaiseFormatter.tryParseInrToPaise(raw);
    if (paise == null) {
      return 'Enter a valid positive INR amount (up to 2 decimals).';
    }
    if (paise < minAmountPaise) {
      return 'Minimum intent amount is ${PaiseFormatter.formatInr(minAmountPaise)}.';
    }
    if (paise < minAllocatedPaise) {
      return 'Amount cannot be lower than already allocated ${PaiseFormatter.formatInr(minAllocatedPaise)}.';
    }
    return null;
  }

  static String? validateAreaLabel(String? value) {
    final normalized = normalizeSingleLine(value ?? '');
    if (normalized.isEmpty) {
      return 'Enter an approximate neighborhood or city area.';
    }
    if (normalized.length < 3 || normalized.length > 120) {
      return 'Locality description must be 3 to 120 characters.';
    }
    if (_containsRestrictedContactPattern(normalized)) {
      return 'Do not include phone numbers, links, or handles in locality.';
    }
    return null;
  }

  static String? validateNotes(String? value) {
    final normalized = normalizeSingleLine(value ?? '');
    if (normalized.isEmpty) {
      return null;
    }
    if (normalized.length > 280) {
      return 'Notes must be 280 characters or fewer.';
    }
    if (_containsRestrictedContactPattern(normalized)) {
      return 'Do not include phone numbers, links, or handles in notes.';
    }
    return null;
  }

  static String? validateRadius(int radiusMeters) {
    if (radiusMeters < minRadiusMeters || radiusMeters > maxRadiusMeters) {
      return 'Discovery radius must be between 500 m and 25 km.';
    }
    return null;
  }

  static bool _containsRestrictedContactPattern(String value) {
    return _phoneLikePattern.hasMatch(value) ||
        _urlPattern.hasMatch(value) ||
        _handlePattern.hasMatch(value);
  }
}
