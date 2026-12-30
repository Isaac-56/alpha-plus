import 'dart:async';

import 'package:alpha_plus/core/theme/app_theme.dart';
import 'package:alpha_plus/features/auth/data/driver_auth_service.dart';
import 'package:alpha_plus/features/auth/presentation/phone_login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _PendingAuth implements DriverAuthService {
  int sends = 0;
  Completer<PhoneVerificationSession> pending = Completer();
  @override
  String? get currentPhoneNumber => null;
  @override
  String? get currentUserId => null;
  @override
  Stream<String?> get userIdChanges => const Stream.empty();
  @override
  Future<PhoneVerificationSession> requestCode({required String phoneNumber, int? forceResendingToken}) {
    sends++;
    return pending.future;
  }
  @override
  Future<void> verifyCode({required String verificationId, required String smsCode}) async {}
  @override
  Future<void> signOut() async {}
}

void main() {
  testWidgets('Continue immediately opens OTP during a slow request, then allows a failed send to be retried', (tester) async {
    final auth = _PendingAuth();
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: PhoneLoginScreen(authService: auth)));
    await tester.enterText(find.byKey(const Key('phoneField')), '912345678');
    await tester.ensureVisible(find.byKey(const Key('legalConsentCheckbox')));
    await tester.tap(find.byKey(const Key('legalConsentCheckbox')));
    await tester.pump();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Continue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Verify your number'), findsOneWidget);
    expect(auth.sends, 1);
    expect(tester.widget<TextField>(find.byKey(const Key('otpField'))).enabled, isFalse);
    expect(tester.widget<ElevatedButton>(find.byKey(const Key('verifyOtpButton'))).onPressed, isNull);
    auth.pending.completeError(StateError('network'));
    await tester.pump();
    expect(find.byKey(const Key('otpError')), findsOneWidget);
    auth.pending = Completer<PhoneVerificationSession>();
    await tester.ensureVisible(find.byKey(const Key('resendOtpButton')));
    await tester.tap(find.byKey(const Key('resendOtpButton')));
    await tester.pump();
    expect(auth.sends, 2);
    auth.pending.complete(const PhoneVerificationSession(verificationId: 'challenge'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<TextField>(find.byKey(const Key('otpField'))).enabled, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
