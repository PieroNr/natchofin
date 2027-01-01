import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../media/media_kind.dart';
import '../../models/catalog/catalog_item.dart';
import '../../models/catalog/catalog_metadata.dart';
import '../../utils/app_logger.dart';
import '../../utils/external_ids.dart';
import '../../utils/search_relevance.dart';
import '../holyarrs/holyarrs_asks.dart';
import '../holyarrs/holyarrs_catalog_mapper.dart';
import '../holyarrs/holyarrs_exceptions.dart';
import '../holyarrs/holyarrs_messages.dart';
import '../holyarrs/holyarrs_row_titles.dart';
import '../holyarrs/holyarrs_trailer.dart';
import '../../i18n/strings.g.dart';
import 'catalog_library_dedupe.dart';
import 'catalog_source.dart';
import 'catalog_title_localizer.dart';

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
  HolyArrsCatalogSource(this._request, {this.baseUrl, this.titles});

  final HolyArrsRequest _request;

  /// Adresse de HolyArrs, pour rendre absolues ses images `/api/v1/artwork/…`.
  final String? baseUrl;

  /// Titres dans la langue de l'app ; absent, ceux de HolyArrs restent.
  final CatalogTitleLocalizer? titles;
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

  CatalogItem _localized(CatalogItem item) => titles?.apply(item) ?? item;

  /// [items] sous leur titre traduit, en attendant les manquants au plus
  /// [patience] ; passé ce délai, le titre de HolyArrs reste.
  Future<List<CatalogItem>> _localize(
    List<CatalogItem> items, {
    Duration patience = const Duration(milliseconds: 1500),
  }) async {
    final titles = this.titles;
    if (titles == null || items.isEmpty) return items;
    await titles.resolve(items, urgent: true).timeout(patience, onTimeout: () => false);
    return titles.applyAll(items);
  }

  /// Les rangées s'affichent tout de suite ; leurs titres manquants arrivent
  /// ensuite, en un seul rechargement.
  Future<void> _localizeInBackground(List<CatalogItem> items) async {
    if (await titles?.resolve(items) ?? false) _watchlist.notify();
  }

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
          title: holyArrsRowTitle(type, title, subtitle: row['subtitle'] is String ? row['subtitle'] as String : null),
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
    await titles?.ready;
    final results = await Future.wait([_tryGet('/api/v1/explore/head'), _tryGet('/api/v1/explore/new')]);
    final (head, headError) = results[0];
    final (fresh, freshError) = results[1];
    final asked = await myAsks;
    final askStates = {
      for (final a in asked)
        if (a.ids.tmdb != null && a.serverState != null) (a.kind, a.ids.tmdb!): a.serverState!,
    };
    CatalogItem withAskState(CatalogItem item) {
      final tmdb = item.ids.tmdb;
      final state = tmdb == null ? null : askStates[(item.kind, tmdb)];
      final current = item.serverState;
      if (state == null) return withKnownAsk(item);
      // La liste du serveur est à jour : elle prime sur l'état retenu par la session.
      return item.enrichedWith(
        CatalogItem(
          source: item.source,
          kind: item.kind,
          title: item.title,
          ids: item.ids,
          serverState: CatalogServerState(
            availability: current?.availability ?? state.availability,
            request: state.request,
            askReady: state.askReady,
          ),
        ),
      );
    }

    final hubs = [
      if (asked.isNotEmpty)
        CatalogHub(
          id: myAsksHubId,
          title: t.holyarrs.ask.myAsks,
          page: CatalogPage(items: asked.map(_localized).toList()),
        ),
      for (final hub in [..._hubsOf(head?['head']), ..._hubsOf(fresh?['rows'])])
        CatalogHub(
          id: hub.id,
          title: hub.title,
          page: CatalogPage(items: hub.page.items.map(withAskState).map(_localized).toList()),
          style: hub.style,
        ),
    ];
    if (hubs.isEmpty) {
      final error = headError ?? freshError;
      if (error != null) {
        throw HolyArrsCatalogError(t.holyarrs.exploreFailed(reason: holyArrsErrorMessage(error)));
      }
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
    unawaited(_localizeInBackground([for (final hub in unique) ...hub.page.items]));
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
    return CatalogPage(
      items: all.sublist(start, end).map(_localized).toList(),
      hasMore: end < all.length,
      totalResults: all.length,
    );
  }

  @override
  Future<CatalogPage> fetchRow(CatalogRowId row, {int page = 1, int limit = 25}) async => const CatalogPage(items: []);

  /// Films et séries, comme la page Recherche de HolyArrs : les deux
  /// recherches TMDB partent ensemble, une seule en échec n'efface pas
  /// l'autre. Titres exacts d'abord (casse et accents ignorés), puis films
  /// et séries alternés dans l'ordre de pertinence de TMDB.
  /// Suggestions en direct (`/search/suggest`), rapides mais courtes :
  /// quelques films et séries dès deux caractères, en attendant la recherche
  /// complète.
  Future<List<CatalogItem>> suggest(String query) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    final items = (await _get('/api/v1/search/suggest', query: {'q': q, 'kind': 'all'}))['items'];
    if (items is! List) return const [];
    return _localize(
      [
        for (final i in items)
          if (i is Map<String, dynamic>) ?holyArrsSuggestItem(i, baseUrl: baseUrl),
      ].map(withKnownAsk).toList(),
      patience: const Duration(seconds: 1),
    );
  }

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
    final found = <CatalogItem>[];
    final m = movies ?? const <CatalogItem>[];
    final s = shows ?? const <CatalogItem>[];
    for (var i = 0; i < m.length || i < s.length; i++) {
      if (i < m.length) found.add(m[i]);
      if (i < s.length) found.add(s[i]);
    }
    final mixed = await _localize(found);
    // Le titre exact compte dans toutes ses langues.
    final key = foldSearchText(q);
    final exact = [
      for (final item in mixed)
        if (foldedTitlesOf(item).contains(key)) item,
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
    final [localized, ...related] = await _localize([
      detail.item,
      ...detail.related.take(relatedLimit),
    ], patience: const Duration(milliseconds: 700));
    return CatalogDetail(item: localized, cast: detail.cast.take(castLimit).toList(), related: related);
  }

  /// La bande-annonce d'un film ou d'une série ; null quand HolyArrs n'en a
  /// aucune, les a désactivées, ou ne répond pas. Un refus sans flux garde
  /// la clé YouTube qu'il donne.
  Future<HolyArrsTrailer?> fetchTrailer(MediaKind kind, int tmdb) async {
    final path = switch (kind) {
      MediaKind.movie => 'movie',
      MediaKind.show => 'show',
      _ => null,
    };
    final base = Uri.tryParse(baseUrl ?? '');
    if (path == null || base == null) return null;
    try {
      final response = await _request('GET', '/api/v1/trailer/$path/$tmdb');
      if (response.statusCode != 200 && response.statusCode != 404) return null;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) return null;
      final trailer = HolyArrsTrailer.fromJson(
        response.statusCode == 200 ? decoded : {'key': decoded['key']},
        base: base,
      );
      return trailer.isEmpty ? null : trailer;
    } catch (e) {
      appLogger.d('HolyArrs trailer unavailable', error: e);
      return null;
    }
  }

  /// Quotas hebdomadaires de l'utilisateur.
  bool? _canApprove;

  /// Le compte peut approuver les demandes des autres (droit `approve`).
  /// Retenu pour la session ; faux si la question échoue.
  Future<bool> canApproveAsks() async {
    final known = _canApprove;
    if (known != null) return known;
    try {
      final perms = (await _get('/api/v1/auth/me'))['perms'];
      return _canApprove = perms is List && perms.contains('approve');
    } catch (_) {
      return false;
    }
  }

  /// Les demandes de tout le monde qui attendent une décision, les plus
  /// récentes d'abord.
  Future<List<HolyArrsPendingAsk>> fetchAsksToApprove() async {
    final asks = (await _get('/api/v1/asks', query: {'state': 'asked', 'limit': '200'}))['asks'];
    if (asks is! List) return const [];
    return [
      for (final a in asks)
        if (a is Map<String, dynamic>) ?HolyArrsPendingAsk.fromJson(a),
    ];
  }

  /// Approuve la demande telle qu'elle a été faite. Vrai si HolyArrs l'accepte.
  Future<bool> approveAsk(int id) => _decideAsk(id, 'approve');

  /// Refuse la demande. Vrai si HolyArrs l'accepte.
  Future<bool> turnDownAsk(int id) => _decideAsk(id, 'turn-down');

  Future<bool> _decideAsk(int id, String action) async {
    final response = await _request('POST', '/api/v1/asks/$id/$action', jsonBody: const <String, dynamic>{});
    if (response.statusCode >= 300) return false;
    _watchlist.notify();
    return true;
  }

  Future<HolyArrsAskLimit> fetchAskLimit() async => HolyArrsAskLimit.fromJson(await _get('/api/v1/asks/limit'));

  /// Saisons d'une série (hors spéciaux) et ce qui en est déjà demandé.
  Future<HolyArrsShowSeasons> fetchShowSeasons(int tmdb) async {
    final body = await _get('/api/v1/metadata/show/$tmdb');
    final seasons = <HolyArrsSeason>[];
    final list = body['seasons'];
    if (list is List) {
      for (final s in list) {
        if (s is! Map) continue;
        final number = s['number'];
        if (number is! num || number <= 0) continue;
        final episodes = s['episode_count'];
        final year = s['year'];
        seasons.add(
          HolyArrsSeason(
            number: number.toInt(),
            episodeCount: episodes is num ? episodes.toInt() : 0,
            year: year is num && year > 0 ? year.toInt() : null,
          ),
        );
      }
    }
    final ask = body['ask'];
    Set<int>? asked;
    if (ask is Map && ask['state'] != 'turned_down') {
      final s = ask['seasons'];
      asked = {
        if (s is List)
          for (final n in s)
            if (n is num) n.toInt(),
      };
    }
    return HolyArrsShowSeasons(seasons: seasons, asked: asked);
  }

  /// Demande un film ou une série entière par son identifiant TMDB.
  /// Ce que les demandes de cette session ont appris : une liste déjà
  /// affichée (la recherche) se met à jour au retour de la fiche.
  final Map<(MediaKind, int), CatalogServerState> _askedStates = {};

  /// [item] avec l'état connu après une demande faite depuis l'app.
  CatalogItem withKnownAsk(CatalogItem item) {
    final tmdb = item.ids.tmdb;
    final state = tmdb == null ? null : _askedStates[(item.kind, tmdb)];
    if (state == null) return item;
    // Une nouvelle saison demandée ne retire pas « Disponible ».
    final merged = CatalogServerState(
      availability: state.availability ?? item.serverState?.availability,
      request: state.request,
    );
    return item.enrichedWith(
      CatalogItem(source: item.source, kind: item.kind, title: item.title, ids: item.ids, serverState: merged),
    );
  }

  /// Demande un titre ; pour une série, [seasons] restreint la demande à
  /// ces saisons (vide ou absent : toute la série).
  Future<HolyArrsAskResult> ask(MediaKind kind, int tmdb, {bool fourK = false, List<int>? seasons}) async {
    final response = await _request(
      'POST',
      '/api/v1/asks',
      jsonBody: {
        'id': 'tmdb:$tmdb',
        'kind': kind == MediaKind.show ? 'show' : 'movie',
        if (fourK) 'four_k': true,
        if (kind == MediaKind.show && seasons != null && seasons.isNotEmpty) 'seasons': seasons,
      },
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
        // L'Explorateur recharge ses rangées (Mes demandes, pastilles).
        _watchlist.notify();
        return const HolyArrsAskCreated();
      case 200:
        _askedStates[(kind, tmdb)] = pending;
        _watchlist.notify();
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
      return await _fetchAsks({'mine': '1'});
    } catch (_) {
      return const [];
    }
  }

  Future<List<CatalogItem>> fetchMyAsks() async => _localize(await _fetchAsks({'mine': '1'}));

  /// Mes demandes arrivées en bibliothèque, les plus récentes d'abord.
  Future<List<CatalogItem>> fetchReadyAsks({int limit = 20}) async =>
      _localize(await _fetchAsks({'mine': '1', 'state': 'available', 'limit': '$limit'}));

  Future<List<CatalogItem>> _fetchAsks(Map<String, String> query) async {
    final body = await _get('/api/v1/asks', query: query);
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
