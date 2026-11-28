import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/providers/holyarrs_account_provider.dart';
import 'package:plezy/services/holyarrs/holyarrs_auth_service.dart';
import 'package:plezy/services/holyarrs/holyarrs_image_auth.dart';
import 'package:plezy/services/holyarrs/holyarrs_session_store.dart';

import '../services/holyarrs/holyarrs_test_server.dart';

const _base = 'https://holyarrs.test:8443';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  HolyArrsAccountProvider provider(FakeHolyArrs server, {String baseUrl = _base}) => HolyArrsAccountProvider(
    auth: HolyArrsAuthService(clientFactory: server.client),
    baseUrl: baseUrl,
  );

  test('without an address it stays unconfigured and sends nothing', () async {
    final server = FakeHolyArrs();
    final account = provider(server, baseUrl: '');
    await account.load();

    expect(account.status, HolyArrsAccountStatus.unconfigured);
    expect(await account.signIn('alice', 'pw'), isFalse);
    expect(server.requests, isEmpty);
  });

  test('signing in keeps the session across restarts', () async {
    final server = FakeHolyArrs();
    final account = provider(server);
    await account.load();
    expect(account.status, HolyArrsAccountStatus.signedOut);

    expect(await account.signIn('alice', 'pw'), isTrue);
    expect(account.status, HolyArrsAccountStatus.signedIn);
    expect(account.displayName, 'Alice');

    final restarted = provider(server);
    await restarted.load();
    expect(restarted.status, HolyArrsAccountStatus.signedIn);
    expect(restarted.displayName, 'Alice');
  });

  test('a session HolyArrs no longer accepts asks to sign in again', () async {
    final server = FakeHolyArrs();
    final account = provider(server);
    await account.load();
    await account.signIn('alice', 'pw');
    server.liveCookie = 'gone';
    server.password = 'changed';

    await expectLater(account.request('GET', '/api/v1/asks'), throwsA(anything));
    expect(account.status, HolyArrsAccountStatus.needsSignIn);
    expect(account.lastUserName, 'alice');
    expect(await const HolyArrsSessionStore().load(), isNull);
  });

  test('signing out forgets the session', () async {
    final server = FakeHolyArrs();
    final account = provider(server);
    await account.load();
    await account.signIn('alice', 'pw');
    await account.signOut();

    expect(account.status, HolyArrsAccountStatus.signedOut);
    expect(await const HolyArrsSessionStore().load(), isNull);
  });

  test('a request that fails after a fresh sign-in does not erase the new session', () async {
    final server = FakeHolyArrs();
    final account = provider(server);
    await account.load();
    await account.signIn('alice', 'pw');
    server.liveCookie = 'gone';
    server.password = 'changed';

    // La requête lancée avec l'ancienne session échoue pendant que
    // l'utilisateur se reconnecte avec le nouveau mot de passe.
    final stale = expectLater(account.request('GET', '/api/v1/asks'), throwsA(anything));
    await account.signIn('alice', 'changed');
    await stale;

    expect(account.status, HolyArrsAccountStatus.signedIn);
    expect(await const HolyArrsSessionStore().load(), isNotNull);
  });

  test('a passing failure keeps the session and the password', () async {
    final server = FakeHolyArrs();
    final account = provider(server);
    await account.load();
    await account.signIn('alice', 'pw');
    server.liveCookie = 'gone';
    server.resignInStatus = 502;

    await expectLater(account.request('GET', '/api/v1/asks'), throwsA(anything));
    expect(account.status, HolyArrsAccountStatus.signedIn);
    expect((await const HolyArrsSessionStore().load())?.password, 'pw');
  });

  test('images follow the session', () async {
    final server = FakeHolyArrs(port: '8443');
    final account = provider(server);
    await account.load();
    await account.signIn('alice', 'pw');
    expect(HolyArrsImageAuth.headersFor('$_base/api/v1/artwork/a.jpg'), {'Cookie': 'holyarrs_session_8443=tok1'});

    await account.signOut();
    expect(HolyArrsImageAuth.headersFor('$_base/api/v1/artwork/a.jpg'), isEmpty);
  });
}
