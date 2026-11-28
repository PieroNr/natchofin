import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../services/holyarrs/holyarrs_auth_service.dart';
import '../services/holyarrs/holyarrs_config.dart';
import '../services/holyarrs/holyarrs_exceptions.dart';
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

  /// Change à chaque connexion ou déconnexion : une requête lancée avant
  /// n'a plus le droit de modifier la session.
  int _generation = 0;
  HolyArrsAccountStatus _status = HolyArrsAccountStatus.signedOut;
  String? _lastUserName;

  HolyArrsAccountStatus get status => _baseUrl.isEmpty ? HolyArrsAccountStatus.unconfigured : _status;
  String? get displayName => _session?.displayName;
  String? get lastUserName => _session?.userName ?? _lastUserName;
  String get baseUrl => _baseUrl;

  Future<void> load() async {
    if (_baseUrl.isEmpty) return;
    try {
      final saved = await _store.load();
      if (saved != null && saved.baseUrl == _baseUrl) {
        _session = saved;
        _shareImageCookie(saved);
        _status = HolyArrsAccountStatus.signedIn;
      }
    } catch (e, st) {
      appLogger.w('Session HolyArrs illisible', error: e, stackTrace: st);
    }
    notifyListeners();
  }

  /// Ouvre la session avec les identifiants Jellyfin. Rend `false` sans
  /// lever d'erreur quand l'adresse est absente ; lève une
  /// [HolyArrsException] quand le serveur refuse ou ne répond pas.
  Future<bool> signIn(String userName, String password) async {
    if (_baseUrl.isEmpty) return false;
    _lastUserName = userName;
    final generation = ++_generation;
    final session = await _auth.signIn(baseUrl: _baseUrl, userName: userName, password: password);
    if (generation != _generation) return false;
    await _keep(session);
    _status = HolyArrsAccountStatus.signedIn;
    notifyListeners();
    return true;
  }

  Future<void> signOut() async {
    final session = _session;
    _generation++;
    _session = null;
    _shareImageCookie(null);
    _status = HolyArrsAccountStatus.signedOut;
    await _store.clear();
    notifyListeners();
    if (session != null) await _auth.signOut(session);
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
      await _store.clear();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> _keep(HolyArrsSession session) async {
    _session = session;
    _shareImageCookie(session);
    await _store.save(session);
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
