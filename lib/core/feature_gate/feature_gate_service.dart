import '../errors/app_exceptions.dart';
import '../network/api_config.dart';
import '../network/secure_storage_service.dart';
import 'clock_guard.dart';
import 'entitlement_token.dart';
import 'feature_key.dart';

enum GateLockReason {
  deviceReplaced,
  clockRollback,
  missingToken,
  invalidSignature,
  shopMismatch,
  graceExpired,
}

class GateEvaluation {
  final EntitlementTokenPayload? payload;
  final bool isValidSignature;
  final bool isGraceExpired;
  final bool isClockRollbackDetected;
  final bool isDeviceReplaced;
  final bool isSubscriptionExpired;
  final bool isShopMismatch;

  const GateEvaluation({
    this.payload,
    required this.isValidSignature,
    required this.isGraceExpired,
    required this.isClockRollbackDetected,
    required this.isDeviceReplaced,
    this.isSubscriptionExpired = false,
    this.isShopMismatch = false,
  });

  GateLockReason? get lockReason {
    if (isDeviceReplaced) return GateLockReason.deviceReplaced;
    if (isClockRollbackDetected) return GateLockReason.clockRollback;
    if (payload == null) {
      return isValidSignature
          ? GateLockReason.missingToken
          : GateLockReason.invalidSignature;
    }
    if (!isValidSignature) return GateLockReason.invalidSignature;
    if (isShopMismatch) return GateLockReason.shopMismatch;
    if (isGraceExpired) return GateLockReason.graceExpired;
    return null;
  }

  bool get isReadOnly => lockReason != null;

  bool get isSubscriptionActive =>
      payload != null &&
      payload!.status == 'active' &&
      !isSubscriptionExpired;

  SubscriptionTier get tier =>
      isSubscriptionActive ? payload!.tier : SubscriptionTier.free;
}

class FeatureGateService {
  static const String entitlementTokenStorageKey = 'entitlement_token';

  final SecureStorageService storage;
  final ClockGuard clockGuard;
  final EntitlementTokenVerifier verifier;
  final Map<String, String> publicKeysByKid;
  final DateTime Function() _nowProvider;

  bool _isDeviceReplaced = false;

  FeatureGateService({
    required this.storage,
    ClockGuard? clockGuard,
    EntitlementTokenVerifier? verifier,
    this.publicKeysByKid = ApiConfig.defaultPublicKeysBase64,
    DateTime Function()? nowProvider,
  })  : _nowProvider = nowProvider ?? (() => DateTime.now().toUtc()),
        clockGuard = clockGuard ?? ClockGuard(storage, nowProvider: nowProvider),
        verifier = verifier ?? EntitlementTokenVerifier() {
    if (publicKeysByKid == ApiConfig.defaultPublicKeysBase64) {
      ApiConfig.assertProductionSafe(publicKeys: publicKeysByKid);
    }
  }

  void markDeviceReplaced(bool replaced) {
    _isDeviceReplaced = replaced;
  }

  Future<void> saveEntitlementToken(String token) async {
    await storage.write(entitlementTokenStorageKey, token);
    await clockGuard.checkAndAdvance();
  }

  Future<void> clearEntitlementToken() async {
    await storage.delete(entitlementTokenStorageKey);
  }

  Future<GateEvaluation> evaluate({
    String? expectedDeviceId,
    String? expectedShopId,
  }) async {
    if (_isDeviceReplaced) {
      return const GateEvaluation(
        isValidSignature: false,
        isGraceExpired: false,
        isClockRollbackDetected: false,
        isDeviceReplaced: true,
      );
    }

    final clockOk = await clockGuard.isClockValid();
    final token = await storage.read(entitlementTokenStorageKey);
    if (token == null || token.isEmpty) {
      return GateEvaluation(
        isValidSignature: false,
        isGraceExpired: true,
        isClockRollbackDetected: !clockOk,
        isDeviceReplaced: false,
      );
    }

    final payload = await verifier.verify(
      token,
      publicKeysByKid: publicKeysByKid,
      expectedDeviceId: expectedDeviceId,
    );

    if (payload == null) {
      return GateEvaluation(
        isValidSignature: false,
        isGraceExpired: true,
        isClockRollbackDetected: !clockOk,
        isDeviceReplaced: false,
      );
    }

    final shopMismatch = expectedShopId != null &&
        expectedShopId.isNotEmpty &&
        payload.shopId != expectedShopId;

    final now = _nowProvider().toUtc();
    final graceExpired = now.isAfter(payload.offlineGraceUntil);
    final subExpired =
        payload.subExpiresAt != null && now.isAfter(payload.subExpiresAt!);

    return GateEvaluation(
      payload: payload,
      isValidSignature: true,
      isGraceExpired: graceExpired,
      isClockRollbackDetected: !clockOk,
      isDeviceReplaced: false,
      isSubscriptionExpired: subExpired,
      isShopMismatch: shopMismatch,
    );
  }

  Future<bool> isUnlocked(
    FeatureKey key, {
    String? expectedDeviceId,
    String? expectedShopId,
  }) async {
    final eval = await evaluate(
      expectedDeviceId: expectedDeviceId,
      expectedShopId: expectedShopId,
    );
    if (eval.isReadOnly) return false;
    if (!eval.isSubscriptionActive) {
      return FeatureMatrix.freeDefaults.contains(key);
    }
    return eval.payload!.features.contains(key);
  }

  Future<void> requireWritable({
    String? expectedDeviceId,
    String? expectedShopId,
  }) async {
    final eval = await evaluate(
      expectedDeviceId: expectedDeviceId,
      expectedShopId: expectedShopId,
    );
    if (eval.isDeviceReplaced) {
      throw DeviceSessionReplacedException();
    }
    if (eval.isClockRollbackDetected ||
        eval.isGraceExpired ||
        eval.isShopMismatch ||
        eval.isReadOnly) {
      throw OfflineGraceExpiredException();
    }
  }

  Future<void> requireFeature(
    FeatureKey key, {
    String? expectedDeviceId,
    String? expectedShopId,
  }) async {
    await requireWritable(
      expectedDeviceId: expectedDeviceId,
      expectedShopId: expectedShopId,
    );
    final unlocked = await isUnlocked(
      key,
      expectedDeviceId: expectedDeviceId,
      expectedShopId: expectedShopId,
    );
    if (!unlocked) {
      throw FeatureGatedException(
        'This feature (${key.wireKey}) requires an active Pro subscription.',
      );
    }
  }

  /// Checks whether the signed entitlement grants [key] for read-only viewing
  /// (ignores 24h write-grace expiry so Pro users can still view reports in
  /// read-only mode, while Free/Revoked/Invalid tokens fail closed).
  Future<void> requirePlanFeatureForRead(
    FeatureKey key, {
    String? expectedDeviceId,
    String? expectedShopId,
  }) async {
    final eval = await evaluate(
      expectedDeviceId: expectedDeviceId,
      expectedShopId: expectedShopId,
    );
    if (eval.isDeviceReplaced) {
      throw DeviceSessionReplacedException();
    }
    if (!eval.isValidSignature ||
        eval.isClockRollbackDetected ||
        eval.isShopMismatch ||
        eval.payload == null) {
      throw FeatureGatedException(
        'Sign in and verify online to access ${key.wireKey}.',
      );
    }
    final allowed = eval.isSubscriptionActive
        ? eval.payload!.features.contains(key)
        : FeatureMatrix.freeDefaults.contains(key);
    if (!allowed) {
      throw FeatureGatedException(
        'This feature (${key.wireKey}) requires an active Pro subscription.',
      );
    }
  }
}
