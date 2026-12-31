import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_backend.dart';
import 'package:natchofin/media/media_item.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/models/catalog/catalog_item.dart';
import 'package:natchofin/providers/ready_asks_provider.dart';
import 'package:natchofin/services/data_aggregation_service.dart';

import '../test_helpers/media_items.dart';

CatalogItem _ask(String title, int tmdb, {MediaKind kind = MediaKind.movie}) => CatalogItem(
  source: CatalogSourceId.holyarrs,
  kind: kind,
  title: title,
  ids: CatalogItemIds(tmdb: tmdb),
);

MediaItem _copy(String id, {MediaKind kind = MediaKind.movie}) => testMediaItem(
  id: id,
  backend: MediaBackend.jellyfin,
  kind: kind,
  title: id,
  serverId: 'jf',
  serverName: 'Jellyfin',
);

LibraryLookupResult _found(List<MediaItem> items) => (
  items: items,
  succeededServerIds: const {'jf'},
  cancelledServerIds: const <String>{},
  failedServerIds: const <String>{},
  unqueriedServerIds: const <String>{},
);

void main() {
  test('without HolyArrs there is nothing ready', () async {
    final provider = ReadyAsksProvider(readyAsks: () => null, match: (_) async => _found(const []));
    await provider.refresh();
    expect(provider.items, isEmpty);
  });

  test('each ready ask opens its Jellyfin copy, in the order of the asks', () async {
    final provider = ReadyAsksProvider(
      readyAsks: () =>
          () async => [_ask('Dune', 1), _ask('Severance', 2, kind: MediaKind.show), _ask('Gone', 3)],
      match: (item) async => switch (item.ids.tmdb) {
        1 => _found([_copy('dune')]),
        2 => _found([_copy('sev-ep', kind: MediaKind.episode), _copy('sev', kind: MediaKind.show)]),
        _ => _found(const []),
      },
    );
    var notified = 0;
    provider.addListener(() => notified++);

    await provider.refresh();

    expect(provider.items.map((i) => i.id), ['dune', 'sev']);
    expect(notified, 1);
  });

  test('one failed lookup does not hide the others', () async {
    final provider = ReadyAsksProvider(
      readyAsks: () =>
          () async => [_ask('Dune', 1), _ask('Broken', 2)],
      match: (item) async => item.ids.tmdb == 2 ? throw StateError('offline') : _found([_copy('dune')]),
    );
    await provider.refresh();
    expect(provider.items.map((i) => i.id), ['dune']);
  });

  test('a failed ask list keeps what was shown', () async {
    var fail = false;
    final provider = ReadyAsksProvider(
      readyAsks: () =>
          () async => fail ? throw StateError('down') : [_ask('Dune', 1)],
      match: (_) async => _found([_copy('dune')]),
    );
    await provider.refresh();
    fail = true;
    await provider.refresh();
    expect(provider.items.map((i) => i.id), ['dune']);
  });

  test('refreshes asked during a pass add a single extra pass', () async {
    var calls = 0;
    final gate = Completer<void>();
    final provider = ReadyAsksProvider(
      readyAsks: () => () async {
        calls++;
        await gate.future;
        return [_ask('Dune', 1)];
      },
      match: (_) async => _found([_copy('dune')]),
    );
    final first = provider.refresh();
    final second = provider.refresh();
    final third = provider.refresh();
    gate.complete();
    await Future.wait([first, second, third]);
    expect(calls, 2);
    expect(provider.items.map((i) => i.id), ['dune']);
  });

  test('losing HolyArrs empties the row', () async {
    var connected = true;
    final provider = ReadyAsksProvider(
      readyAsks: () => connected ? () async => [_ask('Dune', 1)] : null,
      match: (_) async => _found([_copy('dune')]),
    );
    await provider.refresh();
    connected = false;
    await provider.refresh();
    expect(provider.items, isEmpty);
  });

  test('signing in to HolyArrs later fills the row, other changes ask nothing', () async {
    final changes = ChangeNotifier();
    Future<List<CatalogItem>> Function()? fetch;
    var calls = 0;
    Future<List<CatalogItem>> fetchDune() async {
      calls++;
      return [_ask('Dune', 1)];
    }

    final provider = ReadyAsksProvider(
      readyAsks: () => fetch,
      match: (_) async => _found([_copy('dune')]),
      changes: changes,
    );
    await provider.refresh();
    expect(provider.items, isEmpty);

    fetch = fetchDune;
    changes.notifyListeners();
    await pumpEventQueue();
    expect(provider.items.map((i) => i.id), ['dune']);

    changes.notifyListeners();
    await pumpEventQueue();
    expect(calls, 1);
    provider.dispose();
  });

  test('a refresh asked during a pass runs again, and the older pass does not publish', () async {
    final gate = Completer<void>();
    var user = 'a';
    final provider = ReadyAsksProvider(
      readyAsks: () {
        final asked = user;
        return () async {
          if (asked == 'a') await gate.future;
          return [_ask(asked, asked.codeUnitAt(0))];
        };
      },
      match: (item) async => _found([_copy(item.title)]),
    );
    final first = provider.refresh();
    user = 'b';
    final second = provider.refresh();
    gate.complete();
    await Future.wait([first, second]);
    expect(provider.items.map((i) => i.id), ['b']);
  });

  test('a new HolyArrs account on the same source refreshes the row', () async {
    final changes = ChangeNotifier();
    var user = 'a';
    final provider = ReadyAsksProvider(
      readyAsks: () =>
          () async => [_ask(user, user.codeUnitAt(0))],
      match: (item) async => _found([_copy(item.title)]),
      changes: changes,
      scope: () => user,
    );
    await provider.refresh();
    user = 'b';
    changes.notifyListeners();
    await pumpEventQueue();
    expect(provider.items.map((i) => i.id), ['b']);
    provider.dispose();
  });
}
