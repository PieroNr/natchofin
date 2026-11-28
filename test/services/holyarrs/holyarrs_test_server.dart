import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Faux HolyArrs : connexion Jellyfin, /auth/me et une route protégée.
class FakeHolyArrs {
  FakeHolyArrs({this.password = 'pw', this.signInStatus = 200, this.port});

  /// Comme HolyArrs : le cookie s'appelle `holyarrs_session_<port>` quand
  /// l'adresse porte un port.
  final String? port;
  String get cookieName => port == null ? 'holyarrs_session' : 'holyarrs_session_$port';

  /// Statut renvoyé par les reconnexions après la première, si non nul.
  int? resignInStatus;
  int signIns = 0;

  String password;
  int signInStatus;
  final List<http.Request> requests = [];
  int _sessions = 0;
  String? liveCookie;

  /// Statut renvoyé par `/api/v1/asks` tant que non nul ; sinon 200.
  int? protectedStatus;

  /// Réponses complètes par « MÉTHODE chemin », pour choisir le code HTTP.
  final Map<String, http.Response Function(http.Request)> rawRoutes = {};

  /// Statut d'erreur renvoyé par toutes les routes de l'Explorateur, si non nul.
  int? failExplore;

  /// Route de l'Explorateur qui répond 500.
  String? failPath;

  /// Réponses JSON des routes de l'Explorateur, par chemin.
  final Map<String, Object Function(http.Request)> exploreRoutes = {};

  /// Cookie renvoyé dans `Set-Cookie` par la route protégée, pour simuler une rotation.
  String? rotateTo;

  MockClient client() => MockClient((request) async {
    requests.add(request);
    final path = request.url.path;
    if (request.method == 'POST' && path == '/api/v1/auth/media-server/jellyfin') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      signIns++;
      if (signInStatus != 200) {
        return http.Response(jsonEncode({'error': 'refused'}), signInStatus);
      }
      final again = resignInStatus;
      if (signIns > 1 && again != null) return http.Response(jsonEncode({'error': 'busy'}), again);
      if (body['password'] != password) return http.Response(jsonEncode({'error': 'wrong name or password'}), 401);
      _sessions++;
      liveCookie = 'tok$_sessions';
      return http.Response(
        jsonEncode({'name': body['name'], 'csrf': 'csrf$_sessions'}),
        200,
        headers: {'set-cookie': '$cookieName=$liveCookie; Path=/; HttpOnly; Secure; SameSite=Lax'},
      );
    }
    final cookie = request.headers['cookie'];
    final authed = liveCookie != null && cookie == '$cookieName=$liveCookie';
    final raw = rawRoutes['${request.method} $path'];
    if (raw != null) {
      if (!authed) return http.Response('{"error":"sign in"}', 401);
      return raw(request);
    }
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
        // Rotation réelle : le nouveau cookie, puis l'effacement de l'ancien nom.
        headers['set-cookie'] = port == null
            ? 'holyarrs_session=$next; Path=/; HttpOnly'
            : '$cookieName=$next; Path=/; HttpOnly, holyarrs_session=; Path=/; Max-Age=0; HttpOnly';
        rotateTo = null;
      }
      return http.Response('[]', status, headers: headers);
    }
    if (path == '/api/v1/auth/logout') return http.Response('{}', 200);
    final explore = exploreRoutes[path];
    if (explore != null) {
      if (!authed) return http.Response('{"error":"sign in"}', 401);
      final failing = failExplore;
      if (failing != null || path == failPath) return http.Response('{"error":"broken"}', failing ?? 500);
      return http.Response(jsonEncode(explore(request)), 200, headers: {'content-type': 'application/json'});
    }
    return http.Response('not found', 404);
  });
}
