import 'dart:convert';
import 'package:http/http.dart' as http;
import 'dart:async';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/providers/holyarrs_account_provider.dart';
import 'package:plezy/services/holyarrs/holyarrs_auth_service.dart';
import 'package:plezy/services/holyarrs/holyarrs_http_client.dart';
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

  test('the app language reaches HolyArrs once per session, so its rows follow it', () async {
    final previous = HolyArrsHttpClient.acceptLanguage;
    HolyArrsHttpClient.acceptLanguage = () => 'fr';
    addTearDown(() => HolyArrsHttpClient.acceptLanguage = previous);
    final server = FakeHolyArrs();
    final account = provider(server);
    await account.load();
    await account.signIn('alice', 'pw');
    await pumpEventQueue();
    await account.request('GET', '/api/v1/asks');
    await pumpEventQueue();

    final sent = server.requests.where((r) => r.url.path == '/api/v1/my/language').toList();
    expect(sent, hasLength(1));
    expect(sent.single.method, 'PUT');
    expect(jsonDecode(sent.single.body), {'language': 'fr'});

    // Au redémarrage, la session gardée renvoie la langue une fois.
    final restarted = provider(server);
    await restarted.load();
    await pumpEventQueue();
    expect(server.requests.where((r) => r.url.path == '/api/v1/my/language'), hasLength(2));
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

  group('per profile', () {
    test('each profile keeps its own session', () async {
      final server = FakeHolyArrs();
      final account = provider(server);
      await account.load();
      await account.onActiveProfileChanged('p1');
      await account.signIn('alice', 'pw');
      expect(account.status, HolyArrsAccountStatus.signedIn);

      await account.onActiveProfileChanged('p2');
      expect(account.status, HolyArrsAccountStatus.signedOut);

      await account.onActiveProfileChanged('p1');
      expect(account.status, HolyArrsAccountStatus.signedIn);
      expect(account.lastUserName, 'alice');
    });

    test('the session saved before profiles existed goes to the first profile that opens', () async {
      final server = FakeHolyArrs();
      final account = provider(server);
      await account.load();
      await account.signIn('alice', 'pw');

      await account.onActiveProfileChanged('p1');
      expect(account.status, HolyArrsAccountStatus.signedIn);
      expect(await const HolyArrsSessionStore().load(), isNull);
      expect(await const HolyArrsSessionStore().load('p1'), isNotNull);

      await account.onActiveProfileChanged('p2');
      expect(account.status, HolyArrsAccountStatus.signedOut);
    });

    test('signing in for another profile stores the session there without touching the active one', () async {
      final server = FakeHolyArrs();
      final account = provider(server);
      await account.load();
      await account.onActiveProfileChanged('p1');

      await account.signIn('bob', 'pw', profileId: 'p2');
      expect(account.status, HolyArrsAccountStatus.signedOut);
      expect((await const HolyArrsSessionStore().load('p2'))?.userName, 'bob');
    });

    test('a failed sign-in by someone else forgets the previous account', () async {
      final server = FakeHolyArrs();
      final account = provider(server);
      await account.load();
      await account.onActiveProfileChanged('p1');
      await account.signIn('alice', 'pw');

      await expectLater(account.signIn('bob', 'wrong'), throwsA(anything));
      expect(account.status, HolyArrsAccountStatus.signedOut);
      expect(await const HolyArrsSessionStore().load('p1'), isNull);
    });

    test('a failed sign-in by the same person keeps the session', () async {
      final server = FakeHolyArrs();
      final account = provider(server);
      await account.load();
      await account.onActiveProfileChanged('p1');
      await account.signIn('alice', 'pw');

      await expectLater(account.signIn('alice', 'wrong'), throwsA(anything));
      expect(account.status, HolyArrsAccountStatus.signedIn);
    });

    test('a deleted profile takes its session with it', () async {
      final server = FakeHolyArrs();
      final account = provider(server);
      await account.load();
      await account.signIn('bob', 'pw', profileId: 'p2');

      await account.forgetProfile('p2');
      expect(await const HolyArrsSessionStore().load('p2'), isNull);
    });

    test('signing out everywhere clears every profile', () async {
      final server = FakeHolyArrs();
      final account = provider(server);
      await account.load();
      await account.onActiveProfileChanged('p1');
      await account.signIn('alice', 'pw');
      await account.signIn('bob', 'pw', profileId: 'p2');

      await account.signOutEverywhere();
      expect(account.status, HolyArrsAccountStatus.signedOut);
      expect(await const HolyArrsSessionStore().load('p1'), isNull);
      expect(await const HolyArrsSessionStore().load('p2'), isNull);
    });
  });

  group('timing', () {
    HolyArrsAccountProvider gated(FakeHolyArrs server, Completer<void> gate) => HolyArrsAccountProvider(
      auth: HolyArrsAuthService(clientFactory: () => _GatedClient(server.client(), gate)),
      baseUrl: _base,
    );

    test('a profile that becomes active during its sign-in gets the session', () async {
      final gate = Completer<void>();
      final account = gated(FakeHolyArrs(), gate);
      await account.load();

      final signIn = account.signIn('alice', 'pw', profileId: 'x');
      await account.onActiveProfileChanged('x');
      expect(account.status, HolyArrsAccountStatus.signedOut);

      gate.complete();
      await signIn;
      expect(account.status, HolyArrsAccountStatus.signedIn);
    });

    test('signing out everywhere does not wait for the server', () async {
      final server = FakeHolyArrs();
      await provider(server).signIn('alice', 'pw', profileId: 'p1');
      final stuck = Completer<void>();
      final account = gated(server, stuck);
      await account.onActiveProfileChanged('p1');
      expect(account.status, HolyArrsAccountStatus.signedIn);

      await account.signOutEverywhere().timeout(const Duration(seconds: 1));
      expect(account.status, HolyArrsAccountStatus.signedOut);
      expect(await const HolyArrsSessionStore().load('p1'), isNull);
    });
  });
}

class _GatedClient extends http.BaseClient {
  _GatedClient(this._inner, this._gate);
  final http.Client _inner;
  final Completer<void> _gate;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    await _gate.future;
    return _inner.send(request);
  }
}
