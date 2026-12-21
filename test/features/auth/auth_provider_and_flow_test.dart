import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/errors/app_exception.dart';
import 'package:local_exchange/features/auth/data/auth_repository.dart';
import 'package:local_exchange/features/auth/domain/auth_state.dart';
import 'package:local_exchange/features/auth/presentation/auth_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Session createTestSession({
  String userId = 'auth-user-1',
  String phone = '+919876543210',
  int expiresOffsetSeconds = 3600,
}) {
  final expiresAt =
      (DateTime.now().millisecondsSinceEpoch ~/ 1000) + expiresOffsetSeconds;
  final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}'));
  final payload = base64Url.encode(
    utf8.encode('{"sub":"$userId","exp":$expiresAt,"role":"authenticated"}'),
  );
  final fakeJwt = '$header.$payload.fakesig';

  return Session.fromJson({
    'access_token': fakeJwt,
    'token_type': 'bearer',
    'expires_in': expiresOffsetSeconds,
    'refresh_token': 'test-refresh-token',
    'user': {
      'id': userId,
      'aud': 'authenticated',
      'role': 'authenticated',
      'phone': phone,
      'app_metadata': <String, dynamic>{'provider': 'phone'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2026-11-30T00:00:00.000Z',
    },
  })!;
}

class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({this.initialSession});

  Session? initialSession;
  final StreamController<AuthState> controller =
      StreamController<AuthState>.broadcast();

  bool failRequestOtp = false;
  bool failVerifyOtp = false;
  bool failSignOutOffline = false;
  bool failSignOutAuth = false;
  bool failRestoreAuth = false;
  Duration restoreDelay = Duration.zero;
  Session? restoredSessionOnRefresh;
  String? lastRequestedPhone;
  int requestOtpCount = 0;
  int signOutCallCount = 0;
  int localSignOutCallCount = 0;
  int restoreCallCount = 0;

  @override
  Session? get currentSession => initialSession;

  @override
  Stream<AuthState> get onAuthStateChange => controller.stream;

  @override
  Future<Session?> restoreSession() async {
    restoreCallCount += 1;
    if (restoreDelay > Duration.zero) {
      await Future<void>.delayed(restoreDelay);
    }
    if (failRestoreAuth) {
      initialSession = null;
      controller.add(const AuthState(AuthChangeEvent.signedOut, null));
      return null;
    }
    final existing = initialSession;
    if (existing == null) return null;
    if (!existing.isExpired) return existing;
    final refreshed = restoredSessionOnRefresh;
    if (refreshed != null && !refreshed.isExpired) {
      initialSession = refreshed;
      controller.add(AuthState(AuthChangeEvent.tokenRefreshed, refreshed));
      return refreshed;
    }
    initialSession = null;
    controller.add(const AuthState(AuthChangeEvent.signedOut, null));
    return null;
  }

  @override
  Future<void> requestPhoneOtp({required String phoneE164}) async {
    requestOtpCount += 1;
    lastRequestedPhone = phoneE164;
    if (failRequestOtp) {
      throw const AuthFailureException('Could not send OTP right now.');
    }
  }

  @override
  Future<AuthResponse> verifyPhoneOtp({
    required String phoneE164,
    required String otp,
  }) async {
    if (failVerifyOtp || otp != '123456') {
      throw const AuthFailureException(
        'Invalid OTP code. Please check the digits and try again.',
      );
    }
    final session = createTestSession(phone: phoneE164);
    initialSession = session;
    controller.add(AuthState(AuthChangeEvent.signedIn, session));
    return AuthResponse(session: session, user: session.user);
  }

  @override
  Future<SignOutResult> signOut() async {
    signOutCallCount += 1;
    if (failSignOutAuth) {
      await signOutLocalOnly();
      throw const AuthFailureException(
        'Session was already revoked on server.',
        code: 'session_not_found',
      );
    }
    if (failSignOutOffline) {
      await signOutLocalOnly();
      return SignOutResult.localOnlyOffline;
    }
    initialSession = null;
    controller.add(const AuthState(AuthChangeEvent.signedOut, null));
    return SignOutResult.serverAndLocal;
  }

  @override
  Future<void> signOutLocalOnly() async {
    localSignOutCallCount += 1;
    initialSession = null;
    controller.add(const AuthState(AuthChangeEvent.signedOut, null));
  }

  Future<void> dispose() async {
    await controller.close();
  }
}

void main() {
  group('AuthNotifier', () {
    test('starts unauthenticated when no session exists', () async {
      final repo = FakeAuthRepository();
      final container = ProviderContainer(
        overrides: [authRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(() async {
        container.dispose();
        await repo.dispose();
      });

      final state = container.read(authProvider);
      expect(state.status, AppAuthStatus.unauthenticated);
      expect(state.isAuthenticated, isFalse);
    });

    test('restores valid persisted session on startup', () async {
      final session = createTestSession();
      final repo = FakeAuthRepository(initialSession: session);
      final container = ProviderContainer(
        overrides: [authRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(() async {
        container.dispose();
        await repo.dispose();
      });

      final state = container.read(authProvider);
      expect(state.status, AppAuthStatus.authenticated);
      expect(state.authenticatedPhone, '+919876543210');
    });

    test(
      'treats expired initial session as unauthenticated after recovery check',
      () async {
        final expired = createTestSession(expiresOffsetSeconds: -60);
        final repo = FakeAuthRepository(initialSession: expired);
        final container = ProviderContainer(
          overrides: [authRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(() async {
          container.dispose();
          await repo.dispose();
        });

        // Starts in bounded loading while async session recovery runs (F-04).
        expect(container.read(authProvider).status, AppAuthStatus.loading);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        final state = container.read(authProvider);
        expect(state.status, AppAuthStatus.unauthenticated);
        expect(repo.restoreCallCount, 1);
      },
    );

    test('handles OTP request failure and invalid OTP safely', () async {
      final repo = FakeAuthRepository()..failRequestOtp = true;
      final container = ProviderContainer(
        overrides: [authRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(() async {
        container.dispose();
        await repo.dispose();
      });

      final ok = await container
          .read(authProvider.notifier)
          .requestOtp('+919876543210');
      expect(ok, isFalse);
      expect(container.read(authProvider).errorMessage, isNotNull);

      repo.failRequestOtp = false;
      expect(
        await container.read(authProvider.notifier).requestOtp('+919876543210'),
        isTrue,
      );
      expect(container.read(pendingOtpPhoneProvider), '+919876543210');

      final verifiedBad = await container
          .read(authProvider.notifier)
          .verifyOtp(phoneE164: '+919876543210', otp: '000000');
      expect(verifiedBad, isFalse);
      expect(
        container.read(authProvider).status,
        AppAuthStatus.unauthenticated,
      );
      expect(
        container.read(authProvider).errorMessage,
        contains('Invalid OTP'),
      );
    });

    test('signs in on valid OTP and signs out cleanly', () async {
      final repo = FakeAuthRepository();
      final container = ProviderContainer(
        overrides: [authRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(() async {
        container.dispose();
        await repo.dispose();
      });

      await container.read(authProvider.notifier).requestOtp('+919876543210');
      final verified = await container
          .read(authProvider.notifier)
          .verifyOtp(phoneE164: '+919876543210', otp: '123456');

      expect(verified, isTrue);
      expect(container.read(authProvider).status, AppAuthStatus.authenticated);
      expect(container.read(pendingOtpPhoneProvider), isNull);

      await container.read(authProvider.notifier).signOut();
      expect(
        container.read(authProvider).status,
        AppAuthStatus.unauthenticated,
      );
    });
  });
}
