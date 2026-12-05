/// Typed application exceptions mapped consistently across layers.
sealed class AppException implements Exception {
  const AppException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => '$runtimeType(code: $code, message: $message)';
}

final class ValidationException extends AppException {
  const ValidationException(super.message, {super.code});
}

final class NetworkException extends AppException {
  const NetworkException(super.message, {super.code});
}

final class AuthFailureException extends AppException {
  const AuthFailureException(super.message, {super.code});
}

final class ConfigurationException extends AppException {
  const ConfigurationException(super.message, {super.code});
}

final class UnexpectedAppException extends AppException {
  const UnexpectedAppException(super.message, {super.code});
}
