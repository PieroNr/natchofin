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
  ReadyAsksProvider({required this.readyAsks, required this.match, Listenable? changes}) : _changes = changes {
    _changes?.addListener(_onSourcesChanged);
  }

  final Future<List<CatalogItem>> Function()? Function() readyAsks;
  final Future<LibraryLookupResult> Function(CatalogItem item) match;

  /// Prévient quand les sources du catalogue changent : une connexion ou une
  /// déconnexion HolyArrs relit la rangée, le reste ne coûte rien.
  final Listenable? _changes;
  Object? _lastFetch;

  List<MediaItem> _items = const [];
  Future<void>? _pass;
  bool _disposed = false;

  List<MediaItem> get items => _items;

  /// Relit les demandes prêtes. Deux appels rapprochés partagent un passage.
  Future<void> refresh() => _pass ??= _refresh().whenComplete(() => _pass = null);

  Future<void> _refresh() async {
    final fetch = readyAsks();
    _lastFetch = fetch;
    if (fetch == null) {
      _publish(const []);
      return;
    }
    final List<CatalogItem> asks;
    try {
      asks = await fetch();
    } catch (e, st) {
      appLogger.w('Demandes prêtes illisibles', error: e, stackTrace: st);
      return;
    }
    final copies = await Future.wait(asks.map(_copyOf));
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
    if (readyAsks() != _lastFetch) unawaited(refresh());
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
