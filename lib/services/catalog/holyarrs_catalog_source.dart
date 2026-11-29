import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../media/media_kind.dart';
import '../../models/catalog/catalog_item.dart';
import '../../models/catalog/catalog_metadata.dart';
import '../../utils/external_ids.dart';
import '../../utils/search_relevance.dart';
import '../holyarrs/holyarrs_asks.dart';
import '../holyarrs/holyarrs_catalog_mapper.dart';
import '../holyarrs/holyarrs_exceptions.dart';
import '../holyarrs/holyarrs_messages.dart';
import '../holyarrs/holyarrs_row_titles.dart';
import '../../i18n/strings.g.dart';
import 'catalog_source.dart';

/// Erreur de l'Explorateur dont le texte s'affiche tel quel à l'écran.
class HolyArrsCatalogError implements Exception {
  const HolyArrsCatalogError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Requête authentifiée vers HolyArrs (voir `HolyArrsAccountProvider.request`).
typedef HolyArrsRequest =
    Future<http.Response> Function(String method, String path, {Object? jsonBody, Map<String, String>? query});

/// L'Explorateur HolyArrs comme source du catalogue : rangées de
/// `/explore/head` et `/explore/new`, recherche par suggestions, fiche
/// détaillée par `/metadata`. Pas de liste de suivi (les demandes arrivent
/// par leur propre parcours).
class HolyArrsCatalogSource implements CatalogSource, CatalogHubSource {
  HolyArrsCatalogSource(this._request, {this.baseUrl});

  final HolyArrsRequest _request;

  /// Adresse de HolyArrs, pour rendre absolues ses images `/api/v1/artwork/…`.
  final String? baseUrl;
  final WatchlistChangeNotifier _watchlist = WatchlistChangeNotifier();
  final Map<String, CatalogPage> _hubCache = {};

  @override
  CatalogSourceId get id => CatalogSourceId.holyarrs;

  @override
  String get displayName => 'HolyArrs';

  @override
  List<CatalogRowId> get supportedRows => const [];

  @override
  bool get supportsWatchlist => false;

  Future<(Map<String, dynamic>?, Object?)> _tryGet(String path) async {
    try {
      return (await _get(path), null);
    } catch (e) {
      return (null, e);
    }
  }

  Future<Map<String, dynamic>> _get(String path, {Map<String, String>? query}) async {
    final response = await _request('GET', path, query: query);
    if (response.statusCode != 200) throw HolyArrsRejected(response.statusCode, 'HTTP ${response.statusCode}');
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    return decoded is Map<String, dynamic> ? decoded : const {};
  }

  List<CatalogHub> _hubsOf(Object? rows) {
    if (rows is! List) return const [];
    final hubs = <CatalogHub>[];
    for (final row in rows) {
      if (row is! Map<String, dynamic>) continue;
      final id = row['id'];
      final items = row['items'];
      if (id is! String || items is! List) continue;
      final converted = [
        for (final i in items)
          if (i is Map<String, dynamic>) ?holyArrsItem(i, baseUrl: baseUrl),
      ];
      if (converted.isEmpty) continue;
      final type = row['type'] is String ? row['type'] as String : id;
      final title = row['title'] is String ? row['title'] as String : id;
      hubs.add(
        CatalogHub(
          id: id,
          title: holyArrsRowTitle(type, title),
          page: CatalogPage(items: converted),
        ),
      );
    }
    return hubs;
  }

  @override
  Future<List<CatalogHub>> fetchHubs({int limit = 25}) async {
    // Les deux pages sont indépendantes : en parallèle, et l'échec de l'une
    // ne cache pas l'autre.
    // Mes demandes s'ajoutent en tête quand il y en a ; leur échec ne
    // bloque pas l'Explorateur.
    final myAsks = _tryMyAsks();
    final results = await Future.wait([_tryGet('/api/v1/explore/head'), _tryGet('/api/v1/explore/new')]);
    final (head, headError) = results[0];
    final (fresh, freshError) = results[1];
    final asked = await myAsks;
    final hubs = [
      if (asked.isNotEmpty)
        CatalogHub(
          id: myAsksHubId,
          title: t.holyarrs.ask.myAsks,
          page: CatalogPage(items: asked),
        ),
      ..._hubsOf(head?['head']),
      ..._hubsOf(fresh?['rows']),
    ];
    if (hubs.isEmpty) {
      final error = headError ?? freshError;
      if (error != null) throw HolyArrsCatalogError(holyArrsErrorMessage(error));
      // HolyArrs prépare encore la sélection de ce membre : redemander bientôt.
      if (head?['building'] == true || fresh?['building'] == true) {
        throw HolyArrsCatalogError(t.holyarrs.errorBuilding);
      }
    }
    final seen = <String>{};
    final unique = [
      for (final hub in hubs)
        if (seen.add(hub.id)) hub,
    ];
    _hubCache
      ..clear()
      ..addEntries(unique.map((h) => MapEntry(h.id, h.page)));
    return [
      for (final hub in unique)
        CatalogHub(
          id: hub.id,
          title: hub.title,
          page: CatalogPage(items: hub.page.items.take(limit).toList(), hasMore: hub.page.items.length > limit),
        ),
    ];
  }

  @override
  Future<CatalogPage> fetchHub(String id, {int page = 1, int limit = 25}) async {
    if (!_hubCache.containsKey(id)) await fetchHubs();
    final all = _hubCache[id]?.items ?? const <CatalogItem>[];
    final start = (page - 1) * limit;
    if (start >= all.length) return const CatalogPage(items: []);
    final end = (start + limit).clamp(0, all.length);
    return CatalogPage(items: all.sublist(start, end), hasMore: end < all.length, totalResults: all.length);
  }

  @override
  Future<CatalogPage> fetchRow(CatalogRowId row, {int page = 1, int limit = 25}) async => const CatalogPage(items: []);

  /// Films et séries, comme la page Recherche de HolyArrs : les deux
  /// recherches TMDB partent ensemble, une seule en échec n'efface pas
  /// l'autre. Titres exacts d'abord (casse et accents ignorés), puis films
  /// et séries alternés dans l'ordre de pertinence de TMDB.
  @override
  Future<List<CatalogItem>> search(String query, {int limit = 40}) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    HolyArrsException? failure;
    Future<List<CatalogItem>?> lookup(String path, String key, MediaKind kind) async {
      try {
        final list = (await _get(path, query: {'term': q}))[key];
        if (list is! List) return const [];
        return [
          for (final i in list)
            if (i is Map<String, dynamic>) ?holyArrsLookupItem(i, kind, baseUrl: baseUrl),
        ];
      } on HolyArrsException catch (e) {
        failure = e;
        return null;
      }
    }

    final (movies, shows) = await (
      lookup('/api/v1/titles/lookup', 'movies', MediaKind.movie),
      lookup('/api/v1/shows/lookup', 'shows', MediaKind.show),
    ).wait;
    if (movies == null && shows == null) throw HolyArrsCatalogError(holyArrsErrorMessage(failure!));
    final mixed = <CatalogItem>[];
    final m = movies ?? const <CatalogItem>[];
    final s = shows ?? const <CatalogItem>[];
    for (var i = 0; i < m.length || i < s.length; i++) {
      if (i < m.length) mixed.add(m[i]);
      if (i < s.length) mixed.add(s[i]);
    }
    final key = foldSearchText(q);
    final exact = [
      for (final item in mixed)
        if (foldSearchText(item.title) == key) item,
    ];
    return [
      ...exact,
      for (final item in mixed)
        if (!exact.contains(item)) item,
    ].take(limit).map(withKnownAsk).toList();
  }

  @override
  Future<CatalogDetail> fetchDetail(CatalogItem item, {int castLimit = 20, int relatedLimit = 20}) async {
    final tmdb = item.ids.tmdb;
    final kind = switch (item.kind) {
      MediaKind.movie => 'movie',
      MediaKind.show => 'show',
      _ => null,
    };
    if (tmdb == null || kind == null) return CatalogDetail(item: item);
    final detail = holyArrsDetail(item, await _get('/api/v1/metadata/$kind/$tmdb'), baseUrl: baseUrl);
    return CatalogDetail(
      item: detail.item,
      cast: detail.cast.take(castLimit).toList(),
      related: detail.related.take(relatedLimit).toList(),
    );
  }

  /// Quotas hebdomadaires de l'utilisateur.
  Future<HolyArrsAskLimit> fetchAskLimit() async => HolyArrsAskLimit.fromJson(await _get('/api/v1/asks/limit'));

  /// Demande un film ou une série entière par son identifiant TMDB.
  /// Ce que les demandes de cette session ont appris : une liste déjà
  /// affichée (la recherche) se met à jour au retour de la fiche.
  final Map<(MediaKind, int), CatalogServerState> _askedStates = {};

  /// [item] avec l'état connu après une demande faite depuis l'app.
  CatalogItem withKnownAsk(CatalogItem item) {
    final tmdb = item.ids.tmdb;
    final state = tmdb == null ? null : _askedStates[(item.kind, tmdb)];
    if (state == null) return item;
    return item.enrichedWith(
      CatalogItem(source: item.source, kind: item.kind, title: item.title, ids: item.ids, serverState: state),
    );
  }

  Future<HolyArrsAskResult> ask(MediaKind kind, int tmdb, {bool fourK = false}) async {
    final response = await _request(
      'POST',
      '/api/v1/asks',
      jsonBody: {'id': 'tmdb:$tmdb', 'kind': kind == MediaKind.show ? 'show' : 'movie', if (fourK) 'four_k': true},
    );
    Map<String, dynamic> body() {
      try {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        return decoded is Map<String, dynamic> ? decoded : const {};
      } catch (_) {
        return const {};
      }
    }

    const pending = CatalogServerState(request: CatalogRequestState.pending);
    switch (response.statusCode) {
      case 201:
        _askedStates[(kind, tmdb)] = pending;
        return const HolyArrsAskCreated();
      case 200:
        _askedStates[(kind, tmdb)] = pending;
        return const HolyArrsAskAlready();
      case 409 when body().containsKey('title_id'):
        _askedStates[(kind, tmdb)] = const CatalogServerState(availability: CatalogAvailability.available);
        return const HolyArrsAskInLibrary();
      case 429:
        final b = body();
        final perWeek = b['per_week'];
        final retry = b['retry_at'];
        return HolyArrsAskLimitReached(
          perWeek: perWeek is num ? perWeek.toInt() : 0,
          retryAt: retry is String ? DateTime.tryParse(retry) : null,
        );
      default:
        return HolyArrsAskRefused(response.statusCode);
    }
  }

  /// Mes demandes, les plus récentes d'abord, avec leur état.
  /// Identifiant de la rangée « Mes demandes ».
  static const myAsksHubId = 'my_asks';

  Future<List<CatalogItem>> _tryMyAsks() async {
    try {
      return await fetchMyAsks();
    } catch (_) {
      return const [];
    }
  }

  Future<List<CatalogItem>> fetchMyAsks() async {
    final body = await _get('/api/v1/asks', query: {'mine': '1'});
    final asks = body['asks'];
    if (asks is! List) return const [];
    final items = <CatalogItem>[];
    for (final a in asks) {
      if (a is! Map<String, dynamic>) continue;
      final ref = a['ref'];
      if (ref is! String || !ref.startsWith('tmdb:')) continue;
      final item = holyArrsItem({
        ...a,
        'tmdb_id': ref.substring(5),
        'ask': {'state': a['state']},
      }, baseUrl: baseUrl);
      if (item != null) items.add(item);
    }
    return items;
  }

  @override
  Future<void> ensureWatchlistLoaded() async {}

  @override
  bool? isOnWatchlist(MediaKind kind, CatalogItemIds ids) => null;

  @override
  Future<CatalogItemIds?> resolveItemIds(MediaKind kind, ExternalIds external) async => null;

  @override
  Future<void> addToWatchlist(MediaKind kind, CatalogItemIds ids) async {}

  @override
  Future<void> removeFromWatchlist(MediaKind kind, CatalogItemIds ids) async {}

  @override
  Listenable get watchlistChanges => _watchlist;

  @override
  void dispose() => _watchlist.dispose();
}
