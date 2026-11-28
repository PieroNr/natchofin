import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Faux HolyArrs : connexion Jellyfin, /auth/me et une route protégée.
class FakeHolyArrs {
  FakeHolyArrs({this.password = 'pw', this.signInStatus = 200});

  String password;
  int signInStatus;
  final List<http.Request> requests = [];
  int _sessions = 0;
  String? liveCookie;

  /// Statut renvoyé par `/api/v1/asks` tant que non nul ; sinon 200.
  int? protectedStatus;

  /// Cookie renvoyé dans `Set-Cookie` par la route protégée, pour simuler une rotation.
  String? rotateTo;

  MockClient client() => MockClient((request) async {
    requests.add(request);
    final path = request.url.path;
    if (request.method == 'POST' && path == '/api/v1/auth/media-server/jellyfin') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (signInStatus != 200) {
        return http.Response(jsonEncode({'error': 'refused'}), signInStatus);
      }
      if (body['password'] != password) return http.Response(jsonEncode({'error': 'wrong name or password'}), 401);
      _sessions++;
      liveCookie = 'tok$_sessions';
      return http.Response(
        jsonEncode({'name': body['name'], 'csrf': 'csrf$_sessions'}),
        200,
        headers: {'set-cookie': 'holyarrs_session=$liveCookie; Path=/; HttpOnly; Secure; SameSite=Lax'},
      );
    }
    final cookie = request.headers['cookie'];
    final authed = liveCookie != null && cookie == 'holyarrs_session=$liveCookie';
    if (path == '/api/v1/auth/me') {
      if (!authed) return http.Response('{"error":"sign in"}', 401);
      return http.Response(jsonEncode({'id': 7, 'name': 'Alice', 'csrf': 'csrf$_sessions'}), 200);
    }
    if (path == '/api/v1/asks') {
      if (!authed) return http.Response('{"error":"sign in"}', 401);
      final status = protectedStatus ?? 200;
      final headers = <String, String>{};
      final next = rotateTo;
      if (next != null) {
        liveCookie = next;
        headers['set-cookie'] = 'holyarrs_session=$next; Path=/; HttpOnly';
        rotateTo = null;
      }
      return http.Response('[]', status, headers: headers);
    }
    if (path == '/api/v1/auth/logout') return http.Response('{}', 200);
    return http.Response('not found', 404);
  });
}
