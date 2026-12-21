import '../../media/media_kind.dart';
import '../../models/catalog/catalog_cast_member.dart';
import '../../models/catalog/catalog_item.dart';
import '../../models/catalog/catalog_metadata.dart';
import '../catalog/catalog_source.dart';
import 'holyarrs_genres.dart';

/// Conversion des réponses de l'Explorateur HolyArrs vers le modèle de
/// catalogue de l'app. Tout champ inattendu donne `null` plutôt qu'une
/// exception : une tuile illisible est simplement ignorée.

MediaKind? _kind(Object? v) => switch (v) {
  'movie' => MediaKind.movie,
  'show' => MediaKind.show,
  _ => null,
};

int? _int(Object? v) => switch (v) {
  int i => i,
  num n => n.toInt(),
  String s => int.tryParse(s),
  _ => null,
};

double? _double(Object? v) => switch (v) {
  num n => n.toDouble(),
  String s => double.tryParse(s),
  _ => null,
};

String? _text(Object? v) => v is String && v.trim().isNotEmpty ? v : null;

/// Image absolue (TMDB), ou image HolyArrs `/api/v1/artwork/…` rendue
/// absolue avec [baseUrl] ; le cookie de session lui est ajouté au
/// chargement (voir `HolyArrsImageAuth`).
String? _image(Object? v, [String? baseUrl]) {
  final url = _text(v);
  if (url == null) return null;
  if (url.startsWith('https://') || url.startsWith('http://')) return url;
  if (baseUrl != null && baseUrl.isNotEmpty && url.startsWith('/api/v1/artwork/')) return '$baseUrl$url';
  return null;
}

String? _youTube(Object? key) {
  final k = _text(key);
  return k == null ? null : 'https://www.youtube.com/watch?v=$k';
}

List<String>? _strings(Object? v) => v is List
    ? [
        for (final e in v)
          if (e is String) e,
      ]
    : null;

/// Ce que HolyArrs sait du titre : présent en bibliothèque (`in_library`,
/// ou `owned` sur les tuiles de l'Explorateur), ou demandé
/// (`ask.state` : `asked`, `approved`, `turned_down`, `available`).
CatalogServerState? holyArrsServerState(Map<String, dynamic> json) {
  final ask = json['ask'];
  final askState = ask is Map ? ask['state'] : null;
  final available = json['in_library'] == true || json['owned'] == true || askState == 'available';
  final request = switch (askState) {
    'asked' => CatalogRequestState.pending,
    'approved' => CatalogRequestState.approved,
    'turned_down' => CatalogRequestState.declined,
    _ => null,
  };
  if (!available && request == null) return null;
  return CatalogServerState(
    availability: available ? CatalogAvailability.available : null,
    request: request,
    askReady: askState == 'available',
  );
}

/// Une tuile de rangée, un hero ou un titre similaire.
CatalogItem? holyArrsItem(Map<String, dynamic> json, {String? baseUrl}) {
  final kind = _kind(json['kind']);
  final tmdb = _int(json['tmdb_id']);
  final title = _text(json['name']);
  if (kind == null || tmdb == null || title == null) return null;
  return CatalogItem(
    source: CatalogSourceId.holyarrs,
    kind: kind,
    title: title,
    // Le titre original sert au rapprochement avec Jellyfin, qui peut
    // connaître le titre sous une autre langue que celle de l'app.
    originalTitle: _text(json['original_title']),
    year: _int(json['year']),
    overview: _text(json['overview']),
    genres: _strings(json['genres'])?.map(holyArrsGenre).toList(),
    trailerUrl: _youTube(json['trailer_key']),
    ids: CatalogItemIds(tmdb: tmdb),
    posterUrl: _image(json['poster'], baseUrl),
    backdropUrl: _image(json['backdrop'], baseUrl) ?? _image(json['card_art'], baseUrl),
    logoUrl: _image(json['card_logo'], baseUrl) ?? _image(json['logo'], baseUrl),
    serverState: holyArrsServerState(json),
  );
}

/// Une suggestion de recherche (`/search/suggest`). Les titres connus
/// seulement de la bibliothèque, sans identifiant TMDB, sont ignorés.
CatalogItem? holyArrsSuggestItem(Map<String, dynamic> json, {String? baseUrl}) {
  final kind = _kind(json['kind']);
  final tmdb = _int(json['tmdb']);
  final title = _text(json['name']);
  if (kind == null || tmdb == null || title == null) return null;
  final year = RegExp(r'(\d{4})\s*$').firstMatch(_text(json['sub']) ?? '')?.group(1);
  return CatalogItem(
    source: CatalogSourceId.holyarrs,
    kind: kind,
    title: title,
    year: year == null ? null : int.tryParse(year),
    ids: CatalogItemIds(tmdb: tmdb),
    posterUrl: _image(json['art'], baseUrl),
    serverState: holyArrsServerState({
      'in_library': json['state'] == 'have',
      'ask': {'state': json['state'] == 'asked' ? 'asked' : null},
    }),
  );
}

/// Un résultat de recherche (`/titles/lookup`, `/shows/lookup`). `title_id`
/// signale un titre déjà dans la bibliothèque ; les titres masqués et ceux
/// sans identifiant TMDB sont ignorés.
CatalogItem? holyArrsLookupItem(Map<String, dynamic> json, MediaKind kind, {String? baseUrl}) {
  final ids = json['ids'];
  final tmdb = ids is Map ? _int(ids['tmdb']) : null;
  final title = _text(json['name']);
  if (tmdb == null || title == null || json['hidden'] == true) return null;
  final year = _int(json['year']);
  final titleId = _int(json['title_id']);
  return CatalogItem(
    source: CatalogSourceId.holyarrs,
    kind: kind,
    title: title,
    year: year == null || year <= 0 ? null : year,
    overview: _text(json['overview']),
    ids: CatalogItemIds(tmdb: tmdb),
    posterUrl: _image(json['poster'], baseUrl),
    serverState: holyArrsServerState({'in_library': titleId != null && titleId > 0, 'ask': json['ask']}),
  );
}

/// La fiche détaillée (`/metadata/{kind}/{tmdb}`).
CatalogDetail holyArrsDetail(CatalogItem item, Map<String, dynamic> json, {String? baseUrl}) {
  final full = holyArrsItem(json, baseUrl: baseUrl);
  final videos = json['videos'];
  String? trailerKey;
  if (videos is List) {
    for (final v in videos) {
      if (v is Map && v['type'] == 'Trailer' && v['key'] is String) {
        trailerKey = v['key'] as String;
        break;
      }
    }
  }
  final enriched = CatalogItem(
    source: CatalogSourceId.holyarrs,
    kind: item.kind,
    title: full?.title ?? item.title,
    originalTitle: full?.originalTitle,
    year: full?.year,
    overview: full?.overview,
    runtimeMinutes: _int(json['runtime_minutes']),
    rating: _double(json['score']),
    votes: _int(json['votes']),
    genres: full?.genres,
    certification: _text(json['rating']),
    trailerUrl: full?.trailerUrl ?? _youTube(trailerKey),
    ids: item.ids,
    posterUrl: full?.posterUrl,
    backdropUrl: full?.backdropUrl,
    logoUrl: _image(json['logo'], baseUrl) ?? full?.logoUrl,
    // L'accroche n'existe qu'en anglais : mieux vaut rien qu'une phrase
    // dans une autre langue que le reste de la fiche.
    tagline: holyArrsTextsReadable ? _text(json['tagline']) : null,
    serverState: holyArrsServerState(json),
  );
  final people = json['people'];
  final similar = json['similar'];
  return CatalogDetail(
    item: item.enrichedWith(enriched),
    cast: [
      if (people is List)
        for (final p in people)
          if (p is Map && p['role'] == 'actor' && _text(p['name']) != null)
            CatalogCastMember(
              name: p['name'] as String,
              secondary: _text(p['character']),
              imageUrl: _image(p['profile']),
            ),
    ],
    related: [
      if (similar is List)
        for (final s in similar)
          if (s is Map<String, dynamic>) ?holyArrsItem(s, baseUrl: baseUrl),
    ],
  );
}
