import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/errors/app_exceptions.dart';
import '../../../core/feature_gate/feature_gate_service.dart';
import '../../../core/network/secure_storage_service.dart';
import '../../../core/utils/id_generator.dart';
import '../models/auth_models.dart';
import '../repositories/interfaces/auth_repository.dart';

class AuthService {
  static const String _sessionJsonKey = 'auth_session_v1';
  static const String _accessTokenKey = 'auth_access_token';
  static const String _refreshTokenKey = 'auth_refresh_token';
  static const String _userJsonKey = 'auth_user_json';
  static const String _deviceIdKey = 'auth_device_id';
  static const String _deviceReplacedKey = 'auth_device_replaced';

  final AuthRepository repository;
  final SecureStorageService storage;
  final FeatureGateService featureGate;
  final String? deviceIdDirectoryPath;

  AuthService({
    required this.repository,
    required this.storage,
    required this.featureGate,
    this.deviceIdDirectoryPath,
  });

  Future<File?> _resolveDeviceIdFile() async {
    try {
      final dirPath = (deviceIdDirectoryPath != null &&
              deviceIdDirectoryPath!.isNotEmpty)
          ? deviceIdDirectoryPath!
          : (await getApplicationDocumentsDirectory()).path;
      return File(p.join(dirPath, '.device_id'));
    } catch (_) {
      return null;
    }
  }

  Future<String> getOrCreateDeviceId() async {
    var existing = await storage.read(_deviceIdKey);
    if (existing != null && existing.isNotEmpty) {
      await _persistDeviceIdBackup(existing);
      return existing;
    }

    final backupFile = await _resolveDeviceIdFile();
    if (backupFile != null && await backupFile.exists()) {
      final fromFile = (await backupFile.readAsString()).trim();
      if (fromFile.isNotEmpty) {
        await storage.write(_deviceIdKey, fromFile);
        return fromFile;
      }
    }

    existing = IdGenerator.generate();
    await storage.write(_deviceIdKey, existing);
    await _persistDeviceIdBackup(existing);
    return existing;
  }

  Future<void> _persistDeviceIdBackup(String deviceId) async {
    try {
      final file = await _resolveDeviceIdFile();
      if (file == null) return;
      if (await file.exists()) {
        final current = (await file.readAsString()).trim();
        if (current == deviceId) return;
      }
      await file.writeAsString(deviceId, flush: true);
    } catch (_) {
      // Safe no-op when filesystem path is unavailable (e.g. unit tests).
    }
  }

  Future<String?> getAccessToken() async {
    final bundle = await _readAtomicSession();
    final fromBundle = bundle?['access_token'] as String?;
    if (fromBundle != null && fromBundle.isNotEmpty) return fromBundle;
    return storage.read(_accessTokenKey);
  }

  Future<String?> getRefreshToken() async {
    final bundle = await _readAtomicSession();
    final fromBundle = bundle?['refresh_token'] as String?;
    if (fromBundle != null && fromBundle.isNotEmpty) return fromBundle;
    return storage.read(_refreshTokenKey);
  }

  Future<bool> isDeviceSessionReplaced() async {
    final bundle = await _readAtomicSession();
    if (bundle != null && bundle.containsKey('device_replaced')) {
      return bundle['device_replaced'] == true;
    }
    return (await storage.read(_deviceReplacedKey)) == 'true';
  }

  Future<Map<String, dynamic>?> _readAtomicSession() async {
    final raw = await storage.read(_sessionJsonKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeAtomicSession({
    required Map<String, dynamic> userJson,
    String? accessToken,
    String? refreshToken,
    bool deviceReplaced = false,
  }) async {
    await storage.write(
      _sessionJsonKey,
      jsonEncode({
        'user': userJson,
        if (accessToken != null && accessToken.isNotEmpty)
          'access_token': accessToken,
        if (refreshToken != null && refreshToken.isNotEmpty)
          'refresh_token': refreshToken,
        'device_replaced': deviceReplaced,
      }),
    );
  }

  Future<AppUser?> restoreSession() async {
    final replaced = await isDeviceSessionReplaced();
    featureGate.markDeviceReplaced(replaced);

    final atomic = await _readAtomicSession();
    if (atomic != null) {
      final userMap = atomic['user'];
      final refreshToken = atomic['refresh_token'] as String?;
      if (userMap is Map<String, dynamic> &&
          (replaced || (refreshToken != null && refreshToken.isNotEmpty))) {
        final deviceId = await getOrCreateDeviceId();
        return AppUser.fromJson(userMap, deviceId: deviceId);
      }
      return null;
    }

    // Legacy split-key fallback: migrate once into auth_session_v1.
    final rawUser = await storage.read(_userJsonKey);
    if (rawUser == null || rawUser.isEmpty) return null;

    final refreshToken = await storage.read(_refreshTokenKey);
    final accessToken = await storage.read(_accessTokenKey);
    if (!replaced && (refreshToken == null || refreshToken.isEmpty)) {
      return null;
    }

    try {
      final decoded = jsonDecode(rawUser) as Map<String, dynamic>;
      await _writeAtomicSession(
        userJson: decoded,
        accessToken: accessToken,
        refreshToken: refreshToken,
        deviceReplaced: replaced,
      );
      final deviceId = await getOrCreateDeviceId();
      return AppUser.fromJson(decoded, deviceId: deviceId);
    } catch (_) {
      return null;
    }
  }

  Future<AuthLoginResult> signup({
    required String email,
    required String phone,
    required String password,
    required String displayName,
    String? businessName,
    String deviceName = 'Mobile Device',
    String platform = 'flutter',
  }) async {
    if (email.trim().isEmpty || !email.contains('@')) {
      throw ValidationException('Please enter a valid email address.');
    }
    if (phone.trim().length < 10) {
      throw ValidationException('Please enter a valid 10-digit phone number.');
    }
    if (password.length < 6) {
      throw ValidationException('Password must be at least 6 characters.');
    }
    if (displayName.trim().isEmpty) {
      throw ValidationException('Name cannot be empty.');
    }

    final deviceId = await getOrCreateDeviceId();
    final cleanBusinessName = businessName?.trim();
    final result = await repository.signup(
      email: email.trim(),
      phone: phone.trim(),
      password: password,
      displayName: displayName.trim(),
      businessName:
          (cleanBusinessName != null && cleanBusinessName.isNotEmpty)
              ? cleanBusinessName
              : null,
      deviceId: deviceId,
      deviceName: deviceName,
      platform: platform,
    );
    await _persistSession(result);
    return result;
  }

  Future<String> forgotPassword({required String emailOrPhone}) async {
    final clean = emailOrPhone.trim();
    if (clean.isEmpty) {
      throw ValidationException('Email or phone number is required.');
    }
    return repository.forgotPassword(emailOrPhone: clean);
  }

  Future<String> resetPassword({
    required String emailOrPhone,
    required String code,
    required String newPassword,
  }) async {
    final cleanIdentifier = emailOrPhone.trim();
    final cleanCode = code.trim();
    if (cleanIdentifier.isEmpty) {
      throw ValidationException('Email or phone number is required.');
    }
    if (cleanCode.length < 4) {
      throw ValidationException('Please enter the reset code.');
    }
    if (newPassword.length < 6) {
      throw ValidationException('Password must be at least 6 characters.');
    }
    return repository.resetPassword(
      emailOrPhone: cleanIdentifier,
      code: cleanCode,
      newPassword: newPassword,
    );
  }

  Future<AuthLoginResult> login({
    required String emailOrPhone,
    required String password,
    bool forceTakeover = false,
    String deviceName = 'Mobile Device',
    String platform = 'flutter',
  }) async {
    if (emailOrPhone.trim().isEmpty) {
      throw ValidationException('Email or phone number is required.');
    }
    if (password.isEmpty) {
      throw ValidationException('Password is required.');
    }

    final deviceId = await getOrCreateDeviceId();
    final result = await repository.login(
      emailOrPhone: emailOrPhone.trim(),
      password: password,
      deviceId: deviceId,
      deviceName: deviceName,
      platform: platform,
      forceTakeover: forceTakeover,
    );
    if (!result.isConflict) {
      await _persistSession(result);
    }
    return result;
  }

  Future<AppUser> setupShop({
    required String businessName,
    required String ownerName,
    required String phone,
    required String address,
    required String services,
    required String upiId,
  }) async {
    final deviceId = await getOrCreateDeviceId();
    final result = await repository.setupShop(
      businessName: businessName.trim(),
      ownerName: ownerName.trim(),
      phone: phone.trim(),
      address: address.trim(),
      services: services.trim(),
      upiId: upiId.trim(),
      deviceId: deviceId,
    );
    await _persistSession(result);
    if (result.user == null) {
      throw AuthException('Shop setup did not return user profile.');
    }
    return result.user!;
  }

  Future<String?> refreshSession({Duration? timeout}) async {
    final refreshToken = await getRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) return null;

    final deviceId = await getOrCreateDeviceId();
    final res = await repository.refresh(
      refreshToken: refreshToken,
      deviceId: deviceId,
      timeout: timeout,
    );
    await featureGate.saveEntitlementToken(res.entitlementToken);
    final bundle = await _readAtomicSession();
    final rawUser = await storage.read(_userJsonKey);
    Map<String, dynamic>? userMap;
    if (bundle?['user'] is Map<String, dynamic>) {
      userMap = Map<String, dynamic>.from(bundle!['user'] as Map);
    } else if (rawUser != null && rawUser.isNotEmpty) {
      try {
        userMap = jsonDecode(rawUser) as Map<String, dynamic>;
      } catch (_) {}
    }
    if (userMap != null) {
      await _writeAtomicSession(
        userJson: userMap,
        accessToken: res.accessToken,
        refreshToken: res.refreshToken,
        deviceReplaced: false,
      );
    }
    await storage.write(_accessTokenKey, res.accessToken);
    await storage.write(_refreshTokenKey, res.refreshToken);
    await storage.delete(_deviceReplacedKey);
    featureGate.markDeviceReplaced(false);
    return res.accessToken;
  }

  /// Called when server returns `401 DEVICE_SESSION_REPLACED`.
  /// Invalidates active tokens and marks device replaced without wiping SQLite.
  Future<void> handleDeviceSessionReplaced() async {
    final bundle = await _readAtomicSession();
    final userMap = bundle?['user'];
    if (userMap is Map<String, dynamic>) {
      await _writeAtomicSession(
        userJson: userMap,
        deviceReplaced: true,
      );
    } else {
      await storage.delete(_sessionJsonKey);
    }
    await storage.delete(_accessTokenKey);
    await storage.delete(_refreshTokenKey);
    await storage.write(_deviceReplacedKey, 'true');
    featureGate.markDeviceReplaced(true);
  }

  /// Clears locally stored auth credentials without calling the server or
  /// wiping local SQLite shop databases.
  Future<void> clearLocalCredentials() async {
    await storage.delete(_sessionJsonKey);
    await storage.delete(_accessTokenKey);
    await storage.delete(_refreshTokenKey);
    await storage.delete(_deviceReplacedKey);
    await storage.delete(_userJsonKey);
    await featureGate.clearEntitlementToken();
    featureGate.markDeviceReplaced(false);
  }

  Future<void> logout({bool clearUser = true}) async {
    final refreshToken = await getRefreshToken();
    // Clear local session credentials immediately so Sign Out is instant and
    // cannot fail or leave stale tokens behind if the network is unreachable.
    await storage.delete(_sessionJsonKey);
    await storage.delete(_accessTokenKey);
    await storage.delete(_refreshTokenKey);
    await storage.delete(_deviceReplacedKey);
    await featureGate.clearEntitlementToken();
    featureGate.markDeviceReplaced(false);
    if (clearUser) {
      await storage.delete(_userJsonKey);
    }

    if (refreshToken != null && refreshToken.isNotEmpty) {
      try {
        await repository
            .logout(refreshToken: refreshToken)
            .timeout(const Duration(seconds: 3));
      } catch (_) {
        // Local logout already succeeded; ignore server/network failures.
      }
    }
  }

  Future<void> _persistSession(AuthLoginResult result) async {
    if (result.accessToken != null) {
      await storage.write(_accessTokenKey, result.accessToken!);
    }
    if (result.refreshToken != null) {
      await storage.write(_refreshTokenKey, result.refreshToken!);
    }
    if (result.entitlementToken != null) {
      await featureGate.saveEntitlementToken(result.entitlementToken!);
    }
    if (result.user != null) {
      final userMap = result.user!.toJson();
      await storage.write(_userJsonKey, jsonEncode(userMap));
      await _writeAtomicSession(
        userJson: userMap,
        accessToken: result.accessToken ?? await storage.read(_accessTokenKey),
        refreshToken:
            result.refreshToken ?? await storage.read(_refreshTokenKey),
      );
    }
    await storage.delete(_deviceReplacedKey);
    featureGate.markDeviceReplaced(false);
  }
}
