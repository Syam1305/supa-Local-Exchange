/// Typed backend connectivity states for Stage 2 health foundation.
enum BackendHealthStatus { unconfigured, checking, connected, unavailable }

/// Immutable result describing Supabase connectivity and PostGIS availability.
class BackendHealthState {
  const BackendHealthState({
    required this.status,
    required this.message,
    this.postgisAvailable,
    this.checkedAt,
  });

  const BackendHealthState.unconfigured(String message)
    : this(status: BackendHealthStatus.unconfigured, message: message);

  const BackendHealthState.checking()
    : this(
        status: BackendHealthStatus.checking,
        message: 'Checking Supabase connectivity...',
      );

  const BackendHealthState.connected({
    required bool? postgisAvailable,
    required DateTime checkedAt,
  }) : this(
         status: BackendHealthStatus.connected,
         message: 'Connected to Supabase backend.',
         postgisAvailable: postgisAvailable,
         checkedAt: checkedAt,
       );

  const BackendHealthState.unavailable(String message, {DateTime? checkedAt})
    : this(
        status: BackendHealthStatus.unavailable,
        message: message,
        checkedAt: checkedAt,
      );

  final BackendHealthStatus status;
  final String message;
  final bool? postgisAvailable;
  final DateTime? checkedAt;
}
