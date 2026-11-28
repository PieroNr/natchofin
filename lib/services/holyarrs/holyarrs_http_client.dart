import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'holyarrs_exceptions.dart';

/// Client HTTP minimal pour HolyArrs : cookie de session, jeton CSRF sur les
/// écritures, capture de tout nouveau cookie renvoyé par le serveur.
///
/// N'envoie jamais `X-Api-Key` : l'app ne fonctionne qu'en session utilisateur.
class HolyArrsHttpClient {
  HolyArrsHttpClient({required this.baseUrl, http.Client? client, this.cookie, this.csrf})
    : _http = client ?? http.Client();

  static const String sessionCookieName = 'holyarrs_session';
  static const Duration timeout = Duration(seconds: 15);

  final String baseUrl;
  final http.Client _http;
  String? cookie;
  String? csrf;

  Future<http.Response> send(String method, String path, {Object? jsonBody, Map<String, String>? query}) async {
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: query);
    final request = http.Request(method, uri)..headers['Accept'] = 'application/json';
    final current = cookie;
    if (current != null && current.isNotEmpty) request.headers['Cookie'] = '$sessionCookieName=$current';
    final token = csrf;
    if (method != 'GET' && method != 'HEAD' && token != null && token.isNotEmpty) {
      request.headers['X-CSRF-Token'] = token;
    }
    if (jsonBody != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(jsonBody);
    }
    final http.Response response;
    try {
      response = await http.Response.fromStream(await _http.send(request).timeout(timeout));
    } on TimeoutException {
      throw const HolyArrsUnreachable('HolyArrs ne répond pas');
    } on http.ClientException catch (e) {
      throw HolyArrsUnreachable(e.message);
    } catch (e) {
      // SocketException, HandshakeException… sans dépendre de dart:io (web).
      if (e is HolyArrsException) rethrow;
      throw HolyArrsUnreachable(e.toString());
    }
    _captureCookie(response);
    return response;
  }

  /// `package:http` fusionne les `Set-Cookie` en une chaîne séparée par des
  /// virgules ; la valeur du cookie n'en contient pas.
  void _captureCookie(http.Response response) {
    final raw = response.headers['set-cookie'];
    if (raw == null) return;
    for (final part in raw.split(RegExp(r',(?=\s*[A-Za-z0-9_\-]+=)'))) {
      final trimmed = part.trim();
      if (!trimmed.startsWith('$sessionCookieName=')) continue;
      final value = trimmed.substring(sessionCookieName.length + 1).split(';').first.trim();
      cookie = value.isEmpty ? null : value;
    }
  }

  void dispose() => _http.close();
}
