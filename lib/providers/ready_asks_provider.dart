import 'dart:async';

import 'package:flutter/foundation.dart';

import '../media/media_item.dart';
import '../models/catalog/catalog_item.dart';
import '../services/data_aggregation_service.dart';
import '../utils/app_logger.dart';

/// Les demandes de l'utilisateur arrivées en bibliothèque, retrouvées dans
/// Jellyfin pour la rangée « Vos demandes prêtes » de l'Accueil.
///
/// [readyAsks] rend `null` sans HolyArrs connecté. [match] retrouve un titre
/// du catalogue dans les serveurs de l'utilisateur, avec sa propre session :
/// la route `watch-links` de HolyArrs est réservée aux gestionnaires de la
/// bibliothèque.
class ReadyAsksProvider extends ChangeNotifier {
  ReadyAsksProvider({required this.readyAsks, required this.match, Listenable? changes, Object? Function()? scope})
    : _changes = changes,
      _scope = scope ?? readyAsks {
    _changes?.addListener(_onSourcesChanged);
  }

  final Future<List<CatalogItem>> Function()? Function() readyAsks;
  final Future<LibraryLookupResult> Function(CatalogItem item) match;

  /// Prévient quand les sources ou le compte HolyArrs changent : un
  /// changement de [_scope] (source, compte, profil) relit la rangée, le
  /// reste ne coûte rien.
  final Listenable? _changes;
  final Object? Function() _scope;
  Object? _lastScope;

  /// Numéro du dernier passage demandé : un passage dépassé ne publie rien.
  int _generation = 0;
  bool _again = false;

  List<MediaItem> _items = const [];
  Future<void>? _pass;
  bool _disposed = false;

  List<MediaItem> get items => _items;

  /// Relit les demandes prêtes. Un appel pendant un passage le dépasse : le
  /// passage en cours ne publie rien et un nouveau part à sa fin.
  Future<void> refresh() {
    _generation++;
    final running = _pass;
    if (running != null) {
      _again = true;
      return running;
    }
    return _pass = _loop().whenComplete(() => _pass = null);
  }

  Future<void> _loop() async {
    do {
      _again = false;
      await _refresh(_generation);
    } while (_again && !_disposed);
  }

  Future<void> _refresh(int generation) async {
    _lastScope = _scope();
    final fetch = readyAsks();
    if (fetch == null) {
      _publish(const []);
      return;
    }
    final List<CatalogItem> asks;
    try {
      asks = await fetch();
      if (generation != _generation) return;
    } catch (e, st) {
      appLogger.w('Demandes prêtes illisibles', error: e, stackTrace: st);
      return;
    }
    final copies = await Future.wait(asks.map(_copyOf));
    if (generation != _generation) return;
    final seen = <String>{};
    _publish([
      for (final copy in copies)
        if (copy != null && seen.add(copy.globalKey)) copy,
    ]);
  }

  Future<MediaItem?> _copyOf(CatalogItem ask) async {
    try {
      final result = await match(ask);
      for (final item in result.items) {
        if (item.kind == ask.kind) return item;
      }
    } catch (e, st) {
      appLogger.w('Demande prête introuvable dans la bibliothèque', error: e, stackTrace: st);
    }
    return null;
  }

  void _onSourcesChanged() {
    if (_scope() != _lastScope) unawaited(refresh());
  }

  void _publish(List<MediaItem> items) {
    if (_disposed) return;
    if (listEquals(items.map((i) => i.globalKey).toList(), _items.map((i) => i.globalKey).toList())) return;
    _items = List.unmodifiable(items);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _changes?.removeListener(_onSourcesChanged);
    super.dispose();
  }
}
