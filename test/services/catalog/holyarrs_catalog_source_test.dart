import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:natchofin/models/catalog/catalog_metadata.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/models/catalog/catalog_item.dart';
import 'package:natchofin/providers/holyarrs_account_provider.dart';
import 'package:natchofin/services/catalog/holyarrs_catalog_source.dart';
import 'package:natchofin/services/holyarrs/holyarrs_asks.dart';
import 'package:natchofin/services/holyarrs/holyarrs_auth_service.dart';

import '../holyarrs/holyarrs_test_server.dart';

Map<String, dynamic> _tile(String id, String name) => {
  'tmdb_id': id,
  'kind': 'movie',
  'name': name,
  'year': 2020,
  'poster': 'https://image.tmdb.org/t/p/w342/$id.jpg',
};

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<(HolyArrsCatalogSource, FakeHolyArrs)> signedIn() async {
    final server = FakeHolyArrs();
    server.exploreRoutes['/api/v1/explore/head'] = (_) => {
      'head': [
        {'id': 'top_services', 'type': 'top_services', 'title': 'Trending on streaming', 'items': []},
        {
          'id': 'trending',
          'type': 'trending',
          'title': 'Trending this week everywhere',
          'items': [
            _tile('1', 'One'),
            _tile('2', 'Two'),
            {'kind': 'artist', 'name': 'Band'},
          ],
        },
      ],
    };
    server.exploreRoutes['/api/v1/explore/new'] = (_) => {
      'rows': [
        {
          'id': 'np_series',
          'type': 'np_series',
          'title': 'First seasons',
          'items': [_tile('3', 'Three')],
        },
      ],
    };
    server.exploreRoutes['/api/v1/search/suggest'] = (r) => {
      'items': [
        {'kind': 'movie', 'name': 'Dune: Part Three', 'sub': 'Movie · 2026', 'tmdb': '1170608'},
      ],
      'q': r.url.queryParameters['q'],
    };
    server.exploreRoutes['/api/v1/metadata/movie/1'] = (_) => {
      ..._tile('1', 'One'),
      'runtime_minutes': 100,
      'people': [
        {'name': 'Actor', 'role': 'actor', 'character': 'Hero'},
      ],
      'similar': [_tile('9', 'Nine')],
    };
    final account = HolyArrsAccountProvider(
      auth: HolyArrsAuthService(clientFactory: server.client),
      baseUrl: 'https://holyarrs.invalid',
    );
    await account.signIn('alice', 'pw');
    return (HolyArrsCatalogSource(account.request, baseUrl: account.baseUrl), server);
  }

  test('rows come from the head then the new releases, empty ones left out', () async {
    final (source, _) = await signedIn();
    final hubs = await source.fetchHubs();

    expect(hubs.map((h) => h.id), ['trending', 'np_series']);
    expect(hubs.first.page.items.map((i) => i.title), ['One', 'Two']);
    expect((await source.fetchHub('np_series')).items.single.title, 'Three');
    expect(source.id, CatalogSourceId.holyarrs);
  });

  test('my asks come first, as their own row', () async {
    final (source, server) = await signedIn();
    server.rawRoutes['GET /api/v1/asks'] = (r) {
      expect(r.url.queryParameters['mine'], '1');
      return http.Response(
        jsonEncode({
          'asks': [
            {'id': 4, 'kind': 'movie', 'ref': 'tmdb:42', 'name': 'Asked', 'state': 'asked'},
          ],
        }),
        200,
      );
    };
    final hubs = await source.fetchHubs();

    expect(hubs.map((h) => h.id), ['my_asks', 'trending', 'np_series']);
    expect(hubs.first.title, t.holyarrs.ask.myAsks);
    expect(hubs.first.page.items.single.serverState?.request, CatalogRequestState.pending);
    expect((await source.fetchHub('my_asks')).items.single.title, 'Asked');
  });

  test('a tile already in the library reads as available', () async {
    final (source, server) = await signedIn();
    server.exploreRoutes['/api/v1/explore/head'] = (_) => {
      'head': [
        {
          'id': 'trending',
          'type': 'trending',
          'title': 'Trending',
          'items': [
            {..._tile('1', 'One'), 'owned': true},
          ],
        },
      ],
    };
    final hubs = await source.fetchHubs();
    expect(hubs.first.page.items.single.serverState?.availability, CatalogAvailability.available);
  });

  test('explore tiles carry the state of my asks', () async {
    final (source, server) = await signedIn();
    server.rawRoutes['GET /api/v1/asks'] = (_) => http.Response(
      jsonEncode({
        'asks': [
          {'id': 4, 'kind': 'movie', 'ref': 'tmdb:1', 'name': 'One', 'state': 'asked'},
          {'id': 5, 'kind': 'movie', 'ref': 'tmdb:2', 'name': 'Two', 'state': 'turned_down'},
        ],
      }),
      200,
    );
    final trending = (await source.fetchHubs()).firstWhere((h) => h.id == 'trending').page.items;
    expect(trending[0].serverState?.request, CatalogRequestState.pending);
    expect(trending[1].serverState?.request, CatalogRequestState.declined);
  });

  test('the server state of an ask beats the pending state remembered this session', () async {
    final (source, server) = await signedIn();
    server.rawRoutes['POST /api/v1/asks'] = (_) => http.Response('{"ask":{}}', 201);
    await source.ask(MediaKind.movie, 1);
    server.rawRoutes['GET /api/v1/asks'] = (_) => http.Response(
      jsonEncode({
        'asks': [
          {'id': 4, 'kind': 'movie', 'ref': 'tmdb:1', 'name': 'One', 'state': 'approved'},
        ],
      }),
      200,
    );
    final trending = (await source.fetchHubs()).firstWhere((h) => h.id == 'trending').page.items;
    expect(trending[0].serverState?.request, CatalogRequestState.approved);
  });

  test('explore tiles stay plain when my asks fail to load', () async {
    final (source, server) = await signedIn();
    server.rawRoutes['GET /api/v1/asks'] = (_) => http.Response('{"error":"broken"}', 500);
    final trending = (await source.fetchHubs()).firstWhere((h) => h.id == 'trending').page.items;
    expect(trending.map((i) => i.serverState), [null, null]);
  });

  test('asking a season sends only that season, the whole show sends none', () async {
    final (source, server) = await signedIn();
    final bodies = <Map<String, dynamic>>[];
    server.rawRoutes['POST /api/v1/asks'] = (r) {
      bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
      return http.Response('{"ask":{}}', 201);
    };
    await source.ask(MediaKind.show, 1399, seasons: [2]);
    await source.ask(MediaKind.show, 1399);
    expect(bodies[0], {
      'id': 'tmdb:1399',
      'kind': 'show',
      'seasons': [2],
    });
    expect(bodies[1], {'id': 'tmdb:1399', 'kind': 'show'});
  });

  test('a successful ask notifies the explore rows once', () async {
    final (source, server) = await signedIn();
    server.rawRoutes['POST /api/v1/asks'] = (_) => http.Response('{"ask":{}}', 201);
    var notified = 0;
    source.watchlistChanges.addListener(() => notified++);
    await source.ask(MediaKind.movie, 42);
    expect(notified, 1);
  });

  test('show seasons skip specials and tell which are already asked', () async {
    final (source, server) = await signedIn();
    server.exploreRoutes['/api/v1/metadata/show/1399'] = (_) => {
      'seasons': [
        {'number': 0, 'episode_count': 3},
        {'number': 1, 'episode_count': 10, 'year': 2011},
        {'number': 2, 'episode_count': 10},
      ],
      'ask': {
        'state': 'asked',
        'seasons': [1],
      },
    };
    final seasons = await source.fetchShowSeasons(1399);
    expect(seasons.seasons.map((s) => s.number), [1, 2]);
    expect(seasons.seasons.first.episodeCount, 10);
    expect(seasons.seasons.first.year, 2011);
    expect(seasons.isAsked(1), isTrue);
    expect(seasons.isAsked(2), isFalse);
    expect(seasons.wholeShowAsked, isFalse);

    server.exploreRoutes['/api/v1/metadata/show/1399'] = (_) => {
      'seasons': [
        {'number': 1, 'episode_count': 10},
      ],
      'ask': {'state': 'asked'},
    };
    final whole = await source.fetchShowSeasons(1399);
    expect(whole.wholeShowAsked, isTrue);
    expect(whole.isAsked(1), isTrue);

    server.exploreRoutes['/api/v1/metadata/show/1399'] = (_) => {
      'seasons': [
        {'number': 1, 'episode_count': 10},
      ],
      'ask': null,
    };
    final none = await source.fetchShowSeasons(1399);
    expect(none.asked, isNull);
    expect(none.isAsked(1), isFalse);
  });

  test('no asks, or asks failing to load, adds no row', () async {
    final (source, server) = await signedIn();
    server.rawRoutes['GET /api/v1/asks'] = (_) => http.Response(jsonEncode({'asks': []}), 200);
    expect((await source.fetchHubs()).map((h) => h.id), ['trending', 'np_series']);

    server.rawRoutes['GET /api/v1/asks'] = (_) => http.Response('{"error":"broken"}', 500);
    expect((await source.fetchHubs()).map((h) => h.id), ['trending', 'np_series']);
  });

  test('every request names the app language', () async {
    final (source, server) = await signedIn();
    await source.fetchHubs();
    final explore = server.requests.where((r) => r.url.path.startsWith('/api/v1/explore'));
    expect(explore, isNotEmpty);
    for (final r in explore) {
      expect(r.headers['accept-language'], isNotNull);
    }
  });

  test('search looks up movies and shows, exact titles first, and ignores one-letter queries', () async {
    final (source, server) = await signedIn();
    server.exploreRoutes['/api/v1/titles/lookup'] = (r) => {
      'movies': [
        {
          'name': 'Dune: Part Two',
          'year': 2024,
          'ids': {'tmdb': '693134'},
          'title_id': 4,
        },
        {
          'name': 'Dune',
          'year': 2021,
          'ids': {'tmdb': '438631'},
          'poster': 'https://image.tmdb.org/t/p/w500/d.jpg',
        },
        {
          'name': 'Hidden',
          'year': 2020,
          'ids': {'tmdb': '1'},
          'hidden': true,
        },
        {'name': 'No id', 'year': 2020, 'ids': {}},
      ],
    };
    server.exploreRoutes['/api/v1/shows/lookup'] = (r) => {
      'shows': [
        {
          'name': 'Dune: Prophecy',
          'year': 2024,
          'ids': {'tmdb': '90228'},
          'ask': {'state': 'asked'},
        },
        {
          'name': 'Düne',
          'year': 0,
          'ids': {'tvdb': '5'},
        },
      ],
    };
    expect(await source.search('d'), isEmpty);
    expect(server.requests.where((r) => r.url.path.endsWith('/lookup')), isEmpty);

    final found = await source.search('dune');
    expect(found.map((i) => i.title), ['Dune', 'Dune: Part Two', 'Dune: Prophecy']);
    expect(found.first.year, 2021);
    expect(found.first.posterUrl, 'https://image.tmdb.org/t/p/w500/d.jpg');
    expect(found[1].serverState?.availability, CatalogAvailability.available);
    expect(found[2].kind, MediaKind.show);
    expect(found[2].serverState?.request, CatalogRequestState.pending);
    expect(server.requests.last.url.queryParameters['term'], 'dune');
  });

  test('a title asked from the app reads as pending in later results', () async {
    final (source, server) = await signedIn();
    server.exploreRoutes['/api/v1/titles/lookup'] = (_) => {
      'movies': [
        {
          'name': 'Dune',
          'year': 2021,
          'ids': {'tmdb': '438631'},
        },
      ],
    };
    server.rawRoutes['POST /api/v1/asks'] = (_) => http.Response('{"ask":{}}', 201);
    expect((await source.search('dune')).single.serverState, isNull);

    expect(await source.ask(MediaKind.movie, 438631), isA<HolyArrsAskCreated>());
    expect((await source.search('dune')).single.serverState?.request, CatalogRequestState.pending);
  });

  test('asking a new season of an available show keeps it available', () async {
    final (source, server) = await signedIn();
    server.rawRoutes['POST /api/v1/asks'] = (_) => http.Response('{"ask":{}}', 201);
    const show = CatalogItem(
      source: CatalogSourceId.holyarrs,
      kind: MediaKind.show,
      title: 'Show',
      ids: CatalogItemIds(tmdb: 1399),
      serverState: CatalogServerState(availability: CatalogAvailability.available),
    );
    await source.ask(MediaKind.show, 1399, seasons: [3]);
    final state = source.withKnownAsk(show).serverState;
    expect(state?.availability, CatalogAvailability.available);
    expect(state?.request, CatalogRequestState.pending);
  });

  test('search keeps the movies when the shows lookup fails', () async {
    final (source, server) = await signedIn();
    server.exploreRoutes['/api/v1/titles/lookup'] = (_) => {
      'movies': [
        {
          'name': 'Dune',
          'year': 2021,
          'ids': {'tmdb': '438631'},
        },
      ],
    };
    server.failPath = '/api/v1/shows/lookup';
    expect((await source.search('dune')).single.title, 'Dune');
  });

  test('the detail adds cast and similar titles', () async {
    final (source, _) = await signedIn();
    final hubs = await source.fetchHubs();
    final detail = await source.fetchDetail(hubs.first.page.items.first);

    expect(detail.item.runtimeMinutes, 100);
    expect(detail.cast.single.secondary, 'Hero');
    expect(detail.related.single.title, 'Nine');
    expect(detail.item.kind, MediaKind.movie);
  });

  test('no watchlist', () async {
    final (source, _) = await signedIn();
    expect(source.supportsWatchlist, isFalse);
    expect(source.supportedRows, isEmpty);
  });

  test('a server error reads as a plain message, not a class name', () async {
    final (source, server) = await signedIn();
    server.exploreRoutes['/api/v1/explore/head'] = (_) => throw StateError('boom');
    server.exploreRoutes['/api/v1/explore/new'] = (_) => throw StateError('boom');
    server.failExplore = 500;

    final error = await source.fetchHubs().then<Object?>((_) => null, onError: (Object e) => e);
    expect(error, isNotNull);
    expect(error.toString(), isNot(contains('HolyArrs')));
    expect(error.toString(), isNot(contains('HTTP')));
    expect(error.toString(), t.holyarrs.exploreFailed(reason: t.holyarrs.errorUnreachable));
  });

  test('a selection still being built asks to try again instead of showing nothing', () async {
    final (source, server) = await signedIn();
    server.exploreRoutes['/api/v1/explore/head'] = (_) => {'building': true, 'head': []};
    server.exploreRoutes['/api/v1/explore/new'] = (_) => {'building': true, 'rows': []};

    await expectLater(source.fetchHubs(), throwsA(anything));
  });

  test('one failing endpoint does not hide the other one', () async {
    final (source, server) = await signedIn();
    server.failPath = '/api/v1/explore/new';

    final hubs = await source.fetchHubs();
    expect(hubs.map((h) => h.id), ['trending']);
  });

  test('rows resolve HolyArrs artwork against the server address', () async {
    final (source, server) = await signedIn();
    server.exploreRoutes['/api/v1/explore/head'] = (_) => {
      'head': [
        {
          'id': 'trending',
          'type': 'trending',
          'title': 'x',
          'items': [
            {..._tile('1', 'One'), 'poster': '/api/v1/artwork/1.jpg'},
          ],
        },
      ],
    };
    final hubs = await source.fetchHubs();
    expect(hubs.first.page.items.single.posterUrl, 'https://holyarrs.invalid/api/v1/artwork/1.jpg');
  });
}
