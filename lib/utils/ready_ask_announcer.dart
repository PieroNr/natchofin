import 'package:flutter/material.dart';

import '../i18n/strings.g.dart';
import '../media/media_item.dart';
import '../services/base_shared_preferences_service.dart';
import '../widgets/dialog_action_button.dart';
import 'dialogs.dart';
import 'media_navigation_helper.dart';

/// Annonce, à l'ouverture, les demandes arrivées en bibliothèque depuis la
/// dernière fois : « Dune est prêt ». Chaque demande n'est annoncée qu'une
/// fois ; au tout premier passage, les demandes déjà prêtes sont notées sans
/// popin, pour ne pas en afficher une pile.
class ReadyAskAnnouncer {
  ReadyAskAnnouncer._();

  static const _key = 'natchofin_announced_ready_asks';
  static bool _showing = false;

  /// Les demandes prêtes pas encore annoncées. Les note comme annoncées.
  @visibleForTesting
  static Future<List<MediaItem>> takeUnannounced(List<MediaItem> ready) async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    final known = prefs.getStringList(_key);
    final keys = ready.map((i) => i.globalKey).toList();
    if (known == null) {
      await prefs.setStringList(_key, keys);
      return const [];
    }
    final fresh = ready.where((i) => !known.contains(i.globalKey)).toList();
    if (fresh.isNotEmpty) await prefs.setStringList(_key, {...known, ...keys}.toList());
    return fresh;
  }

  static Future<void> announce(BuildContext context, List<MediaItem> ready) async {
    if (_showing || ready.isEmpty) return;
    final fresh = await takeUnannounced(ready);
    if (fresh.isEmpty || !context.mounted) return;
    _showing = true;
    try {
      final first = fresh.first;
      final title = first.displayTitle;
      final watch = await showScopedDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(t.holyarrs.readyAnnouncement.title),
          content: Text(
            fresh.length == 1
                ? t.holyarrs.readyAnnouncement.one(title: title)
                : t.holyarrs.readyAnnouncement.many(title: title, n: fresh.length - 1),
          ),
          actions: [
            DialogActionButton(onPressed: () => Navigator.pop(dialogContext, false), label: t.common.later),
            DialogActionButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              label: t.holyarrs.readyAnnouncement.watch,
              isPrimary: true,
              autofocus: true,
            ),
          ],
        ),
      );
      if (watch == true && context.mounted) await navigateToMediaItem(context, first);
    } finally {
      _showing = false;
    }
  }
}
