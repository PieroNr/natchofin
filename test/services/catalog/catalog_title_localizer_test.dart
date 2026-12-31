import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/models/catalog/catalog_item.dart';
import 'package:natchofin/services/catalog/catalog_title_localizer.dart';

CatalogItem _item(int tmdb, String title, {MediaKind kind = MediaKind.movie}) => CatalogItem(
  source: CatalogSourceId.holyarrs,
  kind: kind,
  title: title,
  ids: CatalogItemIds(tmdb: tmdb),
);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('titres'));
  tearDown(() => dir.deleteSync(recursive: true));

  CatalogTitleLocalizer buildFull(
    CatalogTitleLookup lookup, {
    String? language = 'fr',
    int maxEntries = 1500,
    DateTime Function()? now,
  }) => CatalogTitleLocalizer(
    lookup: lookup,
    language: () => language,
    cacheFile: () async => File('${dir.path}/titles.json'),
    maxEntries: maxEntries,
    now: now,
  );

  /// Une recherche qui ne rend qu'un titre, sans résumé.
  CatalogTitleLocalizer build(
    Future<String?> Function(MediaKind kind, int tmdb, String language) lookup, {
    String? language = 'fr',
    int maxEntries = 1500,
    DateTime Function()? now,
  }) => CatalogTitleLocalizer(
    lookup: (kind, tmdb, language) async {
      final name = await lookup(kind, tmdb, language);
      return name == null ? null : CatalogLocalizedText(name);
    },
    language: () => language,
    cacheFile: () async => File('${dir.path}/titles.json'),
    maxEntries: maxEntries,
    now: now,
  );

  test('a resolved title takes over and keeps the former one as an alias', () async {
    final localizer = build((kind, tmdb, language) async => 'Étapes');
    final item = _item(1, 'Steps');
    expect(localizer.apply(item).title, 'Steps');

    expect(await localizer.resolve([item]), isTrue);

    final localized = localizer.apply(item);
    expect(localized.title, 'Étapes');
    expect(localized.altTitles, ['Steps']);
    expect(localizer.apply(localized).altTitles, ['Steps'], reason: 'applying twice changes nothing');
  });

  test('a title is looked up once, and survives a restart', () async {
    var calls = 0;
    Future<String?> lookup(MediaKind kind, int tmdb, String language) async {
      calls++;
      return 'Étapes';
    }

    final first = build(lookup);
    await first.resolve([_item(1, 'Steps'), _item(1, 'Steps')]);
    await first.resolve([_item(1, 'Steps')]);
    expect(calls, 1);

    final second = build(lookup);
    await second.ready;
    expect(second.apply(_item(1, 'Steps')).title, 'Étapes');
    expect(await second.resolve([_item(1, 'Steps')]), isFalse);
    expect(calls, 1);
  });

  test('a month later the title is asked again, the old one showing meanwhile', () async {
    var name = 'Titre de travail';
    var now = DateTime(2026, 1, 1);
    final localizer = build((_, _, _) async => name, now: () => now);
    await localizer.resolve([_item(1, 'Steps')]);
    name = 'Étapes';
    now = DateTime(2026, 2, 5);
    expect(localizer.apply(_item(1, 'Steps')).title, 'Titre de travail');
    expect(await localizer.resolve([_item(1, 'Steps')]), isTrue);
    expect(localizer.apply(_item(1, 'Steps')).title, 'Étapes');
  });

  test('a film and a show with the same number stay apart', () async {
    final localizer = build((kind, _, _) async => kind == MediaKind.movie ? 'Film' : 'Série');
    final movie = _item(1, 'A');
    final show = _item(1, 'A', kind: MediaKind.show);
    await localizer.resolve([movie, show]);
    expect(localizer.apply(movie).title, 'Film');
    expect(localizer.apply(show).title, 'Série');
  });

  test('a failure is retried, an unknown title is not', () async {
    var calls = 0;
    final failing = build((_, _, _) async {
      calls++;
      throw StateError('offline');
    });
    expect(await failing.resolve([_item(1, 'A')]), isFalse);
    expect(await failing.resolve([_item(1, 'A')]), isFalse);
    expect(calls, 2);

    calls = 0;
    final unknown = build((_, _, _) async {
      calls++;
      return null;
    });
    await unknown.resolve([_item(1, 'A')]);
    expect(await unknown.resolve([_item(1, 'A')]), isFalse);
    expect(calls, 1);
  });

  test('a server that keeps failing is not asked for the whole catalog', () async {
    var calls = 0;
    final localizer = build((_, _, _) async {
      calls++;
      throw StateError('refused');
    });
    expect(await localizer.resolve([for (var i = 0; i < 200; i++) _item(i, 'T$i')]), isFalse);
    expect(calls, lessThan(30));
  });

  test('without a target language nothing is asked', () async {
    final localizer = build((_, _, _) async => fail('no lookup expected'), language: null);
    expect(await localizer.resolve([_item(1, 'A')]), isFalse);
  });

  test('a title in an alphabet the reader cannot read is left alone', () async {
    final localizer = build((_, _, _) async => '기생충');
    expect(await localizer.resolve([_item(1, 'Parasite')]), isFalse);
    expect(localizer.apply(_item(1, 'Parasite')).title, 'Parasite');
  });

  test('a search goes ahead of the titles waiting in the background', () async {
    final gates = <int, Completer<String?>>{};
    final started = <int>[];
    final localizer = build((_, tmdb, _) {
      started.add(tmdb);
      return (gates[tmdb] = Completer<String?>()).future;
    });
    final background = localizer.resolve([for (var i = 0; i < 50; i++) _item(i, 'T$i')]);
    await pumpEventQueue();
    final running = started.length;
    expect(running, lessThan(50));
    final urgent = localizer.resolve([_item(999, 'Steps')], urgent: true);
    await pumpEventQueue();
    gates[started.first]!.complete('x');
    await pumpEventQueue();
    expect(started[running], 999);
    gates[999]!.complete('Étapes');
    expect(await urgent, isTrue);
    while (gates.values.any((g) => !g.isCompleted)) {
      for (final g in gates.values.where((g) => !g.isCompleted).toList()) {
        g.complete('x');
      }
      await pumpEventQueue();
    }
    await background;
  });

  test('the file keeps the most recent titles only', () async {
    Future<String?> lookup(MediaKind kind, int tmdb, String language) async => 'Titre $tmdb';
    await build(lookup, maxEntries: 3).resolve([for (var i = 0; i < 5; i++) _item(i, 'T$i')]);
    final reopened = build(lookup);
    await reopened.ready;
    expect(reopened.apply(_item(0, 'T0')).title, 'T0');
    expect(reopened.apply(_item(4, 'T4')).title, 'Titre 4');
  });

  test('an unreadable file is ignored', () async {
    File('${dir.path}/titles.json').writeAsStringSync('{oops');
    final localizer = build((_, _, _) async => 'Étapes');
    expect(await localizer.resolve([_item(1, 'Steps')]), isTrue);
  });

  test('a reader of another alphabet gets titles in it', () async {
    final localizer = build((_, _, _) async => 'Паразиты', language: 'ru');
    expect(await localizer.resolve([_item(1, 'Parasite')]), isTrue);
    expect(localizer.apply(_item(1, 'Parasite')).title, 'Паразиты');
  });

  test('two profiles saving together leave a readable file holding both', () async {
    final a = build((_, tmdb, _) async => 'Titre $tmdb');
    final b = build((_, tmdb, _) async => 'Titre $tmdb');
    await (a.ready, b.ready).wait;
    await [
      for (var i = 0; i < 20; i++) a.resolve([_item(i, 'T')]),
      for (var i = 100; i < 120; i++) b.resolve([_item(i, 'T')]),
    ].wait;

    final reopened = build((_, _, _) async => fail('everything is already known'));
    expect(
      await reopened.resolve([
        for (var i = 0; i < 20; i++) _item(i, 'T'),
        for (var i = 100; i < 120; i++) _item(i, 'T'),
      ]),
      isFalse,
    );
    expect(reopened.apply(_item(3, 'T')).title, 'Titre 3');
    expect(reopened.apply(_item(110, 'T')).title, 'Titre 110');
  });

  CatalogItem withOverview(CatalogItem item, String overview) =>
      CatalogItem(source: item.source, kind: item.kind, title: item.title, overview: overview, ids: item.ids);

  test('the overview in the reader\'s language replaces the English one', () async {
    final localizer = buildFull((_, _, _) async => const CatalogLocalizedText('Étapes', overview: 'Deux sœurs.'));
    final item = withOverview(_item(1, 'Steps'), 'Two sisters.');
    expect(await localizer.resolve([item]), isTrue);
    expect(localizer.apply(item).overview, 'Deux sœurs.');
  });

  test('an overview is translated even when the title stays the same', () async {
    final localizer = buildFull((_, _, _) async => const CatalogLocalizedText('Dune', overview: 'Paul Atréides.'));
    final item = withOverview(_item(1, 'Dune'), 'Paul Atreides.');
    expect(await localizer.resolve([item]), isTrue);
    final localized = localizer.apply(item);
    expect(localized.title, 'Dune');
    expect(localized.overview, 'Paul Atréides.');
  });

  test('without a translated overview the English one stays', () async {
    final localizer = buildFull((_, _, _) async => const CatalogLocalizedText('Étapes'));
    final item = withOverview(_item(1, 'Steps'), 'Two sisters.');
    await localizer.resolve([item]);
    expect(localizer.apply(item).overview, 'Two sisters.');
  });

  test('the overview survives a restart', () async {
    final first = buildFull((_, _, _) async => const CatalogLocalizedText('Étapes', overview: 'Deux sœurs.'));
    await first.resolve([_item(1, 'Steps')]);
    final second = buildFull((_, _, _) async => fail('already known'));
    await second.ready;
    expect(await second.resolve([_item(1, 'Steps')]), isFalse);
    expect(second.apply(withOverview(_item(1, 'Steps'), 'Two sisters.')).overview, 'Deux sœurs.');
  });

  test('a title saved before overviews were kept is asked again once', () async {
    final at = DateTime.now().millisecondsSinceEpoch;
    File('${dir.path}/titles.json').writeAsStringSync('{"fr:${MediaKind.movie.id}:1":["Étapes",$at]}');
    var calls = 0;
    final localizer = buildFull((_, _, _) async {
      calls++;
      return const CatalogLocalizedText('Étapes', overview: 'Deux sœurs.');
    });
    await localizer.ready;
    expect(localizer.apply(_item(1, 'Steps')).title, 'Étapes', reason: 'the old title shows meanwhile');
    expect(await localizer.resolve([_item(1, 'Steps')]), isTrue);
    expect(await localizer.resolve([_item(1, 'Steps')]), isFalse);
    expect(calls, 1);
    expect(localizer.apply(withOverview(_item(1, 'Steps'), 'Two sisters.')).overview, 'Deux sœurs.');
  });
}
