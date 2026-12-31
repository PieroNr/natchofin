import 'dart:async';

import 'package:flutter/foundation.dart';

import '../media/media_hub.dart';
import '../media/media_item.dart';
import '../media/media_kind.dart';
import '../media/media_library.dart';
import '../services/jellyfin_client.dart';
import '../utils/app_logger.dart';

/// Séries qui ont reçu de nouveaux épisodes depuis le dernier vu par le
/// profil, connues de toutes les vignettes. Clé : `serveur:série`.
class NewEpisodesRegistry {
  NewEpisodesRegistry._();

  static final ValueNotifier<Set<String>> series = ValueNotifier(const {});

  static String keyOf(String? serverId, String seriesId) => '${serverId ?? ''}:$seriesId';

  /// Le bandeau d'une vignette : « Nouveaux épisodes » sur une série,
  /// « Nouvel épisode » sur un épisode pas encore commencé de cette série.
  static NewEpisodesBadge? badgeFor(MediaItem item, Set<String> known) {
    if (known.isEmpty) return null;
    switch (item.kind) {
      case MediaKind.show:
        return known.contains(keyOf(item.serverId, item.id)) ? NewEpisodesBadge.series : null;
      case MediaKind.episode:
        final seriesId = item.grandparentId;
        if (seriesId == null || item.isWatched || (item.viewOffsetMs ?? 0) > 0) return null;
        return known.contains(keyOf(item.serverId, seriesId)) ? NewEpisodesBadge.episode : null;
      default:
        return null;
    }
  }
}

enum NewEpisodesBadge { series, episode }

/// Ce que Natchofin ajoute à l'Accueil : les bibliothèques en raccourcis, les
/// recommandations et les séries aux nouveaux épisodes.
class NatchofinHomeProvider extends ChangeNotifier {
  NatchofinHomeProvider({
    required this.clients,
    required this.libraries,
    required this.hiddenLibraryKeys,
    this.changes,
  }) {
    changes?.addListener(_onSourcesChanged);
  }

  /// Les clients Jellyfin en ligne.
  final List<JellyfinClient> Function() clients;

  /// Les bibliothèques dans l'ordre choisi par l'utilisateur.
  final List<MediaLibrary> Function() libraries;
  final Set<String> Function() hiddenLibraryKeys;
  final Listenable? changes;

  List<MediaItem> _shortcuts = const [];
  List<MediaHub> _recommendations = const [];
  int _generation = 0;
  bool _disposed = false;

  List<MediaItem> get libraryShortcuts => _shortcuts;
  List<MediaHub> get recommendations => _recommendations;

  void _onSourcesChanged() => _rebuildShortcuts();

  /// Les raccourcis suivent l'ordre et les bibliothèques masquées sans
  /// requête : ils se refont à chaque changement.
  void _rebuildShortcuts() {
    if (_disposed) return;
    final byServer = {for (final client in clients()) client.serverId.value: client};
    final hidden = hiddenLibraryKeys();
    final next = <MediaItem>[
      for (final library in libraries())
        if (!library.hidden && !hidden.contains(library.globalKey) && byServer[library.serverId] != null)
          byServer[library.serverId]!.libraryShortcut(library),
    ];
    if (listEquals(next.map((i) => i.globalKey).toList(), _shortcuts.map((i) => i.globalKey).toList())) return;
    _shortcuts = List.unmodifiable(next);
    notifyListeners();
  }

  String? _followedSeries;

  /// Reprendre arrive souvent après le premier passage : relire quand la
  /// dernière série suivie change.
  void followOnDeck(List<MediaItem> onDeck) {
    final series = _recentSeriesOf(onDeck)?.grandparentId;
    if (series != null && series != _followedSeries) unawaited(refresh(onDeck: onDeck));
  }

  static MediaItem? _recentSeriesOf(List<MediaItem> onDeck) =>
      onDeck.where((i) => i.kind == MediaKind.episode && i.grandparentId != null).firstOrNull;

  /// Relit les recommandations et les nouveaux épisodes. [onDeck] donne la
  /// dernière série suivie, base des séries proches.
  Future<void> refresh({List<MediaItem> onDeck = const []}) async {
    final generation = ++_generation;
    _rebuildShortcuts();
    final online = clients();
    if (online.isEmpty) return;

    final recentEpisode = _recentSeriesOf(onDeck);
    _followedSeries = recentEpisode?.grandparentId;
    final recommendations = <MediaHub>[];
    final newSeries = <String>{};
    await Future.wait(
      online.map((client) async {
        final isSameServer = recentEpisode != null && recentEpisode.serverId == client.serverId.value;
        try {
          recommendations.addAll(
            await client.fetchNatchofinRecommendations(
              recentSeries: isSameServer
                  ? (id: recentEpisode.grandparentId!, title: recentEpisode.grandparentTitle ?? '')
                  : null,
            ),
          );
        } catch (e, st) {
          appLogger.w('Recommandations indisponibles', error: e, stackTrace: st);
        }
        try {
          final series = await client.fetchSeriesWithNewEpisodes();
          newSeries.addAll(series.map((id) => NewEpisodesRegistry.keyOf(client.serverId.value, id)));
        } catch (e, st) {
          appLogger.w('Nouveaux épisodes indisponibles', error: e, stackTrace: st);
        }
      }),
    );
    if (_disposed || generation != _generation) return;
    NewEpisodesRegistry.series.value = Set.unmodifiable(newSeries);
    _recommendations = List.unmodifiable(recommendations);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    changes?.removeListener(_onSourcesChanged);
    super.dispose();
  }
}
