/// Marque Natchofin et interrupteurs propres au fork.
///
/// Tout ce qui distingue Natchofin de Plezy passe par ce fichier, pour garder
/// des fusions simples avec le dépôt amont.
library;

import 'package:flutter/foundation.dart' show kIsWeb;

import 'utils/platform_detector.dart';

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

/// Quick Connect de Jellyfin. Natchofin : identifiant et mot de passe
/// uniquement, la même saisie ouvrant aussi la session HolyArrs.
const bool mediaBrowserQuickConnectEnabled = false;

/// Connexion à un serveur Emby.
const bool embySignInEnabled = false;

/// Connexion à Seerr (remplacé par HolyArrs).
const bool seerrEnabled = false;

/// Téléchargements hors ligne sur télé : rien à garder pour un écran de salon.
const bool downloadsOnTvEnabled = false;

/// Les téléchargements sont-ils proposés sur cet appareil : jamais sur Apple TV
/// ni dans un navigateur (pas de stockage accessible), et sur les autres télés selon
/// [downloadsOnTvEnabled].
bool downloadsAvailableHere() =>
    !kIsWeb && !PlatformDetector.isAppleTV() && (downloadsOnTvEnabled || !PlatformDetector.isTV());

/// Sur télé, une bibliothèque se limite à ce qui sert depuis le canapé : ni
/// collections, ni listes de lecture, ni gestion des bibliothèques, ni lecture
/// aléatoire. Ailleurs, tout reste.
const bool fullLibraryToolsOnTvEnabled = false;
bool fullLibraryToolsHere() => fullLibraryToolsOnTvEnabled || !PlatformDetector.isTV();

/// « Regarder ensemble » et la télécommande compagnon de Plezy, qui passent
/// par des services Plezy.
const bool watchTogetherEnabled = false;
const bool companionRemoteEnabled = false;
