import 'package:natchofin/services/catalog/catalog_library_matcher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/models/catalog/catalog_item.dart';
import 'package:natchofin/models/catalog/catalog_metadata.dart';
import 'package:natchofin/services/holyarrs/holyarrs_catalog_mapper.dart';

const _row = {
  'tmdb_id': '1726',
  'kind': 'movie',
  'name': 'Iron Man',
  'year': 2008,
  'poster': 'https://image.tmdb.org/t/p/w342/poster.jpg',
  'backdrop': 'https://image.tmdb.org/t/p/w1280/backdrop.jpg',
  'overview': 'A billionaire builds a suit.',
  'genres': ['Action', 'Adventure'],
  'in_library': false,
  'ask': null,
  'trailer_key': '8ugaeA-nMTc',
  'card_logo': 'https://image.tmdb.org/t/p/w500/logo.png',
};

void main() {
  group('holyArrsItem', () {
    test('maps a row item', () {
      final item = holyArrsItem(_row)!;
      expect(item.source, CatalogSourceId.holyarrs);
      expect(item.kind, MediaKind.movie);
      expect(item.title, 'Iron Man');
      expect(item.year, 2008);
      expect(item.ids.tmdb, 1726);
      expect(item.overview, 'A billionaire builds a suit.');
      expect(item.genres, ['Action', 'Adventure']);
      expect(item.posterUrl, 'https://image.tmdb.org/t/p/w342/poster.jpg');
      expect(item.backdropUrl, 'https://image.tmdb.org/t/p/w1280/backdrop.jpg');
      expect(item.logoUrl, 'https://image.tmdb.org/t/p/w500/logo.png');
      expect(item.trailerUrl, 'https://www.youtube.com/watch?v=8ugaeA-nMTc');
    });

    test('a show is a show', () {
      expect(holyArrsItem({..._row, 'kind': 'show'})!.kind, MediaKind.show);
    });

    test('music, missing ids and odd shapes are skipped', () {
      expect(holyArrsItem({..._row, 'kind': 'artist'}), isNull);
      expect(holyArrsItem({..._row, 'tmdb_id': null}), isNull);
      expect(holyArrsItem({..._row, 'tmdb_id': 'abc'}), isNull);
      expect(holyArrsItem({..._row, 'name': 12}), isNull);
    });

    test('artwork that needs a HolyArrs session is left out', () {
      final item = holyArrsItem({..._row, 'poster': '/api/v1/artwork/x.jpg'})!;
      expect(item.posterUrl, isNull);
    });
  });

  test('holyArrsSuggestItem maps a search suggestion', () {
    final item = holyArrsSuggestItem({
      'kind': 'show',
      'name': 'Dune: Prophecy',
      'sub': 'Show · 2024',
      'art': 'https://image.tmdb.org/t/p/w500/art.jpg',
      'tmdb': '90228',
    })!;
    expect(item.kind, MediaKind.show);
    expect(item.title, 'Dune: Prophecy');
    expect(item.year, 2024);
    expect(item.ids.tmdb, 90228);
    expect(item.posterUrl, 'https://image.tmdb.org/t/p/w500/art.jpg');
    expect(holyArrsSuggestItem({'kind': 'movie', 'name': 'Library only', 'title_id': 6}), isNull);
  });

  test('holyArrsDetail adds what the detail page knows', () {
    final base = holyArrsItem(_row)!;
    final detail = holyArrsDetail(base, {
      ..._row,
      'runtime_minutes': 126,
      'rating': 'PG-13',
      'score': 7.7,
      'votes': 29270,
      'tagline': 'Heroes are built.',
      'logo': 'https://image.tmdb.org/t/p/w500/logo2.png',
      'people': [
        {
          'name': 'Robert Downey Jr.',
          'role': 'actor',
          'character': 'Tony Stark',
          'profile': 'https://image.tmdb.org/p.jpg',
        },
        {'name': 'Jon Favreau', 'role': 'director'},
      ],
      'similar': [
        {..._row, 'tmdb_id': '284054', 'name': 'Black Panther'},
        {..._row, 'kind': 'artist'},
      ],
    });
    expect(detail.item.runtimeMinutes, 126);
    expect(detail.item.certification, 'PG-13');
    expect(detail.item.rating, 7.7);
    expect(detail.item.votes, 29270);
    expect(detail.item.tagline, 'Heroes are built.');
    expect(detail.cast.single.name, 'Robert Downey Jr.');
    expect(detail.cast.single.secondary, 'Tony Stark');
    expect(detail.related.map((i) => i.title), ['Black Panther']);
  });

  test('the original title feeds the library lookup, whatever the app language', () {
    final base = holyArrsItem({..._row, 'name': "L'Odyssée"})!;
    final detail = holyArrsDetail(base, {..._row, 'name': "L'Odyssée", 'original_title': 'The Odyssey'});
    expect(detail.item.originalTitle, 'The Odyssey');
    expect(CatalogLibraryMatcher.lookupTitles(detail.item).take(2), ['The Odyssey', "L'Odyssée"]);
    expect(holyArrsItem({..._row, 'original_title': 'Original'})!.originalTitle, 'Original');
  });

  group('server state', () {
    test('a title in the library is available', () {
      final item = holyArrsItem({..._row, 'in_library': true})!;
      expect(item.serverState?.availability, CatalogAvailability.available);
    });

    test('ask states map to request states', () {
      CatalogRequestState? state(String s) => holyArrsItem({
        ..._row,
        'ask': {'id': 1, 'state': s, 'mine': true},
      })!.serverState?.request;
      expect(state('asked'), CatalogRequestState.pending);
      expect(state('approved'), CatalogRequestState.approved);
      expect(state('turned_down'), CatalogRequestState.declined);
      expect(
        holyArrsItem({
          ..._row,
          'ask': {'state': 'available'},
        })!.serverState?.availability,
        CatalogAvailability.available,
      );
    });

    test('nothing known, no state', () {
      expect(holyArrsItem(_row)!.serverState, isNull);
    });
  });

  group('in French', () {
    setUp(() => LocaleSettings.setLocale(AppLocale.fr));
    tearDown(() => LocaleSettings.setLocaleSync(AppLocale.en));

    test('genres read in French', () {
      final item = holyArrsItem({
        ..._row,
        'genres': ['Adventure', 'Family', 'Science Fiction', 'Sci-Fi & Fantasy', 'Something New'],
      })!;
      expect(item.genres, [
        'Aventure',
        'Familial',
        'Science-Fiction',
        'Science-Fiction & Fantastique',
        'Something New',
      ]);
    });

    test('the English tagline is left out', () {
      final detail = holyArrsDetail(holyArrsItem(_row)!, {..._row, 'tagline': 'Heroes are built.'});
      expect(detail.item.tagline, isNull);
    });
  });
}
