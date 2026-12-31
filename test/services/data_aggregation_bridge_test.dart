import 'dart:async';
import 'dart:convert';
import 'package:plezy/media/ids.dart';

import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plezy/connection/connection.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/exceptions/media_server_exceptions.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/media/media_library.dart';
import 'package:plezy/media/media_hub.dart';
import 'package:plezy/media/server_capabilities.dart';
import 'package:plezy/media/media_person.dart';
import 'package:plezy/media/media_server_client.dart';
import 'package:plezy/media/media_item.dart';
import 'package:plezy/media/search_hit.dart';
import 'package:plezy/services/data_aggregation_service.dart';
import 'package:plezy/services/jellyfin_client.dart';
import 'package:plezy/services/jellyfin_api_cache.dart';
import 'package:plezy/services/multi_server_manager.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/utils/media_hub_ordering.dart';
import 'package:plezy/utils/media_server_http_client.dart';
import 'package:plezy/utils/media_server_timeouts.dart';

import '../test_helpers/backend_client_fixtures.dart';
import '../test_helpers/media_items.dart';
import '../test_helpers/prefs.dart';

JellyfinConnection _conn() => testJellyfinConnection(
  userName: 'edde',
  accessToken: 'tok-abc',
  deviceId: 'dev-xyz',
  createdAt: DateTime.fromMillisecondsSinceEpoch(0),
);

http.Response _json(Object body) => http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});

/// Minimal client with independently configurable library and search outcomes.
/// A `hang*` leg never answers until its abort fires, like a server that
/// accepted the connection and stopped responding.
class _LibrariesClient implements MediaServerClient {
  _LibrariesClient(
    this.serverId, {
    this.error,
    this.libraries = const [],
    this.searchError,
    this.searchResults = const [],
    this.peopleError,
    // ignore: unused_element_parameter
    this.peopleResults = const [],
    this.hangLibraries = false,
    this.hangSearch = false,
    this.hangPeople = false,
  });

  @override
  final ServerId serverId;

  @override
  final String serverName = 'Server';

  final Object? error;
  final List<MediaLibrary> libraries;
  final Object? searchError;
  final List<MediaItem> searchResults;
  final Object? peopleError;
  final List<MediaPerson> peopleResults;
  final bool hangLibraries;
  final bool hangSearch;
  final bool hangPeople;
  Set<String>? lastExcludedLibraryIds;
  Set<String>? lastPeopleExcludedLibraryIds;
  AbortController? lastSearchAbort;
  AbortController? lastPeopleAbort;

  static Future<void> _hangUntilAborted(AbortController? abort) async {
    await (abort?.trigger ?? Completer<void>().future);
    abort!.throwIfAborted();
  }

  @override
  Future<List<MediaLibrary>> fetchLibraries() async {
    if (hangLibraries) await Completer<void>().future;
    if (error != null) throw error!;
    return libraries;
  }

  @override
  Future<List<MediaItem>> searchItems(
    String query, {
    int limit = 100,
    AbortController? abort,
    Set<String> excludedLibraryIds = const {},
  }) async {
    lastExcludedLibraryIds = excludedLibraryIds;
    lastSearchAbort = abort;
    if (hangSearch) await _hangUntilAborted(abort);
    abort?.throwIfAborted();
    if (searchError != null) throw searchError!;
    return searchResults;
  }

  @override
  Future<List<MediaPerson>> searchPeople(
    String query, {
    int limit = defaultPeopleSearchLimit,
    AbortController? abort,
    Set<String> excludedLibraryIds = const {},
  }) async {
    lastPeopleExcludedLibraryIds = excludedLibraryIds;
    lastPeopleAbort = abort;
    if (hangPeople) await _hangUntilAborted(abort);
    abort?.throwIfAborted();
    if (peopleError != null) throw peopleError!;
    return peopleResults;
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Hit identities in rank order: a title's id, or `person:<id>`.
List<String> _hitIds(SearchAggregationResult result) => [
  for (final hit in result.hits)
    switch (hit) {
      MediaSearchHit(:final item) => item.id,
      PersonSearchHit(:final person) => 'person:${person.id}',
    },
];

/// Per-library hub client whose fetches are held open individually, so a test
/// can observe exactly when the fan-out starts each library.
class _GatedHubsClient implements MediaServerClient {
  _GatedHubsClient(this.libraries);

  final List<MediaLibrary> libraries;
  final started = <String>[];
  final _gates = <String, Completer<List<MediaHub>>>{};

  void complete(String libraryId) {
    _gates[libraryId]!.complete([
      MediaHub(
        id: '$libraryId.recent',
        title: libraryId,
        type: 'mixed',
        items: const [],
        size: 0,
        libraryId: libraryId,
      ),
    ]);
  }

  @override
  ServerId get serverId => ServerId('server-1');

  @override
  String get serverName => 'Server';

  @override
  ServerCapabilities get capabilities => ServerCapabilities.jellyfin;

  @override
  Future<List<MediaLibrary>> fetchLibraries() async => libraries;

  @override
  Future<List<MediaHub>> fetchLibraryHubs(
    String libraryId, {
    String? libraryName,
    int limit = defaultHubPreviewLimit,
    bool includePlaybackHubs = true,
    MediaKind? libraryKind,
    HubFetchDiagnostics? diagnostics,
  }) {
    started.add(libraryId);
    return (_gates[libraryId] = Completer<List<MediaHub>>()).future;
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Covers the remaining cross-server [DataAggregationService] fan-out surface;
/// single-server calls now go through the per-server client context.
void main() {
  late AppDatabase db;
  late MultiServerManager manager;
  late DataAggregationService service;

  setUp(() {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    JellyfinApiCache.initialize(db);
    manager = MultiServerManager();
    service = DataAggregationService(manager);
  });

  tearDown(() async {
    manager.dispose();
    await db.close();
  });

  group('DataAggregationService cross-server aggregation', () {
    test('getMediaLibrariesFromAllServers returns empty when no clients connected', () async {
      final result = await service.getMediaLibrariesFromAllServers();
      expect(result.libraries, isEmpty);
      expect(result.succeededServerIds, isEmpty);
    });
    test('per-library hub fan-out refills a free slot instead of waiting for the batch', () async {
      // Old shape: batches of three separated by `Future.wait`, so the 4th
      // library could not start until ALL of the first three had answered and
      // one slow row stalled every row queued behind it (#1784). A sliding
      // window keeps the same peak concurrency with no head-of-line blocking.
      final client = _GatedHubsClient([
        for (var i = 1; i <= 4; i++)
          MediaLibrary(
            id: 'lib-$i',
            backend: MediaBackend.jellyfin,
            title: 'Library $i',
            kind: MediaKind.movie,
            serverId: ServerId('server-1'),
          ),
      ]);
      manager.debugRegisterClientForTesting(client);

      final pending = service.getHubsFromAllServers(useGlobalHubs: false, includePlaybackHubs: false);
      await pumpEventQueue();

      expect(client.started, ['lib-1', 'lib-2', 'lib-3'], reason: 'concurrency stays at 3');

      // Free exactly one slot. The 4th library must take it immediately, while
      // its two batch-mates are still in flight.
      client.complete('lib-1');
      await pumpEventQueue();

      expect(client.started, ['lib-1', 'lib-2', 'lib-3', 'lib-4']);

      // Finish out of order — hub order must still follow library order.
      client.complete('lib-4');
      client.complete('lib-3');
      client.complete('lib-2');

      final result = await pending;
      expect(result.hubs.map((hub) => hub.libraryId), ['lib-1', 'lib-2', 'lib-3', 'lib-4']);
    });

    test('searchAcrossServers and getOnDeckFromAllServers return empty when no clients', () async {
      final search = await service.searchAcrossServers('hello');
      expect(search.hits, isEmpty);
      expect(search.candidates, isEmpty);
      expect(search.people, isEmpty);
      expect(search.succeededServerIds, isEmpty);
      expect(search.cancelledServerIds, isEmpty);
      expect(search.failedServerIds, isEmpty);
      final onDeck = await service.getOnDeckFromAllServers();
      expect(onDeck.items, isEmpty);
      expect(onDeck.succeededServerIds, isEmpty);
    });

    test('classifies cancelled per-server failures apart from settled ones', () async {
      // A cancelled fetch (our own client torn down mid-request) says nothing
      // about the server's content; consumers use cancelledServerIds to keep
      // a disrupted pass from being committed as authoritative. A settled
      // failure (server down) lands in neither set.
      manager.debugRegisterClientForTesting(
        _LibrariesClient(
          ServerId('ok'),
          libraries: [MediaLibrary(id: '1', backend: MediaBackend.jellyfin, title: 'Movies', serverId: ServerId('ok'))],
        ),
      );
      manager.debugRegisterClientForTesting(
        _LibrariesClient(
          ServerId('torn-down'),
          error: MediaServerHttpException(type: MediaServerHttpErrorType.cancelled, message: 'HTTP client is closing'),
        ),
      );
      manager.debugRegisterClientForTesting(
        _LibrariesClient(
          ServerId('down'),
          error: MediaServerHttpException(type: MediaServerHttpErrorType.connectionError, message: 'refused'),
        ),
      );

      final result = await service.getMediaLibrariesFromAllServers();

      expect(result.libraries.map((l) => l.title), ['Movies']);
      expect(result.succeededServerIds, {'ok'});
      expect(result.cancelledServerIds, {'torn-down'});
    });

    test('search classifies successful, cancelled, and failed servers independently', () async {
      final item = testMediaItem(
        id: 'show-1',
        backend: MediaBackend.jellyfin,
        kind: MediaKind.show,
        title: 'Target',
        serverId: 'ok',
      );
      manager.debugRegisterClientForTesting(_LibrariesClient(ServerId('ok'), searchResults: [item]));
      manager.debugRegisterClientForTesting(
        _LibrariesClient(
          ServerId('cancelled'),
          searchError: MediaServerHttpException(type: MediaServerHttpErrorType.cancelled, message: 'superseded search'),
        ),
      );
      manager.debugRegisterClientForTesting(
        _LibrariesClient(
          ServerId('failed'),
          searchError: MediaServerHttpException(type: MediaServerHttpErrorType.connectionError, message: 'refused'),
        ),
      );

      final result = await service.searchAcrossServers('Target');

      expect(_hitIds(result), ['show-1']);
      expect(result.succeededServerIds, {'ok'});
      expect(result.cancelledServerIds, {'cancelled'});
      expect(result.failedServerIds, {'failed'});
    });

    test('a server that stops answering fails search on its own at the per-server deadline', () {
      fakeAsync((async) {
        final item = testMediaItem(
          id: 'show-1',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.show,
          title: 'Target',
          serverId: 'ok',
        );
        manager.debugRegisterClientForTesting(_LibrariesClient(ServerId('ok'), searchResults: [item]));
        final hung = _LibrariesClient(ServerId('hung'), hangSearch: true, hangPeople: true);
        manager.debugRegisterClientForTesting(hung);

        SearchAggregationResult? result;
        service.searchAcrossServers('Target').then((r) => result = r);
        async.elapse(MediaServerTimeouts.searchServerDeadline - const Duration(seconds: 1));
        expect(result, isNull, reason: 'a slow server is still waited for inside its deadline');

        async.elapse(const Duration(seconds: 1));
        expect(_hitIds(result!), ['show-1']);
        expect(result!.succeededServerIds, {'ok'});
        expect(result!.failedServerIds, {'hung'}, reason: 'a missed deadline is a failure, not a cancellation');
        expect(result!.cancelledServerIds, isEmpty);
        expect(hung.lastSearchAbort?.isAborted, isTrue, reason: 'the abandoned request is torn down');
        expect(hung.lastPeopleAbort?.isAborted, isTrue);
      });
    });

    test('a superseded search still cancels a server inside its deadline', () {
      fakeAsync((async) {
        final hung = _LibrariesClient(ServerId('hung'), hangSearch: true);
        manager.debugRegisterClientForTesting(hung);
        final abort = AbortController();

        Object? error;
        SearchAggregationResult? result;
        service
            .searchAcrossServers('Target', abort: abort)
            .then<void>(
              (r) => result = r,
              onError: (Object e) {
                error = e;
              },
            );
        async.flushMicrotasks();
        abort.abort();
        async.flushMicrotasks();

        expect(hung.lastSearchAbort?.isAborted, isTrue);
        expect(result, isNull);
        expect(error, isA<MediaServerHttpException>().having((e) => e.isCancellation, 'isCancellation', isTrue));
      });
    });

    test('a server that stops answering its library list fails on its own at the per-server deadline', () {
      fakeAsync((async) {
        manager.debugRegisterClientForTesting(
          _LibrariesClient(
            ServerId('ok'),
            libraries: [
              MediaLibrary(id: '1', backend: MediaBackend.jellyfin, title: 'Movies', serverId: ServerId('ok')),
            ],
          ),
        );
        manager.debugRegisterClientForTesting(_LibrariesClient(ServerId('hung'), hangLibraries: true));

        LibraryAggregationResult? result;
        service.getMediaLibrariesFromAllServers().then((r) => result = r);
        async.elapse(MediaServerTimeouts.libraryListServerDeadline - const Duration(seconds: 1));
        expect(result, isNull);

        async.elapse(const Duration(seconds: 1));
        expect(result!.libraries.map((l) => l.title), ['Movies']);
        expect(result!.succeededServerIds, {'ok'});
        expect(result!.failedServerIds, {'hung'});
      });
    });

    test('each server is told only about its own hidden libraries', () async {
      // Global keys are cross-server; a backend that scopes its search needs
      // the bare library ids it actually owns, and none of its neighbour's.
      final alpha = _LibrariesClient(ServerId('alpha'));
      final beta = _LibrariesClient(ServerId('beta'));
      manager.debugRegisterClientForTesting(alpha);
      manager.debugRegisterClientForTesting(beta);

      await service.searchAcrossServers('Target', hiddenLibraryKeys: {'alpha:1', 'alpha:9', 'beta:1'});

      expect(alpha.lastExcludedLibraryIds, {'1', '9'});
      expect(beta.lastExcludedLibraryIds, {'1'});
      // People span libraries, so each backend drops hidden-only people itself
      // and needs the same scoping.
      expect(alpha.lastPeopleExcludedLibraryIds, {'1', '9'});
      expect(beta.lastPeopleExcludedLibraryIds, {'1'});
    });

    test('a failed or cancelled people search keeps that server\'s titles and success', () async {
      final failingPeople = testMediaItem(
        id: 'movie-a',
        backend: MediaBackend.jellyfin,
        kind: MediaKind.movie,
        title: 'Target',
        serverId: 'a',
      );
      final cancelledPeople = testMediaItem(
        id: 'movie-b',
        backend: MediaBackend.jellyfin,
        kind: MediaKind.movie,
        title: 'Target',
        serverId: 'b',
      );
      manager.debugRegisterClientForTesting(
        _LibrariesClient(
          ServerId('a'),
          searchResults: [failingPeople],
          peopleError: MediaServerHttpException(type: MediaServerHttpErrorType.connectionError, message: 'refused'),
        ),
      );
      manager.debugRegisterClientForTesting(
        _LibrariesClient(
          ServerId('b'),
          searchResults: [cancelledPeople],
          peopleError: MediaServerHttpException(type: MediaServerHttpErrorType.cancelled, message: 'closing'),
        ),
      );

      final result = await service.searchAcrossServers('Target');

      expect(_hitIds(result), unorderedEquals(['movie-a', 'movie-b']));
      expect(result.people, isEmpty);
      expect(result.succeededServerIds, {'a', 'b'});
      expect(result.failedServerIds, isEmpty);
      expect(result.cancelledServerIds, isEmpty);
    });

    test('no hidden libraries passes an empty exclusion set', () async {
      final client = _LibrariesClient(ServerId('alpha'));
      manager.debugRegisterClientForTesting(client);

      await service.searchAcrossServers('Target');

      expect(client.lastExcludedLibraryIds, isEmpty);
    });

    test('per-library hubs skip playback rows and fetch in bounded batches', () async {
      final captured = <Uri>[];
      var activeLatest = 0;
      var maxActiveLatest = 0;

      final client = JellyfinClient.forTesting(
        connection: _conn(),
        httpClient: MockClient((req) async {
          captured.add(req.url);
          if (req.url.path == '/Users/user-1/Views') {
            return _json({
              'Items': [
                {'Id': 'lib-1', 'Name': 'Lib 1', 'CollectionType': 'movies'},
                {'Id': 'lib-2', 'Name': 'Lib 2', 'CollectionType': 'movies'},
                {'Id': 'lib-3', 'Name': 'Lib 3', 'CollectionType': 'tvshows'},
                {'Id': 'lib-4', 'Name': 'Lib 4', 'CollectionType': 'tvshows'},
              ],
            });
          }
          if (req.url.path == '/Users/user-1/Items/Latest') {
            activeLatest++;
            if (activeLatest > maxActiveLatest) maxActiveLatest = activeLatest;
            try {
              await Future<void>.delayed(const Duration(milliseconds: 10));
              final parentId = req.url.queryParameters['ParentId']!;
              return _json({
                'Items': [
                  {'Id': 'item-$parentId', 'Type': 'Movie', 'Name': 'Latest $parentId'},
                ],
              });
            } finally {
              activeLatest--;
            }
          }
          return http.Response('unexpected request', 500);
        }),
      );
      addTearDown(client.close);
      manager.debugRegisterJellyfinClientForTesting(client);

      final result = await service.getHubsFromAllServers(useGlobalHubs: false, includePlaybackHubs: false);
      final hubs = result.hubs;

      expect(result.succeededServerIds, {'srv-1'});
      expect(hubs.map((h) => h.identifier), [
        'library.lib-1.recent',
        'library.lib-2.recent',
        'library.lib-3.recent',
        'library.lib-4.recent',
      ]);
      expect(hubs.map((h) => h.items.single.id), ['item-lib-1', 'item-lib-2', 'item-lib-3', 'item-lib-4']);
      expect(maxActiveLatest, lessThanOrEqualTo(3));
      expect(captured.where((uri) => uri.path == '/UserItems/Resume' || uri.path == '/Shows/NextUp'), isEmpty);
      expect(
        captured.where((uri) => uri.path == '/Users/user-1/Items/Latest').map((uri) => uri.queryParameters['ParentId']),
        ['lib-1', 'lib-2', 'lib-3', 'lib-4'],
      );
      expect(
        captured.where((uri) => uri.path == '/Users/user-1/Items/Latest').map((uri) => uri.queryParameters['Limit']),
        everyElement(defaultHubPreviewLimit.toString()),
      );
    });

    test('global home layout falls back to per-library hubs for Jellyfin', () async {
      final captured = <Uri>[];

      final client = JellyfinClient.forTesting(
        connection: _conn(),
        httpClient: MockClient((req) async {
          captured.add(req.url);
          if (req.url.path == '/Users/user-1/Views') {
            return _json({
              'Items': [
                {'Id': 'movies', 'Name': 'Movies', 'CollectionType': 'movies'},
                {'Id': 'shows', 'Name': 'Shows', 'CollectionType': 'tvshows'},
              ],
            });
          }
          if (req.url.path == '/Users/user-1/Items/Latest') {
            final parentId = req.url.queryParameters['ParentId'];
            return switch (parentId) {
              'movies' => _json({
                'Items': [
                  {'Id': 'movie-1', 'Type': 'Movie', 'Name': 'Latest Movie'},
                ],
              }),
              'shows' => _json({
                'Items': [
                  {'Id': 'show-1', 'Type': 'Series', 'Name': 'Latest Show'},
                ],
              }),
              _ => http.Response('mixed latest should not be requested', 500),
            };
          }
          return http.Response('unexpected request', 500);
        }),
      );
      addTearDown(client.close);
      manager.debugRegisterJellyfinClientForTesting(client);

      final result = await service.getHubsFromAllServers(useGlobalHubs: true, includePlaybackHubs: false);
      final hubs = result.hubs;

      expect(result.succeededServerIds, {'srv-1'});
      expect(hubs.map((h) => h.identifier), ['library.movies.recent', 'library.shows.recent']);
      expect(hubs.map((h) => h.items.single.id), ['movie-1', 'show-1']);
      expect(captured.where((uri) => uri.path == '/Users/user-1/Views'), hasLength(1));
      expect(
        captured.where((uri) => uri.path == '/Users/user-1/Items/Latest').map((uri) => uri.queryParameters['ParentId']),
        ['movies', 'shows'],
      );
      expect(
        captured.where((uri) => uri.path == '/Users/user-1/Items/Latest').map((uri) => uri.queryParameters['Limit']),
        everyElement(defaultHubPreviewLimit.toString()),
      );
    });

    test('per-library home rows include clip and music libraries and skip photo (#1476)', () async {
      final captured = <Uri>[];

      final client = JellyfinClient.forTesting(
        connection: _conn(),
        httpClient: MockClient((req) async {
          captured.add(req.url);
          if (req.url.path == '/Users/user-1/Views') {
            return _json({
              'Items': [
                {'Id': 'movies', 'Name': 'Movies', 'CollectionType': 'movies'},
                {'Id': 'mv', 'Name': 'Music Videos', 'CollectionType': 'musicvideos'},
                {'Id': 'home-vids', 'Name': 'Home Videos', 'CollectionType': 'homevideos'},
                {'Id': 'music', 'Name': 'Music', 'CollectionType': 'music'},
                {'Id': 'photos', 'Name': 'Photos', 'CollectionType': 'photos'},
              ],
            });
          }
          if (req.url.path == '/Users/user-1/Items/Latest') {
            final parentId = req.url.queryParameters['ParentId'];
            return switch (parentId) {
              'movies' => _json({
                'Items': [
                  {'Id': 'movie-1', 'Type': 'Movie', 'Name': 'Latest Movie'},
                ],
              }),
              'mv' => _json({
                'Items': [
                  {'Id': 'mv-1', 'Type': 'MusicVideo', 'Name': 'Latest Music Video'},
                ],
              }),
              'home-vids' => _json({
                'Items': [
                  {'Id': 'vid-1', 'Type': 'Video', 'Name': 'Latest Home Video'},
                ],
              }),
              'music' => _json({
                'Items': [
                  {'Id': 'album-1', 'Type': 'MusicAlbum', 'Name': 'Latest Album'},
                ],
              }),
              _ => http.Response('latest should not be requested for $parentId', 500),
            };
          }
          // Music library's played-track rows — empty so only the Latest
          // Albums hub survives.
          if (req.url.path == '/Items' && req.url.queryParameters['Filters'] == 'IsPlayed') {
            return _json({'Items': const <Object>[]});
          }
          return http.Response('unexpected request', 500);
        }),
      );
      addTearDown(client.close);
      manager.debugRegisterJellyfinClientForTesting(client);

      final result = await service.getHubsFromAllServers(useGlobalHubs: true, includePlaybackHubs: false);
      final hubs = result.hubs;

      expect(result.succeededServerIds, {'srv-1'});
      expect(hubs.map((h) => h.identifier), [
        'library.movies.recent',
        'library.mv.recent',
        'library.home-vids.recent',
        'library.music.latestalbums',
      ]);
      expect(hubs[1].items.single.kind, MediaKind.clip);
      expect(hubs[3].items.single.kind, MediaKind.album);
      expect(
        captured.where((uri) => uri.path == '/Users/user-1/Items/Latest').map((uri) => uri.queryParameters['ParentId']),
        ['movies', 'mv', 'home-vids', 'music'],
      );
      expect(
        captured.where((uri) => uri.path == '/Items' && uri.queryParameters['Filters'] == 'IsPlayed'),
        isEmpty,
        reason: 'the home screen excludes playback-derived music rows',
      );
      // Music Latest returns album FOLDER dtos — count/user-data fields would
      // each cost a recursive per-album COUNT query (#1552).
      final musicLatest = captured.singleWhere(
        (uri) => uri.path == '/Users/user-1/Items/Latest' && uri.queryParameters['ParentId'] == 'music',
      );
      expect(musicLatest.queryParameters['Fields'], 'PremiereDate,OriginalTitle,SortName,DateCreated');
      expect(musicLatest.queryParameters['EnableUserData'], 'false');
      // Video Latest rows carry the same risk: `/Items/Latest` groups a TV
      // library by series, so the rows are Series FOLDER dtos and the count
      // fields cost a per-row COUNT each (#1784). Watch state survives via
      // UserData.UnplayedItemCount, so the hub row set asks for neither.
      final movieLatest = captured.singleWhere(
        (uri) => uri.path == '/Users/user-1/Items/Latest' && uri.queryParameters['ParentId'] == 'movies',
      );
      expect(movieLatest.queryParameters['Fields'], 'Overview,DateCreated');
      expect(movieLatest.queryParameters.containsKey('EnableUserData'), isFalse);
    });

    test('MediaBrowser per-library home rows follow the user library order across servers (#2669)', () async {
      Future<http.Response> respond(http.Request req) async {
        if (req.url.path == '/Users/user-1/Views') {
          return _json({
            'Items': [
              {'Id': 'movies', 'Name': 'Movies', 'CollectionType': 'movies'},
              {'Id': 'music', 'Name': 'Music', 'CollectionType': 'music'},
            ],
          });
        }
        if (req.url.path == '/Users/user-1/Items/Latest') {
          final parentId = req.url.queryParameters['ParentId'];
          return _json({
            'Items': [
              {'Id': 'latest-$parentId', 'Type': parentId == 'music' ? 'MusicAlbum' : 'Movie', 'Name': 'Latest'},
            ],
          });
        }
        return http.Response('unexpected request', 500);
      }

      final jellyfin = testJellyfinClient(
        connection: testJellyfinConnection(machineId: 'jellyfin'),
        handler: respond,
      );
      final emby = testEmbyClient(
        connection: testEmbyConnection(machineId: 'emby'),
        handler: respond,
      );
      addTearDown(jellyfin.close);
      addTearDown(emby.close);
      manager.debugRegisterJellyfinClientForTesting(jellyfin);
      manager.debugRegisterJellyfinClientForTesting(emby);

      final hubs = (await service.getHubsFromAllServers(useGlobalHubs: true, includePlaybackHubs: false)).hubs;
      MediaLibrary library(String serverId, String id) =>
          MediaLibrary(id: id, backend: MediaBackend.jellyfin, title: id, serverId: ServerId(serverId));
      // Interleaved across servers and against each server's own view order.
      sortMediaHubsByLibraryOrder(hubs, [
        library('emby', 'music'),
        library('jellyfin', 'movies'),
        library('emby', 'movies'),
        library('jellyfin', 'music'),
      ]);

      expect(hubs.map((hub) => '${hub.serverId} ${hub.identifier}'), [
        'emby library.music.latestalbums',
        'jellyfin library.movies.recent',
        'emby library.movies.recent',
        'jellyfin library.music.latestalbums',
      ]);
    });

    test('music library recommendations retain recently and most-played rows', () async {
      final captured = <Uri>[];
      final client = JellyfinClient.forTesting(
        connection: _conn(),
        httpClient: MockClient((req) async {
          captured.add(req.url);
          if (req.url.path == '/Users/user-1/Items/Latest') {
            return _json([
              {'Id': 'album-1', 'Type': 'MusicAlbum', 'Name': 'Latest Album'},
            ]);
          }
          if (req.url.path == '/Items' && req.url.queryParameters['Filters'] == 'IsPlayed') {
            final sortBy = req.url.queryParameters['SortBy'];
            return _json({
              'Items': [
                {
                  'Id': sortBy == 'DatePlayed' ? 'recent-track' : 'most-played-track',
                  'Type': 'Audio',
                  'Name': sortBy == 'DatePlayed' ? 'Recent Track' : 'Most Played Track',
                },
              ],
            });
          }
          return http.Response('unexpected request', 500);
        }),
      );
      addTearDown(client.close);

      final hubs = await client.fetchLibraryHubs(
        'music',
        libraryName: 'Music',
        libraryKind: MediaKind.artist,
        includePlaybackHubs: true,
      );

      expect(hubs.map((hub) => hub.identifier), [
        'library.music.latestalbums',
        'library.music.recentlyplayed',
        'library.music.mostplayed',
      ]);
      final playedQueries = captured
          .where((uri) => uri.path == '/Items' && uri.queryParameters['Filters'] == 'IsPlayed')
          .toList();
      expect(playedQueries.map((uri) => uri.queryParameters['SortBy']), ['DatePlayed', 'PlayCount']);
      // Audio LEAF dtos: UserData stays (cheap, drives play state); the
      // folder count fields and Overview are dropped.
      expect(playedQueries.map((uri) => uri.queryParameters['Fields']).toSet(), {
        'UserData,PremiereDate,OriginalTitle,SortName',
      });
    });
  });
}
