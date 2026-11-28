import '../../media/media_kind.dart';
import '../../models/catalog/catalog_cast_member.dart';
import '../../models/catalog/catalog_item.dart';
import '../catalog/catalog_source.dart';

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

/// Seules les images publiques (TMDB) sont utilisées : une image
/// `/api/v1/artwork/…` exige la session HolyArrs, que le chargeur d'images
/// n'envoie pas.
String? _image(Object? v) {
  final url = _text(v);
  if (url == null) return null;
  return url.startsWith('https://') || url.startsWith('http://') ? url : null;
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

/// Une tuile de rangée, un hero ou un titre similaire.
CatalogItem? holyArrsItem(Map<String, dynamic> json) {
  final kind = _kind(json['kind']);
  final tmdb = _int(json['tmdb_id']);
  final title = _text(json['name']);
  if (kind == null || tmdb == null || title == null) return null;
  return CatalogItem(
    source: CatalogSourceId.holyarrs,
    kind: kind,
    title: title,
    year: _int(json['year']),
    overview: _text(json['overview']),
    genres: _strings(json['genres']),
    trailerUrl: _youTube(json['trailer_key']),
    ids: CatalogItemIds(tmdb: tmdb),
    posterUrl: _image(json['poster']),
    backdropUrl: _image(json['backdrop']) ?? _image(json['card_art']),
    logoUrl: _image(json['card_logo']) ?? _image(json['logo']),
  );
}

/// Une suggestion de recherche (`/search/suggest`). Les titres connus
/// seulement de la bibliothèque, sans identifiant TMDB, sont ignorés.
CatalogItem? holyArrsSuggestItem(Map<String, dynamic> json) {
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
    posterUrl: _image(json['art']),
  );
}

/// La fiche détaillée (`/metadata/{kind}/{tmdb}`).
CatalogDetail holyArrsDetail(CatalogItem item, Map<String, dynamic> json) {
  final full = holyArrsItem(json);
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
    logoUrl: _image(json['logo']) ?? full?.logoUrl,
    tagline: _text(json['tagline']),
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
          if (s is Map<String, dynamic>) ?holyArrsItem(s),
    ],
  );
}
