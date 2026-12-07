import '../../models/auth_models.dart';

abstract class AuthRepository {
  Future<AuthLoginResult> signup({
    required String email,
    required String phone,
    required String password,
    required String displayName,
    String? businessName,
    required String deviceId,
    required String deviceName,
    required String platform,
  });

  Future<AuthLoginResult> login({
    required String emailOrPhone,
    required String password,
    required String deviceId,
    required String deviceName,
    required String platform,
    bool forceTakeover = false,
  });

  Future<AuthRefreshResult> refresh({
    required String refreshToken,
    required String deviceId,
    Duration? timeout,
  });

  Future<void> logout({required String refreshToken});

  Future<AuthLoginResult> setupShop({
    required String businessName,
    required String ownerName,
    required String phone,
    required String address,
    required String services,
    required String upiId,
    required String deviceId,
  });

  Future<String> forgotPassword({required String emailOrPhone});

  Future<String> resetPassword({
    required String emailOrPhone,
    required String code,
    required String newPassword,
  });
}
