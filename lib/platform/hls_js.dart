import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// hls.js, servi avec l'application et chargé à la première lecture HLS.
@JS('Hls')
extension type HlsJs._(JSObject _) implements JSObject {
  external HlsJs(JSObject config);

  external static bool isSupported();

  external void loadSource(String url);
  external void attachMedia(web.HTMLMediaElement media);
  external void on(String event, JSFunction listener);
  external void startLoad();
  external void recoverMediaError();
  external void destroy();
}

Future<bool>? _loading;

/// Vrai quand hls.js est prêt et utilisable dans ce navigateur.
Future<bool> loadHlsJs() => _loading ??= _load();

Future<bool> _load() async {
  if (!globalContext.has('Hls')) {
    final done = Completer<bool>();
    final script = web.document.createElement('script') as web.HTMLScriptElement
      ..src = 'hls.light.min.js'
      ..async = true;
    script.onload = ((web.Event _) => done.complete(true)).toJS;
    script.onerror = ((JSAny? _) => done.complete(false)).toJS;
    web.document.head!.append(script);
    if (!await done.future) {
      // Une coupure passagère ne doit pas condamner les lectures suivantes.
      _loading = null;
      return false;
    }
  }
  return HlsJs.isSupported();
}
