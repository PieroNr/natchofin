import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:natchofin/media/media_backend.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/platform/browser_playback.dart';
import 'package:natchofin/services/jellyfin_client.dart';
import 'package:natchofin/services/playback_initialization_types.dart';
import 'package:natchofin/services/subtitle_preference.dart';

import '../test_helpers/backend_client_fixtures.dart';
import '../test_helpers/http_fixtures.dart';
import '../test_helpers/media_items.dart';

void main() {
  tearDown(() {
    BrowserPlayback.override = null;
    BrowserPlayback.burnSubtitles = false;
  });

  const streams = [
    {'Index': 0, 'Type': 'Video', 'Codec': 'hevc'},
    {'Index': 1, 'Type': 'Audio', 'Codec': 'eac3', 'Language': 'fre', 'IsDefault': true},
    {'Index': 2, 'Type': 'Subtitle', 'Codec': 'ass', 'Language': 'fre', 'IsTextSubtitleStream': true},
    {'Index': 3, 'Type': 'Subtitle', 'Codec': 'pgssub', 'Language': 'eng', 'IsTextSubtitleStream': false},
  ];

  Future<({PlaybackInitializationResult result, Map<String, dynamic> body})> open({
    String? transcodingUrl,
    SubtitlePreference? subtitle,
    bool forceTranscode = false,
    int? defaultSubtitle,
  }) async {
    late Map<String, dynamic> body;
    final source = {
      'Id': 'src-1',
      'Container': 'mkv',
      'MediaStreams': streams,
      'DefaultSubtitleStreamIndex': ?defaultSubtitle,
    };
    final client = JellyfinClient.forTesting(
      connection: testJellyfinConnection(baseUrl: 'https://jf.example.com', accessToken: 'tok', deviceId: 'd'),
      httpClient: MockClient((request) async {
        if (request.url.path == '/Users/user-1/Items/item-1') {
          return jsonResponse({
            'Id': 'item-1',
            'Type': 'Movie',
            'Name': 'Movie',
            'MediaSources': [source],
          });
        }
        if (request.url.path == '/Items/item-1/PlaybackInfo') {
          body = jsonDecode(request.body) as Map<String, dynamic>;
          return jsonResponse({
            'PlaySessionId': 'ps',
            'MediaSources': [
              {...source, 'TranscodingUrl': ?transcodingUrl, 'SupportsDirectPlay': transcodingUrl == null},
            ],
          });
        }
        return http.Response('{}', 404);
      }),
    );
    addTearDown(client.close);
    final result = await client.getPlaybackInitialization(
      PlaybackInitializationOptions(
        metadata: testMediaItem(id: 'item-1', backend: MediaBackend.jellyfin, kind: MediaKind.movie, serverId: 'srv-1'),
        selectedMediaIndex: 0,
        preferredSubtitleTrack: subtitle,
        forceTranscode: forceTranscode,
      ),
    );
    return (result: result, body: body);
  }

  const hls = '/videos/item-1/master.m3u8?PlaySessionId=ps';

  test('original quality follows the server when the browser cannot read the file', () async {
    BrowserPlayback.override = const BrowserPlayback();
    final opened = await open(transcodingUrl: hls);
    expect(opened.result.videoUrl, contains('/master.m3u8'));
    expect(opened.result.playMethod, 'Transcode');
    expect(opened.result.playSessionId, 'ps');
  });

  test('a readable file is played as is, but tracks still go back to the server', () async {
    BrowserPlayback.override = const BrowserPlayback();
    final opened = await open();
    expect(opened.result.videoUrl, contains('/Videos/item-1/stream'));
    expect(opened.result.playMethod, 'DirectPlay');
    expect(opened.result.isTranscoding, isTrue);
  });

  test('only what the browser reads is announced', () async {
    BrowserPlayback.override = const BrowserPlayback();
    final profile = (await open()).body['DeviceProfile'] as Map<String, dynamic>;
    final direct = (profile['DirectPlayProfiles'] as List).single as Map;
    expect(direct['Container'], 'mp4,m4v,mov');
    expect(direct['VideoCodec'], 'h264');
    expect(direct['AudioCodec'], 'aac,mp3');
    expect(profile['SubtitleProfiles'], [
      {'Format': 'vtt', 'Method': 'External'},
    ]);

    BrowserPlayback.override = const BrowserPlayback(hevc: true, dolbyAudio: true);
    final rich = (await open()).body['DeviceProfile'] as Map<String, dynamic>;
    final hlsTarget = (rich['TranscodingProfiles'] as List).first as Map;
    expect(hlsTarget['VideoCodec'], 'h264,hevc');
    expect(hlsTarget['AudioCodec'], 'aac,mp3,ac3,eac3');
  });

  test('embedded text subtitles arrive as WebVTT, bitmaps are never fetched', () async {
    BrowserPlayback.override = const BrowserPlayback();
    final sidecars = (await open()).result.subtitleSidecars;
    expect(sidecars.map((s) => s.sourceStreamId), [2]);
    expect(Uri.parse(sidecars.single.track.uri!).path, endsWith('/Stream.vtt'));
  });

  test('a file the browser failed to play can be asked for again as a stream', () async {
    BrowserPlayback.override = const BrowserPlayback();
    expect((await open(forceTranscode: true)).body['EnableDirectPlay'], isFalse);
    expect((await open()).body.containsKey('EnableDirectPlay'), isFalse);
  });

  test('the native player keeps its own profile', () async {
    final opened = await open(transcodingUrl: hls);
    expect(opened.result.isTranscoding, isFalse);
    expect(opened.result.videoUrl, contains('/Videos/item-1/stream'));
  });

  test('on an AirPlay screen the chosen subtitle is burned into the picture', () async {
    BrowserPlayback.override = const BrowserPlayback();
    BrowserPlayback.burnSubtitles = true;
    final opened = await open(transcodingUrl: hls, defaultSubtitle: 2);
    final profile = opened.body['DeviceProfile'] as Map<String, dynamic>;
    expect(profile['SubtitleProfiles'], isEmpty);
    expect(opened.body['EnableDirectPlay'], isFalse);
    expect(opened.result.subtitleSidecars.map((s) => s.sourceStreamId), isNot(contains(2)));
  });

  test('without AirPlay the chosen subtitle stays a file the page draws', () async {
    BrowserPlayback.override = const BrowserPlayback();
    final opened = await open(transcodingUrl: hls, defaultSubtitle: 2);
    expect(opened.result.subtitleSidecars.map((s) => s.sourceStreamId), contains(2));
  });
}
