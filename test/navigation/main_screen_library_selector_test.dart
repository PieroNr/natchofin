import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/navigation/main_screen_scope.dart';

void main() {
  testWidgets('le sélecteur de bibliothèque est accessible sans barre latérale', (tester) async {
    String? opened;
    late BuildContext inner;
    await tester.pumpWidget(
      MainScreenLibrarySelector(
        selectLibrary: (key) => opened = key,
        child: Builder(
          builder: (context) {
            inner = context;
            return const SizedBox();
          },
        ),
      ),
    );

    expect(MainScreenFocusScope.of(inner, listen: false), isNull);
    MainScreenLibrarySelector.of(inner)!('srv:42');
    expect(opened, 'srv:42');
  });

  testWidgets('sans sélecteur, rien n\'est renvoyé', (tester) async {
    late BuildContext inner;
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          inner = context;
          return const SizedBox();
        },
      ),
    );
    expect(MainScreenLibrarySelector.of(inner), isNull);
  });
}
