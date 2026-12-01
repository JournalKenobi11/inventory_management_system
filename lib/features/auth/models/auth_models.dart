class AppUser {
  final String id;
  final String email;
  final String phone;
  final String displayName;
  final String? shopId;
  final String deviceId;

  const AppUser({
    required this.id,
    required this.email,
    required this.phone,
    required this.displayName,
    this.shopId,
    required this.deviceId,
  });

  factory AppUser.fromJson(Map<String, dynamic> json, {required String deviceId}) {
    return AppUser(
      id: json['id'] as String? ?? '',
      email: json['email'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
      displayName: json['display_name'] as String? ?? '',
      shopId: json['shop_id'] as String?,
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
      'device_id': deviceId,
    };
  }

  AppUser copyWith({
    String? shopId,
    String? displayName,
    String? phone,
  }) {
    return AppUser(
      id: id,
      email: email,
      phone: phone ?? this.phone,
      displayName: displayName ?? this.displayName,
      shopId: shopId ?? this.shopId,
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
