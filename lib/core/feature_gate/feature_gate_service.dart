import '../errors/app_exceptions.dart';
import '../network/api_config.dart';
import '../network/secure_storage_service.dart';
import 'clock_guard.dart';
import 'entitlement_token.dart';
import 'feature_key.dart';

class GateEvaluation {
  final EntitlementTokenPayload? payload;
  final bool isValidSignature;
  final bool isGraceExpired;
  final bool isClockRollbackDetected;
  final bool isDeviceReplaced;

  const GateEvaluation({
    this.payload,
    required this.isValidSignature,
    required this.isGraceExpired,
    required this.isClockRollbackDetected,
    required this.isDeviceReplaced,
  });

  bool get isReadOnly =>
      !isValidSignature ||
      isGraceExpired ||
      isClockRollbackDetected ||
      isDeviceReplaced ||
      payload == null;

  SubscriptionTier get tier => payload?.tier ?? SubscriptionTier.free;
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
        verifier = verifier ?? EntitlementTokenVerifier();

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

  Future<GateEvaluation> evaluate({String? expectedDeviceId}) async {
    if (_isDeviceReplaced) {
      return const GateEvaluation(
        isValidSignature: false,
        isGraceExpired: false,
        isClockRollbackDetected: false,
        isDeviceReplaced: true,
      );
    }

    final clockOk = await clockGuard.checkAndAdvance();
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

    final now = _nowProvider().toUtc();
    final graceExpired = now.isAfter(payload.offlineGraceUntil);

    return GateEvaluation(
      payload: payload,
      isValidSignature: true,
      isGraceExpired: graceExpired,
      isClockRollbackDetected: !clockOk,
      isDeviceReplaced: false,
    );
  }

  Future<bool> isUnlocked(FeatureKey key, {String? expectedDeviceId}) async {
    final eval = await evaluate(expectedDeviceId: expectedDeviceId);
    if (eval.isReadOnly) return false;
    return eval.payload!.features.contains(key);
  }

  Future<void> requireWritable({String? expectedDeviceId}) async {
    final eval = await evaluate(expectedDeviceId: expectedDeviceId);
    if (eval.isDeviceReplaced) {
      throw DeviceSessionReplacedException();
    }
    if (eval.isClockRollbackDetected || eval.isGraceExpired || eval.isReadOnly) {
      throw OfflineGraceExpiredException();
    }
  }

  Future<void> requireFeature(FeatureKey key, {String? expectedDeviceId}) async {
    await requireWritable(expectedDeviceId: expectedDeviceId);
    final unlocked = await isUnlocked(key, expectedDeviceId: expectedDeviceId);
    if (!unlocked) {
      throw FeatureGatedException(
        'This feature (${key.wireKey}) requires an active Pro subscription.',
      );
    }
  }
}
