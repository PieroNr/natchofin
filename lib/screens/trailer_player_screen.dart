import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../mpv/models.dart';
import '../mpv/player/player.dart';
import '../mpv/video.dart';
import '../services/holyarrs/holyarrs_image_auth.dart';
import '../services/holyarrs/trailer_source_health.dart';
import '../services/playback_coordinator.dart';
import '../services/settings_service.dart';
import '../utils/app_logger.dart';

/// Lecture plein écran d'une bande-annonce depuis des adresses externes.
///
/// Essaie [sources] dans l'ordre : une adresse qui échoue, ou qui n'a pas
/// démarré après [attemptTimeout], passe la main à la suivante. Se ferme sur
/// `true` à la fin ou au Retour, sur `false` quand aucune n'a joué, pour que
/// l'appelant passe à YouTube.
class TrailerPlayerScreen extends StatefulWidget {
  const TrailerPlayerScreen({
    super.key,
    required this.sources,
    this.createPlayer,
    this.videoBuilder,
    this.headersFor,
    this.attemptTimeout = const Duration(seconds: 8),
    this.health,
  });

  final List<Uri> sources;

  /// Pour les tests ; par défaut le moteur choisi dans les réglages.
  final Player Function()? createPlayer;
  final Widget Function(Player player)? videoBuilder;

  /// En-têtes par adresse ; par défaut le cookie de session pour HolyArrs
  /// seulement, rien pour YouTube.
  final Map<String, String> Function(Uri uri)? headersFor;
  final Duration attemptTimeout;

  /// Saute les types d'adresse qui échouent en ce moment ; par défaut [TrailerSourceHealth.shared].
  final TrailerSourceHealth? health;

  /// Le fond, noir jusqu'à l'image puis transparent : sur Android la surface
  /// vidéo native est derrière la vue Flutter.
  @visibleForTesting
  static const backgroundKey = ValueKey('trailer_background');

  /// Lecteur des tests qui passent par un autre écran ; sans surface vidéo.
  @visibleForTesting
  static Player Function()? debugPlayerFactory;

  @override
  State<TrailerPlayerScreen> createState() => _TrailerPlayerScreenState();
}

class _TrailerPlayerScreenState extends State<TrailerPlayerScreen> {
  Player? _player;
  bool _started = false;
  bool _closing = false;
  final List<StreamSubscription<Object?>> _subscriptions = [];

  /// Rang de l'adresse en cours ; un signal d'une adresse abandonnée ne
  /// compte plus.
  int _attempt = -1;
  late final TrailerSourceHealth _health = widget.health ?? TrailerSourceHealth.shared;
  late final List<Uri> _sources = _health.usable(widget.sources);
  int _failedAttempt = -1;
  Timer? _attemptTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final create = widget.createPlayer ?? TrailerPlayerScreen.debugPlayerFactory;
    if (create == null) await PlaybackCoordinator.instance.claimVideo();
    if (!mounted) return;
    final player = (create ?? _defaultPlayer)();
    setState(() => _player = player);
    _subscriptions
      ..add(player.streams.playbackRestart.listen((_) => _onStarted()))
      // Seul l'échec de chargement compte : le lecteur le double d'une
      // erreur, et d'autres erreurs sans gravité arrivent pendant la lecture.
      ..add(player.streams.fileLoadFailed.listen((_) => _onFailed(_attempt)))
      ..add(
        player.streams.completed.listen((done) {
          if (done && _started) _close(true);
        }),
      );
    await _next();
  }

  static Player _defaultPlayer() {
    final settings = SettingsService.instance;
    return Player(
      useExoPlayer: settings.read(SettingsService.useExoPlayer),
      hardwareDecoding: settings.read(SettingsService.enableHardwareDecoding),
    );
  }

  Future<void> _next() async {
    _attemptTimer?.cancel();
    final player = _player;
    if (player == null || _closing) return;
    final index = ++_attempt;
    if (index >= _sources.length) {
      _close(false);
      return;
    }
    final uri = _sources[index];
    final headers = (widget.headersFor ?? (u) => HolyArrsImageAuth.headersFor(u.toString()))(uri);
    _attemptTimer = Timer(widget.attemptTimeout, () {
      if (!_started) _onFailed(index, 'timeout');
    });
    try {
      await player.open(Media(uri.toString(), headers: headers.isEmpty ? null : headers));
    } catch (e) {
      _onFailed(index, e);
    }
  }

  void _onStarted() {
    if (_started || _closing) return;
    _attemptTimer?.cancel();
    if (_attempt >= 0 && _attempt < _sources.length) _health.recordSuccess(_sources[_attempt]);
    setState(() => _started = true);
  }

  /// Un échec ne compte qu'une fois, et seulement pour l'adresse en cours.
  void _onFailed(int index, [Object? reason]) {
    if (_started || _closing || index != _attempt || index <= _failedAttempt) return;
    _failedAttempt = index;
    if (index < _sources.length) _health.recordFailure(_sources[index]);
    appLogger.d('Trailer source ${index + 1}/${_sources.length} did not play', error: reason);
    unawaited(_next());
  }

  void _close(bool played) {
    if (_closing) return;
    _closing = true;
    _attemptTimer?.cancel();
    if (mounted) Navigator.of(context).pop(played);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.browserBack) {
      _close(true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.mediaPlayPause) {
      if (_started) unawaited(_player?.playOrPause());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _closing = true;
    _attemptTimer?.cancel();
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    final player = _player;
    if (player != null) unawaited(player.dispose());
    super.dispose();
  }

  Widget _video(Player player) {
    if (widget.videoBuilder case final builder?) return builder(player);
    if (TrailerPlayerScreen.debugPlayerFactory != null) return const SizedBox.expand();
    return Video(player: player);
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close(true);
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: ColoredBox(
          key: TrailerPlayerScreen.backgroundKey,
          color: _started ? Colors.transparent : Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (player != null) _video(player),
              if (!_started) const Center(child: CircularProgressIndicator()),
            ],
          ),
        ),
      ),
    );
  }
}
