import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_backend.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/models/catalog/catalog_item.dart';
import 'package:natchofin/models/catalog/catalog_metadata.dart';
import 'package:natchofin/services/catalog/catalog_library_dedupe.dart';

import '../../test_helpers/media_items.dart';

CatalogItem _title(String title, {int? year, MediaKind kind = MediaKind.movie, bool available = true}) => CatalogItem(
  source: CatalogSourceId.holyarrs,
  kind: kind,
  title: title,
  year: year,
  ids: CatalogItemIds(tmdb: title.hashCode),
  serverState: available ? const CatalogServerState(availability: CatalogAvailability.available) : null,
);

void main() {
  final library = [
    testMediaItem(id: 'a', backend: MediaBackend.jellyfin, kind: MediaKind.movie, title: 'Amélie', year: 2001),
    testMediaItem(id: 'b', backend: MediaBackend.jellyfin, kind: MediaKind.show, title: 'Dark'),
  ];

  test('an available title already in the library row leaves the grid', () {
    final kept = withoutLibraryCopies([
      _title('Amelie', year: 2001),
      _title('Dark', kind: MediaKind.show),
      _title('Dune', year: 2021),
    ], library);
    expect(kept.map((i) => i.title), ['Dune']);
  });

  test('a namesake stays: other year, other kind, or not available', () {
    final kept = withoutLibraryCopies([
      _title('Amélie', year: 1999),
      _title('Dark', kind: MediaKind.movie),
      _title('Amélie', year: 2001, available: false),
    ], library);
    expect(kept, hasLength(3));
  });

  test('a copy known under its original title is recognised', () {
    final copies = [
      testMediaItem(id: 'c', backend: MediaBackend.jellyfin, kind: MediaKind.movie, title: 'Steps', year: 2026),
    ];
    final item = CatalogItem(
      source: CatalogSourceId.holyarrs,
      kind: MediaKind.movie,
      title: 'Sœurs de sort',
      altTitles: const ['Steps'],
      year: 2026,
      ids: const CatalogItemIds(tmdb: 1),
      serverState: const CatalogServerState(availability: CatalogAvailability.available),
    );
    expect(withoutLibraryCopies([item], copies), isEmpty);
  });
}
