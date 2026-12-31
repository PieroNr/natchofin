import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/branding.dart';
import 'package:plezy/focus/input_mode_tracker.dart';
import 'package:plezy/media/media_browser_dialect.dart';
import 'package:plezy/profiles/profile.dart';
import 'package:plezy/screens/settings/add_connection_screen.dart';
import 'package:plezy/screens/settings/add_jellyfin_screen.dart';
import 'package:plezy/theme/mono_theme.dart';

/// The "Add connection" picker is the only route to a new server, so a backend
/// missing from this list is unreachable no matter how complete its client is.
void main() {
  Widget app(Widget home) => MaterialApp(
    theme: monoTheme(MonoPalette.dark),
    home: InputModeTracker(child: home),
  );

  Profile profile(String id) =>
      Profile.local(id: id, displayName: id, sortOrder: 0, createdAt: DateTime.fromMillisecondsSinceEpoch(0));

  /// The pushed sign-in screen starts a 2s LAN discovery sweep and a
  /// platform package-info read, neither of which settles under
  /// `pumpAndSettle`. Bounded frames are enough: the route's widget exists as
  /// soon as the push completes.
  Future<AddJellyfinScreen> tapCard(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return tester.widget<AddJellyfinScreen>(find.byType(AddJellyfinScreen));
  }

  testWidgets('the Emby card opens the sign-in screen bound to the Emby dialect', (tester) async {
    // Natchofin : Plex et Emby masqués.
    if (!embySignInEnabled) return;
    await tester.pumpWidget(app(const AddConnectionScreen()));
    await tester.pumpAndSettle();

    final screen = await tapCard(tester, 'Connect to Emby');
    expect(screen.dialect, MediaBrowserDialect.emby);
    expect(screen.targetProfile, isNull);
    expect(find.text('Add Emby server'), findsOneWidget);
  });

  testWidgets('the Jellyfin card still opens the Jellyfin dialect', (tester) async {
    await tester.pumpWidget(app(const AddConnectionScreen()));
    await tester.pumpAndSettle();

    final screen = await tapCard(tester, 'Connect to Jellyfin');
    expect(screen.dialect, MediaBrowserDialect.jellyfin);
    expect(find.text('Add Jellyfin server'), findsOneWidget);
  });

  testWidgets('a scoped Emby card names the profile it will bind to', (tester) async {
    // Natchofin : Plex et Emby masqués.
    if (!embySignInEnabled) return;
    final target = profile('Living Room');
    await tester.pumpWidget(app(AddConnectionScreen(targetProfile: target)));
    await tester.pumpAndSettle();

    expect(find.text('Sign in to your Emby server. Binds to Living Room.'), findsOneWidget);
    expect(find.text('Sign in to your Jellyfin server. Binds to Living Room.'), findsOneWidget);

    final screen = await tapCard(tester, 'Connect to Emby');
    expect(screen.dialect, MediaBrowserDialect.emby);
    expect(screen.targetProfile?.id, target.id);
  });
}
