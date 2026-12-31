import 'dart:async';
import 'dart:math';

import 'package:cached_network_image_ce/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../media/media_item.dart';
import '../providers/discover_provider.dart';
import '../providers/natchofin_home_provider.dart';
import '../screens/video_player_screen.dart';
import '../utils/platform_detector.dart';

/// Économiseur d'écran de Natchofin sur télé : après [idleDelay] sans
/// toucher la télécommande, hors lecture, un diaporama plein écran des
/// images des films et séries. Une touche le ferme, sans autre effet.
class IdleScreensaver extends StatefulWidget {
  const IdleScreensaver({super.key, this.idleDelay = const Duration(minutes: 5), this.enabled, this.items});

  final Duration idleDelay;

  /// Force l'activation (tests). Par défaut : seulement sur télé.
  final bool? enabled;

  /// Les titres à montrer (tests). Par défaut : ceux de l'Accueil.
  final List<MediaItem> Function()? items;

  @override
  State<IdleScreensaver> createState() => _IdleScreensaverState();
}

class _IdleScreensaverState extends State<IdleScreensaver> {
  static const _slideDuration = Duration(seconds: 9);

  final FocusNode _focus = FocusNode(debugLabel: 'idle_screensaver');
  FocusNode? _previousFocus;
  Timer? _idle;
  Timer? _slides;
  bool _active = false;
  List<MediaItem> _items = const [];
  int _index = 0;

  bool get _enabled => widget.enabled ?? PlatformDetector.isTV();

  @override
  void initState() {
    super.initState();
    if (!_enabled) return;
    HardwareKeyboard.instance.addHandler(_onKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    _restartIdle();
  }

  @override
  void dispose() {
    if (_enabled) {
      HardwareKeyboard.instance.removeHandler(_onKey);
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    }
    _idle?.cancel();
    _slides?.cancel();
    _focus.dispose();
    super.dispose();
  }

  /// Inactivité : toute touche relance le compte à rebours. Pendant le
  /// diaporama, c'est [_focus] qui reçoit les touches.
  bool _onKey(KeyEvent event) {
    if (!_active) _restartIdle();
    return false;
  }

  /// La touche qui réveille ne fait rien d'autre.
  KeyEventResult _onActiveKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) _wake();
    return KeyEventResult.handled;
  }

  void _onPointer(PointerEvent event) {
    if (_active) {
      _wake();
    } else {
      _restartIdle();
    }
  }

  void _restartIdle() {
    _idle?.cancel();
    _idle = Timer(widget.idleDelay, _sleep);
  }

  void _sleep() {
    if (!mounted) return;
    // Pendant une lecture, l'écran doit rester sur la vidéo.
    if (VideoPlayerScreenState.activeGlobalKey != null) {
      _restartIdle();
      return;
    }
    final items = widget.items?.call() ?? _collectItems();
    if (items.isEmpty) {
      _restartIdle();
      return;
    }
    _previousFocus = FocusManager.instance.primaryFocus;
    setState(() {
      _items = items;
      _index = 0;
      _active = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _active) _focus.requestFocus();
    });
    _slides = Timer.periodic(_slideDuration, (_) {
      if (mounted) setState(() => _index = (_index + 1) % _items.length);
    });
  }

  void _wake() {
    if (!_active) return;
    _slides?.cancel();
    if (mounted) setState(() => _active = false);
    final previous = _previousFocus;
    _previousFocus = null;
    if (previous != null && previous.canRequestFocus && previous.context != null) previous.requestFocus();
    _restartIdle();
  }

  List<MediaItem> _collectItems() {
    final home = context.read<NatchofinHomeProvider?>();
    final discover = context.read<DiscoverProvider?>();
    final seen = <String>{};
    final items = <MediaItem>[
      for (final item in [
        ...?home?.top10,
        ...?home?.favorites,
        for (final hub in home?.recommendations ?? const []) ...hub.items,
        for (final hub in discover?.hubs ?? const []) ...hub.items,
      ])
        if (item.artPath != null && item.artPath!.startsWith('http') && seen.add(item.globalKey)) item,
    ];
    items.shuffle(Random());
    return items.take(40).toList();
  }

  @override
  Widget build(BuildContext context) {
    if (!_active || _items.isEmpty) return const SizedBox.shrink();
    final item = _items[_index % _items.length];
    final theme = Theme.of(context);
    return Focus(focusNode: _focus, onKeyEvent: _onActiveKey, child: _buildSlides(item, theme));
  }

  Widget _buildSlides(MediaItem item, ThemeData theme) {
    return ColoredBox(
      key: const Key('idle-screensaver'),
      color: Colors.black,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 1500),
        child: Stack(
          key: ValueKey(item.globalKey),
          fit: StackFit.expand,
          children: [
            _SlowZoom(
              duration: _slideDuration,
              child: CachedNetworkImage(imageUrl: item.artPath!, fit: BoxFit.cover),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomLeft,
                  end: Alignment.topRight,
                  colors: [Color(0xCC000000), Color(0x00000000)],
                ),
              ),
            ),
            Positioned(
              left: 64,
              bottom: 56,
              right: 64,
              child: Text(
                item.displayTitle,
                maxLines: 2,
                style: theme.textTheme.displaySmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  shadows: const [Shadow(blurRadius: 12)],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lent zoom avant sur l'image, façon diaporama.
class _SlowZoom extends StatelessWidget {
  const _SlowZoom({required this.duration, required this.child});

  final Duration duration;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1.0, end: 1.08),
      duration: duration,
      builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
      child: child,
    );
  }
}
