import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/services/holyarrs/holyarrs_catalog_mapper.dart';
import 'package:http/http.dart' as http;
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/models/catalog/catalog_metadata.dart';
import 'package:natchofin/providers/holyarrs_account_provider.dart';
import 'package:natchofin/services/catalog/holyarrs_catalog_source.dart';
import 'package:natchofin/services/holyarrs/holyarrs_asks.dart';
import 'package:natchofin/services/holyarrs/holyarrs_auth_service.dart';

import '../holyarrs/holyarrs_test_server.dart';

http.Response _json(int code, Object body) =>
    http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json'});

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<(HolyArrsCatalogSource, FakeHolyArrs)> signedIn() async {
    final server = FakeHolyArrs();
    final account = HolyArrsAccountProvider(
      auth: HolyArrsAuthService(clientFactory: server.client),
      baseUrl: 'https://holyarrs.invalid',
    );
    await account.signIn('alice', 'pw');
    return (HolyArrsCatalogSource(account.request, baseUrl: account.baseUrl), server);
  }

  test('the weekly limits are read per kind', () async {
    final (source, server) = await signedIn();
    server.rawRoutes['GET /api/v1/asks/limit'] = (_) => _json(200, {
      'no_limit': false,
      'movies': {'per_week': 10, 'used': 3, 'left': 7, 'no_limit': false},
      'shows': {'per_week': 5, 'used': 5, 'left': 0, 'no_limit': false},
      'four_k': {'movie': true, 'show': false},
    });

    final limit = await source.fetchAskLimit();
    expect(limit.forKind(MediaKind.movie).left, 7);
    expect(limit.forKind(MediaKind.show).left, 0);
    expect(limit.forKind(MediaKind.show).perWeek, 5);
    expect(limit.fourKOffered(MediaKind.movie), isTrue);
    expect(limit.fourKOffered(MediaKind.show), isFalse);
  });

  group('ask', () {
    test('sends the TMDB id and kind, with CSRF', () async {
      final (source, server) = await signedIn();
      http.Request? sent;
      server.rawRoutes['POST /api/v1/asks'] = (r) {
        sent = r;
        return _json(201, {
          'ask': {'id': 4, 'state': 'asked'},
        });
      };

      final result = await source.ask(MediaKind.show, 90228, fourK: true);
      expect(result, isA<HolyArrsAskCreated>());
      expect(jsonDecode(sent!.body), {'id': 'tmdb:90228', 'kind': 'show', 'four_k': true});
      expect(sent!.headers['x-csrf-token'], isNotEmpty);
    });

    test('already asked or joined', () async {
      final (source, server) = await signedIn();
      server.rawRoutes['POST /api/v1/asks'] = (_) => _json(200, {'ask': {}, 'already': true});
      expect(await source.ask(MediaKind.movie, 1), isA<HolyArrsAskAlready>());
    });

    test('already in the library', () async {
      final (source, server) = await signedIn();
      server.rawRoutes['POST /api/v1/asks'] = (_) => _json(409, {'error': 'in library', 'title_id': 6});
      expect(await source.ask(MediaKind.movie, 1), isA<HolyArrsAskInLibrary>());
    });

    test('weekly limit reached', () async {
      final (source, server) = await signedIn();
      server.rawRoutes['POST /api/v1/asks'] = (_) =>
          _json(429, {'error': 'limit', 'per_week': 10, 'retry_at': '2026-12-01T10:00:00Z', 'kind': 'movie'});
      final result = await source.ask(MediaKind.movie, 1);
      expect(result, isA<HolyArrsAskLimitReached>().having((r) => r.perWeek, 'perWeek', 10));
    });

    test('anything else is refused with no server text shown', () async {
      final (source, server) = await signedIn();
      server.rawRoutes['POST /api/v1/asks'] = (_) => _json(403, {'error': 'above your age limit'});
      expect(await source.ask(MediaKind.movie, 1), isA<HolyArrsAskRefused>());
    });
  });

  test('my asks become catalog items with their state', () async {
    final (source, server) = await signedIn();
    server.rawRoutes['GET /api/v1/asks'] = (r) {
      expect(r.url.queryParameters['mine'], '1');
      return _json(200, {
        'asks': [
          {'id': 1, 'kind': 'movie', 'ref': 'tmdb:1726', 'name': 'Iron Man', 'year': 2008, 'state': 'asked'},
          {'id': 2, 'kind': 'show', 'ref': 'tvdb:81189', 'name': 'No TMDB', 'state': 'asked'},
          {'id': 3, 'kind': 'artist', 'ref': 'mbid:x', 'name': 'Band', 'state': 'asked'},
        ],
      });
    };

    final asks = await source.fetchMyAsks();
    expect(asks.single.title, 'Iron Man');
    expect(asks.single.ids.tmdb, 1726);
    expect(asks.single.serverState?.request, CatalogRequestState.pending);
  });

  test('ready asks ask the server for my available asks only, marked ready', () async {
    final (source, server) = await signedIn();
    server.rawRoutes['GET /api/v1/asks'] = (r) {
      expect(r.url.queryParameters['mine'], '1');
      expect(r.url.queryParameters['state'], 'available');
      return _json(200, {
        'asks': [
          {'id': 1, 'kind': 'movie', 'ref': 'tmdb:1726', 'name': 'Iron Man', 'year': 2008, 'state': 'available'},
        ],
      });
    };

    final ready = await source.fetchReadyAsks();
    expect(ready.single.title, 'Iron Man');
    expect(ready.single.serverState?.availability, CatalogAvailability.available);
    expect(ready.single.serverState?.askReady, isTrue);
  });

  test('an available ask in my asks is marked ready, a library title is not', () async {
    final (source, server) = await signedIn();
    server.rawRoutes['GET /api/v1/asks'] = (_) => _json(200, {
      'asks': [
        {'id': 1, 'kind': 'movie', 'ref': 'tmdb:1726', 'name': 'Iron Man', 'state': 'available'},
        {'id': 2, 'kind': 'movie', 'ref': 'tmdb:10138', 'name': 'Iron Man 2', 'state': 'approved'},
      ],
    });
    final asks = await source.fetchMyAsks();
    expect(asks.map((a) => a.serverState?.askReady), [true, false]);
    expect(holyArrsServerState({'in_library': true})?.askReady, isFalse);
  });
}
