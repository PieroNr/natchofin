import 'dart:convert';

/// Session HolyArrs ouverte avec les identifiants Jellyfin.
///
/// Contient le mot de passe pour la reconnexion silencieuse : ne se garde que
/// dans le coffre sécurisé ([HolyArrsSessionStore]).
class HolyArrsSession {
  const HolyArrsSession({
    required this.baseUrl,
    required this.userName,
    required this.password,
    required this.cookie,
    required this.csrf,
    required this.userId,
    required this.displayName,
  });

  final String baseUrl;
  final String userName;
  final String password;

  /// Valeur du cookie `holyarrs_session`, sans le nom.
  final String cookie;

  /// Jeton à renvoyer dans `X-CSRF-Token` sur les requêtes d'écriture.
  final String csrf;
  final int userId;
  final String displayName;

  HolyArrsSession copyWith({String? cookie, String? csrf, int? userId, String? displayName}) => HolyArrsSession(
    baseUrl: baseUrl,
    userName: userName,
    password: password,
    cookie: cookie ?? this.cookie,
    csrf: csrf ?? this.csrf,
    userId: userId ?? this.userId,
    displayName: displayName ?? this.displayName,
  );

  String encode() => jsonEncode({
    'baseUrl': baseUrl,
    'userName': userName,
    'password': password,
    'cookie': cookie,
    'csrf': csrf,
    'userId': userId,
    'displayName': displayName,
  });

  static HolyArrsSession decode(String raw) {
    final m = jsonDecode(raw) as Map<String, dynamic>;
    return HolyArrsSession(
      baseUrl: m['baseUrl'] as String,
      userName: m['userName'] as String,
      password: m['password'] as String,
      cookie: m['cookie'] as String,
      csrf: m['csrf'] as String,
      userId: (m['userId'] as num).toInt(),
      displayName: m['displayName'] as String,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HolyArrsSession &&
      other.baseUrl == baseUrl &&
      other.userName == userName &&
      other.password == password &&
      other.cookie == cookie &&
      other.csrf == csrf &&
      other.userId == userId &&
      other.displayName == displayName;

  @override
  int get hashCode => Object.hash(baseUrl, userName, password, cookie, csrf, userId, displayName);
}
