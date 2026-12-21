import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/core/network/idempotency_key_manager.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/identity/data/identity_repository.dart';
import 'package:local_exchange/features/identity/presentation/identity_provider.dart';
import 'package:local_exchange/features/intents/data/intent_repository.dart';
import 'package:local_exchange/features/intents/domain/liquidity_intent.dart';
import 'package:local_exchange/features/intents/presentation/intents_provider.dart';
import 'package:local_exchange/features/matching/data/matching_repository.dart';
import 'package:local_exchange/services/supabase_bootstrap.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/auth/auth_provider_and_flow_test.dart';
import '../features/identity/identity_provider_and_flow_test.dart';

final RegExp _uuidV4Regex = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

class _RealHttpOverrides extends HttpOverrides {}

class _CapturedRpcCall {
  const _CapturedRpcCall({
    required this.method,
    required this.path,
    required this.rpcName,
    required this.params,
    required this.idempotencyKey,
    required this.canonicalPayload,
    required this.wasReplayed,
    required this.wasDroppedAfterMutation,
  });

  final String method;
  final String path;
  final String rpcName;
  final Map<String, dynamic> params;
  final String? idempotencyKey;
  final String canonicalPayload;
  final bool wasReplayed;
  final bool wasDroppedAfterMutation;
}

class _IdempotencyLedgerEntry {
  const _IdempotencyLedgerEntry({
    required this.canonicalPayload,
    required this.statusCode,
    required this.responseJson,
  });

  final String canonicalPayload;
  final int statusCode;
  final Object responseJson;
}

/// Offline test-only PostgREST RPC simulator implementing Stage 4.40/4.42
/// idempotency contracts:
/// - Canonical JSON request hashing preserving types/null/empty strings
/// - One logical mutation per unique `(rpcName, p_idempotency_key)`
/// - Exact stored response replay for matching key + canonical payload
/// - PostgreSQL `23505 IDEMPOTENCY_CONFLICT` on key reuse with changed payload
/// - Deterministic socket drop *after* committing mutation & caching response
class _SimulatedPostgrestIdempotencyServer {
  _SimulatedPostgrestIdempotencyServer._(this._server) {
    _server.listen(_handleRequest);
  }

  final HttpServer _server;
  final Map<String, _IdempotencyLedgerEntry> _idempotencyLedger = {};
  final Map<String, Map<String, dynamic>> _intents = {};
  final Map<String, Map<String, dynamic>> _matchRequests = {};
  final List<_CapturedRpcCall> capturedCalls = [];

  int logicalMutationCount = 0;
  int replayHitCount = 0;
  int droppedResponseCount = 0;
  int conflictCount = 0;
  int validationErrorCount = 0;
  int _sequence = 0;
  bool dropNextSuccessAfterCommit = false;
  int _forcedValidationFailuresRemaining = 0;

  static Future<_SimulatedPostgrestIdempotencyServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final sim = _SimulatedPostgrestIdempotencyServer._(server);
    sim.seedIntent(
      id: '11111111-1111-4111-8111-111111111111',
      requestedAmountPaise: 500000,
    );
    return sim;
  }

  Uri get baseUri => Uri.parse('http://127.0.0.1:${_server.port}');

  Future<void> close() => _server.close(force: true);

  void forceValidationFailures(int count) {
    _forcedValidationFailuresRemaining = count;
  }

  void seedIntent({
    required String id,
    int requestedAmountPaise = 500000,
    String status = 'active',
    String areaLabel = 'Indiranagar, Bengaluru',
    int version = 1,
  }) {
    final now = DateTime.utc(2026, 12, 11, 10, 0);
    _intents[id] = <String, dynamic>{
      'id': id,
      'have_type': 'cash',
      'need_type': 'upi',
      'requested_amount_paise': requestedAmountPaise,
      'reserved_amount_paise': 0,
      'completed_amount_paise': 0,
      'remaining_amount_paise': requestedAmountPaise,
      'area_label': areaLabel,
      'approx_geohash': 'tdr1y9',
      'discovery_radius_meters': 3000,
      'available_from': now.toIso8601String(),
      'available_until': now.add(const Duration(days: 5)).toIso8601String(),
      'notes': 'Seeded intent',
      'status': status,
      'version': version,
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
      'status_history': <Map<String, dynamic>>[],
    };
  }

  List<_CapturedRpcCall> callsFor(String rpcName) =>
      capturedCalls.where((c) => c.rpcName == rpcName).toList(growable: false);

  static String _canonicalizeMutationParams(
    String rpcName,
    Map<String, dynamic> params,
  ) {
    // Exclude p_idempotency_key and sort keys so payload comparison checks
    // all meaningful parameters with strict SQL NULL vs '' vs numeric typing.
    final entries =
        params.entries
            .where((entry) => entry.key != 'p_idempotency_key')
            .toList()
          ..sort((a, b) => a.key.compareTo(b.key));
    return jsonEncode(<String, dynamic>{
      'rpc': rpcName,
      'args': [
        for (final entry in entries) [entry.key, entry.value],
      ],
    });
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final rawBody = await utf8.decoder.bind(request).join();
    final decoded = rawBody.trim().isEmpty
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(rawBody) as Map);
    final path = request.uri.path;
    final segments = request.uri.pathSegments;
    final rpcName = segments.isNotEmpty ? segments.last : path;

    if (rpcName == 'get_my_liquidity_intents') {
      capturedCalls.add(
        _CapturedRpcCall(
          method: request.method,
          path: path,
          rpcName: rpcName,
          params: decoded,
          idempotencyKey: null,
          canonicalPayload: _canonicalizeMutationParams(rpcName, decoded),
          wasReplayed: false,
          wasDroppedAfterMutation: false,
        ),
      );
      await _writeJson(request, 200, _intents.values.toList(growable: false));
      return;
    }

    if (_forcedValidationFailuresRemaining > 0) {
      _forcedValidationFailuresRemaining--;
      validationErrorCount++;
      capturedCalls.add(
        _CapturedRpcCall(
          method: request.method,
          path: path,
          rpcName: rpcName,
          params: decoded,
          idempotencyKey: decoded['p_idempotency_key']?.toString(),
          canonicalPayload: _canonicalizeMutationParams(rpcName, decoded),
          wasReplayed: false,
          wasDroppedAfterMutation: false,
        ),
      );
      await _writeJson(request, 400, <String, dynamic>{
        'code': 'P0001',
        'details': null,
        'hint': null,
        'message': 'INVALID_AMOUNT: Amount must be in valid range.',
      });
      return;
    }

    final idempotencyKey = decoded['p_idempotency_key']?.toString();
    final canonicalPayload = _canonicalizeMutationParams(rpcName, decoded);

    if (idempotencyKey != null) {
      final cacheKey = '$rpcName::$idempotencyKey';
      final existing = _idempotencyLedger[cacheKey];
      if (existing != null) {
        if (existing.canonicalPayload != canonicalPayload) {
          conflictCount++;
          capturedCalls.add(
            _CapturedRpcCall(
              method: request.method,
              path: path,
              rpcName: rpcName,
              params: decoded,
              idempotencyKey: idempotencyKey,
              canonicalPayload: canonicalPayload,
              wasReplayed: false,
              wasDroppedAfterMutation: false,
            ),
          );
          await _writeJson(request, 409, <String, dynamic>{
            'code': '23505',
            'details': 'Key (operation_name, idempotency_key) already exists.',
            'hint': null,
            'message':
                'IDEMPOTENCY_CONFLICT: This idempotency key was already used with different request details.',
          });
          return;
        }

        replayHitCount++;
        capturedCalls.add(
          _CapturedRpcCall(
            method: request.method,
            path: path,
            rpcName: rpcName,
            params: decoded,
            idempotencyKey: idempotencyKey,
            canonicalPayload: canonicalPayload,
            wasReplayed: true,
            wasDroppedAfterMutation: false,
          ),
        );
        await _writeJson(request, existing.statusCode, existing.responseJson);
        return;
      }
    }

    // Apply exactly one logical mutation and cache the HTTP 200 payload.
    logicalMutationCount++;
    final responseJson = _executeMutation(rpcName, decoded);
    if (idempotencyKey != null) {
      _idempotencyLedger['$rpcName::$idempotencyKey'] = _IdempotencyLedgerEntry(
        canonicalPayload: canonicalPayload,
        statusCode: 200,
        responseJson: responseJson,
      );
    }

    final shouldDropAfterCommit = dropNextSuccessAfterCommit;
    if (shouldDropAfterCommit) {
      dropNextSuccessAfterCommit = false;
      droppedResponseCount++;
    }

    capturedCalls.add(
      _CapturedRpcCall(
        method: request.method,
        path: path,
        rpcName: rpcName,
        params: decoded,
        idempotencyKey: idempotencyKey,
        canonicalPayload: canonicalPayload,
        wasReplayed: false,
        wasDroppedAfterMutation: shouldDropAfterCommit,
      ),
    );

    if (shouldDropAfterCommit) {
      // Simulate connection drop after server commit before HTTP 200 headers
      // reach the client.
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.destroy();
      return;
    }

    await _writeJson(request, 200, responseJson);
  }

  Map<String, dynamic> _executeMutation(
    String rpcName,
    Map<String, dynamic> params,
  ) {
    _sequence++;
    final now = DateTime.utc(
      2026,
      12,
      11,
      10,
      0,
    ).add(Duration(seconds: _sequence));

    switch (rpcName) {
      case 'create_my_liquidity_intent':
        final id = 'intent-created-$_sequence';
        final requested = (params['p_requested_amount_paise'] as num).toInt();
        final created = <String, dynamic>{
          'id': id,
          'have_type': params['p_have_type'] ?? 'cash',
          'need_type': params['p_need_type'] ?? 'upi',
          'requested_amount_paise': requested,
          'reserved_amount_paise': 0,
          'completed_amount_paise': 0,
          'remaining_amount_paise': requested,
          'area_label': params['p_area_label'] ?? 'Indiranagar, Bengaluru',
          'approx_geohash': 'tdr1y9',
          'discovery_radius_meters':
              (params['p_discovery_radius_meters'] as num?)?.toInt() ?? 3000,
          'available_from': now.toIso8601String(),
          'available_until':
              params['p_available_until'] ??
              now.add(const Duration(days: 3)).toIso8601String(),
          'notes': params['p_notes'],
          'status': 'active',
          'version': 1,
          'created_at': now.toIso8601String(),
          'updated_at': now.toIso8601String(),
          'status_history': <Map<String, dynamic>>[],
        };
        _intents[id] = created;
        return Map<String, dynamic>.from(created);

      case 'update_my_liquidity_intent':
        final intentId = params['p_intent_id'].toString();
        final current = Map<String, dynamic>.from(_intents[intentId]!);
        final nextRequested =
            (params['p_requested_amount_paise'] as num?)?.toInt() ??
            (current['requested_amount_paise'] as num).toInt();
        final reserved = (current['reserved_amount_paise'] as num).toInt();
        final completed = (current['completed_amount_paise'] as num).toInt();
        current['requested_amount_paise'] = nextRequested;
        current['remaining_amount_paise'] =
            nextRequested - reserved - completed;
        if (params['p_area_label'] != null) {
          current['area_label'] = params['p_area_label'];
        }
        if (params['p_discovery_radius_meters'] != null) {
          current['discovery_radius_meters'] =
              (params['p_discovery_radius_meters'] as num).toInt();
        }
        if (params['p_available_until'] != null) {
          current['available_until'] = params['p_available_until'];
        }
        if (params['p_clear_notes'] == true) {
          current['notes'] = null;
        } else if (params['p_notes'] != null) {
          current['notes'] = params['p_notes'];
        }
        current['version'] = (current['version'] as num).toInt() + 1;
        current['updated_at'] = now.toIso8601String();
        _intents[intentId] = current;
        return Map<String, dynamic>.from(current);

      case 'pause_my_liquidity_intent':
        final intentId = params['p_intent_id'].toString();
        final current = Map<String, dynamic>.from(_intents[intentId]!);
        final pause = params['p_pause'] == true;
        current['status'] = pause ? 'paused' : 'active';
        current['version'] = (current['version'] as num).toInt() + 1;
        current['updated_at'] = now.toIso8601String();
        _intents[intentId] = current;
        return Map<String, dynamic>.from(current);

      case 'cancel_my_liquidity_intent':
        final intentId = params['p_intent_id'].toString();
        final current = Map<String, dynamic>.from(_intents[intentId]!);
        current['status'] = 'cancelled';
        current['version'] = (current['version'] as num).toInt() + 1;
        current['updated_at'] = now.toIso8601String();
        _intents[intentId] = current;
        return Map<String, dynamic>.from(current);

      case 'create_match_request':
        final matchId = 'match-created-$_sequence';
        final record = <String, dynamic>{
          'id': matchId,
          'viewer_role': 'requester',
          'requester_intent_id': params['p_requester_intent_id'].toString(),
          'target_intent_id': params['p_target_intent_id'].toString(),
          'proposed_amount_paise': (params['p_proposed_amount_paise'] as num)
              .toInt(),
          'status': 'pending',
          'expires_at': now.add(const Duration(hours: 12)).toIso8601String(),
          'responded_at': null,
          'created_at': now.toIso8601String(),
          'updated_at': now.toIso8601String(),
          'requester_have_type': 'upi',
          'requester_need_type': 'cash',
          'requester_area_label': 'Koramangala, Bengaluru',
          'target_have_type': 'cash',
          'target_need_type': 'upi',
          'target_area_label': 'Indiranagar, Bengaluru',
          'counterparty_public_id': 'LEX-445001',
          'counterparty_display_name': 'Peer User',
          'counterparty_preferred_city': 'Bengaluru',
          'counterparty_reliability_tier': 'standard',
          'counterparty_completed_exchanges': 1,
          'allocation': null,
          'events': <Map<String, dynamic>>[],
        };
        _matchRequests[matchId] = record;
        return Map<String, dynamic>.from(record);

      default:
        throw StateError('Unsupported simulated RPC: $rpcName');
    }
  }

  Future<void> _writeJson(
    HttpRequest request,
    int statusCode,
    Object body,
  ) async {
    request.response.statusCode = statusCode;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(body));
    await request.response.close();
  }
}

SupabaseClient _createLoopbackSupabaseClient(Uri baseUri) {
  final header = base64Url
      .encode(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'})))
      .replaceAll('=', '');
  final payload = base64Url
      .encode(
        utf8.encode(
          jsonEncode({
            'sub': 'auth-user-445-a',
            'role': 'authenticated',
            'exp': 4102444800,
          }),
        ),
      )
      .replaceAll('=', '');
  final testJwtToken = '$header.$payload.sig';

  return SupabaseClient(
    baseUri.toString(),
    testJwtToken,
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
}

Future<
  (
    ProviderContainer,
    _SimulatedPostgrestIdempotencyServer,
    SupabaseClient,
    FakeAuthRepository,
  )
>
_createRealHttpHarness({String userId = 'auth-user-445-a'}) async {
  final server = await _SimulatedPostgrestIdempotencyServer.start();
  final client = _createLoopbackSupabaseClient(server.baseUri);
  final authRepo = FakeAuthRepository(
    initialSession: createTestSession(userId: userId),
  );
  final identityRepo = FakeIdentityRepository(
    initialIdentity: FakeIdentityRepository.createDefaultIdentity(
      profileCompleted: true,
      displayName: 'Stage 4.45 Tester',
      preferredCity: 'Bengaluru',
    ),
  );

  final container = ProviderContainer(
    overrides: [
      supabaseBootstrapProvider.overrideWithValue(
        SupabaseBootstrapResult(
          status: SupabaseBootstrapStatus.initialized,
          message: 'Initialized test loopback client.',
          client: client,
        ),
      ),
      authRepositoryProvider.overrideWithValue(authRepo),
      identityRepositoryProvider.overrideWithValue(identityRepo),
    ],
  );

  // Hydrate identity and initial intents list through the real HTTP repository.
  container.read(identityProvider);
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
  container.read(intentsProvider);
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    if (container.read(intentsProvider).hasLoaded) {
      break;
    }
  }

  return (container, server, client, authRepo);
}

void main() {
  group('Stage 4.45 Batch 3A.1 — Local HTTP Idempotency Replay Tests', () {
    test(
      'Test A: Same key + same payload replays stored response without duplicate mutation',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          final (container, server, _, _) = await _createRealHttpHarness();
          addTearDown(() async {
            container.dispose();
            await server.close();
          });

          final intentRepo = container.read(intentRepositoryProvider);
          final matchRepo = container.read(matchingRepositoryProvider);

          const updateKey = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';
          final firstUpdate = await intentRepo.updateIntent(
            intentId: '11111111-1111-4111-8111-111111111111',
            requestedAmountPaise: 650000,
            notes: 'Same payload replay test',
            idempotencyKey: updateKey,
          );
          final replayedUpdate = await intentRepo.updateIntent(
            intentId: '11111111-1111-4111-8111-111111111111',
            requestedAmountPaise: 650000,
            notes: 'Same payload replay test',
            idempotencyKey: updateKey,
          );

          const matchKey = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2';
          final firstMatch = await matchRepo.createMatchRequest(
            requesterIntentId: '22222222-2222-4222-8222-222222222222',
            targetIntentId: '11111111-1111-4111-8111-111111111111',
            proposedAmountPaise: 200000,
            idempotencyKey: matchKey,
          );
          final replayedMatch = await matchRepo.createMatchRequest(
            requesterIntentId: '22222222-2222-4222-8222-222222222222',
            targetIntentId: '11111111-1111-4111-8111-111111111111',
            proposedAmountPaise: 200000,
            idempotencyKey: matchKey,
          );

          final updateCalls = server.callsFor('update_my_liquidity_intent');
          final matchCalls = server.callsFor('create_match_request');

          expect(updateCalls, hasLength(2));
          expect(updateCalls[0].idempotencyKey, updateKey);
          expect(updateCalls[1].idempotencyKey, updateKey);
          expect(
            updateCalls[1].canonicalPayload,
            updateCalls[0].canonicalPayload,
          );
          expect(updateCalls[0].wasReplayed, isFalse);
          expect(updateCalls[1].wasReplayed, isTrue);

          expect(matchCalls, hasLength(2));
          expect(matchCalls[0].idempotencyKey, matchKey);
          expect(matchCalls[1].idempotencyKey, matchKey);
          expect(
            matchCalls[1].canonicalPayload,
            matchCalls[0].canonicalPayload,
          );
          expect(matchCalls[1].wasReplayed, isTrue);

          expect(server.logicalMutationCount, 2);
          expect(server.replayHitCount, 2);

          expect(firstUpdate.id, replayedUpdate.id);
          expect(firstUpdate.version, 2);
          expect(replayedUpdate.version, 2);
          expect(replayedUpdate.requestedAmountPaise, 650000);
          expect(replayedUpdate.updatedAt, firstUpdate.updatedAt);

          expect(firstMatch.id, replayedMatch.id);
          expect(replayedMatch.proposedAmountPaise, 200000);
          expect(replayedMatch.createdAt, firstMatch.createdAt);
        }, _RealHttpOverrides());
      },
    );

    test(
      'Test B: Dropped HTTP 200 after server commit retains key and replays on retry',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          final (container, server, _, _) = await _createRealHttpHarness();
          addTearDown(() async {
            container.dispose();
            await server.close();
          });

          // Arm the simulator to process & commit the update mutation, store the
          // HTTP 200 response in idempotency ledger, then destroy the TCP socket
          // before headers reach the client.
          server.dropNextSuccessAfterCommit = true;

          final failedResult = await container
              .read(intentsProvider.notifier)
              .updateIntent(
                intentId: '11111111-1111-4111-8111-111111111111',
                requestedAmountPaise: 725000,
                notes: 'Meet near Indiranagar Metro',
              );

          expect(failedResult, isNull);
          expect(server.droppedResponseCount, 1);
          expect(server.logicalMutationCount, 1);
          expect(container.read(intentsProvider).isSubmitting, isFalse);
          expect(container.read(intentsProvider).errorMessage, isNotNull);

          // Retry the exact logical operation via IntentsNotifier without passing
          // an explicit key; IdempotencyKeyManager must supply the same UUIDv4.
          final retriedResult = await container
              .read(intentsProvider.notifier)
              .updateIntent(
                intentId: '11111111-1111-4111-8111-111111111111',
                requestedAmountPaise: 725000,
                notes: 'Meet near Indiranagar Metro',
              );

          expect(retriedResult, isNotNull);
          expect(retriedResult!.version, 2);
          expect(retriedResult.requestedAmountPaise, 725000);
          expect(retriedResult.notes, 'Meet near Indiranagar Metro');

          final updateCalls = server.callsFor('update_my_liquidity_intent');
          expect(updateCalls, hasLength(2));
          expect(updateCalls[0].idempotencyKey, matches(_uuidV4Regex));
          expect(updateCalls[1].idempotencyKey, updateCalls[0].idempotencyKey);
          expect(
            updateCalls[1].canonicalPayload,
            updateCalls[0].canonicalPayload,
          );
          expect(updateCalls[0].wasDroppedAfterMutation, isTrue);
          expect(updateCalls[1].wasReplayed, isTrue);

          // Server processed only 1 mutation total and served 1 replay hit.
          expect(server.logicalMutationCount, 1);
          expect(server.replayHitCount, 1);
          expect(container.read(intentsProvider).intents.first.version, 2);
        }, _RealHttpOverrides());
      },
    );

    test(
      'Test C: Same key + different payload rejects with 23505 IDEMPOTENCY_CONFLICT without duplicate mutation',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          final (container, server, _, _) = await _createRealHttpHarness();
          addTearDown(() async {
            container.dispose();
            await server.close();
          });

          final intentRepo = container.read(intentRepositoryProvider);
          final matchRepo = container.read(matchingRepositoryProvider);

          const sharedIntentKey = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc1';
          final created = await intentRepo.createIntent(
            haveType: LiquidityType.cash,
            needType: LiquidityType.upi,
            requestedAmountPaise: 400000,
            areaLabel: 'Indiranagar, Bengaluru',
            approxLat: 12.9784,
            approxLng: 77.6408,
            discoveryRadiusMeters: 2500,
            availableUntil: DateTime.utc(2026, 12, 15, 18, 0),
            notes: 'Original notes',
            idempotencyKey: sharedIntentKey,
          );
          expect(created.requestedAmountPaise, 400000);
          expect(server.logicalMutationCount, 1);

          // Reuse the same idempotency key with a changed requested amount.
          await expectLater(
            () => intentRepo.createIntent(
              haveType: LiquidityType.cash,
              needType: LiquidityType.upi,
              requestedAmountPaise: 850000,
              areaLabel: 'Indiranagar, Bengaluru',
              approxLat: 12.9784,
              approxLng: 77.6408,
              discoveryRadiusMeters: 2500,
              availableUntil: DateTime.utc(2026, 12, 15, 18, 0),
              notes: 'Original notes',
              idempotencyKey: sharedIntentKey,
            ),
            throwsA(
              isA<ValidationException>().having(
                (e) => e.code,
                'code',
                'idempotency_conflict',
              ),
            ),
          );

          // Cross-check matching repository mapping on 23505 IDEMPOTENCY_CONFLICT.
          const sharedMatchKey = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc2';
          await matchRepo.createMatchRequest(
            requesterIntentId: '22222222-2222-4222-8222-222222222222',
            targetIntentId: '11111111-1111-4111-8111-111111111111',
            proposedAmountPaise: 150000,
            idempotencyKey: sharedMatchKey,
          );

          await expectLater(
            () => matchRepo.createMatchRequest(
              requesterIntentId: '22222222-2222-4222-8222-222222222222',
              targetIntentId: '11111111-1111-4111-8111-111111111111',
              proposedAmountPaise: 250000,
              idempotencyKey: sharedMatchKey,
            ),
            throwsA(
              isA<ValidationException>().having(
                (e) => e.code,
                'code',
                'idempotency_conflict',
              ),
            ),
          );

          expect(server.conflictCount, 2);
          expect(server.logicalMutationCount, 2);

          // Original key with original payload still replays the original response.
          final replayedOriginal = await intentRepo.createIntent(
            haveType: LiquidityType.cash,
            needType: LiquidityType.upi,
            requestedAmountPaise: 400000,
            areaLabel: 'Indiranagar, Bengaluru',
            approxLat: 12.9784,
            approxLng: 77.6408,
            discoveryRadiusMeters: 2500,
            availableUntil: DateTime.utc(2026, 12, 15, 18, 0),
            notes: 'Original notes',
            idempotencyKey: sharedIntentKey,
          );
          expect(replayedOriginal.id, created.id);
          expect(replayedOriginal.requestedAmountPaise, 400000);
          expect(server.logicalMutationCount, 2);
        }, _RealHttpOverrides());
      },
    );

    test(
      'Test D: Transient failures preserve retry key without silent auto-retry; validation errors clear key and double-tap is blocked',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          final (container, server, _, _) = await _createRealHttpHarness();
          addTearDown(() async {
            container.dispose();
            await server.close();
          });

          // 1. Definitive validation error does NOT silently retry in background,
          // clears the rejected key via handleFailure, and a subsequent attempt
          // receives a fresh key.
          server.forceValidationFailures(1);
          final firstValidationFail = await container
              .read(intentsProvider.notifier)
              .togglePause(
                intentId: '11111111-1111-4111-8111-111111111111',
                pause: true,
              );
          expect(firstValidationFail, isFalse);
          expect(server.validationErrorCount, 1);

          final retryAfterValidation = await container
              .read(intentsProvider.notifier)
              .togglePause(
                intentId: '11111111-1111-4111-8111-111111111111',
                pause: true,
              );
          expect(retryAfterValidation, isTrue);

          final pauseCallsAfterValidation = server.callsFor(
            'pause_my_liquidity_intent',
          );
          expect(pauseCallsAfterValidation, hasLength(2));
          expect(
            pauseCallsAfterValidation[1].idempotencyKey,
            isNot(pauseCallsAfterValidation[0].idempotencyKey),
          );

          // 2. Concurrent double-submission while isSubmitting == true sends only 1
          // HTTP request; no duplicate execution occurs.
          final firstFuture = container
              .read(intentsProvider.notifier)
              .togglePause(
                intentId: '11111111-1111-4111-8111-111111111111',
                pause: false,
              );
          final duplicateTapFuture = container
              .read(intentsProvider.notifier)
              .togglePause(
                intentId: '11111111-1111-4111-8111-111111111111',
                pause: false,
              );

          expect(await firstFuture, isTrue);
          expect(await duplicateTapFuture, isFalse);
          expect(server.callsFor('pause_my_liquidity_intent'), hasLength(3));

          // 3. Single dropped response only hits server once (no hidden automatic
          // client retry loop masking caller control).
          server.dropNextSuccessAfterCommit = true;
          final droppedCancel = await container
              .read(intentsProvider.notifier)
              .cancelIntent(
                intentId: '11111111-1111-4111-8111-111111111111',
                reason: 'No longer needed',
              );
          expect(droppedCancel, isFalse);
          expect(server.callsFor('cancel_my_liquidity_intent'), hasLength(1));

          // Explicit retry completes cleanly using the preserved key.
          final retriedCancel = await container
              .read(intentsProvider.notifier)
              .cancelIntent(
                intentId: '11111111-1111-4111-8111-111111111111',
                reason: 'No longer needed',
              );
          expect(retriedCancel, isTrue);
          final cancelCalls = server.callsFor('cancel_my_liquidity_intent');
          expect(cancelCalls, hasLength(2));
          expect(cancelCalls[1].idempotencyKey, cancelCalls[0].idempotencyKey);
          expect(cancelCalls[1].wasReplayed, isTrue);
        }, _RealHttpOverrides());
      },
    );

    test(
      'Test E: Distinct logical operations get fresh keys, changed params rotate keys, and 23h client TTL < 24h server window holds',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          final (container, server, _, _) = await _createRealHttpHarness();
          addTearDown(() async {
            container.dispose();
            await server.close();
          });

          // 1. Two sequential logical updates generate distinct UUIDv4 keys.
          final update1 = await container
              .read(intentsProvider.notifier)
              .updateIntent(
                intentId: '11111111-1111-4111-8111-111111111111',
                requestedAmountPaise: 520000,
              );
          expect(update1, isNotNull);

          final update2 = await container
              .read(intentsProvider.notifier)
              .updateIntent(
                intentId: '11111111-1111-4111-8111-111111111111',
                requestedAmountPaise: 540000,
              );
          expect(update2, isNotNull);

          // 2. Dropped request followed by *modified* parameters generates a new
          // UUIDv4 key so the client does not collide with the earlier payload.
          server.dropNextSuccessAfterCommit = true;
          final failedOriginalParams = await container
              .read(intentsProvider.notifier)
              .updateIntent(
                intentId: '11111111-1111-4111-8111-111111111111',
                requestedAmountPaise: 560000,
                notes: 'First note',
              );
          expect(failedOriginalParams, isNull);

          final editedParamsResult = await container
              .read(intentsProvider.notifier)
              .updateIntent(
                intentId: '11111111-1111-4111-8111-111111111111',
                requestedAmountPaise: 580000,
                notes: 'Edited note',
              );
          expect(editedParamsResult, isNotNull);
          expect(editedParamsResult!.requestedAmountPaise, 580000);

          final updateCalls = server.callsFor('update_my_liquidity_intent');
          expect(updateCalls, hasLength(4));
          final keys = updateCalls.map((c) => c.idempotencyKey).toList();
          expect(
            keys.every((k) => k != null && _uuidV4Regex.hasMatch(k)),
            isTrue,
          );
          expect(keys.toSet(), hasLength(4));
          expect(server.conflictCount, 0);

          // 3. Key retention window contract: 23h client TTL < 24h server window,
          // rotating cleanly past 23h and preserving prior to 23h without
          // modifying IdempotencyKeyManager production implementation.
          expect(
            IdempotencyKeyManager.defaultKeyTtl,
            const Duration(hours: 23),
          );
          expect(
            IdempotencyKeyManager.defaultKeyTtl < const Duration(hours: 24),
            isTrue,
          );

          var nowUtc = DateTime.utc(2026, 12, 11, 10, 0);
          final keyManager = IdempotencyKeyManager(clock: () => nowUtc);
          final kStart = keyManager.resolveKey(
            scope: 'update_intent:1',
            signature: 'sig-1',
          );
          keyManager.handleFailure(
            'update_intent:1',
            const NetworkException('Dropped response', code: 'network_error'),
          );

          nowUtc = nowUtc.add(const Duration(hours: 22, minutes: 59));
          expect(
            keyManager.resolveKey(scope: 'update_intent:1', signature: 'sig-1'),
            kStart,
          );

          nowUtc = nowUtc.add(const Duration(minutes: 2)); // 23h01m elapsed
          final kExpired = keyManager.resolveKey(
            scope: 'update_intent:1',
            signature: 'sig-1',
          );
          expect(kExpired, isNot(kStart));
          expect(kExpired, matches(_uuidV4Regex));
        }, _RealHttpOverrides());
      },
    );
  });
}
