import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../focus/card_focus_scope.dart';

/// Titre de carte sur une ligne. Trop long, il est coupé par des points de
/// suspension ; quand la carte a le focus, il défile une fois jusqu'au bout,
/// revient au début et s'arrête. La hauteur ne change jamais.
class FocusScrollingText extends StatelessWidget {
  const FocusScrollingText(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final cut = Text(text, maxLines: 1, overflow: .ellipsis, style: style);
    final focused = CardFocusScope.maybeOf(context) ?? false;
    if (!focused || MediaQuery.disableAnimationsOf(context)) return cut;

    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final overflow = painter.width - constraints.maxWidth;
        painter.dispose();
        if (overflow <= 0) return cut;
        return _ScrollingLine(key: ValueKey(text), text: text, style: style, distance: overflow);
      },
    );
  }
}

class _ScrollingLine extends StatefulWidget {
  const _ScrollingLine({super.key, required this.text, required this.style, required this.distance});

  final String text;
  final TextStyle style;
  final double distance;

  @override
  State<_ScrollingLine> createState() => _ScrollingLineState();
}

class _ScrollingLineState extends State<_ScrollingLine> with SingleTickerProviderStateMixin {
  static const double _pixelsPerSecond = 40;
  static const double _startHoldMs = 700;
  static const double _endHoldMs = 1200;
  static const double _returnMs = 300;

  late final AnimationController _controller;
  late final Animation<double> _progress;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    final scrollMs = math.max(400.0, widget.distance / _pixelsPerSecond * 1000);
    _controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: (_startHoldMs + scrollMs + _endHoldMs + _returnMs).round()),
    );
    _progress = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween(0), weight: _startHoldMs),
      TweenSequenceItem(tween: Tween(begin: 0, end: 1), weight: scrollMs),
      TweenSequenceItem(tween: ConstantTween(1), weight: _endHoldMs),
      TweenSequenceItem(tween: Tween(begin: 1, end: 0), weight: _returnMs),
    ]).animate(_controller);
    // Au repos, les points de suspension disent de nouveau que le titre continue.
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) setState(() => _done = true);
    });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return Text(widget.text, maxLines: 1, overflow: .ellipsis, style: widget.style);
    final direction = Directionality.of(context) == TextDirection.ltr ? -1.0 : 1.0;
    // Le défilement ne redessine que cette ligne, pas l'affiche au-dessus.
    return RepaintBoundary(
      child: ClipRect(
        child: AnimatedBuilder(
          animation: _progress,
          builder: (context, child) =>
              Transform.translate(offset: Offset(direction * _progress.value * widget.distance, 0), child: child),
          child: OverflowBox(
            alignment: AlignmentDirectional.centerStart,
            minWidth: 0,
            maxWidth: double.infinity,
            fit: OverflowBoxFit.deferToChild,
            child: Text(widget.text, maxLines: 1, softWrap: false, style: widget.style),
          ),
        ),
      ),
    );
  }
}
