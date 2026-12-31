import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/focus/input_mode_tracker.dart';
import 'package:natchofin/media/media_browser_dialect.dart';
import 'package:natchofin/screens/settings/add_connection_screen.dart';
import 'package:natchofin/screens/settings/add_jellyfin_screen.dart';
import 'package:natchofin/theme/mono_theme.dart';

/// The "Add connection" picker is the only route to a new server, so a backend
/// missing from this list is unreachable no matter how complete its client is.
void main() {
  Widget app(Widget home) => MaterialApp(
    theme: monoTheme(MonoPalette.dark),
    home: InputModeTracker(child: home),
  );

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

  testWidgets('the Jellyfin card still opens the Jellyfin dialect', (tester) async {
    await tester.pumpWidget(app(const AddConnectionScreen()));
    await tester.pumpAndSettle();

    final screen = await tapCard(tester, 'Connect to Jellyfin');
    expect(screen.dialect, MediaBrowserDialect.jellyfin);
    expect(find.text('Add Jellyfin server'), findsOneWidget);
  });
}
