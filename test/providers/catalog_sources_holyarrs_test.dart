import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/models/catalog/catalog_item.dart';
import 'package:natchofin/providers/catalog_sources_provider.dart';
import 'package:natchofin/providers/holyarrs_account_provider.dart';
import 'package:natchofin/services/holyarrs/holyarrs_auth_service.dart';

import '../services/holyarrs/holyarrs_test_server.dart';
import '../test_helpers/prefs.dart';

void main() {
  setUp(() {
    resetSharedPreferencesForTest();
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('HolyArrs is the Explore source while its account is signed in', () async {
    final server = FakeHolyArrs();
    final account = HolyArrsAccountProvider(
      auth: HolyArrsAuthService(clientFactory: server.client),
      baseUrl: 'https://holyarrs.invalid',
    );
    final sources = CatalogSourcesProvider();
    addTearDown(sources.dispose);
    sources.attachHolyArrs(account);

    expect(sources.hasAnySource, isFalse);

    await account.signIn('alice', 'pw');
    expect(sources.activeSource?.id, CatalogSourceId.holyarrs);

    await account.signOut();
    expect(sources.hasAnySource, isFalse);
  });

  test('an expired session keeps the Explorer and the Requests, waiting for a new sign-in', () async {
    final server = FakeHolyArrs();
    final account = HolyArrsAccountProvider(
      auth: HolyArrsAuthService(clientFactory: server.client),
      baseUrl: 'https://holyarrs.invalid',
    );
    final sources = CatalogSourcesProvider();
    addTearDown(sources.dispose);
    sources.attachHolyArrs(account);
    await account.signIn('alice', 'pw');
    var notified = 0;
    sources.addListener(() => notified++);

    server.liveCookie = 'gone';
    server.password = 'changed';
    await expectLater(account.request('GET', '/api/v1/asks'), throwsA(anything));

    expect(sources.holyArrsNeedsSignIn, isTrue);
    expect(sources.showsExplore, isTrue);
    expect(sources.showsAsks, isTrue);
    expect(sources.holyArrsAccount, same(account));
    expect(notified, greaterThan(0));

    await account.signIn('alice', 'changed');
    expect(sources.holyArrsNeedsSignIn, isFalse);
    expect(sources.hasHolyArrs, isTrue);
  });

  test('signed out on purpose, Explorer and Requests go away', () async {
    final server = FakeHolyArrs();
    final account = HolyArrsAccountProvider(
      auth: HolyArrsAuthService(clientFactory: server.client),
      baseUrl: 'https://holyarrs.invalid',
    );
    final sources = CatalogSourcesProvider();
    addTearDown(sources.dispose);
    sources.attachHolyArrs(account);
    await account.signIn('alice', 'pw');
    await account.signOut();

    expect(sources.showsExplore, isFalse);
    expect(sources.showsAsks, isFalse);
  });
}
