import 'dart:async';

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

  @override
  AppAuthState build() {
    final repo = ref.watch(authRepositoryProvider);

    _authSub?.cancel();
    _authSub = repo.onAuthStateChange.listen(
      _handleAuthEvent,
      onError: (Object err) {
        AppLogger.warning('AuthNotifier', 'Auth stream error received.');
        state = const AppAuthState.unauthenticated(
          errorMessage: 'Session update failed. Please sign in again.',
        );
      },
    );

    ref.onDispose(() {
      _authSub?.cancel();
      _authSub = null;
    });

    final initialSession = repo.currentSession;
    if (initialSession != null && !initialSession.isExpired) {
      return AppAuthState.authenticated(session: initialSession);
    }
    return const AppAuthState.unauthenticated();
  }

  void _handleAuthEvent(AuthState authEvent) {
    final session = authEvent.session;
    switch (authEvent.event) {
      case AuthChangeEvent.signedIn:
      case AuthChangeEvent.tokenRefreshed:
      case AuthChangeEvent.userUpdated:
      case AuthChangeEvent.initialSession:
        if (session != null && !session.isExpired) {
          state = AppAuthState.authenticated(session: session);
        } else {
          state = const AppAuthState.unauthenticated();
        }
      case AuthChangeEvent.signedOut:
        state = const AppAuthState.unauthenticated();
      case AuthChangeEvent.passwordRecovery:
      case AuthChangeEvent.mfaChallengeVerified:
      // ignore: deprecated_member_use
      case AuthChangeEvent.userDeleted:
        if (session == null || session.isExpired) {
          state = const AppAuthState.unauthenticated();
        }
    }
  }

  Future<bool> requestOtp(String phoneE164) async {
    final repo = ref.read(authRepositoryProvider);
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await repo.requestPhoneOtp(phoneE164: phoneE164);
      ref.read(pendingOtpPhoneProvider.notifier).setPhone(phoneE164);
      state = state.copyWith(isBusy: false, clearError: true);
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
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final response = await repo.verifyPhoneOtp(
        phoneE164: phoneE164,
        otp: otp,
      );
      final session = response.session;
      if (session != null) {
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
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await repo.signOut();
      ref.read(pendingOtpPhoneProvider.notifier).setPhone(null);
      state = const AppAuthState.unauthenticated();
    } on AuthFailureException catch (err) {
      state = state.copyWith(isBusy: false, errorMessage: err.message);
    }
  }

  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(clearError: true);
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
