import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../data/auth_repository.dart';
import '../domain/auth_state.dart';

/// Holds the E.164 phone number currently undergoing OTP verification so
/// navigation does not pass raw phone numbers in URL query strings.
class PendingOtpPhoneNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void setPhone(String? phoneE164) {
    state = phoneE164;
  }
}

final pendingOtpPhoneProvider =
    NotifierProvider<PendingOtpPhoneNotifier, String?>(
      PendingOtpPhoneNotifier.new,
    );

/// Centralized Riverpod authentication controller listening to Supabase Auth
/// session lifecycle events.
class AuthNotifier extends Notifier<AppAuthState> {
  StreamSubscription<AuthState>? _authSub;
  int _generation = 0;
  bool _disposed = false;

  @override
  AppAuthState build() {
    _disposed = false;
    final repo = ref.watch(authRepositoryProvider);
    final gen = ++_generation;

    _authSub?.cancel();
    _authSub = repo.onAuthStateChange.listen(
      _handleAuthEvent,
      onError: (Object err) {
        if (_disposed || _generation != gen) return;
        AppLogger.warning('AuthNotifier', 'Auth stream error received.');
        unawaited(repo.signOutLocalOnly());
        ref.read(pendingOtpPhoneProvider.notifier).setPhone(null);
        state = const AppAuthState.unauthenticated(
          errorMessage: 'Session update failed. Please sign in again.',
        );
      },
    );

    ref.onDispose(() {
      _disposed = true;
      _generation++;
      _authSub?.cancel();
      _authSub = null;
    });

    final initialSession = repo.currentSession;
    if (initialSession == null) {
      return const AppAuthState.unauthenticated();
    }
    if (!initialSession.isExpired) {
      return AppAuthState.authenticated(session: initialSession);
    }

    Future<void>.microtask(
      () => _recoverExpiredInitialSession(expectedGen: gen, repo: repo),
    );
    return const AppAuthState.loading();
  }

  Future<void> _recoverExpiredInitialSession({
    required int expectedGen,
    required AuthRepository repo,
  }) async {
    try {
      final recovered = await repo.restoreSession().timeout(
        const Duration(seconds: 7),
      );
      if (_disposed || _generation != expectedGen) return;
      if (recovered != null && !recovered.isExpired) {
        state = AppAuthState.authenticated(session: recovered);
      } else {
        state = const AppAuthState.unauthenticated();
      }
    } on AuthFailureException catch (err) {
      if (_disposed || _generation != expectedGen) return;
      state = AppAuthState.unauthenticated(errorMessage: err.message);
    } catch (_) {
      if (_disposed || _generation != expectedGen) return;
      unawaited(repo.signOutLocalOnly());
      state = const AppAuthState.unauthenticated();
    }
  }

  void _handleAuthEvent(AuthState authEvent) {
    final session = authEvent.session;
    switch (authEvent.event) {
      case AuthChangeEvent.signedIn:
      case AuthChangeEvent.tokenRefreshed:
      case AuthChangeEvent.userUpdated:
      case AuthChangeEvent.initialSession:
      case AuthChangeEvent.mfaChallengeVerified:
        if (session != null && !session.isExpired) {
          state = AppAuthState.authenticated(session: session);
        } else {
          state = const AppAuthState.unauthenticated();
        }
      case AuthChangeEvent.signedOut:
        state = const AppAuthState.unauthenticated();
      case AuthChangeEvent.passwordRecovery:
      // ignore: deprecated_member_use
      case AuthChangeEvent.userDeleted:
        if (session == null || session.isExpired) {
          state = const AppAuthState.unauthenticated();
        }
    }
  }

  Future<bool> requestOtp(String phoneE164) async {
    final repo = ref.read(authRepositoryProvider);
    state = state.copyWith(isBusy: true, clearError: true, clearNotice: true);
    try {
      await repo.requestPhoneOtp(phoneE164: phoneE164);
      ref.read(pendingOtpPhoneProvider.notifier).setPhone(phoneE164);
      state = state.copyWith(
        isBusy: false,
        clearError: true,
        clearNotice: true,
      );
      return true;
    } on AuthFailureException catch (err) {
      state = state.copyWith(isBusy: false, errorMessage: err.message);
      return false;
    }
  }

  Future<bool> verifyOtp({
    required String phoneE164,
    required String otp,
  }) async {
    final repo = ref.read(authRepositoryProvider);
    state = state.copyWith(isBusy: true, clearError: true, clearNotice: true);
    try {
      final response = await repo.verifyPhoneOtp(
        phoneE164: phoneE164,
        otp: otp,
      );
      final session = response.session;
      if (session != null) {
        _generation++;
        ref.read(pendingOtpPhoneProvider.notifier).setPhone(null);
        state = AppAuthState.authenticated(session: session);
        return true;
      }
      state = state.copyWith(
        isBusy: false,
        errorMessage: 'Session could not be created. Please try again.',
      );
      return false;
    } on AuthFailureException catch (err) {
      state = state.copyWith(isBusy: false, errorMessage: err.message);
      return false;
    }
  }

  Future<void> signOut() async {
    final repo = ref.read(authRepositoryProvider);
    _generation++;
    state = state.copyWith(isBusy: true, clearError: true, clearNotice: true);
    try {
      final result = await repo.signOut();
      ref.read(pendingOtpPhoneProvider.notifier).setPhone(null);
      if (result == SignOutResult.localOnlyOffline) {
        state = const AppAuthState.unauthenticated(
          statusNotice:
              'Signed out on this device while offline. Server session was not revoked.',
        );
      } else {
        state = const AppAuthState.unauthenticated();
      }
    } on NetworkException {
      await repo.signOutLocalOnly();
      ref.read(pendingOtpPhoneProvider.notifier).setPhone(null);
      state = const AppAuthState.unauthenticated(
        statusNotice:
            'Signed out on this device while offline. Server session was not revoked.',
      );
    } on TimeoutException {
      await repo.signOutLocalOnly();
      ref.read(pendingOtpPhoneProvider.notifier).setPhone(null);
      state = const AppAuthState.unauthenticated(
        statusNotice:
            'Signed out on this device while offline. Server session was not revoked.',
      );
    } on SocketException {
      await repo.signOutLocalOnly();
      ref.read(pendingOtpPhoneProvider.notifier).setPhone(null);
      state = const AppAuthState.unauthenticated(
        statusNotice:
            'Signed out on this device while offline. Server session was not revoked.',
      );
    } on AuthFailureException catch (err) {
      await repo.signOutLocalOnly();
      ref.read(pendingOtpPhoneProvider.notifier).setPhone(null);
      if (err.code == 'network_error' || err.code == 'timeout') {
        state = const AppAuthState.unauthenticated(
          statusNotice:
              'Signed out on this device while offline. Server session was not revoked.',
        );
      } else {
        state = AppAuthState.unauthenticated(errorMessage: err.message);
      }
    } catch (_) {
      await repo.signOutLocalOnly();
      ref.read(pendingOtpPhoneProvider.notifier).setPhone(null);
      state = const AppAuthState.unauthenticated(
        errorMessage:
            'Signed out on this device, though remote sign-out could not be completed.',
      );
    }
  }

  void clearError() {
    if (state.errorMessage != null || state.statusNotice != null) {
      state = state.copyWith(clearError: true, clearNotice: true);
    }
  }
}

final authProvider = NotifierProvider<AuthNotifier, AppAuthState>(
  AuthNotifier.new,
);

/// Bridges [authProvider] status transitions to GoRouter's `refreshListenable`
/// so GoRouter reacts to auth changes without rebuilding the router instance.
class AuthRouterListenable extends ChangeNotifier {
  AuthRouterListenable(Ref ref) {
    _sub = ref.listen<AppAuthStatus>(authProvider.select((s) => s.status), (
      previous,
      next,
    ) {
      if (previous != next) {
        notifyListeners();
      }
    });
  }

  late final ProviderSubscription<AppAuthStatus> _sub;

  @override
  void dispose() {
    _sub.close();
    super.dispose();
  }
}

final authRouterListenableProvider = Provider<AuthRouterListenable>((ref) {
  final listenable = AuthRouterListenable(ref);
  ref.onDispose(listenable.dispose);
  return listenable;
});
