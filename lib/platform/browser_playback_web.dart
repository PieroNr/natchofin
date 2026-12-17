import 'package:web/web.dart' as web;

import 'browser_playback.dart';

BrowserPlayback? detectBrowserPlayback() {
  final video = web.document.createElement('video') as web.HTMLVideoElement;
  bool plays(String type) => video.canPlayType(type) == 'probably';
  return BrowserPlayback(
    hevc: plays('video/mp4; codecs="hvc1.1.6.L120.90"') && plays('video/mp4; codecs="hvc1.2.4.L153.B0"'),
    av1: plays('video/mp4; codecs="av01.0.08M.08"'),
    vp9: plays('video/mp4; codecs="vp09.00.10.08"'),
    dolbyAudio: plays('audio/mp4; codecs="ac-3"') && plays('audio/mp4; codecs="ec-3"'),
    opus: plays('audio/mp4; codecs="opus"'),
    flac: plays('audio/mp4; codecs="flac"'),
    webm: plays('video/webm; codecs="vp9, opus"'),
  );
}
