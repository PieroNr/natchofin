/// Marque Natchofin et interrupteurs propres au fork.
///
/// Tout ce qui distingue Natchofin de Plezy passe par ce fichier, pour garder
/// des fusions simples avec le dépôt amont.
library;

/// Nom affiché partout dans l'application et envoyé aux serveurs.
const String appDisplayName = 'Natchofin';

/// Schéma des liens profonds (`natchofin://`).
const String appUrlScheme = 'natchofin';

/// Dépôt GitHub de Natchofin.
const String appRepository = 'PieroNr/Natchofin';

/// Services hébergés par le projet Plezy (ice.plezy.app, bugs.plezy.app,
/// Discord, inscriptions des trackers). Toujours faux pour Natchofin.
const bool plezyHostedServicesEnabled = false;

/// Connexion Plex sur l'écran d'accueil. Natchofin vise Jellyfin.
const bool plexSignInEnabled = false;
