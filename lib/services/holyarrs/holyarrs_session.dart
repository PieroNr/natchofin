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
    this.cookieName = 'holyarrs_session',
    required this.cookie,
    required this.csrf,
    required this.userId,
    required this.displayName,
  });

  final String baseUrl;
  final String userName;
  final String password;

  /// Nom du cookie de session : `holyarrs_session`, ou
  /// `holyarrs_session_<port>` quand l'adresse porte un port.
  final String cookieName;

  /// Valeur du cookie de session, sans le nom.
  final String cookie;

  /// Jeton à renvoyer dans `X-CSRF-Token` sur les requêtes d'écriture.
  final String csrf;
  final int userId;
  final String displayName;

  HolyArrsSession copyWith({String? cookieName, String? cookie, String? csrf, int? userId, String? displayName}) =>
      HolyArrsSession(
        baseUrl: baseUrl,
        userName: userName,
        password: password,
        cookieName: cookieName ?? this.cookieName,
        cookie: cookie ?? this.cookie,
        csrf: csrf ?? this.csrf,
        userId: userId ?? this.userId,
        displayName: displayName ?? this.displayName,
      );

  String encode() => jsonEncode({
    'baseUrl': baseUrl,
    'userName': userName,
    'password': password,
    'cookieName': cookieName,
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
      cookieName: (m['cookieName'] as String?) ?? 'holyarrs_session',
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
      other.cookieName == cookieName &&
      other.cookie == cookie &&
      other.csrf == csrf &&
      other.userId == userId &&
      other.displayName == displayName;

  @override
  int get hashCode => Object.hash(baseUrl, userName, password, cookieName, cookie, csrf, userId, displayName);
}
