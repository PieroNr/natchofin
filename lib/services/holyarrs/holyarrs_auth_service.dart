import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import 'holyarrs_config.dart';
import 'holyarrs_exceptions.dart';
import 'holyarrs_http_client.dart';
import 'holyarrs_session.dart';

/// Ouvre et entretient la session HolyArrs avec les identifiants Jellyfin.
class HolyArrsAuthService {
  HolyArrsAuthService({http.Client Function()? clientFactory, this.browserSession = kIsWeb})
    : _clientFactory = clientFactory ?? http.Client.new;

  /// Dans un navigateur, un seul cookie HolyArrs sert à tous les profils, et
  /// le mot de passe n'est jamais gardé : la machine peut être celle d'un
  /// autre. Une session expirée redemande donc la connexion.
  final bool browserSession;

  /// Personne à qui appartient le cookie du navigateur, une fois vérifié.
  int? _browserUserId;

  final http.Client Function() _clientFactory;

  /// Reconnexions en cours, par session expirée : plusieurs requêtes qui
  /// reçoivent 401 ensemble partagent une seule reconnexion. HolyArrs compte
  /// chaque tentative avant de la vérifier, des reconnexions en parallèle
  /// déclencheraient ses limites (429).
  final Map<String, Future<HolyArrsSession>> _renewing = {};

  /// `POST /api/v1/auth/media-server/jellyfin`, puis `GET /api/v1/auth/me`.
  Future<HolyArrsSession> signIn({required String baseUrl, required String userName, required String password}) async {
    final base = normalizeHolyArrsBaseUrl(baseUrl);
    final client = HolyArrsHttpClient(baseUrl: base, client: _clientFactory(), browserSession: browserSession);
    try {
      final login = await client.send(
        'POST',
        '/api/v1/auth/media-server/jellyfin',
        jsonBody: {'name': userName, 'password': password},
      );
      if (login.statusCode != 200) throw HolyArrsRejected(login.statusCode, _errorOf(login));
      final cookie = browserSession ? HolyArrsHttpClient.browserCookie : client.cookie;
      if (cookie == null) throw const HolyArrsRejected(200, 'no session cookie');
      final loginBody = _json(login);
      client.csrf = _string(loginBody['csrf']);

      final me = await client.send('GET', '/api/v1/auth/me');
      if (me.statusCode != 200) throw HolyArrsRejected(me.statusCode, _errorOf(me));
      final who = _json(me);
      final id = who['id'];
      if (browserSession) _browserUserId = id is num ? id.toInt() : 0;
      return HolyArrsSession(
        baseUrl: base,
        userName: userName,
        password: browserSession ? '' : password,
        cookieName: client.cookieName,
        cookie: client.cookie ?? cookie,
        csrf: _string(who['csrf']) ?? client.csrf ?? '',
        userId: id is num ? id.toInt() : 0,
        displayName: _string(who['name']) ?? _string(loginBody['name']) ?? userName,
      );
    } finally {
      client.dispose();
    }
  }

  /// Requête au nom de [session]. Sur 401, une seule reconnexion silencieuse
  /// avec le mot de passe gardé (partagée entre requêtes simultanées), puis un
  /// seul nouvel essai. Toute session modifiée (reconnexion ou cookie
  /// renouvelé) est passée à [onSessionChanged].
  ///
  /// Seul un refus net (401 ou 403) à la reconnexion met fin à la session
  /// ([HolyArrsSessionExpired]). Une panne passagère (429, 5xx, réseau) est
  /// relancée telle quelle : la session et le mot de passe sont gardés.
  Future<http.Response> authorized(
    HolyArrsSession session,
    String method,
    String path, {
    Object? jsonBody,
    Map<String, String>? query,
    void Function(HolyArrsSession)? onSessionChanged,
  }) async {
    var current = browserSession ? await _claimBrowserSession(session) : session;
    var response = await _once(current, method, path, jsonBody, query, (s) => current = s);
    if (response.statusCode == 401) {
      current = await _renew(current);
      response = await _once(current, method, path, jsonBody, query, (s) => current = s);
      if (response.statusCode == 401) throw const HolyArrsSessionExpired('session refused after signing in again');
    }
    if (current != session) onSessionChanged?.call(current);
    return response;
  }

  /// Le cookie du navigateur peut être celui d'un autre profil : avant la
  /// première requête, HolyArrs dit à qui il est. Jamais de demande au nom de
  /// quelqu'un d'autre.
  Future<HolyArrsSession> _claimBrowserSession(HolyArrsSession session) async {
    if (_browserUserId == session.userId) return session;
    final me = await _once(session, 'GET', '/api/v1/auth/me', null, null, (_) {});
    if (me.statusCode == 401) throw const HolyArrsSessionExpired('browser session ended');
    if (me.statusCode != 200) throw HolyArrsRejected(me.statusCode, _errorOf(me));
    final who = _json(me);
    final id = who['id'];
    if (id is! num || id.toInt() != session.userId) {
      throw const HolyArrsSessionExpired('browser signed in as someone else');
    }
    _browserUserId = session.userId;
    return session.copyWith(csrf: _string(who['csrf']));
  }

  Future<HolyArrsSession> _renew(HolyArrsSession expired) {
    if (browserSession) {
      _browserUserId = null;
      throw const HolyArrsSessionExpired('browser session ended');
    }
    final key = '${expired.baseUrl}|${expired.userName}|${expired.cookie}';
    return _renewing[key] ??= () async {
      try {
        return await signIn(baseUrl: expired.baseUrl, userName: expired.userName, password: expired.password);
      } on HolyArrsRejected catch (e) {
        if (e.status == 401 || e.status == 403) throw HolyArrsSessionExpired(e.message);
        rethrow;
      } finally {
        _renewing.removeWhere((k, _) => k == key);
      }
    }();
  }

  Future<void> signOut(HolyArrsSession session) async {
    _browserUserId = null;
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
      cookieName: session.cookieName,
      cookie: session.cookie,
      csrf: session.csrf,
      browserSession: browserSession,
    );
    try {
      final response = await client.send(method, path, jsonBody: jsonBody, query: query);
      final kept = client.cookie;
      if (kept != null && (kept != session.cookie || client.cookieName != session.cookieName)) {
        onCookie(session.copyWith(cookieName: client.cookieName, cookie: kept));
      }
      return response;
    } finally {
      client.dispose();
    }
  }

  static String? _string(Object? v) => v is String ? v : null;

  static Map<String, dynamic> _json(http.Response r) {
    try {
      final decoded = jsonDecode(r.body);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } catch (_) {
      return const {};
    }
  }

  static String _errorOf(http.Response r) => _string(_json(r)['error']) ?? 'HTTP ${r.statusCode}';
}
