import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/services/jellyfin_client.dart';

import '../test_helpers/backend_client_fixtures.dart';

void main() {
  (JellyfinClient, List<http.Request>) clientAnswering(Object? body, {int status = 200}) {
    final requests = <http.Request>[];
    final client = JellyfinClient.forTesting(
      connection: testJellyfinConnection(),
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    );
    addTearDown(client.close);
    return (client, requests);
  }

  test('asks the server for the title TMDB gives in a language', () async {
    final (client, requests) = clientAnswering([
      {
        'Name': 'Sœurs de sort',
        'ProviderIds': {'Tmdb': '42'},
      },
    ]);

    expect(
      (await client.fetchLocalizedText(MediaKind.movie, 42, language: 'fr', country: 'FR'))?.name,
      'Sœurs de sort',
    );

    final request = requests.single;
    expect(request.method, 'POST');
    expect(request.url.path, '/Items/RemoteSearch/Movie');
    final info = (jsonDecode(request.body) as Map<String, dynamic>)['SearchInfo'] as Map<String, dynamic>;
    expect(info['ProviderIds'], {'Tmdb': '42'});
    expect(info['MetadataLanguage'], 'fr');
    expect(info['MetadataCountryCode'], 'FR');
  });

  test('a show goes through the series search', () async {
    final (client, requests) = clientAnswering([
      {
        'Name': 'Le Bureau',
        'ProviderIds': {'Tmdb': 7},
      },
    ]);
    expect((await client.fetchLocalizedText(MediaKind.show, 7, language: 'fr'))?.name, 'Le Bureau');
    expect(requests.single.url.path, '/Items/RemoteSearch/Series');
  });

  test('another title than the one asked for is not taken', () async {
    final (client, _) = clientAnswering([
      {
        'Name': 'Autre',
        'ProviderIds': {'Tmdb': '8'},
      },
    ]);
    expect(await client.fetchLocalizedText(MediaKind.movie, 42, language: 'fr'), isNull);
  });

  test('a refusal is an error, not an unknown title', () async {
    final (client, _) = clientAnswering({}, status: 403);
    await expectLater(client.fetchLocalizedText(MediaKind.movie, 42, language: 'fr'), throwsA(anything));
  });

  test('the overview in that language comes with the title', () async {
    final (client, _) = clientAnswering([
      {
        'Name': 'Dune : Deuxième partie',
        'Overview': 'Le voyage mythique de Paul Atréides.',
        'ProviderIds': {'Tmdb': '42'},
      },
    ]);
    final text = await client.fetchLocalizedText(MediaKind.movie, 42, language: 'fr');
    expect(text?.name, 'Dune : Deuxième partie');
    expect(text?.overview, 'Le voyage mythique de Paul Atréides.');
  });

  test('a title without an overview has none', () async {
    final (client, _) = clientAnswering([
      {
        'Name': 'Le Bureau',
        'Overview': null,
        'ProviderIds': {'Tmdb': '42'},
      },
    ]);
    expect((await client.fetchLocalizedText(MediaKind.movie, 42, language: 'fr'))?.overview, isNull);
  });
}
