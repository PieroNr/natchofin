import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/connection/connection.dart';
import 'package:plezy/connection/connection_registry.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_browser_dialect.dart';

import '../test_helpers/prefs.dart';

JellyfinConnection _jellyfin({String id = 'srv-1', int createdAtMs = 1_000_000}) {
  return JellyfinConnection(
    id: id,
    baseUrl: 'https://jellyfin.local',
    serverName: 'Home',
    serverMachineId: 'jf-machine-$id',
    userId: 'user-$id',
    userName: 'edde',
    accessToken: 'tok-$id',
    deviceId: 'dev-1',
    createdAt: DateTime.fromMillisecondsSinceEpoch(createdAtMs),
  );
}

JellyfinConnection _emby({String id = 'emby-1', String accessToken = 'emby-token', int createdAtMs = 1_000_000}) {
  return JellyfinConnection(
    id: id,
    baseUrl: 'https://emby.local',
    serverName: 'Emby Home',
    serverMachineId: 'emby-machine-$id',
    userId: 'user-$id',
    userName: 'edde',
    accessToken: accessToken,
    deviceId: 'dev-1',
    dialect: MediaBrowserDialect.emby,
    createdAt: DateTime.fromMillisecondsSinceEpoch(createdAtMs),
  );
}

void main() {
  late AppDatabase db;
  late ConnectionRegistry registry;

  setUp(() {
    resetSharedPreferencesForTest();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    registry = ConnectionRegistry(db);
  });

  tearDown(() async {
    await db.close();
  });

  group('ConnectionRegistry', () {
    test('list() returns empty when no connections stored', () async {
      expect(await registry.list(), isEmpty);
    });

    test('upserted connection round-trips through list()', () async {
      await registry.upsert(_jellyfin(id: 'a'));
      final list = await registry.list();
      expect(list.length, 1);
      expect(list.first.id, 'a');
    });

    test('Emby upsert preserves its persisted discriminator and connection dialect', () async {
      await registry.upsert(_emby(id: 'e'));

      final restored = await registry.get('e') as JellyfinConnection;
      final row = await (db.select(db.connections)..where((table) => table.id.equals('e'))).getSingle();

      expect(restored.dialect, MediaBrowserDialect.emby);
      expect(restored.kind, MediaBackend.emby);
      expect(restored.kind.id, 'emby');
      expect(row.kind, 'emby');
    });

    test('Jellyfin and Emby rows coexist and round-trip to their own dialects', () async {
      await registry.upsert(_jellyfin(id: 'j'));
      await registry.upsert(_emby(id: 'e'));

      final jellyfin = await registry.get('j') as JellyfinConnection;
      final emby = await registry.get('e') as JellyfinConnection;
      final rows = await db.select(db.connections).get();
      final kindById = {for (final row in rows) row.id: row.kind};

      expect(jellyfin.dialect, MediaBrowserDialect.jellyfin);
      expect(jellyfin.kind, MediaBackend.jellyfin);
      expect(emby.dialect, MediaBrowserDialect.emby);
      expect(emby.kind, MediaBackend.emby);
      expect(kindById, {'j': 'jellyfin', 'e': 'emby'});
    });

    test('remove deletes a row', () async {
      await registry.upsert(_jellyfin(id: 'a'));
      await registry.upsert(_jellyfin(id: 'b'));
      await registry.remove('a');
      expect((await registry.list()).map((c) => c.id).toList(), ['b']);
      await registry.remove('b');
      expect(await registry.list(), isEmpty);
    });

    test('re-upsert preserves the original creation order', () async {
      // Regression: creation order decides which connection lends a profile
      // its picture (issue #1667) and which row `remove` promotes to default.
      // Re-authenticating rebuilds the model with `DateTime.now()` under the
      // same stable id, so an unguarded writer restamped the originally-first
      // connection and shuffled it to last.
      await registry.upsert(_jellyfin(id: 'first', createdAtMs: 1_000_000));
      await registry.upsert(_jellyfin(id: 'second', createdAtMs: 2_000_000));

      await registry.upsert(_jellyfin(id: 'first', createdAtMs: 9_000_000));

      final list = await registry.list();
      expect(list.map((c) => c.id).toList(), ['first', 'second']);
      expect(list.first.createdAt, DateTime.fromMillisecondsSinceEpoch(1_000_000));
    });

    test('a genuinely new connection keeps the creation time it was built with', () async {
      await registry.upsert(_jellyfin(id: 'a', createdAtMs: 5_000_000));

      expect((await registry.list()).single.createdAt, DateTime.fromMillisecondsSinceEpoch(5_000_000));
    });
  });
}
