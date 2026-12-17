import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../../i18n/strings.g.dart';
import 'holyarrs_exceptions.dart';

/// Client HTTP minimal pour HolyArrs : cookie de session, jeton CSRF sur les
/// écritures, capture de tout nouveau cookie renvoyé par le serveur.
///
/// N'envoie jamais `X-Api-Key` : l'app ne fonctionne qu'en session utilisateur.
class HolyArrsHttpClient {
  HolyArrsHttpClient({
    required this.baseUrl,
    http.Client? client,
    this.cookieName = sessionCookieName,
    this.cookie,
    this.csrf,
    this.browserSession = kIsWeb,
  }) : _http = client ?? http.Client();

  /// Nom de base du cookie. HolyArrs ajoute `_<port>` quand l'adresse porte
  /// un port (`cookieNameFor` côté serveur).
  static const String sessionCookieName = 'holyarrs_session';

  /// Valeur gardée à la place du cookie dans un navigateur, qui le range et
  /// l'envoie lui-même sans le laisser lire.
  static const String browserCookie = 'browser';
  static const Duration timeout = Duration(seconds: 15);

  /// Langue des titres et résumés renvoyés par HolyArrs : celle de l'app.
  static String Function() acceptLanguage = () => LocaleSettings.currentLocale.languageCode;

  final String baseUrl;
  final http.Client _http;
  String cookieName;
  String? cookie;
  String? csrf;

  /// Le navigateur tient le cookie de session : l'app ne l'envoie ni ne le lit.
  final bool browserSession;

  Future<http.Response> send(String method, String path, {Object? jsonBody, Map<String, String>? query}) async {
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: query);
    final request = http.Request(method, uri)
      ..headers['Accept'] = 'application/json'
      ..headers['Accept-Language'] = acceptLanguage();
    final current = cookie;
    if (!browserSession && current != null && current.isNotEmpty) request.headers['Cookie'] = '$cookieName=$current';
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
      throw const HolyArrsUnreachable('timeout');
    } on http.ClientException catch (e) {
      throw HolyArrsUnreachable(e.message);
    } catch (e) {
      // SocketException, HandshakeException… sans dépendre de dart:io (web).
      if (e is HolyArrsException) rethrow;
      throw HolyArrsUnreachable(e.toString());
    }
    if (!browserSession) _captureCookie(response);
    return response;
  }

  /// `package:http` fusionne les `Set-Cookie` en une chaîne séparée par des
  /// virgules ; la valeur du cookie n'en contient pas.
  ///
  /// Garde le cookie de session sous le nom que le serveur lui donne. Lors
  /// d'une rotation, HolyArrs envoie le nouveau cookie et efface l'ancien nom :
  /// un effacement ne vaut que pour le nom actuellement gardé.
  void _captureCookie(http.Response response) {
    final raw = response.headers['set-cookie'];
    if (raw == null) return;
    for (final part in raw.split(RegExp(r',(?=\s*[A-Za-z0-9_\-]+=)'))) {
      final attributes = part.trim().split(';');
      final pair = attributes.first;
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final name = pair.substring(0, eq).trim();
      if (name != sessionCookieName && !name.startsWith('${sessionCookieName}_')) continue;
      final value = pair.substring(eq + 1).trim();
      final expired = attributes.skip(1).any((a) {
        final t = a.trim().toLowerCase();
        return t.startsWith('max-age=') && (int.tryParse(t.substring(8)) ?? 1) <= 0;
      });
      if (value.isEmpty || expired) {
        if (name == cookieName) cookie = null;
        continue;
      }
      cookieName = name;
      cookie = value;
    }
  }

  void dispose() => _http.close();
}
