import '../network/secure_storage_service.dart';

class ClockGuard {
  static const String _highWaterMarkKey = 'clock_high_water_mark_ms';
  static const Duration skewTolerance = Duration(minutes: 5);

  final SecureStorageService storage;
  final DateTime Function() _nowProvider;

  ClockGuard(this.storage, {DateTime Function()? nowProvider})
      : _nowProvider = nowProvider ?? (() => DateTime.now().toUtc());

  /// Pure read check without mutating the persisted high-water mark.
  Future<bool> isClockValid() async {
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    final raw = await storage.read(_highWaterMarkKey);
    final highWaterMarkMs = raw != null ? int.tryParse(raw) : null;
    if (highWaterMarkMs == null) return true;
    final allowedMinimumMs = highWaterMarkMs - skewTolerance.inMilliseconds;
    return nowMs >= allowedMinimumMs;
  }

  /// Checks whether the device clock appears to have been rolled back beyond
  /// [skewTolerance] relative to the persisted high-water mark.
  /// Returns `true` if clock is valid, `false` if rollback is detected.
  Future<bool> checkAndAdvance() async {
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    final raw = await storage.read(_highWaterMarkKey);
    final highWaterMarkMs = raw != null ? int.tryParse(raw) : null;

    if (highWaterMarkMs != null) {
      final allowedMinimumMs =
          highWaterMarkMs - skewTolerance.inMilliseconds;
      if (nowMs < allowedMinimumMs) {
        return false;
      }
    }

    if (highWaterMarkMs == null || nowMs > highWaterMarkMs) {
      await storage.write(_highWaterMarkKey, nowMs.toString());
    }
    return true;
  }

  Future<void> reset() => storage.delete(_highWaterMarkKey);
}
