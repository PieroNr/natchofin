import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Un iPhone ne met en plein écran que la vidéo elle-même, avec ses propres
/// commandes ; partout ailleurs c'est la page entière, avec les nôtres.
web.HTMLVideoElement? browserVideo;

/// La page peut-elle passer en plein écran ; Safari sur iPhone ne connaît même
/// pas la propriété.
bool get pageFullscreenSupported => web.document.has('fullscreenEnabled') && web.document.fullscreenEnabled;

bool get browserFullscreenSupported => pageFullscreenSupported || (browserVideo?.has('webkitEnterFullscreen') ?? false);

bool browserIsFullscreen() => web.document.has('fullscreenElement') && web.document.fullscreenElement != null;

Future<void> browserSetFullscreen(bool value) async {
  if (value == browserIsFullscreen()) return;
  try {
    if (!value) {
      await web.document.exitFullscreen().toDart;
    } else if (pageFullscreenSupported) {
      await web.document.documentElement!.requestFullscreen().toDart;
    } else {
      browserVideo?.callMethod<JSAny?>('webkitEnterFullscreen'.toJS);
    }
  } catch (_) {
    // Refusé sans geste de l'utilisateur : on reste comme on est.
  }
}

void watchBrowserFullscreen(void Function(bool active) onChanged) {
  web.document.addEventListener('fullscreenchange', ((web.Event _) => onChanged(browserIsFullscreen())).toJS);
}
