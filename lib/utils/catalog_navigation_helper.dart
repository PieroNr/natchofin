import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../media/media_item.dart';
import '../models/catalog/catalog_item.dart';
import '../models/catalog/catalog_metadata.dart';
import '../screens/catalog_item_detail_screen.dart';
import '../services/catalog/catalog_library_matcher.dart';
import '../widgets/wait_indicator.dart';
import 'app_logger.dart';
import 'media_navigation_helper.dart';

/// Open a catalog item (Explore tab tap sink, routed here by the catalog
/// branches in `navigateToMediaItem` / `navigateToMediaItemDetails`).
///
/// Always lands on [CatalogItemDetailScreen]; the screen resolves library
/// availability itself and lists the matching libraries in place ("In these
/// libraries"), rather than redirecting matched items to a different screen.
Future<void> navigateToCatalogItem(BuildContext context, CatalogItem item) async {
  await Navigator.push(context, MaterialPageRoute(builder: (_) => CatalogItemDetailScreen(item: item)));
}

/// Ouvre un titre HolyArrs : disponible ou validé, directement sa fiche
/// dans la bibliothèque ; sinon (ou s'il n'y est pas encore), sa fiche
/// HolyArrs, où se trouvent Demander et la bande-annonce.
Future<void> openHolyArrsCatalogItem(BuildContext context, CatalogItem item) async {
  if (item.serverState?.availability == CatalogAvailability.available ||
      item.serverState?.request == CatalogRequestState.approved) {
    MediaItem? match;
    try {
      final result = await runWithWaitIndicator(context, context.read<CatalogLibraryMatcher>().match(item));
      match = result.items.where((m) => m.kind == item.kind).firstOrNull ?? result.items.firstOrNull;
    } catch (e) {
      appLogger.d('Library match failed for ${item.title}', error: e);
    }
    if (!context.mounted) return;
    if (match != null) {
      await navigateToMediaItemDetails(context, match);
      return;
    }
  }
  if (!context.mounted) return;
  await navigateToCatalogItem(context, item);
}
