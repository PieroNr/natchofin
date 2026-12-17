import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Un iPhone ne met en plein écran que la vidéo elle-même, avec ses propres
/// commandes ; partout ailleurs c'est la page entière, avec les nôtres.
web.HTMLVideoElement? get _video => web.document.querySelector('video.natchofin-video') as web.HTMLVideoElement?;

bool get browserFullscreenSupported =>
    web.document.fullscreenEnabled || (_video?.has('webkitEnterFullscreen') ?? false);

bool browserIsFullscreen() => web.document.fullscreenElement != null;

Future<void> browserSetFullscreen(bool value) async {
  if (value == browserIsFullscreen()) return;
  try {
    if (!value) {
      await web.document.exitFullscreen().toDart;
    } else if (web.document.fullscreenEnabled) {
      await web.document.documentElement!.requestFullscreen().toDart;
    } else {
      _video?.callMethod<JSAny?>('webkitEnterFullscreen'.toJS);
    }
  } catch (_) {
    // Refusé sans geste de l'utilisateur : on reste comme on est.
  }
}

void watchBrowserFullscreen(void Function(bool active) onChanged) {
  web.document.addEventListener('fullscreenchange', ((web.Event _) => onChanged(browserIsFullscreen())).toJS);
}
