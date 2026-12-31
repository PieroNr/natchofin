import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/providers/holyarrs_account_provider.dart';
import 'package:natchofin/screens/settings/services_settings_screen.dart';
import 'package:natchofin/services/holyarrs/holyarrs_auth_service.dart';
import 'package:natchofin/theme/mono_theme.dart';
import 'package:provider/provider.dart';

import '../../services/holyarrs/holyarrs_test_server.dart';
import '../../test_helpers/prefs.dart';

Future<void> _pump(WidgetTester tester, HolyArrsAccountProvider account) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<HolyArrsAccountProvider>.value(
      value: account,
      child: TranslationProvider(
        child: MaterialApp(theme: monoTheme(MonoPalette.dark), home: const ServicesSettingsScreen()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    resetSharedPreferencesForTest();
    FlutterSecureStorage.setMockInitialValues({});
  });

  HolyArrsAccountProvider account(FakeHolyArrs server, {String baseUrl = 'https://holyarrs.invalid'}) =>
      HolyArrsAccountProvider(
        auth: HolyArrsAuthService(clientFactory: server.client),
        baseUrl: baseUrl,
      );

  testWidgets('a build without an address says so', (tester) async {
    await _pump(tester, account(FakeHolyArrs(), baseUrl: ''));

    expect(find.text(t.holyarrs.title), findsOneWidget);
    expect(find.text(t.holyarrs.notConfigured), findsOneWidget);
  });

  testWidgets('a signed-in account shows who it is', (tester) async {
    final server = FakeHolyArrs();
    final holyArrs = account(server);
    await tester.runAsync(() => holyArrs.signIn('alice', 'pw'));
    await _pump(tester, holyArrs);

    expect(find.text(t.holyarrs.signedInAs(name: 'Alice')), findsOneWidget);
  });

  testWidgets('signing in from the dialog opens the session', (tester) async {
    final server = FakeHolyArrs();
    final holyArrs = account(server);
    await _pump(tester, holyArrs);
    expect(find.text(t.holyarrs.signedOut), findsOneWidget);

    await tester.tap(find.text(t.holyarrs.title));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'alice');
    await tester.enterText(find.byType(TextField).at(1), 'pw');
    await tester.tap(find.widgetWithText(FilledButton, t.holyarrs.signIn));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(holyArrs.status, HolyArrsAccountStatus.signedIn);
    expect(find.text(t.holyarrs.signedInAs(name: 'Alice')), findsOneWidget);
  });
}
