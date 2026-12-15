import '../../media/media_item.dart';
import '../../models/catalog/catalog_item.dart';
import '../../models/catalog/catalog_metadata.dart';
import '../../utils/search_relevance.dart';

/// Le catalogue sans les titres déjà montrés par la rangée Bibliothèque : un
/// titre disponible, de même nature, portant l'un de ses titres (accents et
/// casse ignorés) et de même année quand les deux la connaissent.
List<CatalogItem> withoutLibraryCopies(List<CatalogItem> catalog, List<MediaItem> library) {
  if (library.isEmpty) return catalog;
  bool inLibrary(CatalogItem item) {
    if (item.serverState?.availability != CatalogAvailability.available) return false;
    // Le catalogue et Jellyfin ne nomment pas toujours un titre dans la même langue.
    final titles = {
      for (final title in [item.title, ?item.originalTitle, ...item.altTitles]) foldSearchText(title),
    };
    return library.any(
      (copy) =>
          copy.kind == item.kind &&
          titles.contains(foldSearchText(copy.title)) &&
          (copy.year == null || item.year == null || copy.year == item.year),
    );
  }

  return [
    for (final item in catalog)
      if (!inLibrary(item)) item,
  ];
}
