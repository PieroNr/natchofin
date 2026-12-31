import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:openwatchparty/openwatchparty.dart' as owp;
import 'package:plezy/database/app_database.dart';
import 'package:plezy/media/ids.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_item.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/media/media_part.dart';
import 'package:plezy/media/media_server_client.dart';
import 'package:plezy/media/media_version.dart';
import 'package:plezy/services/jellyfin_api_cache.dart';
import 'package:plezy/utils/external_ids.dart';
import 'package:plezy/watch_together/models/watch_copy.dart';
import 'package:plezy/watch_together/services/media_descriptor.dart';

import '../test_helpers/backend_client_fixtures.dart';
import '../test_helpers/http_fixtures.dart';
import '../test_helpers/media_items.dart';

/// A Jellyfin or Emby server answering `/Users/user-1/Items/{id}` from [items].
MediaServerClient _mediaBrowserServer(MediaBackend backend, Map<String, Map<String, Object?>> items) {
  Future<http.Response> handle(http.Request request) async {
    final segments = request.url.pathSegments;
    if (segments.length == 4 && segments[0] == 'Users' && segments[2] == 'Items') {
      final item = items[segments[3]];
      if (item != null) return jsonResponse(item);
      return http.Response('not found', 404);
    }
    return http.Response('unexpected ${request.url.path}', 500);
  }

  final client = backend == MediaBackend.emby
      ? testEmbyClient(
          connection: testEmbyConnection(machineId: 'emby-1'),
          handler: handle,
        )
      : testJellyfinClient(
          connection: testJellyfinConnection(machineId: 'jellyfin-1'),
          handler: handle,
        );
  addTearDown(client.close);
  return client;
}

/// Jellyfin ticks for [ms].
int _ticks(int ms) => ms * 10000;

Future<MediaItem> _fetch(MediaServerClient client, String id) async => (await client.fetchItem(id))!;

Future<owp.Media> _describe(WatchCopy copy, MediaServerClient client, {int? playerDurationMs}) async {
  final result = await describeCopy(copy, client: client, playerDurationMs: playerDurationMs);
  expect(result.failure, isNull);
  final media = result.media!;
  expect(owp.checkMedia(media), isNull, reason: 'the SDK must accept what describeCopy returns');
  return media;
}

/// Narrow client for the lookups that fail or the fixtures no server sends.
class _FakeClient implements MediaServerClient {
  // ignore: unused_element_parameter
  _FakeClient({this.items = const {}, this.ids = const {}, this.itemError, this.idsError});

  final Map<String, MediaItem> items;
  final Map<String, ExternalIds> ids;
  final Object? itemError;
  final Object? idsError;
  final List<String> idLookups = [];

  @override
  ServerId get serverId => ServerId('fake-1');

  @override
  MediaBackend get backend => MediaBackend.jellyfin;

  @override
  Future<MediaItem?> fetchItem(String id) async {
    if (itemError != null) throw itemError!;
    return items[id];
  }

  @override
  Future<ExternalIds> fetchExternalIds(String itemId) async {
    idLookups.add(itemId);
    if (idsError != null) throw idsError!;
    return ids[itemId] ?? const ExternalIds();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

MediaVersion _version(String id, {int? durationMs, int? sizeBytes, String? file, List<MediaPart>? parts}) =>
    MediaVersion(
      id: id,
      parts: parts ?? [MediaPart(id: '$id-part', durationMs: durationMs, sizeBytes: sizeBytes, file: file)],
    );

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    JellyfinApiCache.initialize(db);
  });

  tearDown(() async {
    await db.close();
  });

  for (final backend in [MediaBackend.jellyfin, MediaBackend.emby]) {
    group(backend.name, () {
      test('a movie carries its ProviderIds', () async {
        final client = _mediaBrowserServer(backend, {
          'movie-1': {
            'Id': 'movie-1',
            'Type': 'Movie',
            'Name': 'The Matrix',
            'ProductionYear': 1999,
            'RunTimeTicks': _ticks(8160000),
            'ProviderIds': {'Imdb': 'tt0133093', 'Tmdb': '603'},
            'MediaSources': [
              {
                'Id': 'src-1',
                'Path': '/media/movies/The Matrix.mkv',
                'Size': 4200000000,
                'Container': 'mkv',
                'RunTimeTicks': _ticks(8160000),
              },
            ],
          },
        });
        final item = await _fetch(client, 'movie-1');

        final media = await _describe(WatchCopy.of(item, item.mediaVersions!.single), client);

        expect(media.kind, owp.MediaKind.movie);
        expect(media.title, 'The Matrix');
        expect(media.year, 1999);
        expect(media.ids, {'imdb': 'tt0133093', 'tmdb': '603'});
        expect(media.durationMs, 8160000);
        expect(media.file?.name, 'The Matrix.mkv');
        expect(media.ext, {
          plezyExtName: {'server': item.serverId, 'item': 'movie-1', 'version': 'src-1'},
        });
      });

      test('a multi-version item is described with the version source RunTimeTicks', () async {
        final client = _mediaBrowserServer(backend, {
          'movie-1': {
            'Id': 'movie-1',
            'Type': 'Movie',
            'Name': 'Blade Runner',
            'ProductionYear': 1982,
            'RunTimeTicks': _ticks(7020000),
            'MediaSources': [
              {'Id': 'theatrical', 'Name': 'Theatrical', 'Size': 100, 'RunTimeTicks': _ticks(7020000)},
              {'Id': 'final', 'Name': 'Final Cut', 'Size': 200, 'RunTimeTicks': _ticks(7380000)},
            ],
          },
        });
        final item = await _fetch(client, 'movie-1');
        final finalCut = item.mediaVersions!.firstWhere((version) => version.id == 'final');

        final media = await _describe(WatchCopy.of(item, finalCut), client);

        expect(media.durationMs, 7380000);
        expect(media.file?.sizeBytes, 200);
      });

      test('a single source without its own length falls back to the item length', () async {
        final client = _mediaBrowserServer(backend, {
          'movie-1': {
            'Id': 'movie-1',
            'Type': 'Movie',
            'Name': 'Alien',
            'RunTimeTicks': _ticks(7020000),
            'MediaSources': [
              {'Id': 'src-1', 'Size': 100},
            ],
          },
        });
        final item = await _fetch(client, 'movie-1');

        final media = await _describe(WatchCopy.of(item, item.mediaVersions!.single), client);

        expect(media.durationMs, 7020000);
      });

      test('an episode carries its series ProviderIds and numbers', () async {
        final client = _mediaBrowserServer(backend, {
          'ep-1': {
            'Id': 'ep-1',
            'Type': 'Episode',
            'Name': 'Half Loop',
            'SeriesId': 'series-1',
            'SeriesName': 'Severance',
            'ParentIndexNumber': 1,
            'IndexNumber': 2,
            'RunTimeTicks': _ticks(3300000),
            'ProviderIds': {'Tvdb': '8247063'},
            'MediaSources': [
              {'Id': 'src-1', 'Size': 300, 'RunTimeTicks': _ticks(3300000)},
            ],
          },
          'series-1': {
            'Id': 'series-1',
            'Type': 'Series',
            'Name': 'Severance',
            'ProductionYear': 2022,
            'ProviderIds': {'Imdb': 'tt11280740', 'Tvdb': '371980'},
          },
        });
        final item = await _fetch(client, 'ep-1');

        final media = await _describe(WatchCopy.of(item, item.mediaVersions!.single), client);

        expect(media.kind, owp.MediaKind.episode);
        expect(media.ids, {'tvdb': '8247063'});
        expect(media.series?.title, 'Severance');
        expect(media.series?.year, 2022);
        expect(media.series?.ids, {'imdb': 'tt11280740', 'tvdb': '371980'});
        expect((media.season, media.episode), (1, 2));
      });

      test('a Video item goes out as a video without IDs', () async {
        final client = _mediaBrowserServer(backend, {
          'video-1': {
            'Id': 'video-1',
            'Type': 'Video',
            'Name': 'Birthday 2019',
            'RunTimeTicks': _ticks(60000),
            'ProviderIds': {'Imdb': 'tt0133093'},
            'MediaSources': [
              {'Id': 'src-1', 'Path': '/home/Birthday 2019.mp4', 'Size': 5000, 'RunTimeTicks': _ticks(60000)},
            ],
          },
        });
        final item = await _fetch(client, 'video-1');

        final media = await _describe(WatchCopy.of(item, item.mediaVersions!.single), client);

        expect(media.kind, owp.MediaKind.video);
        expect(media.ids, isEmpty);
        expect(media.file?.name, 'Birthday 2019.mp4');
      });
    });
  }

  group('length', () {
    test('a version without its own length among several has none: the player length is used', () async {
      final item = testMediaItem(
        id: 'movie-1',
        title: 'Two Cuts',
        serverId: 'fake-1',
        durationMs: 7000000,
        mediaVersions: [_version('a'), _version('b')],
      );
      final copy = WatchCopy.of(item, item.mediaVersions!.last);
      final client = _FakeClient();

      final none = await describeCopy(copy, client: client);
      expect(none.media, isNull);
      expect(none.failure, DescribeFailure.noDuration);
      expect(client.idLookups, isEmpty, reason: 'no lookups for a file that cannot be described');

      expect((await describeCopy(copy, client: client, playerDurationMs: 0)).failure, DescribeFailure.noDuration);
      expect((await _describe(copy, client, playerDurationMs: 7300000)).durationMs, 7300000);
    });

    test('the server length wins over the player length', () async {
      final item = testMediaItem(id: 'movie-1', title: 'Alien', serverId: 'fake-1', durationMs: 7020000);
      final media = await _describe(WatchCopy.of(item, null), _FakeClient(), playerDurationMs: 6000000);
      expect(media.durationMs, 7020000);
      expect(media.file, isNull);
      expect(media.ext, {
        plezyExtName: {'server': 'fake-1', 'item': 'movie-1'},
      }, reason: 'an item without versions names no version');
    });

    test('a version of several parts lasts their sum and weighs their sizes', () async {
      final item = testMediaItem(
        id: 'movie-1',
        title: 'Stacked',
        serverId: 'fake-1',
        mediaVersions: [
          _version(
            'v',
            parts: const [
              MediaPart(id: 'p1', durationMs: 3000000, sizeBytes: 10, file: '/m/cd1.avi'),
              MediaPart(id: 'p2', durationMs: 2000000, sizeBytes: 15, file: '/m/cd2.avi'),
            ],
          ),
        ],
      );
      final media = await _describe(WatchCopy.of(item, item.mediaVersions!.single), _FakeClient());
      expect(media.durationMs, 5000000);
      expect(media.file?.sizeBytes, 25);
      expect(media.file?.name, isNull, reason: 'no one file name stands for several parts');
    });
  });

  group('lookups that fail', () {
    test('a movie whose IDs cannot be read is still shared, without IDs', () async {
      final item = testMediaItem(id: 'movie-1', title: 'Alien', year: 1979, serverId: 'fake-1', durationMs: 7020000);
      final media = await _describe(WatchCopy.of(item, null), _FakeClient(idsError: StateError('server down')));
      expect(media.kind, owp.MediaKind.movie);
      expect(media.ids, isEmpty);
    });

    test('an unreadable show leaves the series its title from the episode', () async {
      final episode = testMediaItem(
        id: 'ep-1',
        kind: MediaKind.episode,
        title: 'Half Loop',
        grandparentId: 'show-1',
        grandparentTitle: ' Severance ',
        parentIndex: 1,
        index: 2,
        serverId: 'fake-1',
        durationMs: 3300000,
      );
      final client = _FakeClient(itemError: StateError('server down'), idsError: StateError('server down'));

      final media = await _describe(WatchCopy.of(episode, null), client);

      expect(media.series?.title, 'Severance');
      expect(media.series?.year, isNull);
      expect(media.series?.ids, isEmpty);
      expect((media.season, media.episode), (1, 2));
    });

    test('an episode without a show at all is still an episode of an unknown series', () async {
      final episode = testMediaItem(
        id: 'ep-1',
        kind: MediaKind.episode,
        index: 3,
        parentIndex: -1,
        serverId: 'fake-1',
        durationMs: 3300000,
      );
      final client = _FakeClient();

      final media = await _describe(WatchCopy.of(episode, null), client);

      expect(media.kind, owp.MediaKind.episode);
      expect(media.series?.title, isNotEmpty);
      expect(media.series?.ids, isEmpty);
      expect(media.title, isNotEmpty, reason: 'an untitled episode is named by its number');
      expect(media.season, isNull, reason: 'a negative season number is no number');
      expect(media.episode, 3);
      expect(client.idLookups, ['ep-1'], reason: 'no show to look up');
    });
  });

  group('the relay checks', () {
    test('a file name the relay refuses is dropped, the size kept', () async {
      final item = testMediaItem(
        id: 'movie-1',
        title: 'Alien',
        serverId: 'fake-1',
        mediaVersions: [_version('v', durationMs: 7020000, sizeBytes: 100, file: '/m/Alien\u0007.mkv')],
      );
      final media = await _describe(WatchCopy.of(item, item.mediaVersions!.single), _FakeClient());
      expect(media.file?.name, isNull);
      expect(media.file?.sizeBytes, 100);
    });

    test('a refused file name without a size leaves no file hints', () async {
      final item = testMediaItem(
        id: 'movie-1',
        title: 'Alien',
        serverId: 'fake-1',
        mediaVersions: [_version('v', durationMs: 7020000, file: '/m/Alien\u0007.mkv')],
      );
      final media = await _describe(WatchCopy.of(item, item.mediaVersions!.single), _FakeClient());
      expect(media.file, isNull);
    });

    test('titles with direction marks or line breaks are still shared', () async {
      final episode = testMediaItem(
        id: 'ep-1',
        kind: MediaKind.episode,
        title: '\u200Fפרק\tראשון',
        grandparentTitle: 'Line\nBreak\u202E',
        parentIndex: 1,
        index: 1,
        serverId: 'fake-1',
        durationMs: 3300000,
      );

      final media = await _describe(WatchCopy.of(episode, null), _FakeClient());

      expect(media.title, 'פרק ראשון');
      expect(media.series?.title, 'Line Break');
    });

    test('descriptorText turns blanks into single spaces and drops what the relay refuses', () {
      expect(descriptorText('  Alien\r\n\t Director\'s  Cut '), "Alien Director's Cut");
      expect(descriptorText('\u202Bעברית\u202C \u2066x\u2069\u061C\u0007'), 'עברית x');
      expect(descriptorText('broken \uD800 surrogate'), 'broken surrogate');
      expect(descriptorText('😀 emoji'), '😀 emoji');
      for (final empty in [null, '', ' \n\t', '\u200E\u200F\u0000']) {
        expect(descriptorText(empty), isNull, reason: '$empty');
      }
    });

    test('a descriptor over the relay limits is refused', () async {
      final item = testMediaItem(id: 'movie-1', title: 'A' * 5000, serverId: 'fake-1', durationMs: 7020000);
      final result = await describeCopy(WatchCopy.of(item, null), client: _FakeClient());
      expect(result.media, isNull);
      expect(result.failure, DescribeFailure.invalid);
    });
  });

  group('plezyExt', () {
    owp.Media media(Map<String, Object?>? ext) =>
        owp.Media(kind: owp.MediaKind.movie, title: 'Alien', durationMs: 1, ext: ext);

    test('reads what describeCopy writes, through the wire', () async {
      final item = testMediaItem(
        id: 'movie-1',
        title: 'Alien',
        serverId: 'fake-1',
        mediaVersions: [_version('v1', durationMs: 7020000)],
      );
      final described = await _describe(WatchCopy.of(item, item.mediaVersions!.single), _FakeClient());
      final received = owp.parseMedia(described.toJson());
      expect(plezyExt(received), (server: 'fake-1', item: 'movie-1', version: 'v1'));
    });

    test('ignores hostile or foreign shapes', () {
      for (final ext in <Map<String, Object?>?>[
        null,
        {},
        {
          'com.example': {'server': 's', 'item': 'i'},
        },
        {plezyExtName: 'server:item'},
        {
          plezyExtName: ['s', 'i'],
        },
        {
          plezyExtName: {'server': 's'},
        },
        {
          plezyExtName: {'item': 'i'},
        },
        {
          plezyExtName: {'server': '', 'item': 'i'},
        },
        {
          plezyExtName: {'server': 's', 'item': ''},
        },
        {
          plezyExtName: {'server': 1, 'item': 'i'},
        },
        {
          plezyExtName: {
            'server': 's',
            'item': {'id': 'i'},
          },
        },
      ]) {
        expect(plezyExt(media(ext)), isNull, reason: '$ext');
      }
    });

    test('a version that is not a non-empty string is no version', () {
      for (final version in <Object?>[
        '',
        7,
        null,
        ['v'],
        {'id': 'v'},
      ]) {
        expect(
          plezyExt(
            media({
              plezyExtName: {'server': 's', 'item': 'i', 'version': version},
            }),
          ),
          (server: 's', item: 'i', version: null),
          reason: '$version',
        );
      }
    });
  });

  test('fileBaseName takes the last segment of either separator', () {
    expect(fileBaseName('/a/b/c.mkv'), 'c.mkv');
    expect(fileBaseName(r'C:\a\b\c.mkv'), 'c.mkv');
    expect(fileBaseName(r'\\nas\share/mixed\c.mkv'), 'c.mkv');
    for (final path in [null, '', '/', '/a/', '/a/..', '/a/.', '   ']) {
      expect(fileBaseName(path), isNull, reason: path);
    }
  });
}
