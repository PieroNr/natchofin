import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../services/holyarrs/holyarrs_auth_service.dart';
import '../services/holyarrs/holyarrs_config.dart';
import '../services/holyarrs/holyarrs_exceptions.dart';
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
    HolyArrsSessionStore store = const HolyArrsSessionStore(),
    String baseUrl = holyArrsDefaultBaseUrl,
  }) : _auth = auth ?? HolyArrsAuthService(),
       _store = store,
       _baseUrl = normalizeHolyArrsBaseUrl(baseUrl);

  final HolyArrsAuthService _auth;
  final HolyArrsSessionStore _store;
  final String _baseUrl;

  HolyArrsSession? _session;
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
    final session = await _auth.signIn(baseUrl: _baseUrl, userName: userName, password: password);
    await _keep(session);
    _status = HolyArrsAccountStatus.signedIn;
    notifyListeners();
    return true;
  }

  Future<void> signOut() async {
    final session = _session;
    _session = null;
    _status = HolyArrsAccountStatus.signedOut;
    await _store.clear();
    notifyListeners();
    if (session != null) await _auth.signOut(session);
  }

  /// Requête authentifiée. Sur session définitivement expirée, oublie la
  /// session, passe à [HolyArrsAccountStatus.needsSignIn] et relance l'erreur.
  Future<http.Response> request(String method, String path, {Object? jsonBody, Map<String, String>? query}) async {
    final session = _session;
    if (session == null) throw const HolyArrsSessionExpired('aucune session HolyArrs');
    try {
      return await _auth.authorized(session, method, path, jsonBody: jsonBody, query: query, onSessionChanged: _keep);
    } on HolyArrsSessionExpired {
      _lastUserName = session.userName;
      _session = null;
      _status = HolyArrsAccountStatus.needsSignIn;
      await _store.clear();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> _keep(HolyArrsSession session) async {
    _session = session;
    await _store.save(session);
  }
}
