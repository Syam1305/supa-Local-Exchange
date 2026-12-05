import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/features/intents/domain/intent_validator.dart';
import 'package:local_exchange/features/intents/domain/liquidity_intent.dart';

void main() {
  group('IntentValidator', () {
    test('enforces opposite liquidity types', () {
      expect(
        IntentValidator.isValidPair(LiquidityType.cash, LiquidityType.upi),
        isTrue,
      );
      expect(
        IntentValidator.isValidPair(LiquidityType.upi, LiquidityType.cash),
        isTrue,
      );
      expect(
        IntentValidator.isValidPair(LiquidityType.cash, LiquidityType.cash),
        isFalse,
      );
      expect(
        IntentValidator.isValidPair(LiquidityType.upi, LiquidityType.upi),
        isFalse,
      );
    });

    test('validates INR amounts in integer paise and allocation floors', () {
      expect(IntentValidator.validateAmountText('5000'), isNull);
      expect(IntentValidator.validateAmountText('100'), isNull);
      expect(IntentValidator.validateAmountText('1,500.50'), isNull);
      expect(IntentValidator.validateAmountText(''), isNotNull);
      expect(IntentValidator.validateAmountText('-500'), isNotNull);
      expect(IntentValidator.validateAmountText('99.99'), isNotNull);
      expect(IntentValidator.validateAmountText('abc'), isNotNull);
      expect(
        IntentValidator.validateAmountText('1500', minAllocatedPaise: 200000),
        isNotNull,
      );
      expect(
        IntentValidator.validateAmountText('2500', minAllocatedPaise: 200000),
        isNull,
      );
    });

    test('validates area labels and notes without contact leakage', () {
      expect(
        IntentValidator.validateAreaLabel('Indiranagar, Bengaluru'),
        isNull,
      );
      expect(IntentValidator.validateAreaLabel('AB'), isNotNull);
      expect(
        IntentValidator.validateAreaLabel('Meet me +91 9876543210'),
        isNotNull,
      );
      expect(
        IntentValidator.validateNotes('Weekday evenings preferred'),
        isNull,
      );
      expect(IntentValidator.validateNotes('Pay aarav@okaxis'), isNotNull);
      expect(IntentValidator.validateNotes('a' * 281), isNotNull);
    });
  });

  group('LiquidityIntent.fromJson', () {
    test('parses integer paise, status, and history accurately', () {
      final intent = LiquidityIntent.fromJson(<String, dynamic>{
        'id': 'intent-1',
        'have_type': 'cash',
        'need_type': 'upi',
        'requested_amount_paise': 500000,
        'reserved_amount_paise': 100000,
        'completed_amount_paise': 0,
        'remaining_amount_paise': 400000,
        'area_label': 'Indiranagar, Bengaluru',
        'approx_geohash': 'tdr1y9',
        'discovery_radius_meters': 3000,
        'available_from': '2026-11-30T10:00:00.000Z',
        'available_until': '2026-12-01T10:00:00.000Z',
        'notes': 'Evening',
        'status': 'partially_allocated',
        'version': 2,
        'created_at': '2026-11-30T10:00:00.000Z',
        'updated_at': '2026-11-30T11:00:00.000Z',
        'status_history': [
          {
            'id': 'hist-1',
            'previous_status': null,
            'new_status': 'active',
            'reason': 'Created',
            'snapshot_requested_paise': 500000,
            'snapshot_reserved_paise': 0,
            'snapshot_completed_paise': 0,
            'created_at': '2026-11-30T10:00:00.000Z',
          },
        ],
      });

      expect(intent.haveType, LiquidityType.cash);
      expect(intent.needType, LiquidityType.upi);
      expect(intent.requestedAmountPaise, 500000);
      expect(intent.remainingAmountPaise, 400000);
      expect(intent.status, IntentStatus.partiallyAllocated);
      expect(intent.isLocalityLocked, isTrue);
      expect(intent.status.canPause, isTrue);
      expect(intent.status.canCancel(intent.reservedAmountPaise), isFalse);
      expect(intent.statusHistory, hasLength(1));
    });
  });
}
