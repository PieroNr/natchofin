import 'dart:async';

import 'dart:convert';
import 'package:natchofin/media/ids.dart';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:drift/drift.dart' show ApplyInterceptor, QueryExecutor, QueryInterceptor, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:natchofin/database/app_database.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/database/download_operations.dart';
import 'package:natchofin/media/download_resolution.dart';
import 'package:natchofin/media/media_backend.dart';
import 'package:natchofin/media/media_item.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/media/media_source_info.dart';
import 'package:natchofin/media/media_server_client.dart';
import 'package:natchofin/models/download_models.dart';
import 'package:natchofin/services/download_artwork_helpers.dart';
import 'package:natchofin/services/download_manager_service.dart';
import 'package:natchofin/services/download_storage_service.dart';
import 'package:natchofin/services/jellyfin_api_cache.dart';
import 'package:natchofin/services/saf_storage_service.dart';
import 'package:natchofin/services/settings_service.dart';
import 'package:saf_util/saf_util_platform_interface.dart';

import '../test_helpers/download_fixtures.dart';
import '../test_helpers/io_fakes.dart';
import '../test_helpers/prefs.dart';
import '../test_helpers/media_items.dart';

void main() {
  group('downloadExtensionFromUrl', () {
    test('uses path extension when present', () {
      expect(downloadExtensionFromUrl('https://example.com/movie.mkv?Container=mp4'), 'mkv');
    });

    test('uses Jellyfin Container query parameter when path has no extension', () {
      expect(downloadExtensionFromUrl('https://example.com/Videos/item/stream?Static=true&Container=mkv'), 'mkv');
    });

    test('normalizes and sanitizes container extensions', () {
      expect(downloadExtensionFromUrl('https://example.com/Videos/item/stream?Container=MKV,MP4'), 'mkv');
      expect(downloadExtensionFromUrl('https://example.com/Videos/item/stream?Container=../bad'), isNull);
    });
  });

  group('partitionNativeTasks', () {
    test('separates the current task id from stale and duplicate tasks', () {
      final tasks = [
        _downloadTask('current', 'srv:item-1'),
        _downloadTask('stale', 'srv:item-1'),
        _downloadTask('current', 'srv:item-1'),
      ];

      final partition = partitionNativeTasks(tasks, 'current');

      expect(partition.current.map((task) => task.taskId), ['current', 'current']);
      expect(partition.stale.map((task) => task.taskId), ['stale']);
    });

    test('treats every native task as stale when the row has no task id', () {
      final tasks = [_downloadTask('first', 'srv:item-1'), _downloadTask('second', 'srv:item-1')];

      final partition = partitionNativeTasks(tasks, null);

      expect(partition.current, isEmpty);
      expect(partition.stale, tasks);
    });
  });

  group('isRelocatedRootTaskDirectory', () {
    const baseAppDir = '/mnt/expand/9f2a/user/0/fr.natchofin.app/app_flutter';
    // Task strips one leading separator from `directory`, so a root-anchored task is
    // rejoined against the downloader's own root base before it can be compared.
    const rootBase = '/';

    test('flags an absolute directory left behind by the previous app location', () {
      final task = _rootTask('t', 'srv:item-1', '/data/user/0/fr.natchofin.app/app_flutter/downloads/srv/item-1');

      expect(task.directory, 'data/user/0/fr.natchofin.app/app_flutter/downloads/srv/item-1');
      expect(isRelocatedRootTaskDirectory(task: task, rootBasePath: rootBase, baseAppDirPath: baseAppDir), isTrue);
    });

    test('accepts a directory inside the live app storage', () {
      final task = _rootTask('t', 'srv:item-1', '$baseAppDir/downloads/srv/item-1');

      expect(isRelocatedRootTaskDirectory(task: task, rootBasePath: rootBase, baseAppDirPath: baseAppDir), isFalse);
    });

    test('accepts a directory inside the configured custom download root', () {
      final task = _rootTask('t', 'srv:item-1', '/Volumes/External/Natchofin/Movies/Arrival (2016)');

      expect(
        isRelocatedRootTaskDirectory(
          task: task,
          rootBasePath: rootBase,
          baseAppDirPath: baseAppDir,
          customRootPath: '/Volumes/External/Natchofin',
        ),
        isFalse,
      );
    });

    test('ignores a SAF task, whose root-anchored directory is a content tree URI', () {
      final task = UriDownloadTask(
        taskId: 't',
        url: 'https://example.test/video.mp4',
        filename: 'video.mp4',
        directoryUri: Uri.parse('content://com.android.externalstorage.documents/tree/usb%3ANatchofin'),
        metaData: 'srv:item-1',
      );

      expect(task.baseDirectory, BaseDirectory.root);
      expect(isRelocatedRootTaskDirectory(task: task, rootBasePath: rootBase, baseAppDirPath: baseAppDir), isFalse);
    });

    test('ignores a task anchored to a base directory the downloader re-resolves itself', () {
      final task = _downloadTask('t', 'srv:item-1');

      expect(task.baseDirectory, isNot(BaseDirectory.root));
      expect(isRelocatedRootTaskDirectory(task: task, rootBasePath: rootBase, baseAppDirPath: baseAppDir), isFalse);
    });
  });

  group('relocated task recovery', () {
    late Directory tmpRoot;
    late PathProviderPlatform previousPathProvider;

    setUp(() async {
      resetSharedPreferencesForTest();
      SettingsService.resetForTesting();
      DownloadStorageService.resetForTesting();
      tmpRoot = await Directory.systemTemp.createTemp('dms_relocated_');
      previousPathProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = FakePathProvider(tmpRoot);
      await DownloadStorageService.instance.initialize(await SettingsService.getInstance());
    });

    tearDown(() async {
      DownloadStorageService.resetForTesting();
      SettingsService.resetForTesting();
      PathProviderPlatform.instance = previousPathProvider;
      if (await tmpRoot.exists()) await tmpRoot.delete(recursive: true);
    });

    late List<String> cancelledIds;
    late List<String> deletedRecordIds;
    late List<String> callOrder;

    Future<DownloadManagerService> managerFor(
      AppDatabase db, {
      List<Task> nativeTasks = const [],
      List<TaskRecord> records = const [],
    }) async {
      cancelledIds = [];
      deletedRecordIds = [];
      callOrder = [];
      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (_, {clientScopeId}) => null,
        downloadsSupportedOverride: true,
        fileDownloaderInitializerOverride: () async => callOrder.add('initialize'),
        nativeOpsOverride: (
          allTasks: () async => nativeTasks,
          allRecords: () async {
            callOrder.add('allRecords');
            return records;
          },
          deleteRecord: (taskId) async {
            callOrder.add('deleteRecord:$taskId');
            deletedRecordIds.add(taskId);
          },
          cancelTaskIds: (taskIds) async {
            callOrder.add('cancel:${taskIds.join(",")}');
            cancelledIds.addAll(taskIds);
            return true;
          },
          resetGroup: () async => 0,
          cleanUpOrphanedTempFiles: () async => 0,
          rescheduleKilledTasks: () async {
            callOrder.add('reschedule');
            return (<Task>[], <Task>[]);
          },
        ),
      );
      addTearDown(manager.dispose);
      return manager;
    }

    Future<void> seedRow(AppDatabase db, DownloadStatus status, {String? taskId, String? videoFilePath}) async {
      await db.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: 'item-1',
        globalKey: 'srv:item-1',
        type: 'movie',
        status: status.index,
      );
      if (taskId != null) await db.updateBgTaskId('srv:item-1', taskId);
      if (videoFilePath != null) await db.updateVideoFilePath('srv:item-1', videoFilePath);
    }

    test('cancels a still-live task targeting the previous app location and requeues it', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seedRow(db, DownloadStatus.downloading, taskId: 'task-a');
      final manager = await managerFor(
        db,
        nativeTasks: [_rootTask('task-a', 'srv:item-1', '$_previousAppDir/downloads/srv/item-1')],
      );

      await manager.debugRecoverRelocatedDownloads();

      expect(cancelledIds, ['task-a']);
      final row = await db.getDownloadedMedia('srv:item-1');
      expect(row?.status, DownloadStatus.queued.index);
      expect(row?.bgTaskId, isNull);
      expect((await db.getNextQueueItem())?.mediaGlobalKey, 'srv:item-1');
    });

    test('drops a relocated record before rescheduling can re-enqueue it', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seedRow(db, DownloadStatus.downloading, taskId: 'task-a');
      // A killed task survives only as a downloader record: rescheduleKilledTasks would
      // re-enqueue it against the old volume, so it must be gone before that runs.
      final manager = await managerFor(
        db,
        records: [
          TaskRecord(
            _rootTask('task-a', 'srv:item-1', '$_previousAppDir/downloads/srv/item-1'),
            TaskStatus.enqueued,
            0.4,
            1024,
          ),
        ],
      );

      await manager.debugRecoverRelocatedDownloads();

      expect(deletedRecordIds, ['task-a']);
      expect(cancelledIds, ['task-a']);
      final row = await db.getDownloadedMedia('srv:item-1');
      expect(row?.status, DownloadStatus.queued.index);
      expect(row?.bgTaskId, isNull);
      expect((await db.getNextQueueItem())?.mediaGlobalKey, 'srv:item-1');
    });

    test('keeps a record that still points inside the live app storage', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seedRow(db, DownloadStatus.downloading, taskId: 'task-a');
      final liveDir = p.join(
        await DownloadStorageService.instance.baseAppDirectoryPath(),
        'downloads',
        'srv',
        'item-1',
      );
      final task = _rootTask('task-a', 'srv:item-1', liveDir);
      final manager = await managerFor(
        db,
        nativeTasks: [task],
        records: [TaskRecord(task, TaskStatus.enqueued, 0.4, 1024)],
      );

      await manager.debugRecoverRelocatedDownloads();

      expect(deletedRecordIds, isEmpty);
      expect(cancelledIds, isEmpty);
      final row = await db.getDownloadedMedia('srv:item-1');
      expect(row?.status, DownloadStatus.downloading.index);
      expect(row?.bgTaskId, 'task-a');
      expect(await db.getNextQueueItem(), isNull);
    });

    test('cancels a stale task for a finished download without disturbing the row', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seedRow(db, DownloadStatus.completed, videoFilePath: 'downloads/srv/item-1/video.mkv');
      final manager = await managerFor(
        db,
        nativeTasks: [_rootTask('task-a', 'srv:item-1', '$_previousAppDir/downloads/srv/item-1')],
      );

      await manager.debugRecoverRelocatedDownloads();

      expect(cancelledIds, ['task-a']);
      final row = await db.getDownloadedMedia('srv:item-1');
      expect(row?.status, DownloadStatus.completed.index);
      expect(row?.videoFilePath, 'downloads/srv/item-1/video.mkv');
      expect(await db.getNextQueueItem(), isNull);
    });

    test('startup drops relocated records before wiring up the downloader', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seedRow(db, DownloadStatus.downloading, taskId: 'task-a');
      final manager = await managerFor(
        db,
        records: [
          TaskRecord(
            _rootTask('task-a', 'srv:item-1', '$_previousAppDir/downloads/srv/item-1'),
            TaskStatus.enqueued,
            0.4,
            1024,
          ),
        ],
      );

      await manager.recoverInterruptedDownloads();

      // Initialization delivers statuses accumulated while suspended, which can mark the
      // row failed and make it unrestartable; rescheduleKilledTasks then re-enqueues every
      // enqueued record it finds missing natively, stale absolute directory and all. The
      // record has to be gone before either.
      expect(callOrder, ['allRecords', 'deleteRecord:task-a', 'cancel:task-a', 'initialize', 'reschedule']);
      expect((await db.getNextQueueItem())?.mediaGlobalKey, 'srv:item-1');
    });

    test('startup normalizes stacked paths and completes only fully stored downloads', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final base = p.join(tmpRoot.path, 'support');
      Future<void> seedStacked(String ratingKey) => db.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: ratingKey,
        globalKey: 'srv:$ratingKey',
        type: 'movie',
        status: DownloadStatus.downloading.index,
      );
      // Every file stored, post-processing interrupted; paths recorded absolute.
      await seedStacked('item-1');
      await db.resetDownloadParts('srv:item-1', additionalPartCount: 1);
      await db.updateVideoFilePath('srv:item-1', p.join(base, 'downloads/Movies/M/M.mkv'), stampDownloadedAt: false);
      await db.updateAdditionalPartPath('srv:item-1', 1, p.join(base, 'downloads/Movies/M/M - part2.mkv'));
      // Its second file never arrived and no native task is left for it.
      await seedStacked('item-2');
      await db.resetDownloadParts('srv:item-2', additionalPartCount: 1);
      await db.updateVideoFilePath('srv:item-2', 'downloads/Movies/N/N.mkv', stampDownloadedAt: false);
      final manager = await managerFor(db);

      await manager.recoverInterruptedDownloads();

      final complete = await db.getDownloadedMedia('srv:item-1');
      expect(complete?.status, DownloadStatus.completed.index);
      expect(complete?.storedPartPaths, ['downloads/Movies/M/M.mkv', 'downloads/Movies/M/M - part2.mkv']);
      final incomplete = await db.getDownloadedMedia('srv:item-2');
      expect(incomplete?.status, DownloadStatus.queued.index, reason: 'not completed while a file is missing');
      expect(incomplete?.nextMissingPartIndex, 1, reason: 'the stored first file is kept for the resume');
      expect((await db.getNextQueueItem())?.mediaGlobalKey, 'srv:item-2');
    });
  });

  group('artworkStorageKey', () {
    test('removes Jellyfin api_key from persisted artwork keys', () {
      final url = 'https://jf.example/Items/item-1/Images/Primary?tag=abc&api_key=secret-token';

      expect(artworkStorageKey(url), 'https://jf.example/Items/item-1/Images/Primary?tag=abc');
      expect(buildArtworkSpecs(_movie(thumbPath: url), (path) => path).single.localKey, isNot(contains('api_key')));
    });
  });

  group('lookupMetadata', () {
    test('active Jellyfin lookup does not fall back to the downloaded foreign user scope', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      JellyfinApiCache.initialize(db);
      addTearDown(db.close);

      await db
          .into(db.connections)
          .insert(
            ConnectionsCompanion.insert(
              id: 'jf-machine/user-a',
              kind: 'jellyfin',
              displayName: 'User A · Jellyfin',
              configJson: jsonEncode({
                'baseUrl': 'https://jf.example',
                'serverName': 'Jellyfin',
                'serverMachineId': 'jf-machine',
                'userId': 'user-a',
                'userName': 'User A',
                'accessToken': 'token-a',
                'deviceId': 'device-a',
              }),
              createdAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
      await db
          .into(db.downloadedMedia)
          .insert(
            DownloadedMediaCompanion.insert(
              serverId: ServerId('jf-machine'),
              clientScopeId: const Value('jf-machine/user-a'),
              ratingKey: 'item-1',
              globalKey: 'jf-machine:item-1',
              type: 'movie',
              status: DownloadStatus.completed.index,
            ),
          );
      await db
          .into(db.apiCache)
          .insert(
            ApiCacheCompanion.insert(
              cacheKey: 'jf-machine/user-a:/Users/user-a/Items/item-1',
              data: jsonEncode({'Id': 'item-1', 'Type': 'Movie', 'Name': 'Cached for User A'}),
              pinned: const Value(true),
            ),
          );

      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) {
          return _ScopedJellyfinClient(
            serverId: ServerId(serverId),
            scopedServerId: clientScopeId ?? 'jf-machine/user-b',
          );
        },
      );

      final item = await manager.lookupMetadata(ServerId('jf-machine'), 'item-1', preferActiveScope: true);

      expect(item, isNull);
    });

    test('cold Jellyfin hydration resolves the active profile binding instead of the shared download scope', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      JellyfinApiCache.initialize(db);
      addTearDown(db.close);

      for (final userId in ['user-a', 'user-b']) {
        final profileId = 'profile-${userId.substring(userId.length - 1)}';
        await db
            .into(db.connections)
            .insert(
              ConnectionsCompanion.insert(
                id: 'jf-machine/$userId',
                kind: 'jellyfin',
                displayName: userId,
                configJson: jsonEncode({
                  'baseUrl': 'https://jf.example',
                  'serverName': 'Jellyfin',
                  'serverMachineId': 'jf-machine',
                  'userId': userId,
                  'userName': userId,
                  'accessToken': 'token-$userId',
                  'deviceId': 'device',
                }),
                createdAt: 0,
              ),
            );
        await db
            .into(db.profileConnections)
            .insert(
              ProfileConnectionsCompanion.insert(
                profileId: profileId,
                connectionId: 'jf-machine/$userId',
                userIdentifier: userId,
              ),
            );
        await JellyfinApiCache.instance.put(ServerId('jf-machine/$userId'), '/Users/$userId/Items/item-1', {
          'Id': 'item-1',
          'Type': 'Movie',
          'Name': 'Cached for $userId',
        });
        await JellyfinApiCache.instance.pinForOffline(ServerId('jf-machine/$userId'), 'item-1');
      }
      await db.insertDownload(
        serverId: ServerId('jf-machine'),
        clientScopeId: 'jf-machine/user-a',
        ratingKey: 'item-1',
        globalKey: 'jf-machine:item-1',
        type: 'movie',
        status: DownloadStatus.completed.index,
      );
      await db.addDownloadOwner(profileId: 'profile-a', globalKey: 'jf-machine:item-1');
      await db.addDownloadOwner(profileId: 'profile-b', globalKey: 'jf-machine:item-1');
      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (_, {clientScopeId}) => null,
      );

      final all = await manager.getAllPinnedMetadata(activeProfileId: 'profile-b');
      final item = await manager.lookupMetadata(
        ServerId('jf-machine'),
        'item-1',
        preferActiveScope: true,
        activeProfileId: 'profile-b',
      );

      expect(all.items.keys, ['jf-machine/user-b:item-1']);
      expect(all.items.values.single.title, 'Cached for user-b');
      expect(all.scopesByServer, {'jf-machine': 'jf-machine/user-b'});
      expect(item?.title, 'Cached for user-b');
    });

    test('Jellyfin offline pinning keeps media segment cache rows with metadata', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      JellyfinApiCache.initialize(db);
      addTearDown(db.close);

      await JellyfinApiCache.instance.put(ServerId('jf-machine/user-a'), '/Users/user-a/Items/item-1', {
        'Id': 'item-1',
        'Type': 'Episode',
        'Name': 'Episode',
      });
      await JellyfinApiCache.instance.put(ServerId('jf-machine/user-a'), '/MediaSegments/item-1', {
        'Items': [
          {'Type': 'Intro', 'StartTicks': 10000000, 'EndTicks': 20000000},
        ],
      });

      await JellyfinApiCache.instance.pinForOffline(ServerId('jf-machine/user-a'), 'item-1');

      expect(await JellyfinApiCache.instance.isPinned(ServerId('jf-machine/user-a'), '/MediaSegments/item-1'), isTrue);

      await JellyfinApiCache.instance.deleteForItem(ServerId('jf-machine/user-a'), 'item-1');

      expect(await JellyfinApiCache.instance.get(ServerId('jf-machine/user-a'), '/Users/user-a/Items/item-1'), isNull);
      expect(await JellyfinApiCache.instance.get(ServerId('jf-machine/user-a'), '/MediaSegments/item-1'), isNull);
    });

    test('adopted Jellyfin ownership cleans only the adopting user cache scope', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      JellyfinApiCache.initialize(db);
      addTearDown(db.close);
      final now = DateTime.now().millisecondsSinceEpoch;
      await db
          .into(db.profiles)
          .insert(
            ProfilesCompanion.insert(
              id: 'profile-b',
              kind: 'local',
              displayName: 'Profile B',
              configJson: '{}',
              createdAt: now,
            ),
          );
      await db
          .into(db.connections)
          .insert(
            ConnectionsCompanion.insert(
              id: 'jf-machine/user-b',
              kind: 'jellyfin',
              displayName: 'User B',
              configJson: jsonEncode({'serverMachineId': 'jf-machine', 'userId': 'user-b'}),
              createdAt: now,
            ),
          );
      await db
          .into(db.profileConnections)
          .insert(
            ProfileConnectionsCompanion.insert(
              profileId: 'profile-b',
              connectionId: 'jf-machine/user-b',
              userIdentifier: 'user-b',
            ),
          );
      await db.insertDownload(
        serverId: ServerId('jf-machine'),
        clientScopeId: 'jf-machine/user-a',
        ratingKey: 'item-1',
        globalKey: 'jf-machine:item-1',
        type: 'movie',
        status: DownloadStatus.completed.index,
      );
      for (final userId in const ['user-a', 'user-b']) {
        await JellyfinApiCache.instance.put(ServerId('jf-machine/$userId'), '/Users/$userId/Items/item-1', {
          'Id': 'item-1',
          'Type': 'Movie',
          'Name': userId,
        });
      }
      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (_, {clientScopeId}) => null,
      );

      await db.adoptLegacyDownloadsForProfile('profile-b');
      final owner = await db.getDownloadOwner(profileId: 'profile-b', globalKey: 'jf-machine:item-1');
      expect((await db.getDownloadedMedia('jf-machine:item-1'))?.clientScopeId, 'jf-machine/user-b');
      expect(owner?.backend, MediaBackend.jellyfin.id);
      expect(owner?.clientScopeId, 'jf-machine/user-b');

      await db.removeDownloadOwner(profileId: 'profile-b', globalKey: 'jf-machine:item-1');
      await manager.deleteMetadataForOwner(
        globalKey: 'jf-machine:item-1',
        serverId: ServerId('jf-machine'),
        itemId: 'item-1',
        profileId: 'profile-b',
        backendId: owner?.backend,
        clientScopeId: owner?.clientScopeId,
      );

      expect(await JellyfinApiCache.instance.get(ServerId('jf-machine/user-b'), '/Users/user-b/Items/item-1'), isNull);
      expect(
        await JellyfinApiCache.instance.get(ServerId('jf-machine/user-a'), '/Users/user-a/Items/item-1'),
        isNotNull,
      );
    });
  });

  group('download durability', () {});

  group('deferred supplementary repair', () {});

  group('deletion cleanup', () {
    test('missing video still removes partial and subtitle sidecars', () async {
      resetSharedPreferencesForTest();
      SettingsService.resetForTesting();
      DownloadStorageService.resetForTesting();
      final tmpRoot = await Directory.systemTemp.createTemp('download_manager_delete_test_');
      final previousPathProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = FakePathProvider(tmpRoot);
      addTearDown(() async {
        DownloadStorageService.resetForTesting();
        SettingsService.resetForTesting();
        PathProviderPlatform.instance = previousPathProvider;
        if (await tmpRoot.exists()) await tmpRoot.delete(recursive: true);
      });

      final settings = await SettingsService.getInstance();
      final storage = DownloadStorageService.instance;
      await storage.initialize(settings);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      JellyfinApiCache.initialize(db);
      addTearDown(db.close);

      final videoPath = p.join(tmpRoot.path, 'support', 'downloads', 'srv', 'item-1', 'video.mkv');
      final partial = File('$videoPath.part');
      final subtitles = Directory(videoPath.replaceAll(RegExp(r'\.[^.]+$'), '_subs'));
      await partial.parent.create(recursive: true);
      await partial.writeAsString('partial');
      await subtitles.create(recursive: true);
      await File(p.join(subtitles.path, '1.srt')).writeAsString('subtitle');

      await db.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: 'item-1',
        globalKey: 'srv:item-1',
        type: 'movie',
        status: DownloadStatus.completed.index,
      );
      await db.updateVideoFilePath('srv:item-1', videoPath);
      final manager = DownloadManagerService(
        database: db,
        storageService: storage,
        clientResolver: (serverId, {clientScopeId}) => null,
      )..recoveryFuture = Future<void>.value();
      addTearDown(manager.dispose);

      await manager.deleteDownload('srv:item-1');

      expect(await partial.exists(), isFalse);
      expect(await subtitles.exists(), isFalse);
      expect(await db.getDownloadedMedia('srv:item-1'), isNull);
    });
  });

  group('storage exhaustion', () {
    for (final failure in [
      'write failed: ENOSPC (No space left on device)',
      'Insufficient space to store the file to be downloaded',
      'Download storage capacity could not be determined',
    ]) {
      test('storage failure stops every active download and clears the queue: $failure', () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        const currentKey = 'srv:item-1';
        const queuedKey = 'srv:item-2';

        await db.insertDownload(
          serverId: ServerId('srv'),
          ratingKey: 'item-1',
          globalKey: currentKey,
          type: 'movie',
          status: DownloadStatus.downloading.index,
        );
        await db.updateBgTaskId(currentKey, 'current-task');
        await db.addToQueue(mediaGlobalKey: currentKey);
        await db.insertDownload(
          serverId: ServerId('srv'),
          ratingKey: 'item-2',
          globalKey: queuedKey,
          type: 'movie',
          status: DownloadStatus.queued.index,
        );
        await db.updateBgTaskId(queuedKey, 'queued-task');
        await db.addToQueue(mediaGlobalKey: queuedKey);

        final manager = DownloadManagerService(
          database: db,
          storageService: DownloadStorageService.instance,
          clientResolver: (serverId, {clientScopeId}) => null,
          downloadsSupportedOverride: false,
        );
        addTearDown(manager.dispose);
        final events = <DownloadProgress>[];
        final sub = manager.progressStream.listen(events.add);
        addTearDown(sub.cancel);

        await manager.debugHandleTaskStatus(
          TaskStatusUpdate(
            _downloadTask('current-task', currentKey),
            TaskStatus.failed,
            TaskFileSystemException(failure),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(events.where((event) => event.status == DownloadStatus.failed).map((event) => event.globalKey).toSet(), {
          currentKey,
          queuedKey,
        });

        final current = await db.getDownloadedMedia(currentKey);
        final queued = await db.getDownloadedMedia(queuedKey);
        expect(current?.status, DownloadStatus.failed.index);
        expect(queued?.status, DownloadStatus.failed.index);
        expect(current?.bgTaskId, isNull);
        expect(queued?.bgTaskId, isNull);
        expect(current?.errorMessage, events.firstWhere((event) => event.globalKey == currentKey).errorMessage);
        expect(queued?.errorMessage, current?.errorMessage);
        expect(await db.select(db.downloadQueue).get(), isEmpty);
      });
    }

    test('downloads stopped by the reset after storage exhaustion stay failed with the storage error', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      for (final key in ['srv:item-1', 'srv:item-2']) {
        await db.insertDownload(
          serverId: ServerId('srv'),
          ratingKey: key.split(':').last,
          globalKey: key,
          type: 'movie',
          status: DownloadStatus.downloading.index,
        );
      }
      await db.updateBgTaskId('srv:item-1', 'task-1');
      await db.updateBgTaskId('srv:item-2', 'task-2');

      late final DownloadManagerService manager;
      manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
        downloadsSupportedOverride: true,
        nativeOpsOverride: (
          allTasks: () async => const <Task>[],
          allRecords: () async => const <TaskRecord>[],
          deleteRecord: (_) async {},
          cancelTaskIds: (_) async => true,
          // The reset reports every task it stops as canceled.
          resetGroup: () async {
            await manager.debugHandleTaskStatus(
              TaskStatusUpdate(_downloadTask('task-2', 'srv:item-2'), TaskStatus.canceled),
            );
            return 1;
          },
          cleanUpOrphanedTempFiles: () async => 0,
          rescheduleKilledTasks: () async => (<Task>[], <Task>[]),
        ),
      );
      addTearDown(manager.dispose);

      await manager.debugHandleTaskStatus(
        TaskStatusUpdate(
          _downloadTask('task-1', 'srv:item-1'),
          TaskStatus.failed,
          TaskException('No space left on device'),
        ),
      );

      for (final key in ['srv:item-1', 'srv:item-2']) {
        final row = await db.getDownloadedMedia(key);
        expect(row?.status, DownloadStatus.failed.index, reason: key);
        expect(row?.errorMessage, t.downloads.storageFull, reason: key);
      }
    });

    test('only an explicit user request lifts a storage stop', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      JellyfinApiCache.initialize(db);
      var queueRuns = 0;
      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
        downloadsSupportedOverride: true,
        queueProcessorOverride: (_) async {
          queueRuns++;
        },
        nativeOpsOverride: _idleNativeOps,
      );
      addTearDown(manager.dispose);
      MediaItem movie(String id) => testMediaItem(
        id: id,
        backend: MediaBackend.jellyfin,
        kind: MediaKind.movie,
        serverId: ServerId('srv'),
        title: id,
      );
      final client = _SupplementaryClient(
        metadata: movie('item-1'),
        resolution: () => const DownloadResolution(videoUrl: 'https://example.test/video'),
      );

      Future<void> stopForStorage(String id) async {
        final globalKey = 'srv:$id';
        await db.insertDownload(
          serverId: ServerId('srv'),
          ratingKey: id,
          globalKey: globalKey,
          type: 'movie',
          status: DownloadStatus.downloading.index,
        );
        await db.updateBgTaskId(globalKey, 'task-$id');
        await manager.debugHandleTaskStatus(
          TaskStatusUpdate(_downloadTask('task-$id', globalKey), TaskStatus.failed, TaskFileSystemException(_refusal)),
        );
        expect(manager.queueBlockedByStorageFailure, isTrue, reason: id);
      }

      expect(manager.queueBlockedByStorageFailure, isFalse);
      await stopForStorage('item-1');

      // An automatic enqueue (a sync rule's) waits behind the stop.
      await manager.queueDownload(metadata: movie('item-2'), client: client);
      expect(manager.queueBlockedByStorageFailure, isTrue);
      expect((await db.getDownloadedMedia('srv:item-2'))?.status, DownloadStatus.queued.index);
      expect(queueRuns, 0);

      manager.beginUserDownloadRequest();
      expect(manager.queueBlockedByStorageFailure, isFalse);

      await stopForStorage('item-3');
      await manager.retryDownload('srv:item-1', client);
      expect(manager.queueBlockedByStorageFailure, isFalse);
      expect(queueRuns, 1);

      await stopForStorage('item-4');
      await manager.resumeDownload('srv:item-4', client);
      expect(manager.queueBlockedByStorageFailure, isFalse);
      expect(queueRuns, 2);
    });

    test('an auto-retry already under way does not requeue after a storage stop', () async {
      final gate = _RowReadGate();
      final db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(gate));
      addTearDown(db.close);
      JellyfinApiCache.initialize(db);
      for (final id in ['item-1', 'item-2']) {
        await db.insertDownload(
          serverId: ServerId('srv'),
          ratingKey: id,
          globalKey: 'srv:$id',
          type: 'movie',
          status: DownloadStatus.downloading.index,
        );
        await db.updateBgTaskId('srv:$id', 'task-$id');
      }
      final client = _SupplementaryClient(
        metadata: testMediaItem(
          id: 'item-1',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.movie,
          serverId: ServerId('srv'),
          title: 'Movie',
        ),
        resolution: () => const DownloadResolution(videoUrl: 'https://example.test/video'),
      );
      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => client,
        downloadsSupportedOverride: true,
        queueProcessorOverride: (_) async {},
        nativeOpsOverride: _idleNativeOps,
        autoRetryDelay: const Duration(milliseconds: 20),
      );
      addTearDown(manager.dispose);

      await manager.debugHandleTaskStatus(
        TaskStatusUpdate(
          _downloadTask('task-item-1', 'srv:item-1'),
          TaskStatus.failed,
          TaskConnectionException('Connection reset by peer'),
        ),
      );
      // No native downloader runs here: without a task id the retry's cleanup
      // skips enumerating native tasks.
      await db.updateBgTaskId('srv:item-1', null);
      // The retry timer fires and the retry stops on its first read of the row.
      gate.arm('srv:item-1');
      await gate.started.timeout(const Duration(seconds: 5));
      await manager.debugHandleTaskStatus(
        TaskStatusUpdate(
          _downloadTask('task-item-2', 'srv:item-2'),
          TaskStatus.failed,
          TaskFileSystemException(_refusal),
        ),
      );
      expect(manager.queueBlockedByStorageFailure, isTrue);
      gate.release();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect((await db.getDownloadedMedia('srv:item-1'))?.status, DownloadStatus.failed.index);
      expect(await db.select(db.downloadQueue).get(), isEmpty);
    });
  });

  group('HTTP failures', () {
    test('any other status shows the status, never the server body', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const globalKey = 'srv:item-1';
      await db.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: 'item-1',
        globalKey: globalKey,
        type: 'movie',
        status: DownloadStatus.downloading.index,
      );
      await db.updateBgTaskId(globalKey, 'current-task');

      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
        downloadsSupportedOverride: false,
      );
      addTearDown(manager.dispose);

      await manager.debugHandleTaskStatus(
        TaskStatusUpdate(
          _downloadTask('current-task', globalKey),
          TaskStatus.failed,
          TaskHttpException('<html><title>Bad Gateway</title><body>proxy.internal refused</body></html>', 502),
        ),
      );

      final row = await db.getDownloadedMedia(globalKey);
      expect(row?.status, DownloadStatus.failed.index);
      expect(row?.errorMessage, t.downloads.errorHttpStatus(status: 502));
    });

    test('a server body about disk space does not stop downloads as local storage exhaustion', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const currentKey = 'srv:item-1';
      const queuedKey = 'srv:item-2';
      await db.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: 'item-1',
        globalKey: currentKey,
        type: 'movie',
        status: DownloadStatus.downloading.index,
      );
      await db.updateBgTaskId(currentKey, 'current-task');
      await db.addToQueue(mediaGlobalKey: currentKey);
      await db.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: 'item-2',
        globalKey: queuedKey,
        type: 'movie',
        status: DownloadStatus.queued.index,
      );
      await db.addToQueue(mediaGlobalKey: queuedKey);

      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
        downloadsSupportedOverride: false,
      );
      addTearDown(manager.dispose);

      // The server's transcode disk is full, not this device's.
      await manager.debugHandleTaskStatus(
        TaskStatusUpdate(
          _downloadTask('current-task', currentKey),
          TaskStatus.failed,
          TaskHttpException('IOException: No space left on device : /config/transcodes', 500),
        ),
      );

      expect((await db.getDownloadedMedia(currentKey))?.errorMessage, t.downloads.errorHttpStatus(status: 500));
      final queued = await db.getDownloadedMedia(queuedKey);
      expect(queued?.status, DownloadStatus.queued.index);
      expect(queued?.errorMessage, isNull);
    });
  });

  group('task session validation', () {
    test('ignores progress from stale native task ids', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const globalKey = 'srv:item-1';
      await db.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: 'item-1',
        globalKey: globalKey,
        type: 'movie',
        status: DownloadStatus.downloading.index,
      );
      await db.updateBgTaskId(globalKey, 'current-task');

      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
        downloadsSupportedOverride: false,
      );
      addTearDown(manager.dispose);
      final events = <DownloadProgress>[];
      final sub = manager.progressStream.listen(events.add);
      addTearDown(sub.cancel);

      await manager.debugHandleTaskProgress(TaskProgressUpdate(_downloadTask('stale-task', globalKey), 0.5, 1000));
      await Future<void>.delayed(Duration.zero);
      expect(events, isEmpty);

      await manager.debugHandleTaskProgress(TaskProgressUpdate(_downloadTask('current-task', globalKey), 0.5, 1000));
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(1));
      expect(events.single.globalKey, globalKey);
      expect(events.single.progress, 50);
    });

    test('progress still in flight after a pause neither cancels the task nor reports downloading', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const globalKey = 'srv:item-1';
      await db.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: 'item-1',
        globalKey: globalKey,
        type: 'movie',
        status: DownloadStatus.paused.index,
      );
      await db.updateBgTaskId(globalKey, 'current-task');

      final cancelledIds = <String>[];
      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
        downloadsSupportedOverride: true,
        nativeOpsOverride: (
          allTasks: () async => const <Task>[],
          allRecords: () async => const <TaskRecord>[],
          deleteRecord: (_) async {},
          cancelTaskIds: (taskIds) async {
            cancelledIds.addAll(taskIds);
            return true;
          },
          resetGroup: () async => 0,
          cleanUpOrphanedTempFiles: () async => 0,
          rescheduleKilledTasks: () async => (<Task>[], <Task>[]),
        ),
      );
      addTearDown(manager.dispose);
      final events = <DownloadProgress>[];
      final sub = manager.progressStream.listen(events.add);
      addTearDown(sub.cancel);

      await manager.debugHandleTaskProgress(TaskProgressUpdate(_downloadTask('current-task', globalKey), 0.5, 1000));
      await Future<void>.delayed(Duration.zero);

      expect(cancelledIds, isEmpty, reason: 'cancelling would discard the resume data of the pause');
      expect(events, isEmpty);
      expect((await db.getDownloadedMedia(globalKey))?.status, DownloadStatus.paused.index);
    });

    test('ignores terminal status from stale native task ids', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const globalKey = 'srv:item-1';
      await db.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: 'item-1',
        globalKey: globalKey,
        type: 'movie',
        status: DownloadStatus.downloading.index,
      );
      await db.updateBgTaskId(globalKey, 'current-task');

      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
        downloadsSupportedOverride: false,
      );
      addTearDown(manager.dispose);

      await manager.debugHandleTaskStatus(TaskStatusUpdate(_downloadTask('stale-task', globalKey), TaskStatus.failed));

      final row = await db.getDownloadedMedia(globalKey);
      expect(row?.status, DownloadStatus.downloading.index);
      expect(row?.errorMessage, isNull);
      expect(row?.bgTaskId, 'current-task');
    });

    test('ignores terminal status when the current row is no longer downloading', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const globalKey = 'srv:item-1';
      await db.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: 'item-1',
        globalKey: globalKey,
        type: 'movie',
        status: DownloadStatus.completed.index,
      );
      await db.updateBgTaskId(globalKey, 'current-task');

      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
        downloadsSupportedOverride: false,
      );
      addTearDown(manager.dispose);

      await manager.debugHandleTaskStatus(
        TaskStatusUpdate(_downloadTask('current-task', globalKey), TaskStatus.canceled),
      );

      final row = await db.getDownloadedMedia(globalKey);
      expect(row?.status, DownloadStatus.completed.index);
      expect(row?.bgTaskId, 'current-task');
      expect(await db.getNextQueueItem(), isNull);
    });

    test('a cancel from outside the app ends the download cancelled instead of restarting it', () async {
      // Cancel on the downloader's notification reports canceled for the
      // current task with no cancellation of the app's own in flight (#2805).
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const globalKey = 'srv:item-1';
      await db.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: 'item-1',
        globalKey: globalKey,
        type: 'movie',
        status: DownloadStatus.downloading.index,
      );
      await db.updateBgTaskId(globalKey, 'current-task');
      await db.addToQueue(mediaGlobalKey: globalKey);

      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
        downloadsSupportedOverride: false,
      );
      addTearDown(manager.dispose);
      final events = <DownloadProgress>[];
      final sub = manager.progressStream.listen(events.add);
      addTearDown(sub.cancel);

      await manager.debugHandleTaskStatus(
        TaskStatusUpdate(_downloadTask('current-task', globalKey), TaskStatus.canceled),
      );
      await Future<void>.delayed(Duration.zero);

      final row = await db.getDownloadedMedia(globalKey);
      expect(row?.status, DownloadStatus.cancelled.index);
      expect(row?.bgTaskId, isNull);
      expect(await db.select(db.downloadQueue).get(), isEmpty);
      expect(events.map((event) => event.status), [DownloadStatus.cancelled]);
    });
  });

  group('Wi-Fi only policy', () {
    Future<List<RequireWiFi>> applyAll(List<bool> values, {required bool supported}) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final requirements = <RequireWiFi>[];
      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
        downloadsSupportedOverride: supported,
        requireWiFiOverride: (requirement) async {
          requirements.add(requirement);
          return true;
        },
      );
      addTearDown(manager.dispose);
      for (final value in values) {
        await manager.applyDownloadOnWifiOnly(value);
      }
      return requirements;
    }

    test('overrides every native task in both directions', () async {
      // asSetByTask would leave tasks enqueued with requiresWiFi waiting for
      // Wi-Fi after the setting is turned off.
      expect(await applyAll([true, false], supported: true), [RequireWiFi.forAllTasks, RequireWiFi.forNoTasks]);
    });

    test('is a no-op where downloads are unsupported', () async {
      expect(await applyAll([true], supported: false), isEmpty);
    });
  });

  group('resume handling', () {
    test('failed native resume leaves paused row paused', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const globalKey = 'srv:item-1';
      await db.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: 'item-1',
        globalKey: globalKey,
        type: 'movie',
        status: DownloadStatus.paused.index,
      );
      await db.updateBgTaskId(globalKey, 'current-task');

      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
        downloadsSupportedOverride: false,
      );
      addTearDown(manager.dispose);

      final resumed = await manager.debugTryResumeNativeTask(
        globalKey,
        'current-task',
        taskForId: (_) async => _downloadTask('current-task', globalKey),
        resumeTask: (_) async => false,
      );

      final row = await db.getDownloadedMedia(globalKey);
      expect(resumed, isFalse);
      expect(row?.status, DownloadStatus.paused.index);
      expect(row?.bgTaskId, 'current-task');
    });

    test('successful native resume transitions to downloading', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const globalKey = 'srv:item-1';
      await db.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: 'item-1',
        globalKey: globalKey,
        type: 'movie',
        status: DownloadStatus.paused.index,
      );
      await db.updateBgTaskId(globalKey, 'current-task');

      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
        downloadsSupportedOverride: false,
      );
      addTearDown(manager.dispose);

      final resumed = await manager.debugTryResumeNativeTask(
        globalKey,
        'current-task',
        taskForId: (_) async => _downloadTask('current-task', globalKey),
        resumeTask: (_) async => true,
      );

      final row = await db.getDownloadedMedia(globalKey);
      expect(resumed, isTrue);
      expect(row?.status, DownloadStatus.downloading.index);
      expect(row?.bgTaskId, 'current-task');
    });

    test('updates the downloader reports while resuming do not cancel the resumed task', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const globalKey = 'srv:item-1';
      await db.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: 'item-1',
        globalKey: globalKey,
        type: 'movie',
        status: DownloadStatus.paused.index,
      );
      await db.updateBgTaskId(globalKey, 'current-task');

      final cancelledIds = <String>[];
      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
        downloadsSupportedOverride: true,
        nativeOpsOverride: (
          allTasks: () async => const <Task>[],
          allRecords: () async => const <TaskRecord>[],
          deleteRecord: (_) async {},
          cancelTaskIds: (taskIds) async {
            cancelledIds.addAll(taskIds);
            return true;
          },
          resetGroup: () async => 0,
          cleanUpOrphanedTempFiles: () async => 0,
          rescheduleKilledTasks: () async => (<Task>[], <Task>[]),
        ),
      );
      addTearDown(manager.dispose);
      final events = <DownloadProgress>[];
      final sub = manager.progressStream.listen(events.add);
      addTearDown(sub.cancel);

      final resumed = await manager.debugTryResumeNativeTask(
        globalKey,
        'current-task',
        taskForId: (_) async => _downloadTask('current-task', globalKey),
        resumeTask: (task) async {
          // The desktop downloader re-enqueues inside resume() and reports it
          // (and the first progress) before resume() returns.
          await manager.debugHandleTaskStatus(TaskStatusUpdate(task, TaskStatus.enqueued));
          await manager.debugHandleTaskProgress(TaskProgressUpdate(task, 0.4, 1000));
          return true;
        },
      );
      await Future<void>.delayed(Duration.zero);

      expect(resumed, isTrue);
      expect(cancelledIds, isEmpty);
      expect((await db.getDownloadedMedia(globalKey))?.status, DownloadStatus.downloading.index);
      expect(events.where((event) => event.progress == 40), isNotEmpty);
    });
  });

  group('SAF grant ownership', () {
    Future<void> seedRow(
      AppDatabase db,
      String key, {
      String? videoFilePath,
      String? taskId,
      DownloadStatus status = DownloadStatus.queued,
    }) async {
      final parts = key.split(':');
      await db.insertDownload(
        serverId: ServerId(parts.first),
        ratingKey: parts.last,
        globalKey: key,
        type: 'movie',
        status: status.index,
      );
      if (videoFilePath != null) {
        await db.updateVideoFilePath(key, videoFilePath);
      }
      if (taskId != null) await db.updateBgTaskId(key, taskId);
    }

    test('root switches retain references and release only the final owner', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seedRow(db, 'srv:first');
      await seedRow(db, 'srv:second');
      DownloadLocationSnapshot location = (path: 'content://picked-a', type: 'saf');
      final saf = _FakeSafStorage(
        canonicalRoots: const {
          'content://picked-a': 'content://root-a',
          'content://picked-b': 'content://root-b',
          'content://picked-b-alias': 'content://root-b',
          'content://root-a': 'content://root-a',
          'content://root-b': 'content://root-b',
        },
        persistedRoots: const {'content://root-a', 'content://root-b'},
      );
      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (_, {clientScopeId}) => null,
        safStorage: saf,
        downloadsSupportedOverride: false,
        downloadLocationReader: () => location,
        downloadPathWriter: (value) async {
          location = (path: value, type: location.type);
        },
        downloadPathTypeWriter: (value) async {
          location = (path: location.path, type: value);
        },
        downloadStorageRefresher: () async {},
      );
      addTearDown(manager.dispose);

      await manager.debugClaimDownloadSafRoot('srv:first', 'content://picked-a');
      await manager.debugClaimDownloadSafRoot('srv:second', 'content://picked-a');
      await manager.setDownloadLocation(path: 'content://picked-b', pathType: 'saf');
      expect(saf.releaseCalls, isEmpty);

      await manager.debugDeleteDownloadRowAndRelease('srv:first');
      expect(saf.releaseCalls, isEmpty);
      await manager.debugDeleteDownloadRowAndRelease('srv:second');
      expect(saf.releaseCalls, ['content://root-a']);

      await manager.setDownloadLocation(path: 'content://picked-b-alias', pathType: 'saf');
      expect(saf.releaseCalls, ['content://root-a']);
      await manager.resetDownloadLocation();
      expect(saf.releaseCalls, ['content://root-a', 'content://root-b']);
    });

    test('a paused claim serializes ahead of a root switch and retry move', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seedRow(db, 'srv:item');
      DownloadLocationSnapshot location = (path: 'content://picked-a', type: 'saf');
      final claimEntered = Completer<void>();
      final allowClaim = Completer<void>();
      final saf = _FakeSafStorage(
        persistedRoots: const {'content://root-a', 'content://root-b'},
        resolveOverride: (uri) async {
          if (uri == 'content://task-a') {
            claimEntered.complete();
            await allowClaim.future;
            return 'content://root-a';
          }
          return switch (uri) {
            'content://picked-a' || 'content://root-a' => 'content://root-a',
            'content://picked-b' || 'content://root-b' => 'content://root-b',
            _ => null,
          };
        },
      );
      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (_, {clientScopeId}) => null,
        safStorage: saf,
        downloadsSupportedOverride: false,
        downloadLocationReader: () => location,
        downloadPathWriter: (value) async {
          location = (path: value, type: location.type);
        },
        downloadPathTypeWriter: (value) async {
          location = (path: location.path, type: value);
        },
        downloadStorageRefresher: () async {},
      );
      addTearDown(manager.dispose);

      final claim = manager.debugClaimDownloadSafRoot('srv:item', 'content://task-a');
      await claimEntered.future;
      var switchCompleted = false;
      final rootSwitch = manager
          .setDownloadLocation(path: 'content://picked-b', pathType: 'saf')
          .whenComplete(() => switchCompleted = true);
      await Future<void>.delayed(Duration.zero);
      expect(switchCompleted, isFalse);
      expect(saf.releaseCalls, isEmpty);

      allowClaim.complete();
      await claim;
      await rootSwitch;
      expect((await db.getDownloadedMedia('srv:item'))?.safRootUri, 'content://root-a');
      expect(saf.releaseCalls, isEmpty);

      await manager.debugClaimDownloadSafRoot('srv:item', 'content://picked-b');
      expect((await db.getDownloadedMedia('srv:item'))?.safRootUri, 'content://root-b');
      expect(saf.releaseCalls, ['content://root-a']);
    });

    test('startup backfills legacy row and task roots then releases only orphans', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seedRow(db, 'srv:legacy', videoFilePath: 'content://child-a', status: DownloadStatus.completed);
      await seedRow(db, 'srv:task', taskId: 'task-d', status: DownloadStatus.downloading);
      final saf = _FakeSafStorage(
        canonicalRoots: const {
          'content://picked-b': 'content://root-b',
          'content://child-a': 'content://root-a',
          'content://dir-d': 'content://root-d',
          'content://root-a': 'content://root-a',
          'content://root-b': 'content://root-b',
          'content://root-c': 'content://root-c',
          'content://root-d': 'content://root-d',
        },
        persistedRoots: const {'content://root-a', 'content://root-b', 'content://root-c', 'content://root-d'},
      );
      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (_, {clientScopeId}) => null,
        safStorage: saf,
        downloadsSupportedOverride: false,
        downloadLocationReader: () => (path: 'content://picked-b', type: 'saf'),
      );
      addTearDown(manager.dispose);
      final task = UriDownloadTask(
        taskId: 'task-d',
        url: 'https://example.test/video.mp4',
        filename: 'video.mp4',
        directoryUri: Uri.parse('content://dir-d'),
        metaData: 'srv:task',
      );

      await manager.debugReconcileSafGrantOwnership(nativeTasks: [task]);
      expect((await db.getDownloadedMedia('srv:legacy'))?.safRootUri, 'content://root-a');
      expect((await db.getDownloadedMedia('srv:task'))?.safRootUri, 'content://root-d');
      expect(saf.persistedRoots, {'content://root-a', 'content://root-b', 'content://root-d'});
      expect(saf.releaseCalls, ['content://root-c']);

      await manager.debugReconcileSafGrantOwnership(nativeTasks: [task]);
      expect(saf.releaseCalls, ['content://root-c']);
    });

    test('a failed legacy root resolution defers every orphan release', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seedRow(db, 'srv:legacy', videoFilePath: 'content://unresolved-child', status: DownloadStatus.completed);
      final saf = _FakeSafStorage(
        canonicalRoots: const {
          'content://picked-b': 'content://root-b',
          'content://root-b': 'content://root-b',
          'content://root-c': 'content://root-c',
        },
        persistedRoots: const {'content://root-b', 'content://root-c'},
      );
      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (_, {clientScopeId}) => null,
        safStorage: saf,
        downloadsSupportedOverride: false,
        downloadLocationReader: () => (path: 'content://picked-b', type: 'saf'),
      );
      addTearDown(manager.dispose);

      await manager.debugReconcileSafGrantOwnership();
      expect(saf.releaseCalls, isEmpty);
      expect(saf.persistedRoots, {'content://root-b', 'content://root-c'});
    });

    for (final failurePoint in ['second preference write', 'storage refresh']) {
      test('$failurePoint restores the old location without discarding a usable grant', () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        DownloadLocationSnapshot location = (path: 'content://picked-a', type: 'saf');
        var typeWrites = 0;
        var refreshes = 0;
        final saf = _FakeSafStorage(
          canonicalRoots: const {
            'content://picked-a': 'content://root-a',
            'content://picked-b': 'content://root-b',
            'content://root-a': 'content://root-a',
            'content://root-b': 'content://root-b',
          },
          persistedRoots: const {'content://root-a', 'content://root-b'},
        );
        final manager = DownloadManagerService(
          database: db,
          storageService: DownloadStorageService.instance,
          clientResolver: (_, {clientScopeId}) => null,
          safStorage: saf,
          downloadsSupportedOverride: false,
          downloadLocationReader: () => location,
          downloadPathWriter: (value) async {
            location = (path: value, type: location.type);
          },
          downloadPathTypeWriter: (value) async {
            typeWrites++;
            if (failurePoint == 'second preference write' && typeWrites == 1) {
              throw StateError('injected type write failure');
            }
            location = (path: location.path, type: value);
          },
          downloadStorageRefresher: () async {
            refreshes++;
            if (failurePoint == 'storage refresh' && refreshes == 1) {
              throw StateError('injected refresh failure');
            }
          },
        );
        addTearDown(manager.dispose);

        await expectLater(manager.setDownloadLocation(path: 'content://picked-b', pathType: 'saf'), throwsStateError);
        expect(location, (path: 'content://picked-a', type: 'saf'));
        if (failurePoint == 'second preference write') {
          expect(saf.releaseCalls, ['content://root-b']);
        } else {
          expect(saf.releaseCalls, isEmpty);
          expect(saf.persistedRoots, contains('content://root-b'));
        }
      });
    }

    test('rollback retains a newly selected root already claimed by a row', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seedRow(db, 'srv:item');
      await db.updateDownloadSafRoot('srv:item', 'content://root-b');
      DownloadLocationSnapshot location = (path: 'content://picked-a', type: 'saf');
      final saf = _FakeSafStorage(
        canonicalRoots: const {
          'content://picked-a': 'content://root-a',
          'content://picked-b': 'content://root-b',
          'content://root-a': 'content://root-a',
          'content://root-b': 'content://root-b',
        },
        persistedRoots: const {'content://root-a', 'content://root-b'},
      );
      var refreshes = 0;
      final manager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (_, {clientScopeId}) => null,
        safStorage: saf,
        downloadsSupportedOverride: false,
        downloadLocationReader: () => location,
        downloadPathWriter: (value) async {
          location = (path: value, type: location.type);
        },
        downloadPathTypeWriter: (value) async {
          location = (path: location.path, type: value);
        },
        downloadStorageRefresher: () async {
          refreshes++;
          if (refreshes == 1) throw StateError('injected refresh failure');
        },
      );
      addTearDown(manager.dispose);

      await expectLater(manager.setDownloadLocation(path: 'content://picked-b', pathType: 'saf'), throwsStateError);
      expect(location, (path: 'content://picked-a', type: 'saf'));
      expect(saf.releaseCalls, isEmpty);
      expect(saf.persistedRoots, contains('content://root-b'));
    });
  });

  group('stacked downloads', () {});
}

class _SupplementaryClient implements MediaServerClient {
  _SupplementaryClient({required this.metadata, required this.resolution});

  final MediaItem metadata;
  final FutureOr<DownloadResolution> Function() resolution;
  String? lastMediaSourceId;

  @override
  ServerId get serverId => ServerId('srv');

  @override
  String? get serverName => 'Server';

  @override
  MediaBackend get backend => MediaBackend.jellyfin;

  @override
  Future<MediaItem?> fetchItem(String id) async => id == metadata.id ? metadata : null;

  @override
  Future<DownloadResolution> resolveDownload(MediaItem item, {int mediaIndex = 0, String? mediaSourceId}) async {
    lastMediaSourceId = mediaSourceId;
    return resolution();
  }

  @override
  List<DownloadArtworkSpec> resolveDownloadArtwork(MediaItem item) {
    return buildArtworkSpecs(item, (path) => 'https://example.test$path');
  }

  @override
  Future<PlaybackExtras> fetchPlaybackExtras(
    String itemId, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
    bool forceRefresh = false,
  }) async {
    return PlaybackExtras(chapters: const [], markers: const []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSafStorage implements SafStorageOperations {
  _FakeSafStorage({
    // ignore: unused_element_parameter
    this.failDeletes = const {},
    Map<String, String> canonicalRoots = const {},
    Set<String> persistedRoots = const {},
    this.resolveOverride,
  }) : canonicalRoots = Map<String, String>.from(canonicalRoots),
       persistedRoots = Set<String>.from(persistedRoots);

  final Set<String> failDeletes;
  final Map<String, String> canonicalRoots;
  final Set<String> persistedRoots;
  final Future<String?> Function(String uri)? resolveOverride;
  final List<String> releaseCalls = [];
  final Map<String, SafDocumentFile> _childrenByPath = {};
  final Map<String, List<SafDocumentFile>> _childrenByUri = {};
  final Set<String> _existing = {};

  void addEpisode(
    DownloadStorageService storage,
    MediaItem episode, {
    required String videoUri,
    required int showYear,
  }) {
    const rootUri = 'content://downloads';
    const showUri = 'content://show';
    const seasonUri = 'content://season';
    final show = _document(showUri, 'Show (2000)', isDir: true);
    final season = _document(seasonUri, 'Season 01', isDir: true);
    final video = _document(videoUri, storage.getEpisodeSafFileName(episode, 'mkv'), isDir: false);

    _childrenByPath[_pathKey(rootUri, storage.getShowSafPathComponents(episode, showYear: showYear))] = show;
    _childrenByPath[_pathKey(rootUri, storage.getEpisodeSafPathComponents(episode, showYear: showYear))] = season;
    _childrenByUri[rootUri] = [show];
    _childrenByUri[showUri] = [season];
    _childrenByUri[seasonUri] = [video];
    _childrenByUri[videoUri] = [];
    _existing.addAll([rootUri, showUri, seasonUri, videoUri]);
  }

  static const containerVideoUri = 'content://container-video';

  /// A movie/season/show folder; a movie's holds its own video
  /// ([containerVideoUri]), and [withForeignFile] adds a file it does not own.
  void addContainer(DownloadStorageService storage, MediaItem metadata, {bool withForeignFile = false}) {
    const rootUri = 'content://downloads';
    const targetUri = 'content://target';
    const assetUri = 'content://asset';
    final target = _document(targetUri, metadata.displayTitle, isDir: true);
    final components = switch (metadata.kind) {
      MediaKind.movie => storage.getMovieSafPathComponents(metadata),
      MediaKind.season => storage.getSeasonSafPathComponents(metadata),
      MediaKind.show => storage.getShowSafPathComponents(metadata),
      _ => throw StateError('Unsupported test kind: ${metadata.kind}'),
    };
    _childrenByPath[_pathKey(rootUri, components)] = target;
    _childrenByUri[targetUri] = [
      if (metadata.kind == MediaKind.movie)
        _document(containerVideoUri, storage.getMovieSafFileName(metadata, 'mkv'), isDir: false),
      if (withForeignFile) _document(assetUri, 'asset.bin', isDir: false),
    ];
    _existing.addAll([
      rootUri,
      targetUri,
      if (metadata.kind == MediaKind.movie) containerVideoUri,
      if (withForeignFile) assetUri,
    ]);

    if (metadata.kind == MediaKind.season) {
      const showUri = 'content://show';
      final show = _document(showUri, 'Show (2000)', isDir: true);
      _childrenByPath[_pathKey(rootUri, storage.getShowSafPathComponents(metadata))] = show;
      _childrenByUri[showUri] = [target];
      _existing.add(showUri);
    } else {
      _childrenByUri[rootUri] = [target];
    }
  }

  /// Adds [movie]'s shared title folder and returns its URI.
  String addMovieDir(DownloadStorageService storage, MediaItem movie) {
    const rootUri = 'content://downloads';
    const movieDirUri = 'content://movie-dir';
    final pathKey = _pathKey(rootUri, storage.getMovieSafPathComponents(movie));
    _childrenByPath[pathKey] ??= _document(movieDirUri, 'Movie (2000)', isDir: true);
    _childrenByUri[rootUri] = [_childrenByPath[pathKey]!];
    _childrenByUri.putIfAbsent(movieDirUri, () => []);
    _existing.addAll([rootUri, movieDirUri]);
    return movieDirUri;
  }

  /// Adds [fileName] to [movie]'s shared title folder and returns its URI.
  String addMovieFile(DownloadStorageService storage, MediaItem movie, String fileName) {
    final movieDirUri = addMovieDir(storage, movie);
    final uri = 'content://movie-file/$fileName';
    final document = _document(uri, fileName, isDir: false);
    final siblings = _childrenByUri[movieDirUri]!;
    if (!siblings.any((child) => child.uri == uri)) siblings.add(document);
    _childrenByPath[_pathKey(movieDirUri, [fileName])] = document;
    _existing.add(uri);
    return uri;
  }

  bool existsSync(String uri) => _existing.contains(uri);

  @override
  Future<String?> createNestedDirectories(String parentUri, List<String> pathComponents) async {
    return _childrenByPath[_pathKey(parentUri, pathComponents)]?.uri;
  }

  @override
  Future<SafDocumentFile?> getChild(String parentUri, List<String> names) async {
    return _childrenByPath[_pathKey(parentUri, names)];
  }

  @override
  Future<List<SafDocumentFile>?> list(String uri) async {
    return List<SafDocumentFile>.from(_childrenByUri[uri] ?? const []);
  }

  @override
  Future<String?> resolvePersistedPermissionUri(String uri) async {
    final override = resolveOverride;
    if (override != null) return override(uri);
    return canonicalRoots[uri] ?? (_existing.contains(uri) ? uri : null);
  }

  @override
  Future<List<String>?> getPersistedPermissionUris() async {
    return persistedRoots.toList(growable: false);
  }

  @override
  Future<bool> releasePersistedPermission(String uri) async {
    releaseCalls.add(uri);
    persistedRoots.remove(uri);
    return true;
  }

  @override
  Future<bool> exists(String uri, {required bool isDir}) async => _existing.contains(uri);

  @override
  Future<bool> delete(String uri, {required bool isDir}) async {
    if (failDeletes.contains(uri)) return false;
    _existing.remove(uri);
    for (final children in _childrenByUri.values) {
      children.removeWhere((child) => child.uri == uri);
    }
    return true;
  }

  String _pathKey(String parentUri, List<String> names) => '$parentUri/${names.join('/')}';

  SafDocumentFile _document(String uri, String name, {required bool isDir}) {
    return SafDocumentFile(uri: uri, name: name, isDir: isDir, length: 0, lastModified: 0);
  }
}

DownloadTask _downloadTask(String taskId, String globalKey) {
  return DownloadTask(
    taskId: taskId,
    url: 'https://example.test/video.mp4',
    filename: 'video.mp4',
    directory: 'downloads',
    metaData: globalKey,
  );
}

/// The iOS guard's refusal, figures first.
const _refusal =
    'Insufficient space to store the downloaded file: needs 4294967296 bytes above a reserve of 5368709120 bytes; '
    '6442450944 bytes free, 7516192768 for important usage, on /private/var/mobile/tmp';

/// Native operations a storage stop and a requeue reach, with nothing native running.
final NativeDownloaderOps _idleNativeOps = (
  allTasks: () async => const <Task>[],
  allRecords: () async => const <TaskRecord>[],
  deleteRecord: (_) async {},
  cancelTaskIds: (_) async => true,
  resetGroup: () async => 0,
  cleanUpOrphanedTempFiles: () async => 0,
  rescheduleKilledTasks: () async => (<Task>[], <Task>[]),
);

/// Holds the first read of a download row after [arm] until [release].
class _RowReadGate extends QueryInterceptor {
  String? _globalKey;
  final _started = Completer<void>();
  final _release = Completer<void>();

  Future<void> get started => _started.future;

  void arm(String globalKey) => _globalKey = globalKey;

  void release() => _release.complete();

  @override
  Future<List<Map<String, Object?>>> runSelect(QueryExecutor executor, String statement, List<Object?> args) async {
    final globalKey = _globalKey;
    if (globalKey != null &&
        !_started.isCompleted &&
        statement.contains('downloaded_media') &&
        args.contains(globalKey)) {
      _started.complete();
      await _release.future;
    }
    return executor.runSelect(statement, args);
  }
}

/// Where the app's private storage lived before it was moved to another volume.
const _previousAppDir = '/data/user/0/fr.natchofin.app/app_flutter';

DownloadTask _rootTask(String taskId, String globalKey, String directory) {
  return DownloadTask(
    taskId: taskId,
    url: 'https://example.test/video.mp4',
    filename: 'video.mp4',
    directory: directory,
    baseDirectory: BaseDirectory.root,
    metaData: globalKey,
  );
}

MediaItem _movie({String? thumbPath}) {
  return testMediaItem(
    id: 'item-1',
    backend: MediaBackend.jellyfin,
    kind: MediaKind.movie,
    serverId: ServerId('jf-machine'),
    thumbPath: thumbPath,
  );
}

class _ScopedJellyfinClient implements MediaServerClient, ScopedMediaServerClient {
  _ScopedJellyfinClient({required this.serverId, required this.scopedServerId});

  @override
  final ServerId serverId;

  @override
  final String scopedServerId;

  @override
  MediaBackend get backend => MediaBackend.jellyfin;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
