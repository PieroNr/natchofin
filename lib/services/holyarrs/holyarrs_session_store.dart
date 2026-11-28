import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'holyarrs_session.dart';

/// Garde la session HolyArrs dans le coffre natif (Keystore Android,
/// Trousseau Apple), jamais dans les préférences.
class HolyArrsSessionStore {
  const HolyArrsSessionStore({this._storage = const FlutterSecureStorage()});

  static const String _key = 'natchofin.holyarrs.session';

  final FlutterSecureStorage _storage;

  Future<HolyArrsSession?> load() async {
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return null;
    try {
      return HolyArrsSession.decode(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> save(HolyArrsSession session) => _storage.write(key: _key, value: session.encode());

  Future<void> clear() => _storage.delete(key: _key);
}
