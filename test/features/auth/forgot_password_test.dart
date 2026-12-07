import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_management_system/core/di/providers.dart';
import 'package:inventory_management_system/core/errors/app_exceptions.dart';
import 'package:inventory_management_system/core/feature_gate/feature_gate_service.dart';
import 'package:inventory_management_system/core/network/secure_storage_service.dart';
import 'package:inventory_management_system/features/auth/auth.dart';
import 'package:inventory_management_system/features/auth/screens/forgot_password_screen.dart';

class _TestAuthRepo implements AuthRepository {
  String? lastForgotIdentifier;
  String? lastResetIdentifier;
  String? lastResetCode;
  String? lastResetPassword;

  @override
  Future<String> forgotPassword({required String emailOrPhone}) async {
    lastForgotIdentifier = emailOrPhone;
    return 'Code sent to registered email.';
  }

  @override
  Future<String> resetPassword({
    required String emailOrPhone,
    required String code,
    required String newPassword,
  }) async {
    lastResetIdentifier = emailOrPhone;
    lastResetCode = code;
    lastResetPassword = newPassword;
    return 'Password has been reset.';
  }

  @override
  Future<AuthLoginResult> login({
    required String emailOrPhone,
    required String password,
    required String deviceId,
    required String deviceName,
    required String platform,
    bool forceTakeover = false,
  }) =>
      throw UnimplementedError();

  @override
  Future<void> logout({required String refreshToken}) async {}

  @override
  Future<AuthRefreshResult> refresh({
    required String refreshToken,
    required String deviceId,
    Duration? timeout,
  }) =>
      throw UnimplementedError();

  @override
  Future<AuthLoginResult> setupShop({
    required String businessName,
    required String ownerName,
    required String phone,
    required String address,
    required String services,
    required String upiId,
    required String deviceId,
  }) =>
      throw UnimplementedError();

  @override
  Future<AuthLoginResult> signup({
    required String email,
    required String phone,
    required String password,
    required String displayName,
    String? businessName,
    required String deviceId,
    required String deviceName,
    required String platform,
  }) =>
      throw UnimplementedError();
}

void main() {
  test('AuthService validates forgotPassword and resetPassword inputs', () async {
    final repo = _TestAuthRepo();
    final storage = InMemorySecureStorageService();
    final service = AuthService(
      repository: repo,
      storage: storage,
      featureGate: FeatureGateService(storage: storage),
    );

    await expectLater(
      service.forgotPassword(emailOrPhone: '  '),
      throwsA(isA<ValidationException>()),
    );
    await expectLater(
      service.resetPassword(
        emailOrPhone: 'owner@garage.in',
        code: '12',
        newPassword: 'newpass1',
      ),
      throwsA(isA<ValidationException>()),
    );
    await expectLater(
      service.resetPassword(
        emailOrPhone: 'owner@garage.in',
        code: '123456',
        newPassword: 'short',
      ),
      throwsA(isA<ValidationException>()),
    );

    final forgotMsg =
        await service.forgotPassword(emailOrPhone: ' 9876543210 ');
    expect(forgotMsg, contains('Code sent'));
    expect(repo.lastForgotIdentifier, '9876543210');

    final resetMsg = await service.resetPassword(
      emailOrPhone: ' 9876543210 ',
      code: ' AB12CD34 ',
      newPassword: 'newpassword1',
    );
    expect(resetMsg, contains('reset'));
    expect(repo.lastResetIdentifier, '9876543210');
    expect(repo.lastResetCode, 'AB12CD34');
    expect(repo.lastResetPassword, 'newpassword1');
  });

  testWidgets('LoginScreen opens ForgotPasswordScreen and supports reset code flow',
      (tester) async {
    final repo = _TestAuthRepo();
    final storage = InMemorySecureStorageService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageProvider.overrideWithValue(storage),
          authRepositoryProvider.overrideWithValue(repo),
        ],
        child: const MaterialApp(
          home: LoginScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Forgot Password?'), findsOneWidget);
    await tester.tap(find.text('Forgot Password?'));
    await tester.pumpAndSettle();

    expect(find.byType(ForgotPasswordScreen), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email or Phone'),
      'owner@garage.in',
    );
    await tester.tap(find.text('I already have a reset code'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(
          TextFormField, 'Reset Code (Email OTP or Support Code)'),
      'AB12CD34',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'New Password'),
      'newpassword1',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Confirm New Password'),
      'newpassword1',
    );

    final resetBtn = find.widgetWithText(FilledButton, 'Reset Password');
    await tester.ensureVisible(resetBtn);
    await tester.pumpAndSettle();
    await tester.tap(resetBtn);
    await tester.pumpAndSettle();

    expect(repo.lastResetIdentifier, 'owner@garage.in');
    expect(repo.lastResetCode, 'AB12CD34');
    expect(repo.lastResetPassword, 'newpassword1');
  });
}
