import 'package:flutter/foundation.dart';

import '../../utils/app_logger.dart';
import '../jellyfin_client.dart';
import 'remote_play.dart';

/// Les écrans où le lecteur ouvert peut envoyer sa vidéo, et l'envoi lui-même.
class RemoteScreens extends ChangeNotifier {
  RemoteScreens._();

  static final RemoteScreens instance = RemoteScreens._();

  List<RemoteScreen> _screens = const [];
  List<RemoteScreen> get screens => _screens;

  Object? _owner;
  Future<void> Function(RemoteScreen screen)? _sendTo;

  /// Le lecteur [owner] cherche les écrans de [client] et saura y envoyer sa
  /// vidéo par [sendTo].
  Future<void> attach(Object owner, JellyfinClient client, Future<void> Function(RemoteScreen screen) sendTo) async {
    _owner = owner;
    _sendTo = sendTo;
    try {
      final screens = await client.remoteScreens();
      if (!identical(_owner, owner)) return;
      _screens = screens;
      notifyListeners();
    } catch (error) {
      appLogger.d('Remote screens unavailable', error: error);
    }
  }

  void detach(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _sendTo = null;
    if (_screens.isEmpty) return;
    _screens = const [];
    notifyListeners();
  }

  Future<void> sendTo(RemoteScreen screen) => _sendTo?.call(screen) ?? Future.value();
}
