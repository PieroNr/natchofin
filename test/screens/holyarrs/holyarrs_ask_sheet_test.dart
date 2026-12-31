import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/models/catalog/catalog_item.dart';
import 'package:natchofin/providers/holyarrs_account_provider.dart';
import 'package:natchofin/screens/holyarrs/holyarrs_ask_sheet.dart';
import 'package:natchofin/services/catalog/holyarrs_catalog_source.dart';
import 'package:natchofin/services/holyarrs/holyarrs_asks.dart';
import 'package:natchofin/services/holyarrs/holyarrs_auth_service.dart';
import 'package:natchofin/services/holyarrs/holyarrs_messages.dart';
import 'package:natchofin/theme/mono_theme.dart';

import '../../services/holyarrs/holyarrs_test_server.dart';

http.Response _json(int code, Object body) =>
    http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json'});

const _movie = CatalogItem(
  source: CatalogSourceId.holyarrs,
  kind: MediaKind.movie,
  title: 'Iron Man',
  ids: CatalogItemIds(tmdb: 1726),
);

const _show = CatalogItem(
  source: CatalogSourceId.holyarrs,
  kind: MediaKind.show,
  title: 'Game of Thrones',
  ids: CatalogItemIds(tmdb: 1399),
);

Map<String, dynamic> _seasons({Object? ask}) => {
  'seasons': [
    {'number': 1, 'episode_count': 10, 'year': 2011},
    {'number': 2, 'episode_count': 10, 'year': 2012},
  ],
  'ask': ask,
};

Map<String, dynamic> _limit({int left = 7, bool fourK = true}) => {
  'movies': {'per_week': 10, 'used': 10 - left, 'left': left},
  'shows': {'per_week': 10, 'used': 0, 'left': 10},
  'four_k': {'movie': fourK, 'show': false},
};

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<(HolyArrsCatalogSource, FakeHolyArrs)> signedIn(WidgetTester tester) async {
    final server = FakeHolyArrs();
    final account = HolyArrsAccountProvider(
      auth: HolyArrsAuthService(clientFactory: server.client),
      baseUrl: 'https://holyarrs.invalid',
    );
    await tester.runAsync(() => account.signIn('alice', 'pw'));
    return (HolyArrsCatalogSource(account.request, baseUrl: account.baseUrl), server);
  }

  Future<Future<HolyArrsAskResult?>> open(
    WidgetTester tester,
    HolyArrsCatalogSource source, {
    CatalogItem item = _movie,
  }) async {
    late Future<HolyArrsAskResult?> result;
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: monoTheme(MonoPalette.dark),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => result = showHolyArrsAskSheet(context, source: source, item: item),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('shows the weekly quota and sends the ask', (tester) async {
    final (source, server) = await signedIn(tester);
    server.rawRoutes['GET /api/v1/asks/limit'] = (_) => _json(200, _limit());
    http.Request? sent;
    server.rawRoutes['POST /api/v1/asks'] = (r) {
      sent = r;
      return _json(201, {'ask': {}});
    };
    final result = await open(tester, source);

    expect(find.text(t.holyarrs.ask.title(title: 'Iron Man')), findsOneWidget);
    expect(find.text(t.holyarrs.ask.leftMovies(left: 7, perWeek: 10)), findsOneWidget);
    expect(find.text(t.holyarrs.ask.fourK), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, t.holyarrs.ask.confirm));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(await result, isA<HolyArrsAskCreated>());
    expect(jsonDecode(sent!.body), {'id': 'tmdb:1726', 'kind': 'movie'});
  });

  testWidgets('the remote climbs from Ask to the quality choice and asks in 4K', (tester) async {
    final (source, server) = await signedIn(tester);
    server.rawRoutes['GET /api/v1/asks/limit'] = (_) => _json(200, _limit());
    http.Request? sent;
    server.rawRoutes['POST /api/v1/asks'] = (r) {
      sent = r;
      return _json(201, {'ask': {}});
    };
    final result = await open(tester, source);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'holyarrs_ask_confirm');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    final chip = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<ChoiceChip>();
    expect(chip, isNotNull, reason: 'Up from Ask lands on a quality choice');

    // Aller sur 4K quel que soit le choix atteint, puis le prendre.
    if ((chip!.label as Text).data != t.holyarrs.ask.fourK) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    final fourK = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<ChoiceChip>();
    expect((fourK?.label as Text?)?.data, t.holyarrs.ask.fourK);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'holyarrs_ask_confirm');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(await result, isA<HolyArrsAskCreated>());
    expect(jsonDecode(sent!.body), {'id': 'tmdb:1726', 'kind': 'movie', 'four_k': true});
  });

  testWidgets('an exhausted quota cannot be asked for', (tester) async {
    final (source, server) = await signedIn(tester);
    server.rawRoutes['GET /api/v1/asks/limit'] = (_) => _json(200, _limit(left: 0, fourK: false));
    await open(tester, source);

    expect(find.text(t.holyarrs.ask.exhausted(perWeek: 10)), findsOneWidget);
    expect(find.text(t.holyarrs.ask.fourK), findsNothing);
    final confirm = tester.widget<FilledButton>(find.widgetWithText(FilledButton, t.holyarrs.ask.confirm));
    expect(confirm.onPressed, isNull);
  });

  Future<List<Object?>> sentBodies(FakeHolyArrs server) async {
    final bodies = <Object?>[];
    server.rawRoutes['POST /api/v1/asks'] = (r) {
      bodies.add(jsonDecode(r.body));
      return _json(201, {'ask': {}});
    };
    return bodies;
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
  }

  testWidgets('a show offers the whole show first and OK asks for all of it', (tester) async {
    final (source, server) = await signedIn(tester);
    server.rawRoutes['GET /api/v1/asks/limit'] = (_) => _json(200, _limit());
    server.exploreRoutes['/api/v1/metadata/show/1399'] = (_) => _seasons();
    final bodies = await sentBodies(server);
    final result = await open(tester, source, item: _show);

    expect(find.text(t.holyarrs.ask.wholeShow), findsOneWidget);
    expect(find.text(t.holyarrs.ask.season(n: 1)), findsOneWidget);
    expect(find.text(t.holyarrs.ask.season(n: 2)), findsOneWidget);

    // Le focus est sur Demander : un seul OK envoie.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(tester);

    expect(await result, isA<HolyArrsAskCreated>());
    expect(bodies, [
      {'id': 'tmdb:1399', 'kind': 'show'},
    ]);
  });

  testWidgets('picking one season asks only for it', (tester) async {
    final (source, server) = await signedIn(tester);
    server.rawRoutes['GET /api/v1/asks/limit'] = (_) => _json(200, _limit());
    server.exploreRoutes['/api/v1/metadata/show/1399'] = (_) => _seasons();
    final bodies = await sentBodies(server);
    await open(tester, source, item: _show);

    await tester.tap(find.text(t.holyarrs.ask.season(n: 2)));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, t.holyarrs.ask.confirm));
    await settle(tester);

    expect(bodies, [
      {
        'id': 'tmdb:1399',
        'kind': 'show',
        'seasons': [2],
      },
    ]);
  });

  testWidgets('an already asked season reads as requested and cannot be picked', (tester) async {
    final (source, server) = await signedIn(tester);
    server.rawRoutes['GET /api/v1/asks/limit'] = (_) => _json(200, _limit());
    server.exploreRoutes['/api/v1/metadata/show/1399'] = (_) => _seasons(
      ask: {
        'state': 'asked',
        'seasons': [1],
      },
    );
    final bodies = await sentBodies(server);
    await open(tester, source, item: _show);

    expect(find.text(t.holyarrs.ask.alreadyAsked), findsOneWidget);
    await tester.tap(find.text(t.holyarrs.ask.season(n: 1)));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, t.holyarrs.ask.confirm));
    await settle(tester);

    expect(bodies, [
      {'id': 'tmdb:1399', 'kind': 'show'},
    ]);
  });

  testWidgets('a show already asked as a whole cannot be asked again', (tester) async {
    final (source, server) = await signedIn(tester);
    server.rawRoutes['GET /api/v1/asks/limit'] = (_) => _json(200, _limit());
    server.exploreRoutes['/api/v1/metadata/show/1399'] = (_) => _seasons(ask: {'state': 'asked'});
    await open(tester, source, item: _show);

    final confirm = tester.widget<FilledButton>(find.widgetWithText(FilledButton, t.holyarrs.ask.confirm));
    expect(confirm.onPressed, isNull);
    expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('holyarrs_ask_confirm'));
  });

  testWidgets('Ask waits for the seasons before taking focus', (tester) async {
    final seasons = Completer<http.Response>();
    final source = HolyArrsCatalogSource((method, path, {Object? jsonBody, Map<String, String>? query}) async {
      if (path == '/api/v1/asks/limit') return _json(200, _limit());
      if (path == '/api/v1/metadata/show/1399') return seasons.future;
      return _json(404, {});
    });
    await open(tester, source, item: _show);
    expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('holyarrs_ask_confirm'));
    final confirm = find.descendant(of: find.byType(Dialog), matching: find.byType(FilledButton));
    expect(tester.widget<FilledButton>(confirm.last).onPressed, isNull);

    seasons.complete(_json(200, _seasons()));
    await settle(tester);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'holyarrs_ask_confirm');
  });

  testWidgets('an exhausted quota tells when the next ask frees up', (tester) async {
    final (source, server) = await signedIn(tester);
    final retryAt = DateTime.utc(2026, 12, 1, 14);
    server.rawRoutes['GET /api/v1/asks/limit'] = (_) => _json(200, {
      'movies': {'per_week': 10, 'used': 10, 'left': 0, 'retry_at': retryAt.toIso8601String()},
      'shows': {'per_week': 10, 'used': 0, 'left': 10},
    });
    await open(tester, source);

    expect(find.text(t.holyarrs.ask.exhaustedUntil(perWeek: 10, date: formatAskRetryDate(retryAt))), findsOneWidget);
  });

  testWidgets('seasons failing to load still allow asking for the whole show', (tester) async {
    final (source, server) = await signedIn(tester);
    server.rawRoutes['GET /api/v1/asks/limit'] = (_) => _json(200, _limit());
    server.rawRoutes['GET /api/v1/metadata/show/1399'] = (_) => _json(500, {'error': 'broken'});
    final bodies = await sentBodies(server);
    await open(tester, source, item: _show);

    expect(find.text(t.holyarrs.ask.wholeShow), findsOneWidget);
    expect(find.text(t.holyarrs.ask.season(n: 1)), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, t.holyarrs.ask.confirm));
    await settle(tester);
    expect(bodies, hasLength(1));
  });

  testWidgets('a movie offers no seasons', (tester) async {
    final (source, server) = await signedIn(tester);
    server.rawRoutes['GET /api/v1/asks/limit'] = (_) => _json(200, _limit());
    await open(tester, source);
    expect(find.text(t.holyarrs.ask.wholeShow), findsNothing);
  });
}
