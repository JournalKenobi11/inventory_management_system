import '../../../core/feature_gate/entitlement_token.dart';
import 'auth_models.dart';

sealed class AppSessionState {
  const AppSessionState();
}

final class SessionUnauthenticated extends AppSessionState {
  final bool isDeviceReplaced;

  const SessionUnauthenticated({this.isDeviceReplaced = false});
}

final class SessionNeedsShopSetup extends AppSessionState {
  final AppUser user;

  const SessionNeedsShopSetup({required this.user});
}

final class SessionActiveWritable extends AppSessionState {
  final AppUser? user;
  final EntitlementTokenPayload? entitlement;
  final bool isLegacyBypass;

  const SessionActiveWritable({
    this.user,
    this.entitlement,
    this.isLegacyBypass = false,
  });
}

final class SessionReadOnlyGraceExpired extends AppSessionState {
  final AppUser user;
  final bool clockTampered;

  const SessionReadOnlyGraceExpired({
    required this.user,
    this.clockTampered = false,
  });
}

final class SessionStrandedOutboxLocked extends AppSessionState {
  final AppUser? user;
  final int unsyncedCount;

  const SessionStrandedOutboxLocked({
    this.user,
    required this.unsyncedCount,
  });
}
