import 'dart:convert';

import 'package:http/http.dart' as http;

import 'holyarrs_config.dart';
import 'holyarrs_exceptions.dart';
import 'holyarrs_http_client.dart';
import 'holyarrs_session.dart';

/// Ouvre et entretient la session HolyArrs avec les identifiants Jellyfin.
class HolyArrsAuthService {
  HolyArrsAuthService({http.Client Function()? clientFactory}) : _clientFactory = clientFactory ?? http.Client.new;

  final http.Client Function() _clientFactory;

  /// `POST /api/v1/auth/media-server/jellyfin`, puis `GET /api/v1/auth/me`.
  Future<HolyArrsSession> signIn({required String baseUrl, required String userName, required String password}) async {
    final base = normalizeHolyArrsBaseUrl(baseUrl);
    final client = HolyArrsHttpClient(baseUrl: base, client: _clientFactory());
    try {
      final login = await client.send(
        'POST',
        '/api/v1/auth/media-server/jellyfin',
        jsonBody: {'name': userName, 'password': password},
      );
      if (login.statusCode != 200) throw HolyArrsRejected(login.statusCode, _errorOf(login));
      final cookie = client.cookie;
      if (cookie == null) throw const HolyArrsRejected(200, 'HolyArrs n\'a pas ouvert de session');
      final loginBody = _json(login);
      client.csrf = loginBody['csrf'] as String?;

      final me = await client.send('GET', '/api/v1/auth/me');
      if (me.statusCode != 200) throw HolyArrsRejected(me.statusCode, _errorOf(me));
      final who = _json(me);
      return HolyArrsSession(
        baseUrl: base,
        userName: userName,
        password: password,
        cookie: client.cookie ?? cookie,
        csrf: (who['csrf'] as String?) ?? client.csrf ?? '',
        userId: (who['id'] as num?)?.toInt() ?? 0,
        displayName: (who['name'] as String?) ?? (loginBody['name'] as String?) ?? userName,
      );
    } finally {
      client.dispose();
    }
  }

  /// Requête au nom de [session]. Sur 401, une seule reconnexion silencieuse
  /// avec le mot de passe gardé, puis un seul nouvel essai. Toute session
  /// modifiée (reconnexion ou cookie renouvelé) est passée à [onSessionChanged].
  Future<http.Response> authorized(
    HolyArrsSession session,
    String method,
    String path, {
    Object? jsonBody,
    Map<String, String>? query,
    void Function(HolyArrsSession)? onSessionChanged,
  }) async {
    var current = session;
    var response = await _once(current, method, path, jsonBody, query, (s) => current = s);
    if (response.statusCode == 401) {
      final HolyArrsSession renewed;
      try {
        renewed = await signIn(baseUrl: session.baseUrl, userName: session.userName, password: session.password);
      } on HolyArrsRejected catch (e) {
        throw HolyArrsSessionExpired(e.message);
      }
      current = renewed;
      response = await _once(current, method, path, jsonBody, query, (s) => current = s);
      if (response.statusCode == 401) throw const HolyArrsSessionExpired('session refusée après reconnexion');
    }
    if (current != session) onSessionChanged?.call(current);
    return response;
  }

  Future<void> signOut(HolyArrsSession session) async {
    try {
      await _once(session, 'POST', '/api/v1/auth/logout', null, null, (_) {});
    } on HolyArrsException {
      // La session locale est oubliée de toute façon.
    }
  }

  Future<http.Response> _once(
    HolyArrsSession session,
    String method,
    String path,
    Object? jsonBody,
    Map<String, String>? query,
    void Function(HolyArrsSession) onCookie,
  ) async {
    final client = HolyArrsHttpClient(
      baseUrl: session.baseUrl,
      client: _clientFactory(),
      cookie: session.cookie,
      csrf: session.csrf,
    );
    try {
      final response = await client.send(method, path, jsonBody: jsonBody, query: query);
      final kept = client.cookie;
      if (kept != null && kept != session.cookie) onCookie(session.copyWith(cookie: kept));
      return response;
    } finally {
      client.dispose();
    }
  }

  static Map<String, dynamic> _json(http.Response r) {
    try {
      final decoded = jsonDecode(r.body);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } catch (_) {
      return const {};
    }
  }

  static String _errorOf(http.Response r) => (_json(r)['error'] as String?) ?? 'HTTP ${r.statusCode}';
}
