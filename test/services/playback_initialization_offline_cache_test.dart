import 'dart:convert';
import 'package:natchofin/media/ids.dart';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:natchofin/database/app_database.dart';
import 'package:natchofin/database/download_operations.dart';
import 'package:natchofin/media/chapter_marker_classifier.dart';
import 'package:natchofin/media/media_backend.dart';

import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/media/media_server_client.dart';
import 'package:natchofin/models/download_models.dart';
import 'package:natchofin/services/cached_playback_metadata_service.dart';
import 'package:natchofin/services/download_storage_service.dart';
import 'package:natchofin/services/jellyfin_api_cache.dart';
import 'package:natchofin/services/jellyfin_media_info_mapper.dart';
import 'package:natchofin/services/playback_initialization_service.dart';
import 'package:natchofin/services/saf_storage_service.dart';
import 'package:natchofin/services/settings_service.dart';

import '../test_helpers/io_fakes.dart';
import '../test_helpers/prefs.dart';
import '../test_helpers/media_items.dart';
import '../test_helpers/saf_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late Directory tmpRoot;
  late PathProviderPlatform previousPathProvider;

  setUp(() async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    DownloadStorageService.resetForTesting();
    // Downloaded rows below store SAF content:// URIs. Playback resolution
    // confirms such a copy is still reachable before preferring it over
    // streaming (issue #2101), so report them as present.
    SafStorageService.setOpsForTesting(FakeSafStorage());
    tmpRoot = await Directory.systemTemp.createTemp('playback_init_test_');
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = FakePathProvider(tmpRoot);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    JellyfinApiCache.initialize(db);
  });

  tearDown(() async {
    await db.close();
    DownloadStorageService.resetForTesting();
    SafStorageService.setOpsForTesting(null);
    SettingsService.resetForTesting();
    PathProviderPlatform.instance = previousPathProvider;
    if (await tmpRoot.exists()) {
      await tmpRoot.delete(recursive: true);
    }
  });

  test('downloaded track resolves to its local file through the offline path', () async {
    // Same globalKey shape queueDownload writes (`serverId:ratingKey`) —
    // the music resolver reaches this via preferOffline=true (original
    // audio preset), so a downloaded track must play from disk.
    await _insertDownloaded(
      db,
      serverId: ServerId('srv-1'),
      ratingKey: 'track-1',
      type: 'track',
      videoFilePath: 'content://offline/track-1',
    );
    final client = _FailingPlaybackClient(serverId: ServerId('srv-1'));

    final result = await PlaybackInitializationService(client: client, database: db).getPlaybackData(
      PlaybackInitializationOptions(
        metadata: testMediaItem(
          id: 'track-1',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.track,
          serverId: ServerId('srv-1'),
        ),
        selectedMediaIndex: 0,
      ),
      preferOffline: true,
    );

    expect(client.playbackInitializationCalls, 0);
    expect(result.isOffline, isTrue);
    expect(result.videoUrl, 'content://offline/track-1');
    expect(result.playMethod, 'DirectPlay');
  });

  test('no-client playback plays the local copy even on an explicit version mismatch', () async {
    await _insertDownloaded(
      db,
      serverId: ServerId('srv-1'),
      ratingKey: 'movie-1',
      videoFilePath: 'content://offline/movie-1-v2',
      mediaIndex: 1,
      mediaSourceId: 'source-b',
    );

    final result = await PlaybackInitializationService(database: db).getPlaybackData(
      PlaybackInitializationOptions(
        metadata: testMediaItem(
          id: 'movie-1',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.movie,
          serverId: ServerId('srv-1'),
        ),
        selectedMediaIndex: 0,
        selectedMediaSourceId: 'source-a',
      ),
    );

    expect(result.isOffline, isTrue);
    expect(result.videoUrl, 'content://offline/movie-1-v2');
    expect(result.selectedMediaIndex, 1);
  });

  test('online explicit version mismatch keeps streaming from the server', () async {
    // Online pinning guard: Play Version + Original on a NON-downloaded
    // version runs the offline check first (preferOffline), but the strict
    // mismatch must send it to the server, not the downloaded file.
    await _insertDownloaded(
      db,
      serverId: ServerId('srv-1'),
      ratingKey: 'movie-1',
      videoFilePath: 'content://offline/movie-1-v2',
      mediaIndex: 1,
      mediaSourceId: 'source-b',
    );
    final client = _StreamingPlaybackClient(serverId: ServerId('srv-1'));

    final result = await PlaybackInitializationService(client: client, database: db).getPlaybackData(
      PlaybackInitializationOptions(
        metadata: testMediaItem(
          id: 'movie-1',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.movie,
          serverId: ServerId('srv-1'),
        ),
        selectedMediaIndex: 0,
        selectedMediaSourceId: 'source-a',
      ),
      preferOffline: true,
    );

    expect(client.playbackInitializationCalls, 1);
    expect(result.isOffline, isFalse);
    expect(result.videoUrl, 'https://server/stream/0');
  });

  test('offline path falls back to media index when caller has no source id', () async {
    await _insertDownloaded(
      db,
      serverId: ServerId('srv-1'),
      ratingKey: 'movie-1',
      videoFilePath: 'content://offline/movie-1-v1',
      mediaIndex: 0,
      mediaSourceId: 'source-a',
    );

    final service = PlaybackInitializationService(database: db);

    expect(await service.getOfflineVideoPath(ServerId('srv-1'), 'movie-1', mediaIndex: 1), null);
    expect(
      await service.getOfflineVideoPath(ServerId('srv-1'), 'movie-1', mediaIndex: 0),
      'content://offline/movie-1-v1',
    );
  });

  test('pure-offline Jellyfin cache works without a connection row', () async {
    await _insertDownloaded(
      db,
      serverId: ServerId('jf-machine'),
      clientScopeId: 'jf-machine/user-a',
      ratingKey: 'item-1',
      videoFilePath: 'content://offline/jf-item-1',
    );
    await db
        .into(db.apiCache)
        .insert(
          ApiCacheCompanion.insert(
            cacheKey: 'jf-machine/user-a:/Users/user-a/Items/item-1',
            data: jsonEncode(_jellyfinItemRaw()),
            pinned: const Value(true),
          ),
        );

    final result = await PlaybackInitializationService(database: db).getPlaybackData(
      PlaybackInitializationOptions(
        metadata: testMediaItem(
          id: 'item-1',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.movie,
          serverId: ServerId('jf-machine'),
        ),
        selectedMediaIndex: 0,
      ),
      preferOffline: true,
    );

    expect(result.videoUrl, 'content://offline/jf-item-1');
    expect(result.mediaInfo?.audioTracks.single.languageCode, 'eng');
    expect(result.mediaInfo?.chapters.single.title, 'Chapter 1');
  });

  test('SAF offline playback discovers app-managed sidecar subtitles', () async {
    await _insertDownloaded(
      db,
      serverId: ServerId('srv-1'),
      ratingKey: 'movie-1',
      videoFilePath: 'content://offline/movie-1',
    );
    final subtitlePath = await DownloadStorageService.instance.getSubtitlePath(ServerId('srv-1'), 'movie-1', 2, 'srt');
    final subtitleFile = File(subtitlePath);
    await subtitleFile.parent.create(recursive: true);
    await subtitleFile.writeAsString('1\n00:00:00,000 --> 00:00:01,000\nHello');

    final result = await PlaybackInitializationService(database: db).getPlaybackData(
      PlaybackInitializationOptions(
        metadata: testMediaItem(
          id: 'movie-1',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.movie,
          serverId: ServerId('srv-1'),
        ),
        selectedMediaIndex: 0,
      ),
      preferOffline: true,
    );

    expect(result.videoUrl, 'content://offline/movie-1');
    expect(result.externalSubtitles, hasLength(1));
    expect(result.externalSubtitles.single.uri, Uri.file(subtitlePath).toString());
    expect(
      result.subtitleSidecars.single.preload,
      isTrue,
      reason: 'local sidecars load with the media so they stay selectable as secondary subtitles (#1860)',
    );
  });

  test('Jellyfin extras parser tolerates non-string chapter names', () async {
    final classifier = await ChapterMarkerClassifier.bundled;
    final extras = jellyfinPlaybackExtrasFromRaw(
      {
        'Chapters': [
          {'Name': 123, 'StartPositionTicks': 10000000},
        ],
      },
      'item-1',
      classifier: classifier,
    );

    expect(extras.chapters.single.title, '123');
  });

  test('cache-only Jellyfin playback extras uses chapter fallback patterns', () async {
    await JellyfinApiCache.instance.put(ServerId('srv-1/user-1'), '/Users/user-1/Items/item-1', {
      'Id': 'item-1',
      'Type': 'Episode',
      'Name': 'Episode',
      'RunTimeTicks': 1200000000,
      'Chapters': [
        {'Name': 'OP', 'StartPositionTicks': 100000000},
        {'Name': 'Episode', 'StartPositionTicks': 450000000},
        {'Name': 'ED', 'StartPositionTicks': 900000000},
      ],
    });

    final extras = await CachedPlaybackMetadataService.fetchPlaybackExtras(
      backend: MediaBackend.jellyfin,
      cacheServerId: 'srv-1/user-1',
      itemId: 'item-1',
    );

    expect(extras?.markers.map((m) => m.type), ['intro', 'credits']);
    expect(extras?.markers.last.endTimeOffset, 120000);
  });

  test('cache-only Jellyfin playback extras uses cached native media segments', () async {
    await JellyfinApiCache.instance.put(ServerId('srv-1/user-1'), '/Users/user-1/Items/item-1', {
      'Id': 'item-1',
      'Type': 'Episode',
      'Name': 'Episode',
      'Chapters': [],
    });
    await JellyfinApiCache.instance.put(ServerId('srv-1/user-1'), '/MediaSegments/item-1', {
      'Items': [
        {'Type': 'Intro', 'StartTicks': 50000000, 'EndTicks': 450000000},
        {'Type': 'Outro', 'StartTicks': 900000000, 'EndTicks': 1000000000},
      ],
    });

    final extras = await CachedPlaybackMetadataService.fetchPlaybackExtras(
      backend: MediaBackend.jellyfin,
      cacheServerId: 'srv-1/user-1',
      itemId: 'item-1',
    );

    expect(extras?.markers.map((m) => m.type), ['intro', 'credits']);
    expect(extras?.markers.first.startTimeOffset, 5000);
    expect(extras?.markers.last.endTimeOffset, 100000);
  });
}

class _StreamingPlaybackClient implements MediaServerClient {
  _StreamingPlaybackClient({required this.serverId});

  @override
  final ServerId serverId;

  int playbackInitializationCalls = 0;

  @override
  Future<PlaybackInitializationResult> getPlaybackInitialization(PlaybackInitializationOptions options) async {
    playbackInitializationCalls++;
    return PlaybackInitializationResult(
      availableVersions: const [],
      videoUrl: 'https://server/stream/${options.selectedMediaIndex}',
      selectedMediaIndex: options.selectedMediaIndex,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FailingPlaybackClient implements MediaServerClient {
  _FailingPlaybackClient({required this.serverId});

  @override
  final ServerId serverId;

  int playbackInitializationCalls = 0;

  @override
  Future<PlaybackInitializationResult> getPlaybackInitialization(PlaybackInitializationOptions options) async {
    playbackInitializationCalls++;
    throw StateError('live playback initialization should not be called for downloaded playback');
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _insertDownloaded(
  AppDatabase db, {
  required ServerId serverId,
  String? clientScopeId,
  required String ratingKey,
  required String videoFilePath,
  List<String>? additionalPartPaths,
  String type = 'movie',
  int mediaIndex = 0,
  String? mediaSourceId,
}) async {
  await db
      .into(db.downloadedMedia)
      .insert(
        DownloadedMediaCompanion.insert(
          serverId: serverId,
          clientScopeId: Value(clientScopeId),
          ratingKey: ratingKey,
          globalKey: '$serverId:$ratingKey',
          type: type,
          status: DownloadStatus.completed.index,
          videoFilePath: Value(videoFilePath),
          additionalPartPaths: Value(encodeAdditionalPartPaths(additionalPartPaths)),
          mediaIndex: Value(mediaIndex),
          mediaSourceId: Value(mediaSourceId),
        ),
      );
}

Map<String, dynamic> _jellyfinItemRaw() {
  return {
    'Id': 'item-1',
    'Type': 'Movie',
    'Name': 'Jellyfin Movie',
    'Chapters': [
      {'Name': 'Chapter 1', 'StartPositionTicks': 0},
    ],
    'MediaSources': [
      {
        'Id': 'src-1',
        'MediaStreams': [
          {'Type': 'Audio', 'Index': 1, 'Language': 'eng', 'DisplayLanguage': 'English', 'IsDefault': true},
        ],
      },
    ],
  };
}
