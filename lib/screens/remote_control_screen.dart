import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../i18n/strings.g.dart';
import '../media/media_item.dart';
import '../services/jellyfin_client.dart';
import '../services/remote_play/remote_play.dart';
import '../utils/app_logger.dart';
import '../utils/formatters.dart';
import '../utils/video_player_navigation.dart';
import '../widgets/app_icon.dart';

/// Télécommande d'un écran qui lit une vidéo envoyée depuis cet appareil.
class RemoteControlScreen extends StatefulWidget {
  const RemoteControlScreen({super.key, required this.client, required this.screen, required this.item});

  final JellyfinClient client;
  final RemoteScreen screen;

  /// Le titre envoyé, pour reprendre la lecture ici.
  final MediaItem item;

  @override
  State<RemoteControlScreen> createState() => _RemoteControlScreenState();
}

class _RemoteControlScreenState extends State<RemoteControlScreen> {
  /// Le temps qu'une télé met à ouvrir le titre avant qu'on s'inquiète.
  static const _startGrace = Duration(seconds: 20);

  late final Timer _poll;
  final _started = DateTime.now();
  RemoteScreenState? _state;
  bool _seenPlaying = false;
  double? _dragging;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
    _refresh();
  }

  @override
  void dispose() {
    _poll.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final state = await widget.client.screenState(widget.screen.id);
      if (!mounted) return;
      setState(() {
        _state = state;
        if (state != null) _seenPlaying = true;
      });
    } catch (error) {
      appLogger.d('Remote screen state unavailable', error: error);
    }
  }

  Future<void> _send(String command, {Duration? position}) async {
    try {
      await widget.client.controlScreen(widget.screen.id, command, position: position);
    } catch (error) {
      appLogger.w('Remote command $command failed', error: error);
    }
    unawaited(_refresh());
  }

  void _skip(int seconds) {
    final state = _state;
    if (state == null) return;
    final target = state.position + Duration(seconds: seconds);
    unawaited(_send('Seek', position: target < Duration.zero ? Duration.zero : target));
  }

  /// Arrête la télé et reprend ici, au même endroit.
  Future<void> _resumeHere() async {
    final position = _state?.position;
    await _send('Stop');
    if (!mounted) return;
    unawaited(
      navigateToVideoPlayer(context, metadata: widget.item, initialPosition: position, usePushReplacement: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final theme = Theme.of(context);
    final lost = state == null && (_seenPlaying || DateTime.now().difference(_started) > _startGrace);
    final duration = state?.duration ?? Duration.zero;
    final position = state?.position ?? Duration.zero;
    final max = duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0;
    final value = (_dragging ?? position.inMilliseconds.toDouble()).clamp(0.0, max);

    return Scaffold(
      appBar: AppBar(title: Text(t.remotePlay.playingOn(device: widget.screen.name))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const AppIcon(Symbols.tv_rounded, size: 72),
                  const SizedBox(height: 16),
                  Text(
                    state?.title ?? widget.item.title ?? '',
                    style: theme.textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  if (lost)
                    Text(t.remotePlay.nothingPlaying, textAlign: TextAlign.center)
                  else if (state == null)
                    Text(t.remotePlay.starting, textAlign: TextAlign.center)
                  else ...[
                    Slider(
                      value: value,
                      max: max,
                      onChanged: (v) => setState(() => _dragging = v),
                      onChangeEnd: (v) {
                        setState(() => _dragging = null);
                        unawaited(_send('Seek', position: Duration(milliseconds: v.round())));
                      },
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(formatDurationTimestamp(Duration(milliseconds: value.round()))),
                        Text(formatDurationTimestamp(duration)),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          iconSize: 36,
                          tooltip: t.remotePlay.back10,
                          onPressed: () => _skip(-10),
                          icon: const AppIcon(Symbols.replay_10_rounded),
                        ),
                        const SizedBox(width: 16),
                        IconButton.filled(
                          iconSize: 48,
                          tooltip: state.paused ? t.remotePlay.play : t.remotePlay.pause,
                          onPressed: () => _send(state.paused ? 'Unpause' : 'Pause'),
                          icon: AppIcon(state.paused ? Symbols.play_arrow_rounded : Symbols.pause_rounded, fill: 1),
                        ),
                        const SizedBox(width: 16),
                        IconButton(
                          iconSize: 36,
                          tooltip: t.remotePlay.forward30,
                          onPressed: () => _skip(30),
                          icon: const AppIcon(Symbols.forward_30_rounded),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 32),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      if (state != null)
                        OutlinedButton.icon(
                          onPressed: () async {
                            await _send('Stop');
                            if (context.mounted) Navigator.of(context).pop();
                          },
                          icon: const AppIcon(Symbols.stop_rounded),
                          label: Text(t.remotePlay.stop),
                        ),
                      FilledButton.icon(
                        onPressed: _resumeHere,
                        icon: const AppIcon(Symbols.smartphone_rounded),
                        label: Text(t.remotePlay.resumeHere),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
