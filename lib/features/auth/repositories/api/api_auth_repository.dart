import '../../../../core/errors/app_exceptions.dart';
import '../../../../core/network/api_client.dart';
import '../../models/auth_models.dart';
import '../interfaces/auth_repository.dart';

class ApiAuthRepository implements AuthRepository {
  final ApiClient apiClient;

  ApiAuthRepository(this.apiClient);

  @override
  Future<AuthLoginResult> signup({
    required String email,
    required String phone,
    required String password,
    required String displayName,
    String? businessName,
    required String deviceId,
    required String deviceName,
    required String platform,
  }) async {
    try {
      final res = await apiClient.post(
        '/auth/signup',
        authenticated: false,
        body: {
          'email': email,
          'phone': phone,
          'password': password,
          'display_name': displayName,
          if (businessName != null && businessName.isNotEmpty)
            'business_name': businessName,
          'device_id': deviceId,
          'device_name': deviceName,
          'platform': platform,
        },
      );
      return _parseLoginResult(res, deviceId: deviceId);
    } on ApiException catch (e) {
      if (e.statusCode == 409 ||
          e.code == 'ACCOUNT_ALREADY_EXISTS' ||
          e.code == 'EMAIL_OR_PHONE_EXISTS') {
        throw AuthException(
          'Account already exists for this phone number or email. Please sign in instead.',
          code: e.code ?? 'ACCOUNT_ALREADY_EXISTS',
          statusCode: 409,
        );
      }
      rethrow;
    }
  }

  @override
  Future<AuthLoginResult> login({
    required String emailOrPhone,
    required String password,
    required String deviceId,
    required String deviceName,
    required String platform,
    bool forceTakeover = false,
  }) async {
    try {
      final res = await apiClient.post(
        '/auth/login',
        authenticated: false,
        body: {
          'email_or_phone': emailOrPhone,
          'password': password,
          'device_id': deviceId,
          'device_name': deviceName,
          'platform': platform,
          'force_takeover': forceTakeover,
        },
      );
      return _parseLoginResult(res, deviceId: deviceId);
    } on ApiException catch (e) {
      if (e.statusCode == 409 && e.code == 'ACTIVE_DEVICE_CONFLICT') {
        final details = e.details ?? const <String, dynamic>{};
        return AuthLoginResult(
          conflict: ActiveDeviceConflict(
            activeDeviceName:
                details['active_device_name'] as String? ?? 'Previous Device',
            lastSeenAt: details['last_seen_at'] as String?,
            message: e.message,
          ),
        );
      }
      rethrow;
    }
  }

  @override
  Future<AuthRefreshResult> refresh({
    required String refreshToken,
    required String deviceId,
    Duration? timeout,
  }) async {
    final res = await apiClient.post(
      '/auth/refresh',
      authenticated: false,
      timeout: timeout,
      body: {
        'refresh_token': refreshToken,
        'device_id': deviceId,
      },
    );
    return AuthRefreshResult(
      accessToken: res['access_token'] as String,
      refreshToken: res['refresh_token'] as String,
      entitlementToken: res['entitlement_token'] as String,
    );
  }

  @override
  Future<void> logout({required String refreshToken}) async {
    await apiClient.post(
      '/auth/logout',
      body: {'refresh_token': refreshToken},
    );
  }

  @override
  Future<String> forgotPassword({required String emailOrPhone}) async {
    final res = await apiClient.post(
      '/auth/forgot-password',
      authenticated: false,
      body: {'email_or_phone': emailOrPhone},
    );
    return res['message'] as String? ??
        'If an active account matches, a reset code has been sent.';
  }

  @override
  Future<String> resetPassword({
    required String emailOrPhone,
    required String code,
    required String newPassword,
  }) async {
    final res = await apiClient.post(
      '/auth/reset-password',
      authenticated: false,
      body: {
        'email_or_phone': emailOrPhone,
        'code': code,
        'new_password': newPassword,
      },
    );
    return res['message'] as String? ??
        'Password has been reset. Please sign in with your new password.';
  }

  @override
  Future<AuthLoginResult> setupShop({
    required String businessName,
    required String ownerName,
    required String phone,
    required String address,
    required String services,
    required String upiId,
    required String deviceId,
  }) async {
    final res = await apiClient.post(
      '/shop/setup',
      body: {
        'business_name': businessName,
        'owner_name': ownerName,
        'phone': phone,
        'address': address,
        'services': services,
        'upi_id': upiId,
      },
    );
    return _parseLoginResult(res, deviceId: deviceId);
  }

  AuthLoginResult _parseLoginResult(
    Map<String, dynamic> res, {
    required String deviceId,
  }) {
    final userMap = res['user'] as Map<String, dynamic>? ?? const {};
    return AuthLoginResult(
      user: AppUser.fromJson(userMap, deviceId: deviceId),
      accessToken: res['access_token'] as String?,
      refreshToken: res['refresh_token'] as String?,
      entitlementToken: res['entitlement_token'] as String?,
    );
  }
}
