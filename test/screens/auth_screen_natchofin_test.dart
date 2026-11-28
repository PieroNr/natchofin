import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/screens/auth_screen.dart';

import '../test_helpers/prefs.dart';

void main() {
  setUp(resetSharedPreferencesForTest);

  testWidgets('Natchofin hides Plex sign-in and starts on Jellyfin', (tester) async {
    await tester.pumpWidget(TranslationProvider(child: const MaterialApp(home: AuthScreen(initializeServices: false))));
    await tester.pump();

    expect(find.text(t.auth.signInWithPlex), findsNothing);
    expect(find.text(t.auth.useBrowser), findsNothing);
    expect(find.text(t.auth.showQRCode), findsNothing);
    expect(find.text(t.auth.or), findsNothing);

    final jellyfin = find.text(t.auth.connectToMediaBrowser(product: 'Jellyfin'));
    expect(jellyfin, findsOneWidget);
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(focused, isNotNull);
    expect(find.descendant(of: find.byWidget(focused!.widget), matching: jellyfin), findsOneWidget);
  });
}
