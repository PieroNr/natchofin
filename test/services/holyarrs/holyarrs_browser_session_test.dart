import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:natchofin/services/holyarrs/holyarrs_auth_service.dart';
import 'package:natchofin/services/holyarrs/holyarrs_exceptions.dart';
import 'package:natchofin/services/holyarrs/holyarrs_session.dart';

const _base = 'https://natchofin.test';

/// HolyArrs vu d'un navigateur : le cookie reste dans le navigateur, que
/// [who] représente ; l'app ne le lit ni ne l'envoie.
class _BrowserHolyArrs {
  int? who;
  bool accept = true;
  final requests = <http.Request>[];

  http.Client client() => MockClient((request) async {
    requests.add(request);
    switch (request.url.path) {
      case '/api/v1/auth/media-server/jellyfin':
        if (!accept) return http.Response('{"error":"no"}', 401);
        who = request.body.contains('alice') ? 7 : 8;
        return http.Response('{"csrf":"c$who","name":"N$who"}', 200);
      case '/api/v1/auth/me':
        if (who == null) return http.Response('{}', 401);
        return http.Response('{"id":$who,"csrf":"c$who","name":"N$who"}', 200);
      default:
        return http.Response('{}', who == null ? 401 : 200);
    }
  });
}

void main() {
  HolyArrsAuthService service(_BrowserHolyArrs server) =>
      HolyArrsAuthService(clientFactory: server.client, browserSession: true);

  Iterable<String> paths(_BrowserHolyArrs s) => s.requests.map((r) => r.url.path);

  test('signs in without seeing a cookie, and keeps no password', () async {
    final server = _BrowserHolyArrs();
    final session = await service(server).signIn(baseUrl: _base, userName: 'alice', password: 'pw');
    expect(session.userId, 7);
    expect(session.csrf, 'c7');
    expect(session.password, isEmpty);
    expect(server.requests.every((r) => !r.headers.containsKey('cookie')), isTrue);
  });

  test('an expired browser session asks to sign in again, without trying an empty password', () async {
    final server = _BrowserHolyArrs();
    final svc = service(server);
    final session = await svc.signIn(baseUrl: _base, userName: 'alice', password: 'pw');
    server.who = null;
    server.requests.clear();
    await expectLater(svc.authorized(session, 'GET', '/api/v1/asks'), throwsA(isA<HolyArrsSessionExpired>()));
    expect(paths(server), isNot(contains('/api/v1/auth/media-server/jellyfin')));
  });

  test('a saved session is refused when the browser is signed in as someone else', () async {
    final server = _BrowserHolyArrs()..who = 8;
    const saved = HolyArrsSession(
      baseUrl: _base,
      userName: 'alice',
      password: '',
      cookie: 'browser',
      csrf: 'old',
      userId: 7,
      displayName: 'Alice',
    );
    await expectLater(
      service(server).authorized(saved, 'POST', '/api/v1/asks', jsonBody: const {}),
      throwsA(isA<HolyArrsSessionExpired>()),
    );
    expect(paths(server), isNot(contains('/api/v1/asks')));
  });

  test('a saved session for the same person is checked once and takes the current token', () async {
    final server = _BrowserHolyArrs()..who = 7;
    const saved = HolyArrsSession(
      baseUrl: _base,
      userName: 'alice',
      password: '',
      cookie: 'browser',
      csrf: 'old',
      userId: 7,
      displayName: 'Alice',
    );
    final svc = service(server);
    HolyArrsSession? changed;
    await svc.authorized(saved, 'POST', '/api/v1/asks', jsonBody: const {}, onSessionChanged: (s) => changed = s);
    expect(changed!.csrf, 'c7');
    expect(server.requests.last.headers['X-CSRF-Token'], 'c7');
    await svc.authorized(changed!, 'GET', '/api/v1/asks');
    expect(paths(server).where((p) => p == '/api/v1/auth/me'), hasLength(1));
  });
}
