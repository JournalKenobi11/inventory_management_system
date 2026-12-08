enum FeatureKey {
  corePos('core_pos'),
  pdfExport('pdf_export'),
  reportsAdvanced('reports_advanced'),
  personalFinance('personal_finance'),
  serverSync('server_sync'),
  serverBackup('server_backup'),
  unlimitedParts('unlimited_parts'),
  invoiceScan('invoice_scan');

  final String wireKey;
  const FeatureKey(this.wireKey);

  static FeatureKey? fromWireKey(String key) {
    for (final value in FeatureKey.values) {
      if (value.wireKey == key) return value;
    }
    return null;
  }
}

enum SubscriptionTier {
  free('free'),
  pro('pro');

  final String wireName;
  const SubscriptionTier(this.wireName);

  static SubscriptionTier fromString(String? raw) {
    if (raw == 'pro') return SubscriptionTier.pro;
    return SubscriptionTier.free;
  }
}

class FeatureMatrix {
  const FeatureMatrix._();

  static const int freePartLimit = 50;

  static const Set<FeatureKey> freeDefaults = {
    FeatureKey.corePos,
    FeatureKey.pdfExport,
  };
}
