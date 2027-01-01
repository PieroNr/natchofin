import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/models/catalog/catalog_item.dart';
import 'package:natchofin/widgets/tv_spotlight_scaffold.dart';

CatalogItem _item(String title, String? original) => CatalogItem(
  source: CatalogSourceId.holyarrs,
  kind: MediaKind.movie,
  title: title,
  originalTitle: original,
  ids: const CatalogItemIds(),
);

void main() {
  test('titre traduit : le logo est remplacé par le titre écrit', () {
    expect(logoMatchesTitle(_item('Projet Dernière Chance', 'Project Hail Mary'), 'fr'), isFalse);
  });

  test('titre identique au titre d\'origine : le logo reste', () {
    expect(logoMatchesTitle(_item('Iron Man', 'Iron Man'), 'fr'), isTrue);
    expect(logoMatchesTitle(_item('Amélie', 'amélie'), 'fr'), isTrue);
  });

  test('en anglais ou sans titre d\'origine : le logo reste', () {
    expect(logoMatchesTitle(_item('Spirited Away', '千と千尋の神隠し'), 'en'), isTrue);
    expect(logoMatchesTitle(_item('Dune', null), 'fr'), isTrue);
  });
}
