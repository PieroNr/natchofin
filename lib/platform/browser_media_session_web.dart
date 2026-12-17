import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:os_media_controls/os_media_controls.dart';
import 'package:web/web.dart' as web;

/// Titre, affiche et commandes sur l'écran verrouillé, les touches
/// multimédias du clavier et la bulle de lecture du navigateur.
abstract final class BrowserMediaSession {
  static final StreamController<MediaControlEvent> _events = StreamController.broadcast(onListen: _bind);
  static Stream<MediaControlEvent> get events => _events.stream;
  static bool _bound = false;

  static void _bind() {
    if (_bound) return;
    _bound = true;
    _on('play', (_) => const PlayEvent());
    _on('pause', (_) => const PauseEvent());
    _on('nexttrack', (_) => const NextTrackEvent());
    _on('previoustrack', (_) => const PreviousTrackEvent());
    _on(
      'seekto',
      (details) => SeekEvent(Duration(milliseconds: ((details['seekTime'] as JSNumber).toDartDouble * 1000).round())),
    );
  }

  static void _on(String action, MediaControlEvent Function(JSObject details) event) {
    try {
      web.window.navigator.mediaSession.setActionHandler(
        action,
        ((JSObject details) => _events.add(event(details))).toJS,
      );
    } catch (_) {
      // Commande inconnue de ce navigateur.
    }
  }

  static void describe({required String title, String? artist, String? album, String? artworkUrl}) {
    web.window.navigator.mediaSession.metadata = web.MediaMetadata(
      web.MediaMetadataInit(
        title: title,
        artist: artist ?? '',
        album: album ?? '',
        artwork: [if (artworkUrl != null) web.MediaImage(src: artworkUrl)].toJS,
      ),
    );
  }

  static void report({required bool playing}) =>
      web.window.navigator.mediaSession.playbackState = playing ? 'playing' : 'paused';

  static void clear() => web.window.navigator.mediaSession
    ..metadata = null
    ..playbackState = 'none';
}
