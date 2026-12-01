import '../../models/auth_models.dart';

abstract class AuthRepository {
  Future<AuthLoginResult> signup({
    required String email,
    required String phone,
    required String password,
    required String displayName,
    required String deviceId,
    required String deviceName,
    required String platform,
    required String deviceSecret,
  });

  Future<AuthLoginResult> login({
    required String emailOrPhone,
    required String password,
    required String deviceId,
    required String deviceName,
    required String platform,
    required String deviceSecret,
    bool forceTakeover = false,
  });

  Future<AuthRefreshResult> refresh({
    required String refreshToken,
    required String deviceId,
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
}
