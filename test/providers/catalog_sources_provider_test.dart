import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/media/media_rating.dart';
import 'package:natchofin/media/media_server_client.dart';
import 'package:natchofin/models/catalog/catalog_item.dart';
import 'package:natchofin/providers/catalog_sources_provider.dart';
import 'package:natchofin/services/catalog/catalog_source.dart';
import 'package:natchofin/utils/external_ids.dart';

import '../test_helpers/media_items.dart';
import '../test_helpers/prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(resetSharedPreferencesForTest);

  group('watchlist candidate cache', () {
    final item = testMediaItem(id: 'movie-1', serverId: 'server-1');

    test('resolves an item once per session and hands menus the cached result', () async {
      final source = _FakeWatchlistSource(CatalogSourceId.trakt);
      final provider = _FakeSourcesProvider([source]);
      addTearDown(provider.dispose);
      final client = _ExternalIdsClient(const ExternalIds(imdb: 'tt1'));

      expect(provider.cachedWatchlistCandidatesFor(item), isNull);
      final first = await provider.watchlistCandidatesFor(item, client: client);
      final second = await provider.watchlistCandidatesFor(item, client: client);

      expect(client.calls, 1);
      expect(first.single.source, same(source));
      expect(second, same(first));
      expect(provider.cachedWatchlistCandidatesFor(item), same(first));
    });

    test('concurrent loads for the same item coalesce into one resolution', () async {
      final provider = _FakeSourcesProvider([_FakeWatchlistSource(CatalogSourceId.trakt)]);
      addTearDown(provider.dispose);
      final gate = Completer<void>();
      final client = _ExternalIdsClient(const ExternalIds(imdb: 'tt1'), gate: gate);

      final first = provider.watchlistCandidatesFor(item, client: client);
      final second = provider.watchlistCandidatesFor(item, client: client);
      gate.complete();

      expect(await second, same(await first));
      expect(client.calls, 1);
    });

    test('a failed resolution is retried instead of cached', () async {
      final provider = _FakeSourcesProvider([_FakeWatchlistSource(CatalogSourceId.trakt)]);
      addTearDown(provider.dispose);
      final client = _ExternalIdsClient(const ExternalIds(imdb: 'tt1'), error: StateError('unreachable'));

      await expectLater(provider.watchlistCandidatesFor(item, client: client), throwsStateError);
      expect(provider.cachedWatchlistCandidatesFor(item), isNull);

      client.error = null;
      final candidates = await provider.watchlistCandidatesFor(item, client: client);
      expect(candidates, hasLength(1));
      expect(client.calls, 2);
    });

    test('an answer missing a source that failed to resolve is retried instead of cached', () async {
      final trakt = _FakeWatchlistSource(CatalogSourceId.trakt);
      final mal = _FakeWatchlistSource(CatalogSourceId.mal)..resolveError = StateError('mapping unavailable');
      final provider = _FakeSourcesProvider([trakt, mal]);
      addTearDown(provider.dispose);
      final client = _ExternalIdsClient(const ExternalIds(imdb: 'tt1'));

      final partial = await provider.watchlistCandidatesFor(item, client: client);
      expect(partial.map((candidate) => candidate.source.id), [CatalogSourceId.trakt]);
      expect(provider.cachedWatchlistCandidatesFor(item), isNull);

      mal.resolveError = null;
      final complete = await provider.watchlistCandidatesFor(item, client: client);
      expect(complete.map((candidate) => candidate.source.id), [CatalogSourceId.trakt, CatalogSourceId.mal]);
      expect(provider.cachedWatchlistCandidatesFor(item), same(complete));
    });

    test('a null client resolves to nothing without caching the miss', () async {
      final provider = _FakeSourcesProvider([_FakeWatchlistSource(CatalogSourceId.trakt)]);
      addTearDown(provider.dispose);

      expect(await provider.watchlistCandidatesFor(item, client: null), isEmpty);
      expect(provider.cachedWatchlistCandidatesFor(item), isNull);

      final candidates = await provider.watchlistCandidatesFor(
        item,
        client: _ExternalIdsClient(const ExternalIds(imdb: 'tt1')),
      );
      expect(candidates, hasLength(1));
    });
  });

  group('community ratings', () {
    MediaRatingSource rating(String source, double value) => MediaRatingSource(source: source, value: value);
    List<String> sourcesOf(List<MediaRatingSource> ratings) => [for (final r in ratings) r.source];

    test('a library item resolves its external ids once for the watchlist and the scores', () async {
      final trakt = _FakeScoringSource(CatalogSourceId.trakt, [rating('trakt', 9.1)]);
      final provider = _FakeSourcesProvider([trakt]);
      addTearDown(provider.dispose);
      final client = _ExternalIdsClient(const ExternalIds(imdb: 'tt1'));
      final item = testMediaItem(id: 'movie-1', serverId: 'server-1');

      await provider.watchlistCandidatesFor(item, client: client);
      final emissions = await provider.communityRatingsForLibraryItem(item, client: client).toList();

      expect(client.calls, 1);
      expect(trakt.askedIds.single.imdb, 'tt1');
      expect(emissions.map(sourcesOf), [
        ['trakt'],
      ]);
    });

    test('an episode is not scored: the trackers score whole titles', () async {
      final trakt = _FakeScoringSource(CatalogSourceId.trakt, [rating('trakt', 9.1)]);
      final provider = _FakeSourcesProvider([trakt]);
      addTearDown(provider.dispose);
      final client = _ExternalIdsClient(const ExternalIds(imdb: 'tt1'));
      final episode = testMediaItem(id: 'episode-1', serverId: 'server-1', kind: MediaKind.episode);

      expect(await provider.communityRatingsForLibraryItem(episode, client: client).toList(), isEmpty);
      expect(client.calls, 0);
    });

    test('a catalog item is not asked of its own tracker, and the others\' copy of its score is dropped', () async {
      final trakt = _FakeScoringSource(CatalogSourceId.trakt, [rating('trakt', 9.1)]);
      final mdblist = _FakeScoringSource(CatalogSourceId.mdblist, [rating('imdb', 9.3), rating('trakt', 9.0)]);
      final provider = _FakeSourcesProvider([trakt, mdblist]);
      addTearDown(provider.dispose);
      const item = CatalogItem(
        source: CatalogSourceId.trakt,
        kind: MediaKind.movie,
        title: 'The Shawshank Redemption',
        ids: CatalogItemIds(trakt: 234, imdb: 'tt0111161'),
      );

      final emissions = await provider.communityRatingsForCatalogItem(item).toList();

      expect(trakt.askedIds, isEmpty);
      expect(emissions.map(sourcesOf).last, ['imdb']);
    });

    test('an MDBList item is asked of MDBList, which has no score of its own', () async {
      final mdblist = _FakeScoringSource(CatalogSourceId.mdblist, [rating('imdb', 9.3), rating('trakt', 9.0)]);
      final provider = _FakeSourcesProvider([mdblist]);
      addTearDown(provider.dispose);
      const item = CatalogItem(
        source: CatalogSourceId.mdblist,
        kind: MediaKind.movie,
        title: 'The Shawshank Redemption',
        ids: CatalogItemIds(imdb: 'tt0111161'),
      );

      final emissions = await provider.communityRatingsForCatalogItem(item).toList();

      expect(emissions.map(sourcesOf).last, ['imdb', 'trakt']);
    });

    test('a tracker that cannot place a catalog item still gets the item\'s own ids', () async {
      // AniList rows carry MAL ids but no imdb/tmdb, so MAL's own id lookup
      // has nothing to go on.
      final mal = _FakeScoringSource(CatalogSourceId.mal, [rating('mal', 8.6)])..resolves = false;
      final provider = _FakeSourcesProvider([mal]);
      addTearDown(provider.dispose);
      const item = CatalogItem(
        source: CatalogSourceId.anilist,
        kind: MediaKind.show,
        title: 'Frieren',
        ids: CatalogItemIds(anilist: 154587, mal: 52991),
      );

      final emissions = await provider.communityRatingsForCatalogItem(item).toList();

      expect(mal.askedIds.single.mal, 52991);
      expect(emissions.map(sourcesOf).last, ['mal']);
    });
  });
}

class _ExternalIdsClient implements MediaServerClient {
  _ExternalIdsClient(this.ids, {this.error, this.gate});

  final ExternalIds ids;
  Object? error;
  final Completer<void>? gate;
  int calls = 0;

  @override
  Future<ExternalIds> fetchExternalIds(String itemId) async {
    calls++;
    await gate?.future;
    if (error != null) throw error!;
    return ids;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeWatchlistSource implements CatalogSource {
  _FakeWatchlistSource(this.id);

  @override
  final CatalogSourceId id;

  /// Thrown by [resolveItemIds] while set — the provider being unreachable.
  Object? resolveError;

  @override
  bool get supportsWatchlist => true;

  @override
  Future<CatalogItemIds?> resolveItemIds(MediaKind kind, ExternalIds external) async {
    if (resolveError != null) throw resolveError!;
    return CatalogItemIds(imdb: external.imdb);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeScoringSource implements CatalogSource, CatalogCommunityRatings {
  _FakeScoringSource(this.id, this.ratings);

  @override
  final CatalogSourceId id;
  final List<MediaRatingSource> ratings;

  /// Whether [resolveItemIds] places titles; false answers null, as MAL does
  /// for a title it has no mapping for.
  bool resolves = true;
  final List<CatalogItemIds> askedIds = [];

  @override
  bool get supportsWatchlist => true;

  @override
  Future<CatalogItemIds?> resolveItemIds(MediaKind kind, ExternalIds external) async =>
      resolves && external.hasCatalogIds ? CatalogItemIds.fromExternal(external) : null;

  @override
  Future<List<MediaRatingSource>> fetchCommunityRatings(MediaKind kind, CatalogItemIds ids) async {
    askedIds.add(ids);
    return ratings;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Overrides the bound-client source list so the cache can be exercised with
/// fake sources; the invalidation paths stay real.
class _FakeSourcesProvider extends CatalogSourcesProvider {
  _FakeSourcesProvider(this.sources);

  final List<CatalogSource> sources;

  @override
  List<CatalogSource> get connectedSources => sources;
}
