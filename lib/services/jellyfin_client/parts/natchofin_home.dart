part of '../../jellyfin_client.dart';

/// Rangées propres à l'accueil de Natchofin : raccourcis de bibliothèques,
/// recommandations et séries qui ont reçu de nouveaux épisodes.
mixin _JellyfinNatchofinHomeMethods on _JellyfinClientInternals {
  /// Fenêtre des nouveaux épisodes : au-delà, l'étiquette disparaît même si
  /// l'épisode n'a pas été vu, comme sur les plateformes de streaming.
  static const Duration newEpisodesWindow = Duration(days: 60);

  /// Une tuile 16:9 qui ouvre [library], illustrée par son image Jellyfin.
  MediaItem libraryShortcut(MediaLibrary library) {
    final image = '/Items/${_segment(library.id)}/Images/Primary';
    return MediaItem.jellyfin(
      dialect: dialect,
      id: library.id,
      kind: MediaKind.clip,
      title: library.title,
      thumbPath: _absolutizeImagePath('$image?maxWidth=640'),
      artPath: _absolutizeImagePath('$image?maxWidth=1280'),
      libraryId: library.id,
      libraryTitle: library.title,
      serverId: serverId.value,
      serverName: serverName,
    );
  }

  Future<List<Map<String, dynamic>>> _natchofinItems(String path, Map<String, dynamic> query) async {
    final response = await _http.get(path, queryParameters: query);
    throwIfHttpError(response);
    final data = response.data;
    if (data is List) return data.whereType<Map<String, dynamic>>().toList();
    return _itemsArray(data);
  }

  /// Les recommandations de films de Jellyfin (« Parce que vous avez regardé
  /// … »), puis des séries proches de [recentSeries], la dernière suivie.
  Future<List<MediaHub>> fetchNatchofinRecommendations({
    int limit = defaultHubPreviewLimit,
    ({String id, String title})? recentSeries,
  }) async {
    final hubs = <MediaHub>[];
    final moviesFuture = _http.get(
      '/Movies/Recommendations',
      queryParameters: {
        'userId': connection.userId,
        'categoryLimit': '3',
        'itemLimit': '$limit',
        'Fields': _hubRowFields,
        ...jellyfinImageQueryParameters,
      },
    );
    final seriesFuture = recentSeries == null
        ? null
        : _natchofinItems('/Items/${_segment(recentSeries.id)}/Similar', {
            'userId': connection.userId,
            'Limit': '${limit * 2}',
            'Fields': _hubRowFields,
            ...jellyfinImageQueryParameters,
          });

    try {
      final response = await moviesFuture;
      throwIfHttpError(response);
      final categories = response.data;
      if (categories is List) {
        for (final category in categories.whereType<Map<String, dynamic>>()) {
          final items = category['Items'];
          if (items is! List) continue;
          final title = _recommendationTitle(category);
          if (title == null) continue;
          final hub = JellyfinMappers.syntheticHub(
            mapItem: _mapItem,
            identifier: 'natchofin.reco.${category['CategoryId'] ?? hubs.length}',
            title: title,
            type: 'movie',
            items: items.whereType<Map<String, dynamic>>().toList(),
            previewLimit: limit,
            serverId: serverId,
            serverName: serverName,
          );
          if (hub.items.isNotEmpty) hubs.add(hub);
        }
      }
    } catch (e, st) {
      appLogger.w('Recommandations de films illisibles', error: e, stackTrace: st);
    }

    if (seriesFuture != null) {
      try {
        final rows = await seriesFuture;
        final unseen = rows.where((row) => (row['UserData'] as Map?)?['Played'] != true).take(limit).toList();
        final hub = JellyfinMappers.syntheticHub(
          mapItem: _mapItem,
          identifier: 'natchofin.reco.series.${recentSeries!.id}',
          title: t.discover.becauseYouWatched(title: recentSeries.title),
          type: 'show',
          items: unseen,
          previewLimit: limit,
          serverId: serverId,
          serverName: serverName,
        );
        if (hub.items.isNotEmpty) hubs.insert(hubs.isEmpty ? 0 : 1, hub);
      } catch (e, st) {
        appLogger.w('Séries proches illisibles', error: e, stackTrace: st);
      }
    }
    return hubs;
  }

  static String? _recommendationTitle(Map<String, dynamic> category) {
    final name = category['BaselineItemName'];
    if (name is! String || name.isEmpty) return null;
    return switch (category['RecommendationType']) {
      'SimilarToRecentlyPlayed' => t.discover.becauseYouWatched(title: name),
      'SimilarToLikedItem' => t.discover.becauseYouLiked(title: name),
      'HasDirectorFromRecentlyPlayed' || 'HasLikedDirector' => t.discover.fromDirector(name: name),
      'HasActorFromRecentlyPlayed' || 'HasLikedActor' => t.discover.withActor(name: name),
      _ => null,
    };
  }

  /// Les séries de ce profil qui ont reçu, depuis le dernier épisode regardé,
  /// des épisodes encore jamais vus. Une série jamais commencée n'en fait pas
  /// partie.
  Future<Set<String>> fetchSeriesWithNewEpisodes({DateTime? now}) async {
    final since = (now ?? DateTime.now()).toUtc().subtract(newEpisodesWindow);
    final recent = await _natchofinItems('/Users/${_segment(connection.userId)}/Items', {
      'IncludeItemTypes': 'Episode',
      'Recursive': 'true',
      'IsPlayed': 'false',
      'MinDateCreated': since.toIso8601String(),
      'SortBy': 'DateCreated',
      'SortOrder': 'Descending',
      'Fields': 'DateCreated',
      'EnableImages': 'false',
      'EnableUserData': 'false',
      'Limit': '500',
    });
    final newestBySeries = <String, DateTime>{};
    for (final row in recent) {
      final seriesId = row['SeriesId'];
      final created = DateTime.tryParse(row['DateCreated'] as String? ?? '');
      if (seriesId is! String || created == null) continue;
      final known = newestBySeries[seriesId];
      if (known == null || created.isAfter(known)) newestBySeries[seriesId] = created;
    }

    final result = <String>{};
    final entries = newestBySeries.entries.take(40).toList();
    // Quelques requêtes à la fois : une par série, plafonnée.
    for (var i = 0; i < entries.length; i += 6) {
      final batch = entries.skip(i).take(6);
      await Future.wait(
        batch.map((entry) async {
          try {
            final lastPlayed = await _lastPlayedEpisodeDate(entry.key);
            if (lastPlayed != null && entry.value.isAfter(lastPlayed)) result.add(entry.key);
          } catch (e, st) {
            appLogger.w('Dernier épisode vu illisible', error: e, stackTrace: st);
          }
        }),
      );
    }
    return result;
  }

  Future<DateTime?> _lastPlayedEpisodeDate(String seriesId) async {
    final rows = await _natchofinItems('/Users/${_segment(connection.userId)}/Items', {
      'ParentId': seriesId,
      'IncludeItemTypes': 'Episode',
      'Recursive': 'true',
      'SortBy': 'DatePlayed',
      'SortOrder': 'Descending',
      'Filters': 'IsPlayed',
      'EnableImages': 'false',
      'Limit': '1',
    });
    if (rows.isEmpty) return null;
    final played = (rows.first['UserData'] as Map?)?['LastPlayedDate'];
    return played is String ? DateTime.tryParse(played) : null;
  }

  /// « Ma liste » : les favoris du profil, les plus récemment ajoutés d'abord.
  Future<List<MediaItem>> fetchNatchofinFavorites({int limit = defaultHubPreviewLimit}) async {
    final rows = await _natchofinItems('/Users/${_segment(connection.userId)}/Items', {
      'Filters': 'IsFavorite',
      'Recursive': 'true',
      'IncludeItemTypes': 'Movie,Series',
      'SortBy': 'DateCreated',
      'SortOrder': 'Descending',
      'Limit': '$limit',
      'Fields': _hubRowFields,
      ...jellyfinImageQueryParameters,
    });
    return _mapItems(rows);
  }

  /// Le Top 10 de la maison, calculé sur le serveur (`top10-maison.py`) :
  /// la collection porte le classement dans son identifiant [top10ProviderKey].
  Future<List<MediaItem>> fetchNatchofinTop10() async {
    final collections = await _natchofinItems('/Users/${_segment(connection.userId)}/Items', {
      'IncludeItemTypes': 'BoxSet',
      'Recursive': 'true',
      'Fields': 'ProviderIds',
      'EnableImages': 'false',
      'Limit': '200',
    });
    String? ranking;
    for (final collection in collections) {
      final ids = collection['ProviderIds'];
      if (ids is Map && ids[top10ProviderKey] is String) {
        ranking = ids[top10ProviderKey] as String;
        break;
      }
    }
    final order = ranking?.split(',').where((id) => id.isNotEmpty).toList() ?? const <String>[];
    if (order.isEmpty) return const [];
    final rows = await _natchofinItems('/Users/${_segment(connection.userId)}/Items', {
      'Ids': order.join(','),
      'Fields': _hubRowFields,
      ...jellyfinImageQueryParameters,
    });
    final byId = {for (final item in _mapItems(rows)) item.id: item};
    return [
      for (final id in order)
        if (byId[id] != null) byId[id]!,
    ];
  }

  static const top10ProviderKey = 'NatchofinTop10';
}
