import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../mpv/models.dart';
import '../utils/app_logger.dart';
import 'browser_cast.dart';
import 'browser_playback.dart';

BrowserCast createBrowserCast() => WebCast();

/// Récepteur générique de Google, sans compte développeur.
const _defaultReceiver = 'CC1AD845';
const _senderUrl = 'https://www.gstatic.com/cv/js/sender/v1/cast_sender.js?loadCastFramework=1';

class WebCast extends BrowserCast {
  bool _prepared = false;
  bool _castReady = false;
  bool _deviceNearby = false;
  bool _connected = false;
  bool _airPlayReachable = false;
  bool _airPlaying = false;
  web.HTMLVideoElement? _airPlayVideo;
  JSObject? _remote;
  JSObject? _controller;
  void Function(CastStatus status)? _onStatus;

  /// Le média demandé a vraiment démarré : sans cela, l'état « inactif » du
  /// récepteur avant le chargement passerait pour une fin de lecture.
  bool _started = false;

  @override
  bool get available => (_castReady && _deviceNearby) || _airPlayReachable;
  @override
  bool get connected => _connected;
  @override
  bool get airPlaying => _airPlaying;

  @override
  String? get deviceName {
    final device = _session?.callMethod<JSObject?>('getCastDevice'.toJS);
    return (device?['friendlyName'] as JSString?)?.toDart;
  }

  static JSObject _path(String path) {
    var node = globalContext;
    for (final part in path.split('.')) {
      node = node[part] as JSObject;
    }
    return node;
  }

  static JSObject _make(String path, [List<JSAny?> args = const []]) =>
      (_path(path) as JSFunction).callAsConstructorVarArgs<JSObject>(args);

  JSObject get _context => _path('cast.framework.CastContext').callMethod<JSObject>('getInstance'.toJS);
  JSObject? get _session => _castReady ? _context.callMethod<JSObject?>('getCurrentSession'.toJS) : null;

  @override
  void prepare() {
    if (_prepared) return;
    _prepared = true;
    // Seuls Chrome et ses dérivés de bureau et Android savent diffuser ;
    // ailleurs le script de Google ne servirait à rien.
    if (!globalContext.has('chrome')) return;
    globalContext['__onGCastApiAvailable'] = ((JSBoolean ready) {
      if (ready.toDart) _start();
    }).toJS;
    web.document.head!.append(
      (web.document.createElement('script') as web.HTMLScriptElement)
        ..src = _senderUrl
        ..async = true,
    );
  }

  void _start() {
    try {
      _context.callMethod<JSAny?>(
        'setOptions'.toJS,
        {'receiverApplicationId': _defaultReceiver, 'autoJoinPolicy': 'origin_scoped'}.jsify(),
      );
      _remote = _make('cast.framework.RemotePlayer');
      _controller = _make('cast.framework.RemotePlayerController', [_remote]);
      _controller!.callMethod<JSAny?>('addEventListener'.toJS, 'anyChanged'.toJS, ((JSAny? _) => _changed()).toJS);
      _castReady = true;
      _context.callMethod<JSAny?>('addEventListener'.toJS, 'caststatechanged'.toJS, ((JSAny? _) => _devices()).toJS);
      _devices();
      _changed();
      notifyListeners();
    } catch (error, stackTrace) {
      appLogger.w('Cast unavailable', error: error, stackTrace: stackTrace);
    }
  }

  void _devices() {
    final state = _context.callMethod<JSString?>('getCastState'.toJS)?.toDart;
    final nearby = state != null && state != 'NO_DEVICES_AVAILABLE';
    if (nearby == _deviceNearby) return;
    _deviceNearby = nearby;
    notifyListeners();
  }

  void _changed() {
    final remote = _remote;
    if (remote == null) return;
    final connected = (remote['isConnected'] as JSBoolean?)?.toDart ?? false;
    if (connected != _connected) {
      _connected = connected;
      _started = false;
      if (!connected) _onStatus = null;
      BrowserPlayback.override = connected ? BrowserPlayback.chromecast : null;
      notifyListeners();
      return;
    }
    _report();
  }

  void _report() {
    final remote = _remote;
    final onStatus = _onStatus;
    if (!_connected || remote == null || onStatus == null) return;
    final state = (remote['playerState'] as JSString?)?.toDart;
    if (state == 'PLAYING' || state == 'PAUSED') _started = true;
    if (!_started) return;
    final media = _session?.callMethod<JSObject?>('getMediaSession'.toJS);
    final idle = state == null || state == 'IDLE';
    final reason = idle ? (media?['idleReason'] as JSString?)?.toDart : null;
    onStatus((
      position: (remote['currentTime'] as JSNumber?)?.toDartDouble ?? 0,
      duration: (remote['duration'] as JSNumber?)?.toDartDouble ?? 0,
      paused: state == 'PAUSED',
      buffering: state == 'BUFFERING',
      finished: reason == 'FINISHED',
      failed: reason == 'ERROR',
    ));
  }

  /// Suit l'élément vidéo de la page, seul capable d'AirPlay.
  void followAirPlay(web.HTMLVideoElement? video) {
    _airPlayVideo = video;
    if (video == null || !video.has('webkitShowPlaybackTargetPicker')) {
      if (_airPlayReachable || _airPlaying) {
        _airPlayReachable = false;
        _airPlaying = false;
        notifyListeners();
      }
      return;
    }
    video.addEventListener(
      'webkitplaybacktargetavailabilitychanged',
      ((JSObject event) {
        _airPlayReachable = (event['availability'] as JSString?)?.toDart == 'available';
        notifyListeners();
      }).toJS,
    );
    video.addEventListener(
      'webkitcurrentplaybacktargetiswirelesschanged',
      ((web.Event _) {
        _airPlaying = (video['webkitCurrentPlaybackTargetIsWireless'] as JSBoolean?)?.toDart ?? false;
        notifyListeners();
      }).toJS,
    );
  }

  @override
  Future<void> choose() async {
    if (_castReady && _deviceNearby) {
      try {
        await _context.callMethod<JSPromise<JSAny?>>('requestSession'.toJS).toDart;
      } catch (error) {
        // Fermer le choix sans rien prendre arrive ici aussi.
        appLogger.d('Cast session not started', error: error);
      }
      return;
    }
    _airPlayVideo?.callMethod<JSAny?>('webkitShowPlaybackTargetPicker'.toJS);
  }

  @override
  Future<void> load({
    required String url,
    required Duration start,
    required bool play,
    required List<SubtitleTrack> subtitles,
    required void Function(CastStatus status) onStatus,
  }) async {
    final session = _session;
    if (session == null) throw StateError('No cast session');
    _onStatus = onStatus;
    _started = false;

    final isHls = Uri.parse(url).path.toLowerCase().endsWith('.m3u8');
    final info = _make('chrome.cast.media.MediaInfo', [url.toJS, (isHls ? 'application/x-mpegURL' : 'video/mp4').toJS]);
    final metadata = _make('chrome.cast.media.GenericMediaMetadata');
    metadata['title'] = title.toJS;
    info['metadata'] = metadata;
    info['streamType'] = 'BUFFERED'.toJS;
    if (subtitles.isNotEmpty) {
      info['tracks'] = [
        for (final (index, subtitle) in subtitles.indexed)
          _make('chrome.cast.media.Track', [(index + 1).toJS, 'TEXT'.toJS])
            ..['trackContentId'] = (subtitle.uri ?? '').toJS
            ..['trackContentType'] = 'text/vtt'.toJS
            ..['subtype'] = 'SUBTITLES'.toJS
            ..['name'] = (subtitle.title ?? subtitle.language ?? '').toJS
            ..['language'] = (subtitle.language ?? 'und').toJS,
      ].toJS;
      final style = _make('chrome.cast.media.TextTrackStyle');
      style['backgroundColor'] = '#00000000'.toJS;
      style['foregroundColor'] = '#FFFFFFFF'.toJS;
      style['edgeType'] = 'OUTLINE'.toJS;
      style['edgeColor'] = '#000000FF'.toJS;
      info['textTrackStyle'] = style;
    }
    final request = _make('chrome.cast.media.LoadRequest', [info]);
    request['autoplay'] = play.toJS;
    request['currentTime'] = (start.inMilliseconds / 1000).toJS;
    await session.callMethod<JSPromise<JSAny?>>('loadMedia'.toJS, request).toDart;
    _started = true;
    _report();
  }

  void _control(String method) => _controller?.callMethod<JSAny?>(method.toJS);

  bool get _paused => (_remote?['isPaused'] as JSBoolean?)?.toDart ?? false;

  @override
  void play() {
    if (_paused) _control('playOrPause');
  }

  @override
  void pause() {
    if (!_paused) _control('playOrPause');
  }

  @override
  void seek(Duration position) {
    _remote?['currentTime'] = (position.inMilliseconds / 1000).toJS;
    _control('seek');
  }

  @override
  void setVolume(double level) {
    _remote?['volumeLevel'] = level.clamp(0.0, 1.0).toJS;
    _control('setVolumeLevel');
  }

  @override
  void showSubtitle(int? index) {
    final media = _session?.callMethod<JSObject?>('getMediaSession'.toJS);
    if (media == null) return;
    final request = _make('chrome.cast.media.EditTracksInfoRequest', [
      (index == null ? <JSNumber>[] : [(index + 1).toJS]).toJS,
    ]);
    media.callMethod<JSAny?>(
      'editTracksInfo'.toJS,
      request,
      (() {}).toJS,
      ((JSAny? error) => appLogger.w('Cast subtitle change refused')).toJS,
    );
  }

  @override
  void stopMedia() {
    _onStatus = null;
    _started = false;
    if (_connected) _control('stop');
  }
}
