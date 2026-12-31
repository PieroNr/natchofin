import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/models/catalog/catalog_metadata.dart';
import 'package:natchofin/services/catalog/holyarrs_catalog_source.dart';

void main() {
  test('suggestions keep movies and shows from two characters, with their state', () async {
    final queries = <Map<String, String>?>[];
    final source = HolyArrsCatalogSource((method, path, {Object? jsonBody, Map<String, String>? query}) async {
      expect(path, '/api/v1/search/suggest');
      queries.add(query);
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'items': [
              {'kind': 'movie', 'name': 'Dune', 'sub': 'Film · 2021', 'tmdb': '438631', 'state': 'have'},
              {'kind': 'show', 'name': 'Dune: Prophecy', 'tmdb': '90228', 'state': 'asked'},
              {'kind': 'person', 'name': 'Denis Villeneuve', 'person_id': '137427'},
              {'kind': 'movie', 'name': 'Library only'},
            ],
          }),
        ),
        200,
      );
    });

    expect(await source.suggest('d'), isEmpty);
    expect(queries, isEmpty);

    final items = await source.suggest(' du ');
    expect(queries.single, {'q': 'du', 'kind': 'all'});
    expect(items.map((i) => (i.title, i.kind, i.year)), [
      ('Dune', MediaKind.movie, 2021),
      ('Dune: Prophecy', MediaKind.show, null),
    ]);
    expect(items[0].serverState?.availability, CatalogAvailability.available);
    expect(items[1].serverState?.request, CatalogRequestState.pending);
  });
}
