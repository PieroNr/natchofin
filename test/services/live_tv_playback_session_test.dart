import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plezy/connection/connection.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/exceptions/media_server_exceptions.dart';
import 'package:plezy/media/live_tv_support.dart';
import 'package:plezy/media/media_source_info.dart';
import 'package:plezy/services/jellyfin_client.dart';
import 'package:plezy/services/playback_initialization_types.dart';
import 'package:plezy/models/transcode_quality_preset.dart';
import 'package:plezy/utils/media_server_timeouts.dart';
import '../test_helpers/backend_client_fixtures.dart';
import '../test_helpers/http_fixtures.dart';

/// Pins the [LiveTvPlaybackSession] lifecycle on both backends — the
/// per-backend protocol that used to be hand-rolled (3×) inside the player's
/// live methods: tune → lazy stream URL, time-shift offsets reusing the
/// transcode session, the Tunarr duration-grow guard on heartbeats, and
/// recover-with-degradation.
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  for (final (connection, liveContainers) in [
    (testJellyfinConnection(), ['mp4', 'ts']),
    (testEmbyConnection(), ['ts']),
  ]) {
    test('${connection.dialect.productName} allows cold live tune and recovery beyond ten seconds', () {
      fakeAsync((async) {
        var negotiations = 0;
        final client = JellyfinClient.forTesting(
          connection: connection,
          httpClient: MockClient((request) async {
            if (!request.url.path.endsWith('/PlaybackInfo')) return http.Response('', 204);
            negotiations++;
            await Future<void>.delayed(const Duration(seconds: 11));
            return jsonResponse({
              'PlaySessionId': 'play-$negotiations',
              'MediaSources': [
                {
                  'Id': 'source-1',
                  'Container': 'ts',
                  'LiveStreamId': 'live-$negotiations',
                  'SupportsDirectPlay': negotiations == 1,
                  'TranscodingUrl': '/Videos/channel-1/live.m3u8',
                },
              ],
            });
          }),
        );
        try {
          String? url;
          Object? failure;
          unawaited(
            client.liveTv
                .startPlayback('channel-1')
                .then((session) async {
                  url = await session!.streamUrlAt();
                  final recovered = await session.recover(directStream: false, directStreamAudio: true);
                  url = await recovered!.streamUrlAt();
                  await recovered.reportTimeline(state: 'stopped', positionMs: 0, durationMs: 0);
                })
                .catchError((Object error) {
                  failure = error;
                }),
          );
          async.elapse(const Duration(seconds: 11));
          expect(failure, isNull);
          expect(Uri.parse(url!).path, '/Videos/channel-1/stream.ts');
          async.elapse(const Duration(seconds: 11));
          expect(failure, isNull);
          expect(Uri.parse(url!).path, '/Videos/channel-1/live.m3u8');
          expect(negotiations, 2, reason: 'one tune and one recovery, without replay');
        } finally {
          client.close();
          async.flushMicrotasks();
        }
      });
    });

    test(
      '${connection.dialect.productName} stops waiting for a stuck live tune at thirty seconds without hanging up',
      () {
        fakeAsync((async) {
          final transport = _HangingLiveTuneClient();
          final client = JellyfinClient.forTesting(connection: connection, httpClient: transport);
          try {
            Object? failure;
            unawaited(
              client.liveTv
                  .startPlayback('channel-1')
                  .then<void>(
                    (_) => fail('A stuck tuner must not start playback'),
                    onError: (Object error) {
                      failure = error;
                    },
                  ),
            );
            async.elapse(const Duration(seconds: 29));
            expect(failure, isNull);
            async.elapse(const Duration(seconds: 1));
            expect(
              failure,
              isA<MediaServerHttpException>().having((e) => e.type, 'type', MediaServerHttpErrorType.connectionTimeout),
            );
            // The server opens the tuner whether or not we are still connected
            // (#2394); hanging up would drop the only answer that names it.
            expect(transport.aborted, isFalse);
            async.elapse(MediaServerTimeouts.tuneTransport);
            expect(transport.aborted, isTrue, reason: 'a dead connection is still bounded');
            expect(transport.requests, 1, reason: 'a tune is never replayed');
          } finally {
            client.close();
            async.flushMicrotasks();
          }
        });
      },
    );

    for (final (name, answerAfter, expectedCloses) in [
      ('closes the stream of a tune that answers after its caller gave up', const Duration(seconds: 45), ['live-1']),
      ('keeps the stream of a tune that answers in time', const Duration(seconds: 29), <String>[]),
    ]) {
      test('${connection.dialect.productName} $name', () {
        fakeAsync((async) {
          final followUps = <Uri>[];
          final client = JellyfinClient.forTesting(
            connection: connection,
            httpClient: MockClient((request) async {
              if (!request.url.path.endsWith('/PlaybackInfo')) {
                followUps.add(request.url);
                return http.Response('', 204);
              }
              await Future<void>.delayed(answerAfter);
              return jsonResponse({
                'PlaySessionId': 'play-1',
                'MediaSources': [
                  {
                    'Id': 'source-1',
                    'Container': 'ts',
                    'LiveStreamId': 'live-1',
                    'TranscodingUrl': '/Videos/channel-1/live.m3u8?LiveStreamId=live-1',
                  },
                ],
              });
            }),
          );
          try {
            unawaited(client.liveTv.startPlayback('channel-1').then<void>((_) {}, onError: (Object _) {}));
            async.elapse(MediaServerTimeouts.tuneTransport);
            expect(
              followUps.map((uri) => uri.queryParameters['liveStreamId']),
              expectedCloses,
              reason: 'only a stream nobody received is closed, exactly once',
            );
            expect(followUps.every((uri) => uri.path.endsWith('/LiveStreams/Close')), isTrue);
          } finally {
            client.close();
            async.flushMicrotasks();
          }
        });
      });
    }

    for (final (name, isLiveTv, autoOpen) in [
      ('VOD', false, null),
      ('VOD opening a source', false, true),
      ('live metadata without opening a source', true, false),
    ]) {
      test('${connection.dialect.productName} waits out a slow $name answer, then hangs up at the default budget', () {
        fakeAsync((async) {
          final transport = _HangingLiveTuneClient();
          final client = JellyfinClient.forTesting(connection: connection, httpClient: transport);
          try {
            Object? failure;
            unawaited(
              client
                  .getPlaybackInfo('item-1', isLiveTv: isLiveTv, autoOpenLiveStream: autoOpen)
                  .then<void>(
                    (_) => fail('A stuck request must not succeed'),
                    onError: (Object error) {
                      failure = error;
                    },
                  ),
            );
            // Past the connect budget the server is thinking, not unreachable (#2581).
            async.elapse(MediaServerTimeouts.connect + const Duration(seconds: 1));
            expect(failure, isNull);
            expect(transport.aborted, isFalse);
            async.elapse(MediaServerTimeouts.response - const Duration(seconds: 1));
            expect(
              failure,
              isA<MediaServerHttpException>().having((e) => e.type, 'type', MediaServerHttpErrorType.connectionTimeout),
            );
            expect(transport.aborted, isTrue, reason: 'only a live tune keeps its transport past the deadline');
            expect(transport.requests, 1);
          } finally {
            client.close();
            async.flushMicrotasks();
          }
        });
      });
    }

    test('${connection.dialect.productName} scopes HLS containers to live tune and recovery, not VOD', () async {
      final negotiations = <Map<String, dynamic>>[];
      final client = JellyfinClient.forTesting(
        connection: connection,
        httpClient: MockClient((request) async {
          if (!request.url.path.endsWith('/PlaybackInfo')) return http.Response('', 204);
          negotiations.add(jsonDecode(request.body) as Map<String, dynamic>);
          return jsonResponse({
            'PlaySessionId': 'play-${negotiations.length}',
            'MediaSources': [
              {
                'Id': 'source-1',
                'Container': 'ts',
                'LiveStreamId': 'live-${negotiations.length}',
                'SupportsDirectPlay': negotiations.length == 1,
                'TranscodingUrl': '/Videos/channel-1/live.m3u8',
              },
            ],
          });
        }),
      );
      addTearDown(client.close);

      List<dynamic> containers(Map<String, dynamic> body) =>
          ((body['DeviceProfile'] as Map<String, dynamic>)['TranscodingProfiles'] as List)
              .where((profile) => profile['Type'] == 'Video' && profile['Protocol'] == 'hls')
              .map((profile) => profile['Container'])
              .toList();

      // Original must still allow direct play; selecting a live HLS container
      // must not force the source through the transcoder (#2253).
      final direct = (await client.liveTv.startPlayback('channel-1'))!;
      expect(Uri.parse((await direct.streamUrlAt())!).path, '/Videos/channel-1/stream.ts');
      expect(negotiations.single['EnableDirectPlay'], isTrue);
      expect(negotiations.single['MaxStreamingBitrate'], 100_000_000);
      expect(containers(negotiations.single), liveContainers);

      final recovered = (await direct.recover(directStream: false, directStreamAudio: true))!;
      expect(Uri.parse((await recovered.streamUrlAt())!).path, '/Videos/channel-1/live.m3u8');
      expect(containers(negotiations[1]), liveContainers);
      expect(negotiations[1]['EnableDirectPlay'], isFalse);
      expect(negotiations[1]['MaxStreamingBitrate'], 100_000_000);
      expect(negotiations[1]['AllowVideoStreamCopy'], isTrue);
      expect(negotiations[1]['AllowAudioStreamCopy'], isTrue);
      await recovered.reportTimeline(state: 'stopped', positionMs: 0, durationMs: 0);

      // A capped tune reaches HLS immediately rather than through recovery.
      final capped = (await client.liveTv.startPlayback('channel-1', quality: TranscodeQualityPreset.p720_2mbps))!;
      expect(containers(negotiations[2]), liveContainers);
      expect(negotiations[2]['MaxStreamingBitrate'], 2_000_000);
      expect(negotiations[2]['AllowVideoStreamCopy'], isTrue);
      expect(negotiations[2]['AllowAudioStreamCopy'], isTrue);
      await capped.reportTimeline(state: 'stopped', positionMs: 0, durationMs: 0);

      // Returning to VOD on the same client must retain fMP4, even when a
      // source asks the server to open a live stream during negotiation.
      await client.getPlaybackInfo('movie-1', autoOpenLiveStream: true);
      expect(containers(negotiations[3]), ['mp4', 'ts']);
      await pumpEventQueue();
    });
  }

  group('Jellyfin live playback session', () {
    JellyfinConnection conn() => JellyfinConnection(
      id: 'srv-1/user-1',
      baseUrl: 'https://jf.example.com',
      serverName: 'Home',
      serverMachineId: 'srv-1',
      userId: 'user-1',
      userName: 'edde',
      accessToken: 'tok-abc',
      deviceId: 'dev-xyz',
      createdAt: DateTime.fromMillisecondsSinceEpoch(0),
    );

    test('startPlayback negotiates one HLS URL; no time-shift; recover reuses it', () async {
      final client = JellyfinClient.forTesting(
        connection: conn(),
        httpClient: MockClient((request) async {
          if (request.url.path.contains('PlaybackInfo')) {
            return jsonResponse({
              'PlaySessionId': 'play-1',
              'MediaSources': [
                {
                  'Id': 'source-1',
                  'Container': 'ts',
                  'LiveStreamId': 'live-1',
                  'TranscodingUrl': '/Videos/channel-1/live.m3u8?PlaySessionId=play-1',
                },
              ],
            });
          }
          return jsonResponse(const {});
        }),
      );
      addTearDown(client.close);

      final session = await client.liveTv.startPlayback('channel-1');

      expect(session, isNotNull);
      expect(session!.program.id, isNull);
      expect(session.captureBuffer, isNull);
      expect(session.canTimeShift, isFalse);
      expect(session.backgroundPolicy, LiveTvBackgroundPolicy.stopAndExit);

      final url = await session.streamUrlAt();
      expect(url, isNotNull);
      expect(Uri.parse(url!).path, '/Videos/channel-1/live.m3u8');
      expect(Uri.parse(url).queryParameters['PlaySessionId'], 'play-1');

      // Time-shift unsupported — an offset request must not silently play live.
      expect(await session.streamUrlAt(offsetSeconds: 60), isNull);

      // Server-side subtitle selection is intentionally unsupported: the one
      // negotiated URL has no rebuild to deliver a selection through.
      expect(session.subtitleTracks, isEmpty);
      final foreignTrack = MediaSubtitleTrack(id: 1, selected: false, forced: false);
      expect(await session.streamUrlAt(subtitleTrack: foreignTrack), isNull);

      // Recovery re-opens the negotiated HLS URL.
      expect(await session.recover(directStream: false, directStreamAudio: false), same(session));
    });

    for (final (name, source, expectedCalls) in [
      (
        'a transcode stops its encoding before closing the stream',
        {
          'Id': 'source-1',
          'Container': 'ts',
          'LiveStreamId': 'live-1',
          'TranscodingUrl': '/Videos/channel-1/live.m3u8?PlaySessionId=play-1',
        },
        [
          'DELETE /Videos/ActiveEncodings deviceId=dev-xyz playSessionId=play-1',
          'POST /LiveStreams/Close liveStreamId=live-1',
        ],
      ),
      (
        'a direct play only closes the stream',
        {'Id': 'source-1', 'Container': 'ts', 'LiveStreamId': 'live-1', 'SupportsDirectPlay': true},
        ['POST /LiveStreams/Close liveStreamId=live-1'],
      ),
    ]) {
      // A stop report only closes a stream no other session plays (10.11+),
      // and a transcode left to its idle timer closes the stream itself: the
      // order is what keeps the release to exactly one (#2394).
      test('discarding $name, with no stop report', () async {
        final calls = <String>[];
        final client = JellyfinClient.forTesting(
          connection: conn(),
          httpClient: MockClient((request) async {
            if (request.url.path.endsWith('/PlaybackInfo')) {
              return jsonResponse({
                'PlaySessionId': 'play-1',
                'MediaSources': [source],
              });
            }
            final query = request.url.queryParameters;
            calls.add(
              [
                request.method,
                request.url.path,
                for (final key in const ['deviceId', 'playSessionId', 'liveStreamId'])
                  if (query[key] case final value?) '$key=$value',
              ].join(' '),
            );
            return http.Response('', 204);
          }),
        );
        addTearDown(client.close);

        final session = await client.liveTv.startPlayback('channel-1');
        await session!.discard();

        expect(calls, expectedCalls);
      });
    }

    test('startPlayback propagates status and cancellation failures', () async {
      final handlers = <(String, Future<http.Response> Function(http.Request))>[
        ('401', (_) async => http.Response('{}', 401, headers: {'content-type': 'application/json'})),
        ('500', (_) async => http.Response('{}', 500, headers: {'content-type': 'application/json'})),
        ('cancelled', (request) async => throw http.RequestAbortedException(request.url)),
      ];

      for (final (name, handler) in handlers) {
        final client = JellyfinClient.forTesting(connection: conn(), httpClient: MockClient(handler));
        addTearDown(client.close);
        await expectLater(
          client.liveTv.startPlayback('channel-1'),
          throwsA(isA<MediaServerHttpException>()),
          reason: name,
        );
      }
    });

    test('malformed successful playback data throws distinctly', () async {
      final missingSources = JellyfinClient.forTesting(
        connection: conn(),
        httpClient: MockClient((_) async => jsonResponse({'PlaySessionId': 'play-1'})),
      );
      addTearDown(missingSources.close);
      await expectLater(
        missingSources.liveTv.startPlayback('channel-1'),
        throwsA(
          isA<MediaServerHttpException>()
              .having((error) => error.statusCode, 'statusCode', 200)
              .having((error) => error.responseData, 'responseData', isNull),
        ),
      );

      final malformedSource = JellyfinClient.forTesting(
        connection: conn(),
        httpClient: MockClient(
          (_) async => jsonResponse({
            'MediaSources': ['invalid'],
          }),
        ),
      );
      addTearDown(malformedSource.close);
      await expectLater(
        malformedSource.liveTv.startPlayback('channel-1'),
        throwsA(
          isA<PlaybackException>().having((error) => error.reason, 'reason', PlaybackFailureReason.invalidPlaybackData),
        ),
      );
    });

    test('only a valid empty source list returns no live stream', () async {
      final client = JellyfinClient.forTesting(
        connection: conn(),
        httpClient: MockClient((_) async => jsonResponse({'MediaSources': []})),
      );
      addTearDown(client.close);

      expect(await client.liveTv.startPlayback('channel-1'), isNull);
    });

    test('Original quality direct-plays when the server grants it', () async {
      final negotiations = <http.Request>[];
      final reports = <http.Request>[];
      final client = JellyfinClient.forTesting(
        connection: conn(),
        httpClient: MockClient((request) async {
          if (request.url.path.contains('PlaybackInfo')) {
            negotiations.add(request);
            return jsonResponse({
              'PlaySessionId': 'play-1',
              'MediaSources': [
                {'Id': 'source-1', 'Container': 'ts', 'LiveStreamId': 'live-1', 'SupportsDirectPlay': true},
              ],
            });
          }
          if (request.url.path.contains('Sessions/Playing')) reports.add(request);
          return jsonResponse(const {});
        }),
      );
      addTearDown(client.close);

      final session = await client.liveTv.startPlayback('channel-1');

      final request = negotiations.single;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final deviceProfile = body['DeviceProfile'] as Map<String, dynamic>;
      expect(body['EnableDirectPlay'], isTrue);
      expect(body['EnableDirectStream'], isTrue);
      // Original uses Plezy's normal high negotiation ceiling. 100 Mbps is
      // above MediaBrowser's 40 Mbps unknown-live estimate and prevents an
      // omitted DeviceProfile value from falling back to 8 Mbps server-side.
      expect(request.url.queryParameters['MaxStreamingBitrate'], '100000000');
      expect(body['MaxStreamingBitrate'], 100_000_000);
      expect(deviceProfile['MaxStreamingBitrate'], 100_000_000);

      // The server-proxied direct URL jellyfin-web uses (not the raw tuner
      // Path, which needs reachability probing).
      final url = Uri.parse((await session!.streamUrlAt())!);
      expect(url.path, '/Videos/channel-1/stream.ts');
      expect(url.queryParameters['Static'], 'true');
      expect(url.queryParameters['MediaSourceId'], 'source-1');
      expect(url.queryParameters['LiveStreamId'], 'live-1');
      expect(url.queryParameters['ApiKey'], 'tok-abc');

      // Heartbeats must report DirectPlay so the server accounts the session
      // correctly and can reclaim the live stream on stop.
      await session.reportTimeline(state: 'playing', positionMs: 1000, durationMs: 0);
      final report = jsonDecode(reports.single.body) as Map<String, dynamic>;
      expect(report['PlayMethod'], 'DirectPlay');
      expect(report['LiveStreamId'], 'live-1');
    });

    test('a capped preset transcodes a source the server keeps above the ceiling', () async {
      final negotiations = <http.Request>[];
      final client = JellyfinClient.forTesting(
        connection: conn(),
        httpClient: MockClient((request) async {
          if (request.url.path.contains('PlaybackInfo')) {
            negotiations.add(request);
            return jsonResponse({
              'PlaySessionId': 'play-1',
              'MediaSources': [
                {
                  'Id': 'source-1',
                  'Container': 'ts',
                  'LiveStreamId': 'live-1',
                  'TranscodingUrl': '/Videos/channel-1/live.m3u8?PlaySessionId=play-1',
                },
              ],
            });
          }
          return jsonResponse(const {});
        }),
      );
      addTearDown(client.close);

      final session = await client.liveTv.startPlayback('channel-1', quality: TranscodeQualityPreset.p720_2mbps);

      // Direct play is asked for on every preset: the ceiling is what the
      // server compares the source against, and this source did not clear it,
      // so the negotiation still comes back as a transcode (#2306).
      final body = jsonDecode(negotiations.single.body) as Map<String, dynamic>;
      expect(body['EnableDirectPlay'], isTrue);
      expect(body['EnableDirectStream'], isTrue);
      expect(body['MaxStreamingBitrate'], 2_000_000);
      expect(Uri.parse((await session!.streamUrlAt())!).path, endsWith('.m3u8'));
    });

    test('a capped preset direct-plays a source the server clears', () async {
      final negotiations = <http.Request>[];
      final reports = <http.Request>[];
      final client = JellyfinClient.forTesting(
        connection: conn(),
        httpClient: MockClient((request) async {
          if (request.url.path.contains('PlaybackInfo')) {
            negotiations.add(request);
            return jsonResponse({
              'PlaySessionId': 'play-1',
              'MediaSources': [
                {'Id': 'source-1', 'Container': 'ts', 'LiveStreamId': 'live-1', 'SupportsDirectPlay': true},
              ],
            });
          }
          if (request.url.path.contains('Sessions/Playing')) reports.add(request);
          return jsonResponse(const {});
        }),
      );
      addTearDown(client.close);

      final session = await client.liveTv.startPlayback('channel-1', quality: TranscodeQualityPreset.p720_2mbps);

      final body = jsonDecode(negotiations.single.body) as Map<String, dynamic>;
      expect(body['MaxStreamingBitrate'], 2_000_000);
      expect(body['EnableDirectPlay'], isTrue);
      expect(Uri.parse((await session!.streamUrlAt())!).path, '/Videos/channel-1/stream.ts');

      await session.reportTimeline(state: 'playing', positionMs: 1000, durationMs: 0);
      final report = jsonDecode(reports.single.body) as Map<String, dynamic>;
      expect(report['PlayMethod'], 'DirectPlay');
    });

    // What Emby answers for an HDHomeRun channel, tvheadend's emulation
    // included (#2411): direct stream only, with a `DirectStreamUrl` and no
    // `TranscodingUrl` — the shape Emby 4.10 returns for that decision.
    Map<String, dynamic> embyDirectStreamSource(String liveStreamId) => {
      'Id': 'native_1',
      'Container': 'ts',
      'LiveStreamId': liveStreamId,
      'IsInfiniteStream': true,
      'SupportsDirectPlay': false,
      'SupportsDirectStream': true,
      'SupportsTranscoding': true,
      'DirectStreamUrl': '/videos/channel-1/original.ts?MediaSourceId=native_1&LiveStreamId=$liveStreamId',
    };

    test('Emby direct-streams a live source it will not direct-play', () async {
      final reports = <http.Request>[];
      final closes = <http.Request>[];
      final client = JellyfinClient.forTesting(
        connection: testEmbyConnection(),
        httpClient: MockClient((request) async {
          if (request.url.path.contains('PlaybackInfo')) {
            return jsonResponse({
              'PlaySessionId': 'play-1',
              'MediaSources': [embyDirectStreamSource('live-1')],
            });
          }
          if (request.url.path.contains('LiveStreams/Close')) closes.add(request);
          if (request.url.path.contains('Sessions/Playing')) reports.add(request);
          return jsonResponse(const {});
        }),
      );
      addTearDown(client.close);

      final session = await client.liveTv.startPlayback('channel-1');

      final url = Uri.parse((await session!.streamUrlAt())!);
      expect(url.path, '/Videos/channel-1/stream.ts');
      expect(url.queryParameters['Static'], 'true');
      expect(url.queryParameters['MediaSourceId'], 'native_1');
      expect(url.queryParameters['LiveStreamId'], 'live-1');

      await session.reportTimeline(state: 'playing', positionMs: 1000, durationMs: 0);
      final report = jsonDecode(reports.single.body) as Map<String, dynamic>;
      expect(report['PlayMethod'], 'DirectStream');
      expect(report['LiveStreamId'], 'live-1');
      await pumpEventQueue();
      expect(closes, isEmpty, reason: 'the stream being played must stay open');
    });

    test('an HLS TranscodingUrl outranks a direct-stream grant', () async {
      final client = JellyfinClient.forTesting(
        connection: conn(),
        httpClient: MockClient((request) async {
          if (request.url.path.contains('PlaybackInfo')) {
            // Jellyfin's answer to its own direct-stream (remux) decision:
            // the flag is set, but the stream to play is the HLS remux.
            return jsonResponse({
              'PlaySessionId': 'play-1',
              'MediaSources': [
                {
                  'Id': 'source-1',
                  'Container': 'ts',
                  'LiveStreamId': 'live-1',
                  'SupportsDirectPlay': false,
                  'SupportsDirectStream': true,
                  'TranscodingUrl': '/Videos/channel-1/live.m3u8?PlaySessionId=play-1',
                },
              ],
            });
          }
          return jsonResponse(const {});
        }),
      );
      addTearDown(client.close);

      final session = await client.liveTv.startPlayback('channel-1');
      expect(Uri.parse((await session!.streamUrlAt())!).path, '/Videos/channel-1/live.m3u8');
    });

    test('a negotiation that yields no HLS URL closes the live stream it opened', () async {
      final closes = <http.Request>[];
      final client = JellyfinClient.forTesting(
        connection: conn(),
        httpClient: MockClient((request) async {
          if (request.url.path.contains('PlaybackInfo')) {
            // What a ts-only tuner answers a client with no ts profile: a
            // plain /stream URL instead of an HLS playlist (#2198).
            return jsonResponse({
              'PlaySessionId': 'play-1',
              'MediaSources': [
                {'Id': 'source-1', 'LiveStreamId': 'live-1', 'TranscodingUrl': '/Videos/channel-1/stream'},
              ],
            });
          }
          if (request.url.path.contains('LiveStreams/Close')) {
            closes.add(request);
            return http.Response('', 204);
          }
          return jsonResponse(const {});
        }),
      );
      addTearDown(client.close);

      expect(await client.liveTv.startPlayback('channel-1'), isNull);

      // The close is fire-and-forget; drain it. Without it the tuner slot
      // leaks — no playback session exists to ever stop-report the stream.
      await pumpEventQueue();
      expect(closes.single.method, 'POST');
      expect(closes.single.url.queryParameters['liveStreamId'], 'live-1');
    });

    for (final (name, connection, directSource) in [
      (
        'a direct-play',
        conn(),
        <String, dynamic>{'Id': 'source-1', 'Container': 'ts', 'LiveStreamId': 'live-1', 'SupportsDirectPlay': true},
      ),
      ('an Emby direct-stream', testEmbyConnection(), embyDirectStreamSource('live-1')),
    ]) {
      test('recover degrades $name session to a forced transcode and releases its stream', () async {
        final negotiations = <http.Request>[];
        final closes = <http.Request>[];
        final client = JellyfinClient.forTesting(
          connection: connection,
          httpClient: MockClient((request) async {
            if (request.url.path.contains('PlaybackInfo')) {
              negotiations.add(request);
              if (negotiations.length == 1) {
                return jsonResponse({
                  'PlaySessionId': 'play-1',
                  'MediaSources': [directSource],
                });
              }
              return jsonResponse({
                'PlaySessionId': 'play-2',
                'MediaSources': [
                  {
                    'Id': 'source-1',
                    'Container': 'ts',
                    'LiveStreamId': 'live-2',
                    'TranscodingUrl': '/Videos/channel-1/live.m3u8?PlaySessionId=play-2',
                  },
                ],
              });
            }
            if (request.url.path.contains('LiveStreams/Close')) {
              closes.add(request);
              return http.Response('', 204);
            }
            return jsonResponse(const {});
          }),
        );
        addTearDown(client.close);

        final session = await client.liveTv.startPlayback('channel-1');
        final recovered = await session!.recover(directStream: false, directStreamAudio: true);

        expect(recovered, isNotNull);
        expect(recovered, isNot(same(session)));
        expect(Uri.parse((await recovered!.streamUrlAt())!).path, endsWith('.m3u8'));

        // The re-negotiation must not ask for direct play again…
        final retryBody = jsonDecode(negotiations[1].body) as Map<String, dynamic>;
        expect(retryBody['EnableDirectPlay'], isFalse);
        expect(retryBody['EnableDirectStream'], isFalse);
        expect(retryBody['MaxStreamingBitrate'], 100_000_000);

        // …and the replaced direct session's live stream is released: the
        // player adopts the replacement without ever stop-reporting the old one.
        await pumpEventQueue();
        expect(closes.single.url.queryParameters['liveStreamId'], 'live-1');

        // A transcode session keeps the documented re-open-the-URL behavior.
        expect(await recovered.recover(directStream: false, directStreamAudio: false), same(recovered));
      });
    }
  });
}

/// Holds response headers until the transport receives the request's abort.
class _HangingLiveTuneClient extends http.BaseClient {
  var requests = 0;
  var aborted = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    requests++;
    final response = Completer<http.StreamedResponse>();
    unawaited(
      (request as http.Abortable).abortTrigger!.then((_) {
        aborted = true;
        response.completeError(http.RequestAbortedException(request.url));
      }),
    );
    return response.future;
  }
}
