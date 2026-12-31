import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/focus/card_focus_scope.dart';
import 'package:natchofin/widgets/focus_scrolling_text.dart';

void main() {
  const long = 'Dune : Deuxième partie, version longue';

  Future<void> pump(WidgetTester tester, {required bool focused, String text = long, bool reduceMotion = false}) =>
      tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduceMotion),
            child: Center(
              child: SizedBox(
                width: 120,
                child: CardFocusScope(
                  showFocus: focused,
                  child: FocusScrollingText(text, style: const TextStyle(fontSize: 13, height: 1.1)),
                ),
              ),
            ),
          ),
        ),
      );

  double offset(WidgetTester tester) => tester.getTopLeft(find.text(long)).dx;

  testWidgets('an unfocused long title stays cut with an ellipsis', (tester) async {
    await pump(tester, focused: false);
    expect(tester.widget<Text>(find.text(long)).overflow, TextOverflow.ellipsis);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('a focused long title scrolls to its end, comes back and stops', (tester) async {
    await pump(tester, focused: false);
    final height = tester.getSize(find.byType(FocusScrollingText)).height;
    await pump(tester, focused: true);
    await tester.pump();
    final start = offset(tester);
    final textWidth = tester.getSize(find.text(long)).width;

    var furthest = start;
    for (var i = 0; i < 200 && tester.hasRunningAnimations; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (offset(tester) < furthest) furthest = offset(tester);
    }

    expect(textWidth, greaterThan(120));
    expect(furthest, moreOrLessEquals(start - (textWidth - 120), epsilon: 1));
    expect(offset(tester), start);
    expect(tester.hasRunningAnimations, isFalse);
    expect(tester.getSize(find.byType(FocusScrollingText)).height, height);
    expect(tester.widget<Text>(find.text(long)).overflow, TextOverflow.ellipsis);
  });

  testWidgets('losing focus mid-scroll restores the cut title', (tester) async {
    await pump(tester, focused: true);
    await tester.pump(const Duration(seconds: 2));
    await pump(tester, focused: false);
    expect(tester.widget<Text>(find.text(long)).overflow, TextOverflow.ellipsis);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('a short title or reduced motion never scrolls', (tester) async {
    await pump(tester, focused: true, text: 'Dune');
    expect(tester.hasRunningAnimations, isFalse);
    await pump(tester, focused: true, reduceMotion: true);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
