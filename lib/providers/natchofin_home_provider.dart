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

  /// Un titre reste « Nouveau » une semaine après son arrivée.
  static const Duration newTitleWindow = Duration(days: 7);

  /// Le bandeau d'une vignette : « Nouveaux épisodes » sur une série,
  /// « Nouvel épisode » sur un épisode pas encore commencé de cette série,
  /// « Nouveau » sur un film ou une série arrivés cette semaine et jamais vus.
  static NewEpisodesBadge? badgeFor(MediaItem item, Set<String> known, {DateTime? now}) {
    switch (item.kind) {
      case MediaKind.show:
        if (known.contains(keyOf(item.serverId, item.id))) return NewEpisodesBadge.series;
        return (item.viewedLeafCount ?? 0) == 0 && _isRecent(item, now) ? NewEpisodesBadge.newTitle : null;
      case MediaKind.episode:
        final seriesId = item.grandparentId;
        if (seriesId == null || item.isWatched || (item.viewOffsetMs ?? 0) > 0) return null;
        return known.contains(keyOf(item.serverId, seriesId)) ? NewEpisodesBadge.episode : null;
      case MediaKind.movie:
        return !item.isWatched && (item.viewOffsetMs ?? 0) == 0 && _isRecent(item, now)
            ? NewEpisodesBadge.newTitle
            : null;
      default:
        return null;
    }
  }

  static bool _isRecent(MediaItem item, DateTime? now) {
    final added = item.addedAt;
    if (added == null || added <= 0) return false;
    final at = DateTime.fromMillisecondsSinceEpoch(added * 1000);
    return (now ?? DateTime.now()).difference(at) < newTitleWindow;
  }
}

/// Rang des titres du Top 10 de la maison, par clé globale de l'élément.
class Top10Registry {
  Top10Registry._();

  static final ValueNotifier<Map<String, int>> ranks = ValueNotifier(const {});
}

enum NewEpisodesBadge { series, episode, newTitle }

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
  List<MediaItem> _favorites = const [];
  List<MediaItem> _top10 = const [];
  int _generation = 0;
  bool _disposed = false;

  List<MediaItem> get libraryShortcuts => _shortcuts;
  List<MediaHub> get recommendations => _recommendations;

  /// « Ma liste » : les favoris Jellyfin du profil.
  List<MediaItem> get favorites => _favorites;

  /// Le Top 10 de la semaine de la maison, dans l'ordre du classement.
  List<MediaItem> get top10 => _top10;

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
    final favorites = <MediaItem>[];
    final top10 = <MediaItem>[];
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
          favorites.addAll(await client.fetchNatchofinFavorites());
        } catch (e, st) {
          appLogger.w('Ma liste indisponible', error: e, stackTrace: st);
        }
        try {
          top10.addAll(await client.fetchNatchofinTop10());
        } catch (e, st) {
          appLogger.w('Top 10 indisponible', error: e, stackTrace: st);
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
    _favorites = List.unmodifiable(favorites);
    _top10 = List.unmodifiable(top10.take(10));
    Top10Registry.ranks.value = {for (var i = 0; i < _top10.length; i++) _top10[i].globalKey: i + 1};
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    changes?.removeListener(_onSourcesChanged);
    super.dispose();
  }
}
