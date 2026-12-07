class AppUser {
  final String id;
  final String email;
  final String phone;
  final String displayName;
  final String? shopId;
  final String? businessName;
  final String? shopAddress;
  final String? shopServices;
  final String? shopUpiId;
  final String deviceId;

  const AppUser({
    required this.id,
    required this.email,
    required this.phone,
    required this.displayName,
    this.shopId,
    this.businessName,
    this.shopAddress,
    this.shopServices,
    this.shopUpiId,
    required this.deviceId,
  });

  factory AppUser.fromJson(Map<String, dynamic> json, {required String deviceId}) {
    final shopMap = json['shop'] is Map<String, dynamic>
        ? json['shop'] as Map<String, dynamic>
        : null;
    return AppUser(
      id: json['id'] as String? ?? '',
      email: json['email'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
      displayName: json['display_name'] as String? ?? '',
      shopId: json['shop_id'] as String? ?? shopMap?['id'] as String?,
      businessName: json['business_name'] as String? ??
          shopMap?['business_name'] as String?,
      shopAddress: json['address'] as String? ?? shopMap?['address'] as String?,
      shopServices:
          json['services'] as String? ?? shopMap?['services'] as String?,
      shopUpiId: json['upi_id'] as String? ?? shopMap?['upi_id'] as String?,
      deviceId: deviceId,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'email': email,
      'phone': phone,
      'display_name': displayName,
      'shop_id': shopId,
      if (businessName != null) 'business_name': businessName,
      if (shopAddress != null) 'address': shopAddress,
      if (shopServices != null) 'services': shopServices,
      if (shopUpiId != null) 'upi_id': shopUpiId,
      'device_id': deviceId,
    };
  }

  AppUser copyWith({
    String? shopId,
    String? displayName,
    String? phone,
    String? businessName,
    String? shopAddress,
    String? shopServices,
    String? shopUpiId,
  }) {
    return AppUser(
      id: id,
      email: email,
      phone: phone ?? this.phone,
      displayName: displayName ?? this.displayName,
      shopId: shopId ?? this.shopId,
      businessName: businessName ?? this.businessName,
      shopAddress: shopAddress ?? this.shopAddress,
      shopServices: shopServices ?? this.shopServices,
      shopUpiId: shopUpiId ?? this.shopUpiId,
      deviceId: deviceId,
    );
  }
}

class ActiveDeviceConflict {
  final String activeDeviceName;
  final String? lastSeenAt;
  final String message;

  const ActiveDeviceConflict({
    required this.activeDeviceName,
    this.lastSeenAt,
    required this.message,
  });
}

class AuthLoginResult {
  final AppUser? user;
  final String? accessToken;
  final String? refreshToken;
  final String? entitlementToken;
  final ActiveDeviceConflict? conflict;

  const AuthLoginResult({
    this.user,
    this.accessToken,
    this.refreshToken,
    this.entitlementToken,
    this.conflict,
  });

  bool get isConflict => conflict != null;
}

class AuthRefreshResult {
  final String accessToken;
  final String refreshToken;
  final String entitlementToken;

  const AuthRefreshResult({
    required this.accessToken,
    required this.refreshToken,
    required this.entitlementToken,
  });
}
