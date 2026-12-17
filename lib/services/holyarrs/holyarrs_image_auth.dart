import 'package:flutter/foundation.dart' show kIsWeb;

/// Cookie de session pour les images servies par HolyArrs
/// (`/api/v1/artwork/…`), que le chargeur d'images doit présenter.
///
/// Le cookie n'est rendu que pour l'hôte et le port exacts de HolyArrs :
/// jamais pour TMDB ni aucun autre serveur.
class HolyArrsImageAuth {
  HolyArrsImageAuth._();

  static Uri? _base;
  static String? _cookieHeader;

  static void update({required String baseUrl, required String cookieName, required String cookie}) {
    _base = Uri.tryParse(baseUrl);
    _cookieHeader = '$cookieName=$cookie';
  }

  static void clear() {
    _base = null;
    _cookieHeader = null;
  }

  static Map<String, String> headersFor(String url) {
    final base = _base;
    final cookie = _cookieHeader;
    // Un navigateur joint lui-même le cookie et interdit de l'écrire.
    if (kIsWeb || base == null || cookie == null) return const {};
    final target = Uri.tryParse(url);
    if (target == null) return const {};
    final sameOrigin =
        target.scheme == base.scheme &&
        target.host.toLowerCase() == base.host.toLowerCase() &&
        target.port == base.port;
    return sameOrigin ? {'Cookie': cookie} : const {};
  }
}
