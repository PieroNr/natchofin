import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/screens/auth_screen.dart';
import 'package:natchofin/screens/settings/add_connection_screen.dart';
import 'package:natchofin/services/holyarrs/holyarrs_config.dart';
import 'package:natchofin/theme/mono_theme.dart';

import '../test_helpers/prefs.dart';

void main() {
  setUp(resetSharedPreferencesForTest);

  testWidgets('the welcome screen offers Jellyfin only', (tester) async {
    await tester.pumpWidget(TranslationProvider(child: const MaterialApp(home: AuthScreen(initializeServices: false))));
    await tester.pump();

    expect(find.text(t.auth.connectToMediaBrowser(product: 'Jellyfin')), findsOneWidget);
    expect(find.text(t.auth.connectToMediaBrowser(product: 'Emby')), findsNothing);
  });

  testWidgets('adding a connection offers Jellyfin only', (tester) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(theme: monoTheme(MonoPalette.dark), home: const AddConnectionScreen()),
      ),
    );
    await tester.pump();

    expect(find.text(t.addServer.connectToMediaBrowserCard(product: 'Jellyfin')), findsOneWidget);
    expect(find.text(t.addServer.connectToMediaBrowserCard(product: 'Emby')), findsNothing);
  });

  testWidgets('with a locked server the welcome screen is a plain login', (tester) async {
    lockedJellyfinUrl = 'https://media.invalid';
    addTearDown(() => lockedJellyfinUrl = jellyfinDefaultBaseUrl);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(theme: monoTheme(MonoPalette.dark), home: const AuthScreen(initializeServices: false)),
      ),
    );
    await tester.pump();

    expect(find.text(t.auth.connectToMediaBrowser(product: 'Jellyfin')), findsNothing);
    expect(find.textContaining('media.invalid'), findsNothing);
    expect(find.text(t.addServer.username), findsOneWidget);
    expect(find.text(t.addServer.password), findsOneWidget);
    expect(find.text(t.addServer.signIn), findsOneWidget);
  });
}
