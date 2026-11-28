import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/branding.dart';

void main() {
  test('Natchofin branding', () {
    expect(appDisplayName, 'Natchofin');
    expect(appUrlScheme, 'natchofin');
    expect(appRepository, 'PieroNr/Natchofin');
    expect(plezyHostedServicesEnabled, isFalse);
    expect(plexSignInEnabled, isFalse);
    expect(mediaBrowserQuickConnectEnabled, isFalse);
    expect(embySignInEnabled, isFalse);
    expect(seerrEnabled, isFalse);
  });
}
