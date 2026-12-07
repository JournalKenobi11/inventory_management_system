import '../../../core/config/establishment_config.dart';
import '../../../core/errors/app_exceptions.dart';
import '../../../core/feature_gate/feature_gate_service.dart';
import '../models/shop_settings.dart';
import '../repositories/interfaces/shop_settings_repository.dart';

class ShopSettingsService {
  final ShopSettingsRepository repository;
  final FeatureGateService? featureGate;
  final Future<void> Function(ShopSettings settings)? onSyncToServer;

  static final RegExp _upiRegex = RegExp(r'^[a-zA-Z0-9.\-_]{2,256}@[a-zA-Z]{2,64}$');

  ShopSettingsService(
    this.repository, [
    this.featureGate,
    this.onSyncToServer,
  ]);

  Future<ShopSettings> getSettings() async {
    return await repository.getSettings();
  }

  Future<void> saveSettings(ShopSettings settings) async {
    if (featureGate != null) {
      await featureGate!.requireWritable();
    }
    validateSettings(settings);
    await repository.saveSettings(settings);
    if (onSyncToServer != null) {
      try {
        await onSyncToServer!(settings);
      } catch (_) {
        // Local save succeeded; server profile sync is best-effort when offline.
      }
    }
  }

  /// Populates local `shop_settings` from account/signup/setup details when
  /// the shop row is still at generic defaults (or when [forceOverwrite] is true).
  Future<void> seedFromAccount({
    String? businessName,
    String? ownerName,
    String? phone,
    String? address,
    String? services,
    String? upiId,
    bool forceOverwrite = false,
  }) async {
    final current = await repository.getSettings();
    final isStillDefault =
        current.businessName == EstablishmentConfig.name &&
        current.phone == EstablishmentConfig.phone;
    if (!forceOverwrite && !isStillDefault) {
      return;
    }

    final nextBusiness = (businessName != null && businessName.trim().isNotEmpty)
        ? businessName.trim()
        : current.businessName;
    final nextOwner = (ownerName != null && ownerName.trim().isNotEmpty)
        ? ownerName.trim()
        : current.ownerName;
    final nextPhone = (phone != null && phone.trim().isNotEmpty)
        ? phone.trim()
        : current.phone;
    final nextAddress = (address != null && address.trim().isNotEmpty)
        ? address.trim()
        : current.address;
    final nextServices = (services != null && services.trim().isNotEmpty)
        ? services.trim()
        : current.services;
    final nextUpi = (upiId != null && upiId.trim().isNotEmpty)
        ? upiId.trim()
        : current.upiId;

    await repository.saveSettings(
      ShopSettings(
        businessName: nextBusiness,
        ownerName: nextOwner,
        phone: nextPhone,
        address: nextAddress,
        services: nextServices,
        upiId: nextUpi,
      ),
    );
  }

  /// Validates shop settings fields according to business rules.
  void validateSettings(ShopSettings settings) {
    if (settings.businessName.trim().isEmpty) {
      throw ValidationException('Business name cannot be empty');
    }

    final trimmedPhone = settings.phone.trim().replaceAll(RegExp(r'[\s\-]'), '');
    final digitsOnly = trimmedPhone.startsWith('+91')
        ? trimmedPhone.substring(3)
        : (trimmedPhone.startsWith('0') ? trimmedPhone.substring(1) : trimmedPhone);

    if (!RegExp(r'^[0-9]{10}$').hasMatch(digitsOnly)) {
      throw ValidationException('Phone number must be a valid 10-digit mobile number');
    }

    final upi = settings.upiId.trim();
    if (upi.isNotEmpty && !_upiRegex.hasMatch(upi)) {
      throw ValidationException('Invalid UPI ID format. Example: name@bank or myworkshop@okaxis');
    }
  }

  /// Builds a compact NPCI UPI payment deep link URI.
  ///
  /// Format: upi://pay?pa=<UPI_ID>&am=<AMOUNT>
  /// Amount is formatted to 2 decimals. Keeping parameters minimal minimizes
  /// QR code character density so cameras and WhatsApp can instantly detect it.
  static String buildUpiUri({
    required String upiId,
    String? businessName,
    required double amount,
    String? note,
  }) {
    final cleanUpi = upiId.trim();
    if (cleanUpi.isEmpty) return '';

    final amountFormatted = (amount < 0 ? 0.0 : amount).toStringAsFixed(2);
    return 'upi://pay?pa=$cleanUpi&am=$amountFormatted';
  }
}
