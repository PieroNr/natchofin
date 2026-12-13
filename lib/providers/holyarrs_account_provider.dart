import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../services/holyarrs/holyarrs_auth_service.dart';
import '../services/holyarrs/holyarrs_config.dart';
import '../services/holyarrs/holyarrs_exceptions.dart';
import '../services/holyarrs/holyarrs_http_client.dart';
import '../services/holyarrs/holyarrs_image_auth.dart';
import '../services/holyarrs/holyarrs_session.dart';
import '../services/holyarrs/holyarrs_session_store.dart';
import '../utils/app_logger.dart';

enum HolyArrsAccountStatus {
  /// Cette version ne connaît pas d'adresse HolyArrs.
  unconfigured,

  /// Aucune session.
  signedOut,

  /// Session ouverte.
  signedIn,

  /// La session a expiré et la reconnexion silencieuse a échoué.
  needsSignIn,
}

/// Compte HolyArrs de l'appareil, partagé par toute l'app.
class HolyArrsAccountProvider extends ChangeNotifier {
  HolyArrsAccountProvider({
    HolyArrsAuthService? auth,
    this._store = const HolyArrsSessionStore(),
    String baseUrl = holyArrsDefaultBaseUrl,
  }) : _auth = auth ?? HolyArrsAuthService(),
       _baseUrl = normalizeHolyArrsBaseUrl(baseUrl);

  final HolyArrsAuthService _auth;
  final HolyArrsSessionStore _store;
  final String _baseUrl;

  HolyArrsSession? _session;

  /// Profil actif : chaque profil garde sa propre session HolyArrs.
  String? _profileId;

  /// Change à chaque connexion ou déconnexion : une requête lancée avant
  /// n'a plus le droit de modifier la session.
  int _generation = 0;
  HolyArrsAccountStatus _status = HolyArrsAccountStatus.signedOut;
  String? _lastUserName;

  /// Langue déjà envoyée pour la session en cours.
  String? _languageSent;

  HolyArrsAccountStatus get status => _baseUrl.isEmpty ? HolyArrsAccountStatus.unconfigured : _status;
  String? get displayName => _session?.displayName;
  String? get lastUserName => _session?.userName ?? _lastUserName;
  String get baseUrl => _baseUrl;

  Future<void> load() async {
    if (_baseUrl.isEmpty) return;
    try {
      _adopt(await _store.load(_profileId));
    } catch (e, st) {
      appLogger.w('Session HolyArrs illisible', error: e, stackTrace: st);
    }
    notifyListeners();
    _sendLanguage();
  }

  /// Le profil actif change : sa session remplace celle du précédent. La
  /// session enregistrée avant l'existence des profils revient au premier
  /// profil qui s'ouvre.
  Future<void> onActiveProfileChanged(String? profileId) async {
    if (_baseUrl.isEmpty) return;
    final generation = ++_generation;
    _profileId = profileId;
    HolyArrsSession? saved;
    try {
      saved = await _store.load(profileId);
      if (saved == null && profileId != null) {
        final legacy = await _store.load();
        if (legacy != null) {
          await _store.save(legacy, profileId);
          await _store.clear();
          saved = legacy;
        }
      }
    } catch (e, st) {
      appLogger.w('Session HolyArrs illisible', error: e, stackTrace: st);
    }
    if (generation != _generation) return;
    _session = null;
    _lastUserName = null;
    _status = HolyArrsAccountStatus.signedOut;
    _adopt(saved);
    if (saved == null) _shareImageCookie(null);
    notifyListeners();
    _sendLanguage();
  }

  void _adopt(HolyArrsSession? saved) {
    _languageSent = null;
    if (saved == null || saved.baseUrl != _baseUrl) return;
    _session = saved;
    _shareImageCookie(saved);
    _status = HolyArrsAccountStatus.signedIn;
  }

  /// Ouvre la session avec les identifiants Jellyfin, pour le profil actif ou
  /// pour [profileId]. Rend `false` sans lever d'erreur quand l'adresse est
  /// absente ; lève une [HolyArrsException] quand le serveur refuse ou ne
  /// répond pas. Un échec pour une autre personne efface la session du
  /// profil : elle ne doit pas servir à demander au nom de quelqu'un d'autre.
  Future<bool> signIn(String userName, String password, {String? profileId}) async {
    if (_baseUrl.isEmpty) return false;
    final target = profileId ?? _profileId;
    final active = target == _profileId;
    if (active) _lastUserName = userName;
    final generation = active ? ++_generation : _generation;
    final HolyArrsSession session;
    try {
      session = await _auth.signIn(baseUrl: _baseUrl, userName: userName, password: password);
    } catch (_) {
      await _forgetOtherAccount(target, userName);
      rethrow;
    }
    if (!active) {
      await _store.save(session, target);
      // Le profil a pu devenir actif pendant l'attente : il trouvait alors
      // un stockage vide, la session doit le rejoindre en mémoire.
      if (target != _profileId) return true;
    } else if (generation != _generation) {
      return false;
    }
    _generation++;
    await _keep(session);
    _status = HolyArrsAccountStatus.signedIn;
    _languageSent = null;
    notifyListeners();
    _sendLanguage();
    return true;
  }

  Future<void> _forgetOtherAccount(String? profileId, String userName) async {
    final previous = profileId == _profileId ? _session : await _store.load(profileId);
    if (previous == null || previous.userName.toLowerCase() == userName.toLowerCase()) return;
    await _store.clear(profileId);
    if (profileId != _profileId) return;
    _generation++;
    _session = null;
    _shareImageCookie(null);
    _status = HolyArrsAccountStatus.signedOut;
    notifyListeners();
  }

  Future<void> signOut() async {
    final session = _session;
    _generation++;
    _session = null;
    _shareImageCookie(null);
    _status = HolyArrsAccountStatus.signedOut;
    notifyListeners();
    await _store.clear(_profileId);
    _signOutRemotely(session);
  }

  /// Le serveur peut tarder ou ne pas répondre : la déconnexion locale ne
  /// l'attend jamais.
  void _signOutRemotely(HolyArrsSession? session) {
    if (session == null) return;
    unawaited(
      _auth.signOut(session).catchError((Object e, StackTrace st) {
        appLogger.w('Déconnexion HolyArrs côté serveur impossible', error: e, stackTrace: st);
      }),
    );
  }

  /// Un profil supprimé emporte sa session.
  Future<void> forgetProfile(String profileId) async {
    if (profileId == _profileId) {
      await signOut();
    } else {
      await _store.clear(profileId);
    }
  }

  /// Déconnexion complète de l'app : plus aucune session, sur aucun profil.
  Future<void> signOutEverywhere() async {
    final session = _session;
    _generation++;
    _session = null;
    _shareImageCookie(null);
    _status = HolyArrsAccountStatus.signedOut;
    notifyListeners();
    await _store.clearAll();
    _signOutRemotely(session);
  }

  /// Requête authentifiée. Sur session définitivement expirée, oublie la
  /// session, passe à [HolyArrsAccountStatus.needsSignIn] et relance l'erreur.
  Future<http.Response> request(String method, String path, {Object? jsonBody, Map<String, String>? query}) async {
    final session = _session;
    if (session == null) throw const HolyArrsSessionExpired('no HolyArrs session');
    final generation = _generation;
    try {
      return await _auth.authorized(
        session,
        method,
        path,
        jsonBody: jsonBody,
        query: query,
        onSessionChanged: (renewed) {
          if (generation == _generation) unawaited(_keepQuietly(renewed));
        },
      );
    } on HolyArrsSessionExpired {
      if (generation != _generation) rethrow;
      _generation++;
      _lastUserName = session.userName;
      _session = null;
      _shareImageCookie(null);
      _status = HolyArrsAccountStatus.needsSignIn;
      await _store.clear(_profileId);
      notifyListeners();
      rethrow;
    }
  }

  /// HolyArrs garde la langue de chaque membre et compose ses rangées dans
  /// celle-ci : il reçoit celle de l'app une fois par session. Un échec ne
  /// gêne rien, l'envoi reprend à la session suivante.
  void _sendLanguage() {
    if (_session == null) return;
    final language = HolyArrsHttpClient.acceptLanguage();
    if (language.isEmpty || language == _languageSent) return;
    _languageSent = language;
    unawaited(
      request('PUT', '/api/v1/my/language', jsonBody: {'language': language}).then((response) {
        if (response.statusCode >= 400) appLogger.d('Langue HolyArrs refusée: ${response.statusCode}');
      }, onError: (Object e) => appLogger.d('Langue HolyArrs non envoyée', error: e)),
    );
  }

  Future<void> _keep(HolyArrsSession session) async {
    _session = session;
    _shareImageCookie(session);
    await _store.save(session, _profileId);
  }

  /// Les images `/api/v1/artwork/…` exigent la session : le chargeur
  /// d'images reçoit le cookie, pour l'hôte HolyArrs seulement.
  void _shareImageCookie(HolyArrsSession? session) {
    if (session == null) {
      HolyArrsImageAuth.clear();
    } else {
      HolyArrsImageAuth.update(baseUrl: session.baseUrl, cookieName: session.cookieName, cookie: session.cookie);
    }
  }

  /// Comme [_keep], pour un renouvellement en cours de requête : une erreur du
  /// coffre est journalisée sans faire échouer la requête.
  Future<void> _keepQuietly(HolyArrsSession session) async {
    try {
      await _keep(session);
    } catch (e, st) {
      appLogger.w('Session HolyArrs non enregistrée', error: e, stackTrace: st);
    }
  }
}
