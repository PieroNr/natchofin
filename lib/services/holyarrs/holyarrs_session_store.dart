import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'holyarrs_session.dart';

/// Garde la session HolyArrs dans le coffre natif (Keystore Android,
/// Trousseau Apple), jamais dans les préférences. Une session par profil ;
/// sans profil, la clé d'origine sert à la toute première connexion.
class HolyArrsSessionStore {
  const HolyArrsSessionStore({this._storage = _defaultStorage});

  /// Sur macOS, le Trousseau classique : le Trousseau « protection des
  /// données » exige une app signée avec un identifiant d'équipe, ce que la
  /// version Mac distribuée n'a pas (erreur -34018, session jamais gardée).
  static const FlutterSecureStorage _defaultStorage = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  static const String _key = 'natchofin.holyarrs.session';

  final FlutterSecureStorage _storage;

  static String _keyFor(String? profileId) => profileId == null ? _key : '$_key.$profileId';

  Future<HolyArrsSession?> load([String? profileId]) async {
    final raw = await _storage.read(key: _keyFor(profileId));
    if (raw == null || raw.isEmpty) return null;
    try {
      return HolyArrsSession.decode(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> save(HolyArrsSession session, [String? profileId]) =>
      _storage.write(key: _keyFor(profileId), value: session.encode());

  Future<void> clear([String? profileId]) => _storage.delete(key: _keyFor(profileId));

  /// Efface la session de chaque profil et celle d'avant les profils.
  Future<void> clearAll() async {
    final all = await _storage.readAll();
    for (final key in all.keys.toList()) {
      if (key == _key || key.startsWith('$_key.')) await _storage.delete(key: key);
    }
  }
}
