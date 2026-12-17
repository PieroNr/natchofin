import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui' show PlatformMessageResponseCallback;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../../../i18n/strings.g.dart';
import '../../../models/audio_channel_limit.dart';
import '../../../platform/browser_cast.dart';
import '../../../platform/browser_cast_web.dart';
import '../../../platform/browser_fullscreen_web.dart';
import '../../../platform/hls_js.dart';
import '../../models.dart';
import '../player.dart';
import '../surface_support.dart';

Player? createWebPlayer({bool audioOnly = false}) => PlayerWeb(audioOnly: audioOnly);

/// Aucun code natif derrière ce lecteur : les canaux répondent « fait » à tout.
class _NoNative implements BinaryMessenger {
  const _NoNative();

  @override
  Future<ByteData?> send(String channel, ByteData? message) async =>
      const StandardMethodCodec().encodeSuccessEnvelope(null);

  @override
  Future<void> handlePlatformMessage(String channel, ByteData? data, PlatformMessageResponseCallback? callback) async {}

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {}
}

/// Lecteur d'un navigateur : un élément `<video>`, hls.js là où le navigateur
/// ne lit pas le HLS seul, et le Chromecast quand il a pris la main.
///
/// Il parle à [PlayerBase] comme le ferait mpv, par les mêmes noms de
/// propriétés et d'événements, pour que tout l'écran de lecture reste commun.
class PlayerWeb extends PlayerBase implements SurfaceSupport {
  PlayerWeb({this.audioOnly = false}) {
    _ensureStyle();
    _video
      ..className = 'natchofin-video'
      ..playsInline = true
      ..preload = 'auto'
      ..setAttribute('x-webkit-airplay', 'allow');
    _video.style
      ..width = '100%'
      ..height = '100%'
      ..objectFit = 'contain'
      ..backgroundColor = 'black'
      ..pointerEvents = 'none';
    _listen('loadedmetadata', _onMetadata);
    _listen('loadeddata', _maybeFirstFrame);
    _listen('canplay', () => _setBuffering(false));
    _listen('playing', () {
      _setPaused(false);
      _setBuffering(false);
      _maybeFirstFrame();
    });
    _listen('play', () => _setPaused(false));
    _listen('pause', () {
      if (_loaded && !_video.ended) _setPaused(true);
    });
    _listen('waiting', () => _setBuffering(true));
    _listen('seeked', () {
      if (_video.readyState >= 2) _setBuffering(false);
      _reportPosition();
      if (_firstFrameSent) {
        _restarted();
      } else {
        _maybeFirstFrame();
      }
    });
    _listen('durationchange', _reportDuration);
    _listen('timeupdate', _reportPosition);
    _listen('progress', _reportBuffer);
    _listen('ended', () {
      if (_loaded) handlePropertyChange('eof-reached', true);
    });
    _listen('error', _onElementError);
    if (!audioOnly) {
      browserVideo = _video;
      (BrowserCast.instance as WebCast).followAirPlay(_video);
    }
    // `timeupdate` ne passe que quatre fois par seconde, trop peu pour une
    // barre de progression fluide et pour enchaîner les sauts.
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (_loaded && !_video.paused) _reportPosition();
    });
  }

  final bool audioOnly;

  static const _messenger = _NoNative();
  static int _instances = 0;
  final String _channel = 'natchofin/browser_player/${++_instances}';

  @override
  late final MethodChannel methodChannel = MethodChannel(_channel, const StandardMethodCodec(), _messenger);
  @override
  late final EventChannel eventChannel = EventChannel('$_channel/events', const StandardMethodCodec(), _messenger);

  @override
  bool get hasNativeEvents => false;

  @override
  String get logPrefix => 'browser';
  @override
  String get playerType => 'browser';
  @override
  bool get supportsSecondarySubtitles => false;
  @override
  bool get detectsFpsAfterRender => false;
  @override
  bool get needsDecoderRefreshAfterDisplaySwitch => false;
  @override
  bool get providesNativeStats => true;

  final web.HTMLVideoElement _video = web.document.createElement('video') as web.HTMLVideoElement;

  /// Sous-titres dessinés par l'application : sur macOS, Chrome et Safari
  /// imposent aux leurs le style des réglages d'accessibilité.
  final web.HTMLDivElement _captions = web.document.createElement('div') as web.HTMLDivElement
    ..className = 'natchofin-captions';

  /// Sur iPhone, le plein écran est celui d'Apple et n'affiche que ses propres
  /// sous-titres.
  static final bool _systemCaptions = !pageFullscreenSupported;

  final List<(String, JSFunction)> _listeners = [];
  late final Timer _ticker;
  HlsJs? _hls;

  static int _sourceIds = 0;
  int _sourceId = 0;
  bool _loaded = false;
  bool _firstFrameSent = false;
  bool _buffering = false;
  bool? _paused;
  double _startSeconds = 0;
  bool _casting = false;
  double _castDuration = 0;
  DateTime? _lastMediaRecovery;

  List<SubtitleTrack> _subtitles = const [];
  int? _selectedSubtitle;
  bool _subtitlesVisible = true;
  double _subtitleDelay = 0;
  double _subtitlePosition = 100;
  bool _controlsVisible = false;
  web.HTMLTrackElement? _trackElement;
  String? _trackUrl;
  List<({web.VTTCue cue, double start, double end})> _cues = const [];
  int _subtitleRequest = 0;

  void _listen(String event, void Function() handler) {
    final callback = ((web.Event _) {
      if (!disposed) handler();
    }).toJS;
    _listeners.add((event, callback));
    _video.addEventListener(event, callback);
  }

  @override
  Widget buildSurface() => IgnorePointer(
    child: Stack(
      fit: StackFit.expand,
      children: [
        HtmlElementView.fromTagName(
          tagName: 'div',
          onElementCreated: (element) {
            final host = element as web.HTMLElement;
            host.style
              ..width = '100%'
              ..height = '100%'
              ..pointerEvents = 'none'
              ..backgroundColor = 'black';
            host.style.position = 'relative';
            host
              ..append(_video)
              ..append(_captions);
          },
        ),
        ListenableBuilder(
          listenable: BrowserCast.instance,
          builder: (context, _) => BrowserCast.instance.connected
              ? Center(
                  child: Text(
                    t.videoControls.castingTo(device: BrowserCast.instance.deviceName ?? 'Chromecast'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 20, fontWeight: FontWeight.w600),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    ),
  );

  // Ouverture

  @override
  Future<void> open(
    Media media, {
    bool play = true,
    bool isLive = false,
    List<SubtitleTrack>? externalSubtitles,
    Duration? timelineDuration,
    Duration timelineOffset = Duration.zero,
  }) async {
    if (disposed) return;
    _unload();
    final start = media.start ?? timelineOffset;
    configureTimeline(duration: timelineDuration, offset: timelineOffset);
    clearTracks();
    _subtitles = [
      for (final subtitle in externalSubtitles ?? const <SubtitleTrack>[])
        if (subtitle.uri?.isNotEmpty ?? false) subtitle,
    ];
    setExternalSubtitleMetadata(_subtitles);
    resetPlaybackProgress(start);
    setSeekable(false);

    final source = _sourceId = ++_sourceIds;
    _startSeconds = sourcePositionFor(start).inMilliseconds / 1000;
    _paused = null;
    handlePlayerEvent('start-file', {'sourceId': source});
    _setPaused(!play);
    _setBuffering(true);

    final cast = BrowserCast.instance;
    if (!audioOnly && cast.connected) {
      await _openOnCast(media.uri, source: source, play: play);
      return;
    }

    if (Uri.parse(media.uri).path.toLowerCase().endsWith('.m3u8')) {
      // Safari lit le HLS seul, et AirPlay n'emporte que cette lecture-là.
      final native = _video.has('webkitShowPlaybackTargetPicker');
      if (!native && await loadHlsJs()) {
        if (disposed || source != _sourceId) return;
        _openWithHlsJs(media.uri, source);
      } else {
        if (disposed || source != _sourceId) return;
        _video.src = media.uri;
      }
    } else {
      _video.src = media.uri;
    }
    if (_paused != true) _startPlaying();
  }

  void _openWithHlsJs(String url, int source) {
    final hls = HlsJs(
      {
            'startPosition': _startSeconds > 0 ? _startSeconds : -1,
            'maxBufferLength': 40,
            'backBufferLength': 60,
            // Le premier segment attend que le serveur ait lancé l'encodage.
            'manifestLoadPolicy': _loadPolicy(firstByteMs: 45000, totalMs: 60000),
            'playlistLoadPolicy': _loadPolicy(firstByteMs: 45000, totalMs: 60000),
            'fragLoadPolicy': _loadPolicy(firstByteMs: 60000, totalMs: 120000),
          }.jsify()!
          as JSObject,
    );
    hls.on(
      'hlsError',
      ((JSAny? _, JSObject data) {
        if (!disposed && source == _sourceId) _onHlsError(data);
      }).toJS,
    );
    hls.on(
      'hlsFragLoaded',
      ((JSAny? _, JSAny? _) {
        if (!disposed && source == _sourceId) demuxerProgressController.add(null);
      }).toJS,
    );
    _hls = hls;
    hls.loadSource(url);
    hls.attachMedia(_video);
  }

  static Map<String, Object> _loadPolicy({required int firstByteMs, required int totalMs}) {
    const retry = {'maxNumRetry': 4, 'retryDelayMs': 1000, 'maxRetryDelayMs': 8000};
    return {
      'default': {
        'maxTimeToFirstByteMs': firstByteMs,
        'maxLoadTimeMs': totalMs,
        'timeoutRetry': retry,
        'errorRetry': retry,
      },
    };
  }

  void _onHlsError(JSObject data) {
    final response = data['response'] as JSObject?;
    final status = (response?['code'] as JSNumber?)?.toDartInt;
    final details = (data['details'] as JSString?)?.toDart ?? 'hls error';
    // hls.js réessaie seul : un refus passager ne doit pas être retenu comme la
    // cause d'un échec ultérieur.
    if (!((data['fatal'] as JSBoolean?)?.toDart ?? false)) return;
    if (status != null && status >= 400) _log('warn', 'https: HTTP error $status $details');

    if ((data['type'] as JSString?)?.toDart == 'mediaError') {
      // Une erreur de décodage isolée se rattrape ; une deuxième de suite non.
      final now = DateTime.now();
      final previous = _lastMediaRecovery;
      if (previous == null || now.difference(previous) > const Duration(seconds: 10)) {
        _lastMediaRecovery = now;
        _hls?.recoverMediaError();
        return;
      }
    }
    _fail(details, status: status);
  }

  void _onElementError() {
    // hls.js rapporte lui-même ses erreurs de lecture.
    if (_casting || _hls != null || _video.getAttribute('src') == null) return;
    final error = _video.error;
    // 3 : décodage impossible, 4 : format refusé. Le serveur peut convertir.
    final unreadable = error != null && error.code >= 3;
    _fail(error?.message ?? 'playback error', cause: unreadable ? PlayerError.browserCannotPlay : null);
  }

  void _fail(String message, {int? status, String? cause}) {
    _log('error', message);
    final source = _sourceId;
    _unload();
    handlePlayerEvent('end-file', {
      'sourceId': source,
      'reason': 'error',
      'message': message,
      'cause':
          cause ??
          switch (status) {
            500 => PlayerError.serverHttp500,
            404 => PlayerError.serverHttp404,
            503 => PlayerError.serverHttp503,
            _ => null,
          },
    });
  }

  void _log(String level, String text) =>
      handlePlayerEvent('log-message', {'prefix': 'browser', 'level': level, 'text': text});

  /// Rend l'élément vierge. [_loaded] tombe d'abord : les événements que le
  /// navigateur émet en vidant l'élément parlent de l'ancien fichier.
  void _unload() {
    _loaded = false;
    _firstFrameSent = false;
    _selectedSubtitle = null;
    _clearSubtitle();
    if (_casting) {
      _casting = false;
      BrowserCast.instance.stopMedia();
    }
    _hls?.destroy();
    _hls = null;
    if (_video.getAttribute('src') != null) {
      _video.pause();
      _video.removeAttribute('src');
      _video.load();
    }
  }

  void _onMetadata() {
    if (_casting) return;
    // hls.js part déjà du bon endroit.
    if (_hls == null && _startSeconds > 0) _video.currentTime = _startSeconds;
    _announceLoaded();
  }

  void _announceLoaded() {
    _loaded = true;
    _reportDuration();
    _publishTracks();
    handlePlayerEvent('file-loaded', {'sourceId': _sourceId});
    setSeekable(true);
  }

  void _maybeFirstFrame() {
    if (_casting || !_loaded || _firstFrameSent || _video.seeking || _video.readyState < 2) return;
    _firstFrameSent = true;
    _restarted();
  }

  void _restarted() =>
      handlePlayerEvent('playback-restart', {'sourceId': _sourceId, 'positionSeconds': _video.currentTime});

  void _reportPosition() {
    if (_casting || !_loaded || _video.seeking) return;
    handlePropertyChange('time-pos', _video.currentTime, sourceId: _sourceId);
    _reportBuffer();
  }

  void _reportDuration() {
    final duration = _video.duration;
    if (!_casting && duration.isFinite) handlePropertyChange('duration', duration);
  }

  void _reportBuffer() {
    if (_casting || !_loaded) return;
    final buffered = _video.buffered;
    final position = _video.currentTime;
    var end = position;
    final ranges = <Map<String, double>>[];
    for (var i = 0; i < buffered.length; i++) {
      final from = buffered.start(i);
      final to = buffered.end(i);
      ranges.add({'start': from, 'end': to});
      if (from <= position + 0.5 && to > end) end = to;
    }
    handlePropertyChange('demuxer-cache-state', {
      'cache-end': end,
      'seekable-ranges': ranges,
      'reader-pts': position,
    }, sourceId: _sourceId);
  }

  void _setPaused(bool paused) {
    if (_paused == paused) return;
    _paused = paused;
    handlePropertyChange('pause', paused);
  }

  void _setBuffering(bool buffering) {
    if (_buffering == buffering) return;
    _buffering = buffering;
    handlePropertyChange('paused-for-cache', buffering);
  }

  // Transport

  void _startPlaying() {
    final source = _sourceId;
    _video.play().toDart.then<void>(
      (_) {},
      onError: (Object error) {
        if (disposed || source != _sourceId || !error.toString().contains('NotAllowed')) return;
        // Le navigateur exige un geste : l'écran se montre en pause, prêt à
        // être lancé, au lieu d'attendre une image qui ne viendra pas.
        _setPaused(true);
        _setBuffering(false);
        if (!_firstFrameSent) {
          _firstFrameSent = true;
          _restarted();
        }
      },
    );
  }

  @override
  Future<void> play() async {
    if (disposed) return;
    _setPaused(false);
    if (_casting) {
      BrowserCast.instance.play();
    } else {
      _startPlaying();
    }
  }

  @override
  Future<void> pause() async {
    if (disposed) return;
    _setPaused(true);
    if (_casting) {
      BrowserCast.instance.pause();
    } else {
      _video.pause();
    }
  }

  @override
  Future<void> stop() async {
    if (disposed) return;
    final source = _sourceId;
    _unload();
    _setPaused(true);
    _setBuffering(false);
    handlePlayerEvent('end-file', {'sourceId': source, 'reason': 'stop'});
  }

  @override
  Future<void> seek(Duration position) => runSeek(position, () async {
    final target = sourcePositionFor(position);
    if (state.completed) handlePropertyChange('eof-reached', false);
    if (_casting) {
      BrowserCast.instance.seek(target);
    } else if (_loaded) {
      _video.currentTime = target.inMilliseconds / 1000;
    } else {
      throw PlatformException(code: 'NOT_INITIALIZED', message: 'No media loaded');
    }
  });

  @override
  Future<void> setVolume(double volume) async {
    if (disposed) return;
    final level = (volume / 100).clamp(0.0, 1.0);
    _video.volume = level;
    if (_casting) BrowserCast.instance.setVolume(level);
    setVolumeState(volume);
  }

  @override
  Future<void> setRate(double rate) async {
    if (disposed) return;
    _video
      ..defaultPlaybackRate = rate
      ..playbackRate = rate;
    setRateState(rate);
  }

  // Pistes

  void _publishTracks() {
    handlePropertyChange('track-list', [
      if (!audioOnly) {'type': 'video', 'id': '1', 'selected': true},
      {'type': 'audio', 'id': '1', 'selected': true},
      for (final (index, subtitle) in _subtitles.indexed)
        {
          'type': 'sub',
          'id': '${index + 1}',
          'selected': index == _selectedSubtitle,
          'external': true,
          'external-filename': subtitle.uri,
          'title': subtitle.title,
          'lang': subtitle.language,
          'codec': subtitle.codec,
        },
    ]);
  }

  /// Le serveur livre une seule piste audio : en changer rouvre le flux.
  @override
  Future<void> selectAudioTrack(AudioTrack track) async {}

  @override
  Future<void> selectSubtitleTrack(SubtitleTrack track) async {
    if (disposed) return;
    final index = _subtitles.indexWhere((subtitle) => subtitle.uri == track.uri);
    final position = (int.tryParse(track.id) ?? 0) - 1;
    final selected = track.id == SubtitleTrack.off.id
        ? null
        : index >= 0
        ? index
        : (position >= 0 && position < _subtitles.length ? position : null);
    _selectedSubtitle = selected;
    updateSelectedSubtitleTrack(selected == null ? 'no' : '${selected + 1}');
    await _showSubtitle();
  }

  Future<void> _showSubtitle() async {
    final index = _subtitlesVisible ? _selectedSubtitle : null;
    if (_casting) {
      BrowserCast.instance.showSubtitle(index);
      return;
    }
    _clearSubtitle();
    if (index == null) return;
    final request = _subtitleRequest;
    final String text;
    try {
      final response = await web.window.fetch(_subtitles[index].uri!.toJS).toDart;
      if (!response.ok) throw StateError('HTTP ${response.status}');
      text = (await response.text().toDart).toDart;
    } catch (error) {
      _log('warn', 'subtitle not loaded: $error');
      return;
    }
    if (disposed || request != _subtitleRequest) return;

    final url = web.URL.createObjectURL(web.Blob([text.toJS].toJS, web.BlobPropertyBag(type: 'text/vtt')));
    final element = web.document.createElement('track') as web.HTMLTrackElement
      ..kind = 'subtitles'
      ..src = url;
    _trackUrl = url;
    _trackElement = element;
    element.addEventListener(
      'load',
      ((web.Event _) {
        if (disposed || request != _subtitleRequest) return;
        final cues = element.track.cues;
        _cues = [
          for (var i = 0; i < (cues?.length ?? 0); i++)
            (cue: cues![i] as web.VTTCue, start: cues[i].startTime.toDouble(), end: cues[i].endTime.toDouble()),
        ];
        _placeCues();
      }).toJS,
    );
    _video.append(element);
    element.track.mode = _systemCaptions ? 'showing' : 'hidden';
    if (!_systemCaptions) {
      element.track.addEventListener(
        'cuechange',
        ((web.Event _) {
          if (!disposed && request == _subtitleRequest) _drawCaptions();
        }).toJS,
      );
    }
  }

  void _drawCaptions() {
    _captions.textContent = '';
    final active = _trackElement?.track.activeCues;
    for (var i = 0; i < (active?.length ?? 0); i++) {
      final line = web.document.createElement('span')..append((active![i] as web.VTTCue).getCueAsHTML());
      _captions.append(web.document.createElement('div')..append(line));
    }
  }

  void _placeCaptions() {
    final bottom = (100 - _subtitlePosition).clamp(0, 90) + 5;
    _captions.style.bottom = _controlsVisible ? 'max($bottom%, 120px)' : '$bottom%';
  }

  /// Décalage et hauteur, appliqués depuis les valeurs d'origine de chaque
  /// réplique pour pouvoir être changés autant de fois qu'on veut.
  void _placeCues() {
    _placeCaptions();
    for (final (:cue, :start, :end) in _cues) {
      cue
        ..startTime = (start + _subtitleDelay).clamp(0, double.infinity)
        ..endTime = (end + _subtitleDelay).clamp(0, double.infinity);
      if (_subtitlePosition < 100) {
        cue
          ..snapToLines = false
          ..line = (_subtitlePosition - 8).clamp(0, 92).toJS;
      } else {
        cue
          ..snapToLines = true
          // Une ligne de marge sous le texte, quel que soit son nombre de lignes.
          ..line = (-1 - cue.text.trim().split('\n').length).toJS;
      }
    }
  }

  void _clearSubtitle() {
    _subtitleRequest++;
    _cues = const [];
    _captions.textContent = '';
    _trackElement?.remove();
    _trackElement = null;
    final url = _trackUrl;
    _trackUrl = null;
    if (url != null) web.URL.revokeObjectURL(url);
  }

  // Propriétés : seules celles qui ont un sens dans un navigateur.

  final Map<String, String> _style = {};

  @override
  Future<void> setProperty(String name, String value) async {
    if (disposed) return;
    switch (name) {
      case 'pause':
        await (value == 'yes' ? pause() : play());
      case 'volume':
        await setVolume(double.tryParse(value) ?? 100);
      case 'speed':
        await setRate(double.tryParse(value) ?? 1);
      case 'mute':
        _video.muted = value == 'yes';
      case 'sub-visibility':
        final visible = value != 'no';
        if (visible == _subtitlesVisible) return;
        _subtitlesVisible = visible;
        await _showSubtitle();
      case 'sub-delay':
        _subtitleDelay = double.tryParse(value) ?? 0;
        _placeCues();
      case 'sub-pos':
        _subtitlePosition = double.tryParse(value) ?? 100;
        _placeCues();
      case 'controls-visible':
        _controlsVisible = value == 'yes';
        _placeCaptions();
      case 'sub-font-size' ||
          'sub-color' ||
          'sub-border-size' ||
          'sub-border-color' ||
          'sub-back-color' ||
          'sub-bold' ||
          'sub-italic':
        _style[name] = value;
        _applyCueStyle();
    }
  }

  @override
  Future<String?> getProperty(String name) async {
    if (disposed) return null;
    return switch (name) {
      'pause' => state.playing ? 'no' : 'yes',
      'volume' => '${state.volume}',
      'speed' => '${state.rate}',
      'mute' => _video.muted ? 'yes' : 'no',
      'time-pos' => '${_video.currentTime}',
      'duration' => '${state.duration.inMilliseconds / 1000}',
      'seekable' => state.seekable ? 'yes' : 'no',
      'width' || 'dwidth' when _video.videoWidth > 0 => '${_video.videoWidth}',
      'height' || 'dheight' when _video.videoHeight > 0 => '${_video.videoHeight}',
      _ => null,
    };
  }

  @override
  Future<void> command(List<String> args) async {}

  @override
  Future<void> configureSubtitleFonts() async {}

  @override
  Future<void> setAudioNormalization(bool enabled) async {}

  @override
  Future<void> setAudioChannelLimit(
    AudioChannelLimit limit, {
    required int centerBoostDb,
    required bool normalize,
  }) async {}

  @override
  Future<void> setBoxFitMode(int mode) async {
    _video.style.objectFit = switch (mode) {
      1 => 'cover',
      2 => 'fill',
      _ => 'contain',
    };
  }

  @override
  Future<void> setVideoZoom(double scale) async {
    _video.style.transform = scale == 1 ? '' : 'scale($scale)';
  }

  static web.HTMLStyleElement? _styleElement;

  static void _ensureStyle() {
    if (_styleElement != null) return;
    _styleElement = web.document.createElement('style') as web.HTMLStyleElement;
    web.document.head!.append(_styleElement!);
  }

  void _applyCueStyle() {
    // mpv mesure la taille sur une image haute de 720. Sur un écran en hauteur
    // l'image n'occupe qu'une bande : la largeur borne alors le texte.
    final size = (double.tryParse(_style['sub-font-size'] ?? '') ?? 38) / 720 * 100;
    final border = (double.tryParse(_style['sub-border-size'] ?? '') ?? 2).clamp(0, 6);
    final edge = _cssColor(_style['sub-border-color']) ?? 'black';
    final shadows = [
      for (final (x, y) in const [(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)])
        '${x * border * 0.6}px ${y * border * 0.6}px 1px $edge',
    ];
    _styleElement!.textContent =
        '.natchofin-captions {'
        'position: absolute; left: 5%; right: 5%; bottom: 5%;'
        'transition: bottom .2s; text-align: center; white-space: pre-line; line-height: 1.3; pointer-events: none;'
        '}'
        '.natchofin-captions span, video.natchofin-video::cue {'
        'padding: 0 .2em;'
        'font-family: "Google Sans", Roboto, system-ui, sans-serif;'
        'font-size: min(${size}vh, ${size * 0.8}vw);'
        'color: ${_cssColor(_style['sub-color']) ?? 'white'};'
        'background-color: ${_cssColor(_style['sub-back-color']) ?? 'transparent'};'
        'font-weight: ${_style['sub-bold'] == 'yes' ? 700 : 500};'
        'font-style: ${_style['sub-italic'] == 'yes' ? 'italic' : 'normal'};'
        'text-shadow: ${border == 0 ? 'none' : shadows.join(',')};'
        '}';
  }

  /// mpv écrit `#AARRGGBB`, le CSS `#RRGGBBAA`.
  static String? _cssColor(String? value) {
    if (value == null || !RegExp(r'^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').hasMatch(value)) return null;
    return value.length == 7 ? value : '#${value.substring(3)}${value.substring(1, 3)}';
  }

  @override
  Future<Map<String, dynamic>> getStats() async {
    final quality = _video.getVideoPlaybackQuality();
    return {
      'playerType': 'browser',
      'videoWidth': _video.videoWidth,
      'videoHeight': _video.videoHeight,
      'videoDroppedFrames': quality.droppedVideoFrames,
    };
  }

  // Chromecast

  Future<void> _openOnCast(String url, {required int source, required bool play}) async {
    _casting = true;
    _castDuration = 0;
    try {
      await BrowserCast.instance.load(
        url: url,
        start: Duration(milliseconds: (_startSeconds * 1000).round()),
        play: play,
        subtitles: _subtitles,
        onStatus: (status) {
          if (!disposed && source == _sourceId && _casting) _onCastStatus(status);
        },
      );
    } catch (error) {
      if (disposed || source != _sourceId) return;
      _fail('cast: $error');
    }
  }

  void _onCastStatus(CastStatus status) {
    if (status.failed) {
      _fail('cast: media refused');
      return;
    }
    if (!_loaded) {
      _announceLoaded();
      _firstFrameSent = true;
      handlePlayerEvent('playback-restart', {'sourceId': _sourceId, 'positionSeconds': _startSeconds});
      if (_selectedSubtitle != null) unawaited(_showSubtitle());
    }
    if (status.finished) {
      if (!state.completed) handlePropertyChange('eof-reached', true);
      return;
    }
    if (status.duration > 0 && status.duration != _castDuration) {
      _castDuration = status.duration;
      handlePropertyChange('duration', status.duration);
    }
    _setPaused(status.paused);
    _setBuffering(status.buffering);
    if (status.position > 0) handlePropertyChange('time-pos', status.position, sourceId: _sourceId);
  }

  @override
  Future<void> dispose({bool preserveDisplayMode = false}) async {
    if (disposed) return;
    _ticker.cancel();
    _unload();
    for (final (event, callback) in _listeners) {
      _video.removeEventListener(event, callback);
    }
    if (!audioOnly) (BrowserCast.instance as WebCast).followAirPlay(null);
    if (identical(browserVideo, _video)) browserVideo = null;
    _video.remove();
    await super.dispose(preserveDisplayMode: preserveDisplayMode);
  }
}
