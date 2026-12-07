import '../../media/media_item.dart';
import '../../models/catalog/catalog_item.dart';
import '../../models/catalog/catalog_metadata.dart';
import '../../utils/search_relevance.dart';

/// Le catalogue sans les titres déjà montrés par la rangée Bibliothèque : un
/// titre disponible, de même nature, au titre identique (accents et casse
/// ignorés) et de même année quand les deux la connaissent.
List<CatalogItem> withoutLibraryCopies(List<CatalogItem> catalog, List<MediaItem> library) {
  if (library.isEmpty) return catalog;
  bool inLibrary(CatalogItem item) {
    if (item.serverState?.availability != CatalogAvailability.available) return false;
    final title = foldSearchText(item.title);
    return library.any(
      (copy) =>
          copy.kind == item.kind &&
          foldSearchText(copy.title) == title &&
          (copy.year == null || item.year == null || copy.year == item.year),
    );
  }

  return [
    for (final item in catalog)
      if (!inLibrary(item)) item,
  ];
}
