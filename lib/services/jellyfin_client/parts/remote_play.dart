part of '../../jellyfin_client.dart';

/// Lecture sur un autre appareil, par le serveur ([RemotePlayReceiver] de
/// l'autre côté).
mixin _JellyfinRemotePlayMethods on _JellyfinClientInternals {
  int _ticks(Duration value) => value.inMicroseconds * 10;

  /// Les appareils de ce compte qui acceptent une vidéo.
  Future<List<RemoteScreen>> remoteScreens() async {
    final response = await _http.get('/Sessions', queryParameters: {'ControllableByUserId': connection.userId});
    throwIfHttpError(response);
    return parseRemoteScreens(response.data, ownDeviceId: connection.deviceId);
  }

  Future<void> playOnScreen(String sessionId, String itemId, {Duration start = Duration.zero}) async {
    final response = await _http.post(
      '/Sessions/$sessionId/Playing',
      queryParameters: {'playCommand': 'PlayNow', 'itemIds': itemId, 'startPositionTicks': '${_ticks(start)}'},
    );
    throwIfHttpError(response);
  }

  /// [command] parmi `Pause`, `Unpause`, `PlayPause`, `Stop`, `Seek`.
  Future<void> controlScreen(String sessionId, String command, {Duration? position}) async {
    final response = await _http.post(
      '/Sessions/$sessionId/Playing/$command',
      queryParameters: {if (position != null) 'seekPositionTicks': '${_ticks(position)}'},
    );
    throwIfHttpError(response);
  }

  /// Ce que lit l'écran, ou null s'il ne lit rien ou a disparu.
  Future<RemoteScreenState?> screenState(String sessionId) async {
    final response = await _http.get('/Sessions', queryParameters: {'ControllableByUserId': connection.userId});
    throwIfHttpError(response);
    final sessions = response.data;
    if (sessions is! List) return null;
    return parseRemoteScreenState(sessions.firstWhere((s) => s is Map && s['Id'] == sessionId, orElse: () => null));
  }
}
