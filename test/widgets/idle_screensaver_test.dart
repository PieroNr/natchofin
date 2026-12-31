import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/widgets/idle_screensaver.dart';

import '../test_helpers/media_items.dart';

void main() {
  testWidgets("s'affiche après l'inactivité et une touche le ferme sans rien d'autre", (tester) async {
    var pressed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent) pressed++;
                return KeyEventResult.handled;
              },
              child: const SizedBox.expand(),
            ),
            Positioned.fill(
              child: IdleScreensaver(
                enabled: true,
                idleDelay: const Duration(seconds: 1),
                items: () => [testMediaItem(id: 'dune', title: 'Dune', artPath: 'http://x/dune.jpg')],
              ),
            ),
          ],
        ),
      ),
    );
    expect(find.byKey(const Key('idle-screensaver')), findsNothing);

    await tester.pump(const Duration(milliseconds: 1100));
    expect(find.byKey(const Key('idle-screensaver')), findsOneWidget);
    expect(find.text('Dune'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(find.byKey(const Key('idle-screensaver')), findsNothing);
    expect(pressed, 0, reason: 'la touche qui réveille ne lance rien');

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(pressed, 1);
    await tester.pumpWidget(const SizedBox());
  });
}
