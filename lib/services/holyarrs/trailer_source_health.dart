import '../settings_service.dart';

/// Les trois façons de lire une bande-annonce que HolyArrs propose.
enum TrailerSourceKind { relay, youTubeHls, youTubeFile }

TrailerSourceKind trailerSourceKind(Uri uri) {
  if (uri.path.contains('/trailer/stream/')) return TrailerSourceKind.relay;
  if (uri.path.contains('.m3u8') || uri.path.contains('/manifest/')) return TrailerSourceKind.youTubeHls;
  return TrailerSourceKind.youTubeFile;
}

/// Retient quel type d'adresse échoue, pour ne plus le faire attendre à chaque bande-annonce.
///
/// Chaque essai raté coûte plusieurs secondes d'écran noir. Un type qui a échoué
/// [failuresBeforeSkip] fois de suite est sauté, puis réessayé une fois [retryAfter]
/// plus tard, au cas où le serveur aurait été réparé. Si tous les types sont écartés,
/// on les essaie quand même : mieux vaut attendre que ne rien montrer.
class TrailerSourceHealth {
  TrailerSourceHealth({
    required Map<String, dynamic> Function() read,
    required void Function(Map<String, dynamic>) write,
    DateTime Function()? now,
  }) : _read = read,
       _write = write,
       _now = now ?? DateTime.now;

  static const failuresBeforeSkip = 2;
  static const retryAfter = Duration(hours: 24);

  final Map<String, dynamic> Function() _read;
  final void Function(Map<String, dynamic>) _write;
  final DateTime Function() _now;

  /// Enregistré dans les réglages ; sans réglages (tests), rien n'est retenu.
  static final TrailerSourceHealth shared = TrailerSourceHealth(
    read: () {
      try {
        return SettingsService.instance.read(SettingsService.trailerSourceHealth);
      } catch (_) {
        return const {};
      }
    },
    write: (value) {
      try {
        SettingsService.instance.write(SettingsService.trailerSourceHealth, value);
      } catch (_) {}
    },
  );

  bool _skipped(Map<String, dynamic> state, TrailerSourceKind kind) {
    final entry = state[kind.name];
    if (entry is! Map) return false;
    final failures = entry['f'] is int ? entry['f'] as int : 0;
    final last = entry['t'] is int ? entry['t'] as int : 0;
    if (failures < failuresBeforeSkip) return false;
    return _now().difference(DateTime.fromMillisecondsSinceEpoch(last)) < retryAfter;
  }

  /// [sources] sans les types qui échouent en ce moment, dans le même ordre.
  List<Uri> usable(List<Uri> sources) {
    final state = _read();
    final kept = sources.where((uri) => !_skipped(state, trailerSourceKind(uri))).toList();
    return kept.isEmpty ? sources : kept;
  }

  void recordSuccess(Uri uri) {
    final state = Map<String, dynamic>.of(_read())..remove(trailerSourceKind(uri).name);
    _write(state);
  }

  void recordFailure(Uri uri) {
    final state = Map<String, dynamic>.of(_read());
    final name = trailerSourceKind(uri).name;
    final entry = state[name];
    final failures = entry is Map && entry['f'] is int ? entry['f'] as int : 0;
    state[name] = {'f': failures + 1, 't': _now().millisecondsSinceEpoch};
    _write(state);
  }
}
