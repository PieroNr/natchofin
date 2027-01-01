import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/database/app_database.dart';
import 'package:natchofin/database/download_operations.dart';
import 'package:natchofin/media/ids.dart';
import 'package:natchofin/media/media_backend.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/models/download_models.dart';
import 'package:natchofin/providers/download_provider.dart';
import 'package:natchofin/services/download_manager_service.dart';
import 'package:natchofin/services/download_storage_service.dart';
import 'package:natchofin/services/jellyfin_api_cache.dart';
import 'package:natchofin/services/offline_mode_source.dart';
import '../test_helpers/download_fixtures.dart';
import '../test_helpers/media_items.dart';

class _RecordingDeleteManager extends DownloadManagerService {
  _RecordingDeleteManager(AppDatabase database)
    : super(
        database: database,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
      ) {
    recoveryFuture = Future<void>.value();
  }

  final deleted = <String>[];

  @override
  Future<void> deleteDownload(String globalKey) async => deleted.add(globalKey);
}

class _Offline extends ChangeNotifier implements OfflineModeSource {
  @override
  bool get isOffline => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late _RecordingDeleteManager manager;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    JellyfinApiCache.initialize(db);
    manager = _RecordingDeleteManager(db);
  });

  tearDown(() async {
    manager.dispose();
    await db.close();
  });

  Future<void> seedMovie(String id) async {
    await db.insertDownload(
      serverId: ServerId('srv'),
      ratingKey: id,
      globalKey: 'srv:$id',
      type: 'movie',
      status: DownloadStatus.completed.index,
    );
    await db.addDownloadOwner(profileId: 'test-profile', globalKey: 'srv:$id');
  }

  test('hors ligne, un téléchargement de 8 j est supprimé, un de 2 j reste', () async {
    await seedMovie('vieux');
    await seedMovie('recent');
    final now = DateTime.now();
    final p = DownloadProvider.forTesting(downloadManager: manager, database: db);
    await p.ensureInitialized();
    p.setOfflineSource(_Offline());
    p.debugSeedState(
      downloads: {
        'srv:vieux': DownloadProgress(
          globalKey: 'srv:vieux',
          status: DownloadStatus.completed,
          downloadedAt: now.subtract(const Duration(days: 8)).millisecondsSinceEpoch,
        ),
        'srv:recent': DownloadProgress(
          globalKey: 'srv:recent',
          status: DownloadStatus.completed,
          downloadedAt: now.subtract(const Duration(days: 2)).millisecondsSinceEpoch,
        ),
      },
      metadata: {
        'srv:vieux': testMediaItem(
          id: 'vieux',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.movie,
          title: 'Vieux film',
          serverId: ServerId('srv'),
        ),
        'srv:recent': testMediaItem(
          id: 'recent',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.movie,
          title: 'Film récent',
          serverId: ServerId('srv'),
        ),
      },
      ownedDownloadKeys: {'srv:vieux', 'srv:recent'},
    );

    final titles = await p.deleteExpiredDownloads();

    expect(titles, ['Vieux film']);
    expect(p.downloads.keys, ['srv:recent']);
    p.dispose();
  });

  test('une règle de synchronisation de 8 j est retirée, les fichiers restent', () async {
    await db.insertSyncRule(
      profileId: 'test-profile',
      serverId: ServerId('srv'),
      ratingKey: 'serie',
      globalKey: 'test-profile|srv:serie',
      targetType: 'show',
      episodeCount: 3,
    );
    final old = DateTime.now().subtract(const Duration(days: 8)).millisecondsSinceEpoch;
    await db.customUpdate('UPDATE sync_rules SET created_at = ?', variables: [Variable<int>(old)]);
    final p = DownloadProvider.forTesting(downloadManager: manager, database: db);
    await p.ensureInitialized();

    expect(await p.expireSyncRules(), 1);
    expect(p.syncRules, isEmpty);
    expect(manager.deleted, isEmpty);
    p.dispose();
  });
}
