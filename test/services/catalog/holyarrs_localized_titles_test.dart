import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/models/catalog/catalog_item.dart';
import 'package:natchofin/providers/holyarrs_account_provider.dart';
import 'package:natchofin/services/catalog/catalog_title_localizer.dart';
import 'package:natchofin/services/catalog/holyarrs_catalog_source.dart';
import 'package:natchofin/services/holyarrs/holyarrs_auth_service.dart';

import '../holyarrs/holyarrs_test_server.dart';

const _french = {1: 'Sœurs de sort', 2: 'Dune : Deuxième partie', 9: 'Les Neuf'};

void main() {
  late Directory dir;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('titres');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<(HolyArrsCatalogSource, FakeHolyArrs)> signedIn({CatalogTitleLookup? lookup}) async {
    final server = FakeHolyArrs();
    server.exploreRoutes['/api/v1/explore/head'] = (_) => {
      'head': [
        {
          'id': 'trending',
          'type': 'trending',
          'title': 'Trending',
          'items': [
            {'tmdb_id': '1', 'kind': 'movie', 'name': 'Steps', 'year': 2026},
            {'tmdb_id': '3', 'kind': 'movie', 'name': 'Unknown', 'year': 2020},
          ],
        },
      ],
    };
    server.exploreRoutes['/api/v1/explore/new'] = (_) => {'rows': []};
    server.exploreRoutes['/api/v1/metadata/movie/1'] = (_) => {
      'tmdb_id': '1',
      'kind': 'movie',
      'name': 'Steps',
      'similar': [
        {'tmdb_id': '9', 'kind': 'movie', 'name': 'Nine'},
      ],
    };
    final account = HolyArrsAccountProvider(
      auth: HolyArrsAuthService(clientFactory: server.client),
      baseUrl: 'https://holyarrs.invalid',
    );
    await account.signIn('alice', 'pw');
    final source = HolyArrsCatalogSource(
      account.request,
      baseUrl: account.baseUrl,
      titles: CatalogTitleLocalizer(
        lookup: lookup ?? (_, tmdb, _) async => _french[tmdb] == null ? null : CatalogLocalizedText(_french[tmdb]!),
        language: () => 'fr',
        cacheFile: () async => File('${dir.path}/titles.json'),
      ),
    );
    return (source, server);
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

  test('the rows show at once, then announce their French titles a single time', () async {
    final (source, _) = await signedIn();
    var changes = 0;
    source.watchlistChanges.addListener(() => changes++);

    expect((await source.fetchHubs()).single.page.items.first.title, 'Steps');
    await settle();
    expect(changes, 1);

    final items = (await source.fetchHubs()).single.page.items;
    expect(items.map((i) => i.title), ['Sœurs de sort', 'Unknown']);
    expect(items.first.altTitles, ['Steps']);
    expect((await source.fetchHub('trending')).items.first.title, 'Sœurs de sort');
    await settle();
    expect(changes, 1, reason: 'a title without translation must not reload the rows for ever');
  });

  test('a search puts the exact title first, French or original', () async {
    final (source, server) = await signedIn();
    server.exploreRoutes['/api/v1/titles/lookup'] = (_) => {
      'movies': [
        {
          'ids': {'tmdb': 3},
          'name': 'Baby Steps',
        },
        {
          'ids': {'tmdb': 1},
          'name': 'Steps',
        },
      ],
    };
    server.exploreRoutes['/api/v1/shows/lookup'] = (_) => {'shows': []};

    expect((await source.search('soeurs de sort')).map((i) => i.title), ['Sœurs de sort', 'Baby Steps']);
    expect((await source.search('steps')).map((i) => i.title), ['Sœurs de sort', 'Baby Steps']);
  });

  test('suggestions, the detail and its related titles are in French', () async {
    final (source, server) = await signedIn();
    server.exploreRoutes['/api/v1/search/suggest'] = (_) => {
      'items': [
        {'kind': 'movie', 'name': 'Dune: Part Two', 'tmdb': '2'},
      ],
    };
    expect((await source.suggest('dune')).single.title, 'Dune : Deuxième partie');

    final detail = await source.fetchDetail(
      const CatalogItem(
        source: CatalogSourceId.holyarrs,
        kind: MediaKind.movie,
        title: 'Steps',
        ids: CatalogItemIds(tmdb: 1),
      ),
    );
    expect(detail.item.title, 'Sœurs de sort');
    expect(detail.related.single.title, 'Les Neuf');
  });

  test('my asks are in French', () async {
    final (source, server) = await signedIn();
    server.rawRoutes['GET /api/v1/asks'] = (_) => http.Response(
      jsonEncode({
        'asks': [
          {'id': 4, 'kind': 'movie', 'ref': 'tmdb:1', 'name': 'Steps', 'state': 'asked'},
        ],
      }),
      200,
    );
    final item = (await source.fetchMyAsks()).single;
    expect(item.title, 'Sœurs de sort');
    expect(item.serverState, isNotNull);
  });

  test('a silent Jellyfin delays a search only briefly', () async {
    final (source, server) = await signedIn(lookup: (_, _, _) => Completer<CatalogLocalizedText?>().future);
    server.exploreRoutes['/api/v1/titles/lookup'] = (_) => {
      'movies': [
        {
          'ids': {'tmdb': 1},
          'name': 'Steps',
        },
      ],
    };
    server.exploreRoutes['/api/v1/shows/lookup'] = (_) => {'shows': []};
    final watch = Stopwatch()..start();
    expect((await source.search('steps')).single.title, 'Steps');
    expect(watch.elapsed, lessThan(const Duration(seconds: 4)));
  });
}
