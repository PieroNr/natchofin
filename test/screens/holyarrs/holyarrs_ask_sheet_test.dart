import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/models/catalog/catalog_item.dart';
import 'package:plezy/providers/holyarrs_account_provider.dart';
import 'package:plezy/screens/holyarrs/holyarrs_ask_sheet.dart';
import 'package:plezy/services/catalog/holyarrs_catalog_source.dart';
import 'package:plezy/services/holyarrs/holyarrs_asks.dart';
import 'package:plezy/services/holyarrs/holyarrs_auth_service.dart';
import 'package:plezy/theme/mono_theme.dart';

import '../../services/holyarrs/holyarrs_test_server.dart';

http.Response _json(int code, Object body) =>
    http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json'});

const _movie = CatalogItem(
  source: CatalogSourceId.holyarrs,
  kind: MediaKind.movie,
  title: 'Iron Man',
  ids: CatalogItemIds(tmdb: 1726),
);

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

  Future<Future<HolyArrsAskResult?>> open(WidgetTester tester, HolyArrsCatalogSource source) async {
    late Future<HolyArrsAskResult?> result;
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: monoTheme(MonoPalette.dark),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => result = showHolyArrsAskSheet(context, source: source, item: _movie),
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

  testWidgets('an exhausted quota cannot be asked for', (tester) async {
    final (source, server) = await signedIn(tester);
    server.rawRoutes['GET /api/v1/asks/limit'] = (_) => _json(200, _limit(left: 0, fourK: false));
    await open(tester, source);

    expect(find.text(t.holyarrs.ask.exhausted(perWeek: 10)), findsOneWidget);
    expect(find.text(t.holyarrs.ask.fourK), findsNothing);
    final confirm = tester.widget<FilledButton>(find.widgetWithText(FilledButton, t.holyarrs.ask.confirm));
    expect(confirm.onPressed, isNull);
  });
}
