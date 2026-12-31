import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/providers/catalog_sources_provider.dart';
import 'package:natchofin/providers/holyarrs_account_provider.dart';
import 'package:natchofin/screens/holyarrs/asks_screen.dart';
import 'package:natchofin/services/catalog/catalog_source.dart';
import 'package:natchofin/services/catalog/holyarrs_catalog_source.dart';
import 'package:natchofin/services/settings_service.dart';
import 'package:natchofin/theme/mono_theme.dart';
import 'package:natchofin/widgets/focusable_media_card.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/prefs.dart';

class _HolyArrsOnlySources extends CatalogSourcesProvider {
  _HolyArrsOnlySources(this.holyArrs);

  final HolyArrsCatalogSource? holyArrs;
  HolyArrsAccountProvider? account;

  @override
  List<CatalogSource> get connectedSources => [?holyArrs];

  @override
  bool get holyArrsNeedsSignIn => holyArrs == null;

  @override
  HolyArrsAccountProvider? get holyArrsAccount => account;
}

Map<String, dynamic> _ask(int tmdb, String name, String state) => {
  'id': tmdb,
  'kind': 'movie',
  'ref': 'tmdb:$tmdb',
  'name': name,
  'state': state,
};

HolyArrsCatalogSource _source(FutureOr<http.Response> Function() asks) =>
    HolyArrsCatalogSource((method, path, {Object? jsonBody, Map<String, String>? query}) async {
      if (path == '/api/v1/asks') return asks();
      return http.Response('{}', 404);
    });

Future<GlobalKey<AsksScreenState>> _pump(
  WidgetTester tester,
  HolyArrsCatalogSource? source, {
  bool settle = true,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1280, 720);
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
  });
  final sources = _HolyArrsOnlySources(source)..account = HolyArrsAccountProvider(baseUrl: 'https://holyarrs.test');
  addTearDown(sources.dispose);
  final key = GlobalKey<AsksScreenState>();
  await tester.pumpWidget(
    TranslationProvider(
      child: ChangeNotifierProvider<CatalogSourcesProvider>.value(
        value: sources,
        child: MaterialApp(
          theme: monoTheme(MonoPalette.dark),
          home: AsksScreen(key: key),
        ),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  return key;
}

void main() {
  setUpAll(() => LocaleSettings.setLocale(AppLocale.fr));
  tearDownAll(() => LocaleSettings.setLocaleSync(AppLocale.en));
  setUp(() async {
    resetSharedPreferencesForTest();
    await SettingsService.getInstance();
  });

  http.Response three() => http.Response(
    jsonEncode({
      'asks': [_ask(1, 'Pending', 'asked'), _ask(2, 'Approved', 'approved'), _ask(3, 'Declined', 'turned_down')],
    }),
    200,
  );

  testWidgets('every ask shows as a poster', (tester) async {
    await _pump(tester, _source(three));
    expect(find.byType(FocusableMediaCard), findsNWidgets(3));
  });

  testWidgets('the Pending filter keeps only pending asks', (tester) async {
    await _pump(tester, _source(three));
    // Le filtre, au-dessus des pastilles qui portent le même mot.
    await tester.tap(find.text(t.holyarrs.asks.pending).first);
    await tester.pumpAndSettle();
    expect(find.byType(FocusableMediaCard), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
  });

  testWidgets('the Approved filter also keeps available titles', (tester) async {
    await _pump(
      tester,
      _source(
        () => http.Response(
          jsonEncode({
            'asks': [_ask(1, 'Approved', 'approved'), _ask(2, 'Ready', 'available'), _ask(3, 'Pending', 'asked')],
          }),
          200,
        ),
      ),
    );
    await tester.tap(find.text(t.holyarrs.asks.approved));
    await tester.pumpAndSettle();
    expect(find.byType(FocusableMediaCard), findsNWidgets(2));
  });

  testWidgets('no asks says so', (tester) async {
    await _pump(tester, _source(() => http.Response(jsonEncode({'asks': []}), 200)));
    expect(find.text(t.holyarrs.asks.empty), findsOneWidget);
  });

  testWidgets('a failure offers a focused retry', (tester) async {
    var fail = true;
    final key = await _pump(tester, _source(() => fail ? http.Response('{"error":"broken"}', 500) : three()));
    expect(find.text(t.common.retry), findsOneWidget);
    key.currentState!.focusActiveTabIfReady();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'AsksRetry');

    fail = false;
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byType(FocusableMediaCard), findsNWidgets(3));
  });

  testWidgets('an expired session offers a focused Sign in again', (tester) async {
    final key = await _pump(tester, null);
    expect(find.text(t.holyarrs.sessionExpired), findsOneWidget);
    key.currentState!.focusActiveTabIfReady();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'AsksRetry');

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
  });

  testWidgets('focus asked for while loading lands on the first poster once loaded', (tester) async {
    final response = Completer<http.Response>();
    final key = await _pump(tester, _source(() => response.future), settle: false);
    key.currentState!.focusActiveTabIfReady();
    await tester.pump();

    response.complete(three());
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'AsksFirst');
  });

  testWidgets('Up from the first poster reaches the selected filter', (tester) async {
    final key = await _pump(tester, _source(three));
    key.currentState!.focusActiveTabIfReady();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'AsksFirst');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'AsksChipAll');
  });
}
