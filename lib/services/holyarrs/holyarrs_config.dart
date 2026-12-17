/// Adresses par défaut, fournies à la compilation pour ne jamais écrire
/// d'adresse de serveur dans le dépôt :
/// `--dart-define=NATCHOFIN_HOLYARRS_URL=https://…` et
/// `--dart-define=NATCHOFIN_JELLYFIN_URL=https://…`.
library;

import 'package:flutter/foundation.dart' show kIsWeb;

/// HolyArrs, sans `/api/v1`. Vide quand la version n'en connaît pas.
const String holyArrsDefaultBaseUrl = String.fromEnvironment('NATCHOFIN_HOLYARRS_URL');

/// Adresse HolyArrs de cet appareil. HolyArrs refuse les appels venus d'un
/// autre site : dans un navigateur, le serveur web de l'app relaie donc
/// `/api/v1` vers lui, et l'adresse est celle de la page.
String resolveHolyArrsBaseUrl() => kIsWeb ? Uri.base.origin : holyArrsDefaultBaseUrl;

/// Jellyfin, prérempli à l'ajout du serveur. Vide si non fourni.
const String jellyfinDefaultBaseUrl = String.fromEnvironment('NATCHOFIN_JELLYFIN_URL');

/// Retire les espaces et les barres obliques finales.
String normalizeHolyArrsBaseUrl(String url) {
  var out = url.trim();
  while (out.endsWith('/')) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

/// Serveur Jellyfin imposé : quand il est défini, la connexion se fait par
/// un écran classique identifiant et mot de passe, sans adresse visible ni
/// possibilité d'en changer. Modifiable seulement par les tests.
String lockedJellyfinUrl = jellyfinDefaultBaseUrl;

/// Vrai quand la version impose son serveur Jellyfin.
bool get jellyfinServerLocked => lockedJellyfinUrl.trim().isNotEmpty;
