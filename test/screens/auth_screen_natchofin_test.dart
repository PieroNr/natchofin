import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/screens/auth_screen.dart';

import '../test_helpers/prefs.dart';

void main() {
  setUp(resetSharedPreferencesForTest);

  testWidgets('Natchofin starts on Jellyfin', (tester) async {
    await tester.pumpWidget(TranslationProvider(child: const MaterialApp(home: AuthScreen(initializeServices: false))));
    await tester.pump();

    final jellyfin = find.text(t.auth.connectToMediaBrowser(product: 'Jellyfin'));
    expect(jellyfin, findsOneWidget);
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(focused, isNotNull);
    expect(find.descendant(of: find.byWidget(focused!.widget), matching: jellyfin), findsOneWidget);
  });
}
