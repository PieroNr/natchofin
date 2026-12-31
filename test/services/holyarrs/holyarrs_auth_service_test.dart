import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:natchofin/services/holyarrs/holyarrs_auth_service.dart';
import 'package:natchofin/services/holyarrs/holyarrs_exceptions.dart';
import 'package:natchofin/services/holyarrs/holyarrs_http_client.dart';
import 'package:natchofin/services/holyarrs/holyarrs_session.dart';
import 'package:natchofin/services/holyarrs/holyarrs_session_store.dart';

import 'holyarrs_test_server.dart';

const _base = 'https://holyarrs.test:8443';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  HolyArrsAuthService service(FakeHolyArrs server) => HolyArrsAuthService(clientFactory: server.client);

  group('signIn', () {
    test('uses the Jellyfin name and password, then reads who I am', () async {
      final server = FakeHolyArrs();
      final session = await service(server).signIn(baseUrl: _base, userName: 'alice', password: 'pw');

      final login = server.requests.first;
      expect(login.method, 'POST');
      expect(login.url.toString(), '$_base/api/v1/auth/media-server/jellyfin');
      expect(jsonDecode(login.body), {'name': 'alice', 'password': 'pw'});
      expect(server.requests[1].url.path, '/api/v1/auth/me');
      expect(server.requests[1].headers['cookie'], 'holyarrs_session=tok1');

      expect(session.baseUrl, _base);
      expect(session.userName, 'alice');
      expect(session.password, 'pw');
      expect(session.cookie, 'tok1');
      expect(session.csrf, 'csrf1');
      expect(session.userId, 7);
      expect(session.displayName, 'Alice');
    });

    test('a wrong password is rejected with its status', () async {
      final server = FakeHolyArrs();
      await expectLater(
        service(server).signIn(baseUrl: _base, userName: 'alice', password: 'nope'),
        throwsA(isA<HolyArrsRejected>().having((e) => e.status, 'status', 401)),
      );
    });

    test('an account HolyArrs does not let in is rejected with 403', () async {
      final server = FakeHolyArrs(signInStatus: 403);
      await expectLater(
        service(server).signIn(baseUrl: _base, userName: 'alice', password: 'pw'),
        throwsA(isA<HolyArrsRejected>().having((e) => e.status, 'status', 403)),
      );
    });

    test('an unreachable server is reported as such', () async {
      final svc = HolyArrsAuthService(
        clientFactory: () => MockClient((_) async => throw const SocketException('down')),
      );
      await expectLater(
        svc.signIn(baseUrl: _base, userName: 'alice', password: 'pw'),
        throwsA(isA<HolyArrsUnreachable>()),
      );
    });
  });

  group('authorized', () {
    test('signs in again once on 401, replays, and reports the new session', () async {
      final server = FakeHolyArrs();
      final svc = service(server);
      final session = await svc.signIn(baseUrl: _base, userName: 'alice', password: 'pw');
      server.liveCookie = 'expired-on-server';

      HolyArrsSession? changed;
      final response = await svc.authorized(session, 'GET', '/api/v1/asks', onSessionChanged: (s) => changed = s);

      expect(response.statusCode, 200);
      expect(changed, isNotNull);
      expect(changed!.cookie, 'tok2');
      expect(changed!.csrf, 'csrf2');
    });

    test('a refused re-sign-in ends the session without looping', () async {
      final server = FakeHolyArrs();
      final svc = service(server);
      final session = await svc.signIn(baseUrl: _base, userName: 'alice', password: 'pw');
      server.liveCookie = 'expired-on-server';
      server.signInStatus = 403;
      final before = server.requests.length;

      await expectLater(svc.authorized(session, 'GET', '/api/v1/asks'), throwsA(isA<HolyArrsSessionExpired>()));
      // La requête, une seule reconnexion, rien de plus.
      expect(server.requests.length - before, 2);
    });

    test('a cookie the server rotates replaces the kept one', () async {
      final server = FakeHolyArrs();
      final svc = service(server);
      final session = await svc.signIn(baseUrl: _base, userName: 'alice', password: 'pw');
      server.rotateTo = 'rotated';

      HolyArrsSession? changed;
      await svc.authorized(session, 'GET', '/api/v1/asks', onSessionChanged: (s) => changed = s);

      expect(changed?.cookie, 'rotated');
    });
  });

  group('HolyArrsHttpClient', () {
    test('sends the CSRF token on writes only, and never an API key', () async {
      final seen = <http.Request>[];
      final client = HolyArrsHttpClient(
        baseUrl: _base,
        client: MockClient((r) async {
          seen.add(r);
          return http.Response('{}', 200);
        }),
        cookie: 'c',
        csrf: 'x',
      );
      await client.send('GET', '/api/v1/asks');
      await client.send('POST', '/api/v1/asks', jsonBody: {'tmdb_id': 1});

      expect(seen[0].headers.containsKey('x-csrf-token'), isFalse);
      expect(seen[1].headers['x-csrf-token'], 'x');
      for (final r in seen) {
        expect(r.headers['cookie'], 'holyarrs_session=c');
        expect(r.headers.keys.map((k) => k.toLowerCase()), isNot(contains('x-api-key')));
      }
    });
  });

  group('HolyArrsSessionStore', () {
    test('keeps and forgets one session', () async {
      const store = HolyArrsSessionStore();
      const session = HolyArrsSession(
        baseUrl: _base,
        userName: 'alice',
        password: 'pw',
        cookieName: 'holyarrs_session_8443',
        cookie: 'c',
        csrf: 'x',
        userId: 7,
        displayName: 'Alice',
      );
      await store.save(session);
      expect(await store.load(), session);
      await store.clear();
      expect(await store.load(), isNull);
    });
  });

  group('Natchofin review fixes', () {
    test('a port-named cookie is kept and sent back under its own name', () async {
      final server = FakeHolyArrs(port: '8443');
      final svc = service(server);
      final session = await svc.signIn(baseUrl: _base, userName: 'alice', password: 'pw');

      expect(session.cookieName, 'holyarrs_session_8443');
      expect(server.requests[1].headers['cookie'], 'holyarrs_session_8443=tok1');
      final r = await svc.authorized(session, 'GET', '/api/v1/asks');
      expect(r.statusCode, 200);
    });

    test('a rotation that also clears the plain name keeps the new cookie', () async {
      final server = FakeHolyArrs(port: '8443');
      final svc = service(server);
      final session = await svc.signIn(baseUrl: _base, userName: 'alice', password: 'pw');
      server.rotateTo = 'rotated';

      HolyArrsSession? changed;
      await svc.authorized(session, 'GET', '/api/v1/asks', onSessionChanged: (s) => changed = s);

      expect(changed?.cookieName, 'holyarrs_session_8443');
      expect(changed?.cookie, 'rotated');
    });

    for (final status in [429, 502, 500]) {
      test('a $status while signing in again is passing, not an ended session', () async {
        final server = FakeHolyArrs();
        final svc = service(server);
        final session = await svc.signIn(baseUrl: _base, userName: 'alice', password: 'pw');
        server.liveCookie = 'expired-on-server';
        server.resignInStatus = status;

        await expectLater(
          svc.authorized(session, 'GET', '/api/v1/asks'),
          throwsA(isA<HolyArrsRejected>().having((e) => e.status, 'status', status)),
        );
      });
    }

    test('requests that all hit 401 together sign in again only once', () async {
      final server = FakeHolyArrs();
      final svc = service(server);
      final session = await svc.signIn(baseUrl: _base, userName: 'alice', password: 'pw');
      server.liveCookie = 'expired-on-server';

      final responses = await Future.wait([for (var i = 0; i < 6; i++) svc.authorized(session, 'GET', '/api/v1/asks')]);

      expect(responses.map((r) => r.statusCode), everyElement(200));
      expect(server.signIns, 2);
    });
  });
}
