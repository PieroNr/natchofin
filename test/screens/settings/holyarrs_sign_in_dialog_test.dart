import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/focus/input_mode_tracker.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/providers/holyarrs_account_provider.dart';
import 'package:natchofin/screens/settings/holyarrs_sign_in_dialog.dart';
import 'package:natchofin/services/holyarrs/holyarrs_auth_service.dart';
import 'package:natchofin/utils/platform_detector.dart';

import '../../services/holyarrs/holyarrs_test_server.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() => TvDetectionService.setForceTVSync(false));

  testWidgets('TV: the remote walks from the name to the password to Sign in', (tester) async {
    TvDetectionService.debugSetAppleTVOverride(null);
    await TvDetectionService.getInstance(forceTv: true);
    TvDetectionService.setForceTVSync(true);
    final account = HolyArrsAccountProvider(
      auth: HolyArrsAuthService(clientFactory: FakeHolyArrs().client),
      baseUrl: 'https://holyarrs.test',
    );
    await tester.pumpWidget(
      InputModeTracker(
        child: MaterialApp(
          home: Builder(
            builder: (context) =>
                TextButton(onPressed: () => showHolyArrsSignInDialog(context, account), child: const Text('open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'HolyArrsSignIn:User');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'HolyArrsSignIn:Password');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'HolyArrsSignIn:Submit');
    expect(find.text(t.holyarrs.signIn), findsWidgets);
  });

  testWidgets('TV: a refused password brings the remote back to the password', (tester) async {
    TvDetectionService.debugSetAppleTVOverride(null);
    await TvDetectionService.getInstance(forceTv: true);
    TvDetectionService.setForceTVSync(true);
    final account = HolyArrsAccountProvider(
      auth: HolyArrsAuthService(clientFactory: FakeHolyArrs().client),
      baseUrl: 'https://holyarrs.test',
    );
    await tester.pumpWidget(
      InputModeTracker(
        child: MaterialApp(
          home: Builder(
            builder: (context) =>
                TextButton(onPressed: () => showHolyArrsSignInDialog(context, account), child: const Text('open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'alice');
    await tester.enterText(find.byType(TextFormField).last, 'wrong');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'HolyArrsSignIn:Submit');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'HolyArrsSignIn:Password');
  });
}
