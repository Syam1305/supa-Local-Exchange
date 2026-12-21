import 'package:supabase_flutter/supabase_flutter.dart';

/// Authentication lifecycle state for Stage 3 routing and UI.
enum AppAuthStatus { loading, unauthenticated, authenticated }

/// Immutable authentication state managed by [AuthNotifier].
class AppAuthState {
  const AppAuthState({
    required this.status,
    this.session,
    this.isBusy = false,
    this.errorMessage,
    this.statusNotice,
  });

  const AppAuthState.loading() : this(status: AppAuthStatus.loading);

  const AppAuthState.unauthenticated({
    bool isBusy = false,
    String? errorMessage,
    String? statusNotice,
  }) : this(
         status: AppAuthStatus.unauthenticated,
         isBusy: isBusy,
         errorMessage: errorMessage,
         statusNotice: statusNotice,
       );

  const AppAuthState.authenticated({
    required Session session,
    bool isBusy = false,
    String? errorMessage,
    String? statusNotice,
  }) : this(
         status: AppAuthStatus.authenticated,
         session: session,
         isBusy: isBusy,
         errorMessage: errorMessage,
         statusNotice: statusNotice,
       );

  final AppAuthStatus status;
  final Session? session;
  final bool isBusy;
  final String? errorMessage;
  final String? statusNotice;

  User? get user => session?.user;

  bool get isAuthenticated =>
      status == AppAuthStatus.authenticated && session != null;

  String? get authenticatedPhone => user?.phone;

  String? get authUserId => user?.id;

  AppAuthState copyWith({
    AppAuthStatus? status,
    Session? session,
    bool clearSession = false,
    bool? isBusy,
    String? errorMessage,
    bool clearError = false,
    String? statusNotice,
    bool clearNotice = false,
  }) {
    return AppAuthState(
      status: status ?? this.status,
      session: clearSession ? null : (session ?? this.session),
      isBusy: isBusy ?? this.isBusy,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      statusNotice: clearNotice ? null : (statusNotice ?? this.statusNotice),
    );
  }
}
