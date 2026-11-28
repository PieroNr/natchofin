/// Adresses par défaut, fournies à la compilation pour ne jamais écrire
/// d'adresse de serveur dans le dépôt :
/// `--dart-define=NATCHOFIN_HOLYARRS_URL=https://…` et
/// `--dart-define=NATCHOFIN_JELLYFIN_URL=https://…`.
library;

/// HolyArrs, sans `/api/v1`. Vide quand la version n'en connaît pas.
const String holyArrsDefaultBaseUrl = String.fromEnvironment('NATCHOFIN_HOLYARRS_URL');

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
