import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:natchofin/widgets/app_icon.dart';

Icon _icon(WidgetTester tester) => tester.widget<Icon>(find.byType(Icon));

Future<void> _pump(WidgetTester tester, Widget icon) =>
    tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: icon));

void main() {
  testWidgets('icons are drawn as light outlines by default', (tester) async {
    await _pump(tester, const AppIcon(Symbols.settings_rounded));
    expect(_icon(tester).fill, 0);
    expect(_icon(tester).weight, 400);
  });

  testWidgets('playback marks, stars and checked marks stay solid to read at a glance', (tester) async {
    for (final symbol in [
      Symbols.play_arrow_rounded,
      Symbols.pause_rounded,
      Symbols.star_rounded,
      Symbols.check_circle_rounded,
    ]) {
      await _pump(tester, AppIcon(symbol));
      expect(_icon(tester).fill, 1, reason: '$symbol');
    }
  });

  testWidgets('an icon that shows a state by its fill keeps that choice', (tester) async {
    await _pump(tester, const AppIcon(Symbols.favorite_rounded, fill: 1));
    expect(_icon(tester).fill, 1);
    await _pump(tester, const AppIcon(Symbols.play_arrow_rounded, fill: 0));
    expect(_icon(tester).fill, 0);
  });
}
