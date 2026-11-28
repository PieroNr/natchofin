import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/models/catalog/catalog_item.dart';
import 'package:plezy/providers/catalog_sources_provider.dart';
import 'package:plezy/providers/holyarrs_account_provider.dart';
import 'package:plezy/services/holyarrs/holyarrs_auth_service.dart';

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
}
