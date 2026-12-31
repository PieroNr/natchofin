import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/widgets/wait_indicator.dart';

void main() {
  Future<BuildContext> pumpHost(WidgetTester tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox.expand();
          },
        ),
      ),
    );
    return context;
  }

  testWidgets('a slow wait shows a spinner until it ends', (tester) async {
    final context = await pumpHost(tester);
    final gate = Completer<int>();
    final result = runWithWaitIndicator(context, gate.future);

    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    gate.complete(7);
    expect(await result, 7);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('a quick wait shows nothing', (tester) async {
    final context = await pumpHost(tester);
    final result = runWithWaitIndicator(context, Future<int>.delayed(const Duration(milliseconds: 100), () => 1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(await result, 1);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('a failed wait removes the spinner and rethrows', (tester) async {
    final context = await pumpHost(tester);
    final gate = Completer<int>();
    final result = runWithWaitIndicator(context, gate.future);
    await tester.pump(const Duration(milliseconds: 400));

    gate.completeError(StateError('offline'));
    await expectLater(result, throwsStateError);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}
