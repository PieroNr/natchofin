import 'package:flutter/foundation.dart';

import '../../media/ids.dart';

/// Lecture lancée d'un appareil sur un autre, par Jellyfin : le téléphone
/// demande au serveur de faire lire un titre à la télé, qui reçoit l'ordre sur
/// sa connexion permanente avec le serveur et le rapporte en retour.

Duration? _ticks(Object? value) => value is num ? Duration(microseconds: value.toInt() ~/ 10) : null;

/// « Lire ces titres » ; [start] est la position voulue dans le premier.
@immutable
final class RemotePlayRequest {
  const RemotePlayRequest(this.itemIds, {this.start});

  final List<String> itemIds;
  final Duration? start;
}

enum RemotePlaystateCommand { pause, unpause, playPause, stop, seek, nextTrack, previousTrack }

@immutable
final class RemotePlaystate {
  const RemotePlaystate(this.command, {this.position});

  final RemotePlaystateCommand command;

  /// Pour [RemotePlaystateCommand.seek] seulement.
  final Duration? position;

  @override
  bool operator ==(Object other) => other is RemotePlaystate && other.command == command && other.position == position;

  @override
  int get hashCode => Object.hash(command, position);

  @override
  String toString() => 'RemotePlaystate($command, $position)';
}

/// Un ordre de lecture reçu sur la connexion du serveur, ou null pour tout
/// autre message et pour ce que l'application ne sait pas faire.
Object? parseRemoteFrame(Object? type, Object? data) {
  if (data is! Map) return null;
  switch (type) {
    case 'Play':
      if (data['PlayCommand'] != 'PlayNow') return null;
      final ids = data['ItemIds'];
      final itemIds = [
        if (ids is List)
          for (final id in ids)
            if (id is String && id.isNotEmpty) id,
      ];
      if (itemIds.isEmpty) return null;
      return RemotePlayRequest(itemIds, start: _ticks(data['StartPositionTicks']));
    case 'Playstate':
      final command = switch (data['Command']) {
        'Pause' => RemotePlaystateCommand.pause,
        'Unpause' => RemotePlaystateCommand.unpause,
        'PlayPause' => RemotePlaystateCommand.playPause,
        'Stop' => RemotePlaystateCommand.stop,
        'Seek' => RemotePlaystateCommand.seek,
        'NextTrack' => RemotePlaystateCommand.nextTrack,
        'PreviousTrack' => RemotePlaystateCommand.previousTrack,
        _ => null,
      };
      if (command == null) return null;
      final position = _ticks(data['SeekPositionTicks']);
      if (command == RemotePlaystateCommand.seek && position == null) return null;
      return RemotePlaystate(command, position: command == RemotePlaystateCommand.seek ? position : null);
  }
  return null;
}

/// Reçoit les ordres sur la télé. L'écran principal lance les titres, le
/// lecteur ouvert exécute le reste.
class RemotePlayReceiver {
  RemotePlayReceiver._();

  static final RemotePlayReceiver instance = RemotePlayReceiver._();

  void Function(ServerId serverId, RemotePlayRequest request)? onPlay;

  /// Le lecteur qui exécute [onPlaystate] ; seul lui peut le retirer.
  Object? playerOwner;
  void Function(RemotePlaystate command)? onPlaystate;

  void handle(ServerId serverId, Object command) {
    switch (command) {
      case RemotePlayRequest():
        onPlay?.call(serverId, command);
      case RemotePlaystate():
        onPlaystate?.call(command);
    }
  }
}

/// Un appareil où lancer la lecture.
typedef RemoteScreen = ({String id, String name, String client});

/// Ce qu'un écran est en train de lire.
typedef RemoteScreenState = ({String itemId, String title, Duration position, Duration duration, bool paused});

/// Les sessions du serveur qui peuvent recevoir une vidéo, sans l'appareil qui
/// demande.
List<RemoteScreen> parseRemoteScreens(Object? sessions, {required String ownDeviceId}) => [
  if (sessions is List)
    for (final session in sessions)
      if (session is Map &&
          session['SupportsRemoteControl'] == true &&
          session['DeviceId'] != ownDeviceId &&
          (session['PlayableMediaTypes'] is List && (session['PlayableMediaTypes'] as List).contains('Video')) &&
          session['Id'] is String)
        (
          id: session['Id'] as String,
          name: (session['DeviceName'] as String?) ?? (session['Client'] as String?) ?? '?',
          client: (session['Client'] as String?) ?? '',
        ),
];

RemoteScreenState? parseRemoteScreenState(Object? session) {
  if (session is! Map) return null;
  final item = session['NowPlayingItem'];
  if (item is! Map || item['Id'] is! String) return null;
  final state = session['PlayState'];
  return (
    itemId: item['Id'] as String,
    title: (item['Name'] as String?) ?? '',
    position: (state is Map ? _ticks(state['PositionTicks']) : null) ?? Duration.zero,
    duration: _ticks(item['RunTimeTicks']) ?? Duration.zero,
    paused: state is Map && state['IsPaused'] == true,
  );
}
