/// Single source of truth for establishment / business profile.
///
/// Holds the establishment identity, services offered, owner phone number,
/// and physical address. All billing PDFs, reports, and messages pull
/// directly from this configuration.
class EstablishmentConfig {
  const EstablishmentConfig._();

  /// Legal / Trade name of the establishment
  static const String name = 'My Workshop';

  /// Type and category of services provided
  static const String services = 'Vehicle sales and services';

  /// Owner / Establishment contact phone number
  static const String phone = '';

  /// Physical street address of the establishment
  static const String address = '';
}
