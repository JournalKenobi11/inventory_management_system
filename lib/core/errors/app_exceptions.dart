/// Custom exception types — Services throw these, never raw SQLite/Drift errors.

class AppException implements Exception {
  final String message;
  AppException(this.message);
  @override
  String toString() => message;
}

class InsufficientStockException extends AppException {
  final String? partId;
  final int? requested;
  final int? available;

  InsufficientStockException(
    String partName, {
    this.partId,
    this.requested,
    this.available,
  }) : super('Insufficient stock for part: $partName');
}

class DuplicatePartNumberException extends AppException {
  DuplicatePartNumberException(String partNumber)
      : super('Part number already exists: $partNumber');
}

class NotFoundException extends AppException {
  NotFoundException(String entity, String id)
      : super('$entity not found: $id');
}

class ValidationException extends AppException {
  ValidationException(String message) : super(message);
}

class NetworkRequiredException extends AppException {
  NetworkRequiredException([
    super.message = 'This action requires an active internet connection.',
  ]);
}

class DeviceSessionReplacedException extends AppException {
  DeviceSessionReplacedException([
    super.message =
        'Your account was signed in on another device. Export any unsynced data before resetting this device.',
  ]);
}

class OfflineGraceExpiredException extends AppException {
  OfflineGraceExpiredException([
    super.message =
        'Offline verification period (24 hours) has expired. Connect to the internet to verify your account and resume editing.',
  ]);
}

class FeatureGatedException extends AppException {
  FeatureGatedException(super.message);
}

class AuthException extends AppException {
  final String? code;
  final int? statusCode;

  AuthException(super.message, {this.code, this.statusCode});
}

class ApiException extends AppException {
  final String? code;
  final int? statusCode;
  final Map<String, dynamic>? details;

  ApiException(
    super.message, {
    this.code,
    this.statusCode,
    this.details,
  });
}