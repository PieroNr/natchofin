import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import '../../platform/io.dart';
import '../../media/media_kind.dart';
import '../../models/catalog/catalog_item.dart';
import '../../utils/app_logger.dart';

/// Titre et résumé d'un film ou d'une série dans une langue.
class CatalogLocalizedText {
  const CatalogLocalizedText(this.name, {this.overview});

  final String name;

  /// `null` quand le résumé n'existe pas dans cette langue.
  final String? overview;
}

/// Titre et résumé d'un film ou d'une série dans une langue, par son numéro
/// TMDB. `null` : pas de titre connu ; une exception : le service n'a pas
/// répondu.
typedef CatalogTitleLookup = Future<CatalogLocalizedText?> Function(MediaKind kind, int tmdb, String language);

class _CachedTitle {
  const _CachedTitle(this.name, this.overview, this.at, {this.hasOverview = true});

  final String name;
  final String? overview;
  final DateTime at;

  /// Faux pour un titre gardé avant que les résumés le soient aussi.
  final bool hasOverview;
}

class _Job {
  _Job(this.key, this.kind, this.tmdb, this.language);

  final String key;
  final MediaKind kind;
  final int tmdb;
  final String language;
  final Completer<bool> done = Completer();
}

/// Les titres du catalogue dans la langue de l'app, alors que HolyArrs les
/// donne en anglais. Chaque titre est demandé une fois puis gardé sur
/// l'appareil ; l'ancien reste comme autre titre, pour la recherche et le
/// rapprochement avec la bibliothèque.
class CatalogTitleLocalizer {
  CatalogTitleLocalizer({
    required this.lookup,
    required this.language,
    required this.cacheFile,
    this.maxEntries = 1500,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final CatalogTitleLookup lookup;

  /// Langue voulue, ou `null` quand les titres de HolyArrs conviennent.
  final String? Function() language;
  final Future<File> Function() cacheFile;
  final int maxEntries;
  final DateTime Function() _now;

  static const _parallel = 8;
  static const _failuresBeforeGivingUp = 8;

  /// Un film à venir reçoit souvent son titre français après coup.
  static const _freshFor = Duration(days: 30);
  static final _latin = RegExp('[A-Za-zÀ-ɏ]');
  static const _otherAlphabets = {'ar', 'bg', 'el', 'fa', 'he', 'hi', 'ja', 'kk', 'ko', 'ru', 'th', 'uk', 'zh'};

  final LinkedHashMap<String, _CachedTitle> _titles = LinkedHashMap();
  final Set<String> _unknown = {};
  final Map<String, _Job> _jobs = {};
  final Queue<_Job> _waiting = Queue();
  int _running = 0;
  int _failuresInARow = 0;

  /// Commune à toutes les instances : chaque profil a la sienne, sur le même
  /// fichier.
  static Future<void> _writing = Future.value();

  /// Titres relus depuis l'appareil ; ne lève jamais.
  late final Future<void> ready = _load();

  String? _keyOf(CatalogItem item, String? lang) {
    final tmdb = item.ids.tmdb;
    if (lang == null || tmdb == null) return null;
    if (item.kind != MediaKind.movie && item.kind != MediaKind.show) return null;
    return '$lang:${item.kind.id}:$tmdb';
  }

  /// [item] sous son titre et son résumé traduits s'ils sont déjà connus.
  CatalogItem apply(CatalogItem item) {
    final lang = language();
    final cached = _titles[_keyOf(item, lang)];
    if (cached == null) return item;
    var name = cached.name;
    // TMDB rend le titre d'origine faute de traduction : un titre coréen ou
    // japonais serait moins lisible que celui de HolyArrs.
    if (!_otherAlphabets.contains(lang) && !_latin.hasMatch(name) && _latin.hasMatch(item.title)) name = item.title;
    final overview = cached.overview;
    final newTitle = name != item.title;
    final newOverview = overview != null && overview != item.overview;
    if (!newTitle && !newOverview) return item;
    return item.enrichedWith(
      CatalogItem(
        source: item.source,
        kind: item.kind,
        title: name,
        overview: newOverview ? overview : null,
        ids: item.ids,
        altTitles: newTitle ? [item.title] : const [],
      ),
    );
  }

  List<CatalogItem> applyAll(Iterable<CatalogItem> items) => [for (final item in items) apply(item)];

  /// Cherche les titres encore inconnus. Vrai quand [apply] change désormais
  /// au moins un des [items]. [urgent] passe devant les recherches en attente.
  Future<bool> resolve(Iterable<CatalogItem> items, {bool urgent = false}) async {
    final lang = language();
    if (lang == null) return false;
    await ready;
    final wanted = <(CatalogItem, _Job)>[];
    final fresh = <_Job>[];
    for (final item in items) {
      final key = _keyOf(item, lang);
      if (key == null || _unknown.contains(key)) continue;
      var job = _jobs[key];
      if (job == null) {
        final cached = _titles[key];
        if (cached != null && cached.hasOverview && _now().difference(cached.at) < _freshFor) continue;
        job = _jobs[key] = _Job(key, item.kind, item.ids.tmdb!, lang);
        fresh.add(job);
      } else if (urgent && _waiting.remove(job)) {
        fresh.add(job);
      }
      wanted.add((item, job));
    }
    if (wanted.isEmpty) return false;
    if (urgent) {
      fresh.reversed.forEach(_waiting.addFirst);
    } else {
      _waiting.addAll(fresh);
    }
    _pump();
    final changed = await Future.wait([for (final (_, job) in wanted) job.done.future]);
    if (!changed.contains(true)) return false;
    await _save();
    for (var i = 0; i < wanted.length; i++) {
      final item = wanted[i].$1;
      final localized = apply(item);
      if (changed[i] && (localized.title != item.title || localized.overview != item.overview)) return true;
    }
    return false;
  }

  void _pump() {
    while (_running < _parallel && _waiting.isNotEmpty) {
      _running++;
      unawaited(_run(_waiting.removeFirst()));
    }
  }

  Future<void> _run(_Job job) async {
    var changed = false;
    try {
      final found = await lookup(job.kind, job.tmdb, job.language);
      _failuresInARow = 0;
      final name = found?.name.trim();
      if (name == null || name.isEmpty) {
        _unknown.add(job.key);
      } else {
        final overview = found?.overview?.trim();
        final fresh = _CachedTitle(name, overview == null || overview.isEmpty ? null : overview, _now());
        // Retiré puis remis : le plus récent en fin de fichier.
        final former = _titles.remove(job.key);
        changed = former?.name != fresh.name || former?.overview != fresh.overview;
        _titles[job.key] = fresh;
      }
    } catch (e) {
      appLogger.d('Catalog title lookup failed', error: e);
      if (++_failuresInARow >= _failuresBeforeGivingUp) {
        _failuresInARow = 0;
        // Service absent ou refusé : on réessaiera au prochain chargement.
        while (_waiting.isNotEmpty) {
          _finish(_waiting.removeFirst(), false);
        }
      }
    }
    _running--;
    _finish(job, changed);
    _pump();
  }

  void _finish(_Job job, bool changed) {
    _jobs.remove(job.key);
    job.done.complete(changed);
  }

  Future<void> _load() async {
    try {
      _titles.addAll(await _read(await cacheFile()));
    } catch (e) {
      appLogger.d('Catalog titles unreadable', error: e);
    }
  }

  static Future<Map<String, _CachedTitle>> _read(File file) async {
    if (!await file.exists()) return const {};
    final decoded = jsonDecode(await file.readAsString());
    return {
      if (decoded is Map<String, dynamic>)
        for (final MapEntry(:key, :value) in decoded.entries)
          if (value case [final String name, final int at, final String overview])
            key: _CachedTitle(name, overview.isEmpty ? null : overview, DateTime.fromMillisecondsSinceEpoch(at))
          else if (value case [final String name, final int at])
            key: _CachedTitle(name, null, DateTime.fromMillisecondsSinceEpoch(at), hasOverview: false),
    };
  }

  Future<void> _save() => _writing = _writing.then((_) async {
    try {
      final file = await cacheFile();
      // Un autre profil a pu écrire depuis : ses titres sont repris.
      var stored = const <String, _CachedTitle>{};
      try {
        stored = await _read(file);
      } catch (_) {
        // Fichier abîmé : il est réécrit en entier.
      }
      final all = {
        for (final e in stored.entries)
          if (!_titles.containsKey(e.key)) e.key: e.value,
        ..._titles,
      };
      final extra = all.length - maxEntries;
      final kept = all.entries.skip(extra > 0 ? extra : 0);
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(
        jsonEncode({
          for (final e in kept)
            e.key: [e.value.name, e.value.at.millisecondsSinceEpoch, if (e.value.hasOverview) e.value.overview ?? ''],
        }),
      );
      await temporary.rename(file.path);
    } catch (e) {
      appLogger.d('Catalog titles not saved', error: e);
    }
  });
}
