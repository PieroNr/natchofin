import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/services/catalog/holyarrs_catalog_source.dart';

http.Response _json(Object body, int status) => http.Response.bytes(utf8.encode(jsonEncode(body)), status);

HolyArrsCatalogSource _source(http.Response Function(String path) answer, {List<String>? paths}) =>
    HolyArrsCatalogSource((method, path, {Object? jsonBody, Map<String, String>? query}) async {
      paths?.add(path);
      return answer(path);
    }, baseUrl: 'https://holyarrs.example:8443');

void main() {
  test('the HolyArrs relay comes first, then the direct stream; a silent MP4 is kept apart', () async {
    final paths = <String>[];
    final source = _source(
      (_) => _json({
        'type': 'hls',
        'url': 'https://rr1.googlevideo.com/manifest.m3u8',
        'mp4_url': 'https://rr1.googlevideo.com/video.mp4',
        'proxy_url': '/api/v1/trailer/stream/abc/manifest.m3u8',
        'key': 'dQw4w9WgXcQ',
        'expires_at': '2026-12-07T21:00:00Z',
      }, 200),
      paths: paths,
    );

    final trailer = await source.fetchTrailer(MediaKind.movie, 438631);

    expect(paths.single, '/api/v1/trailer/movie/438631');
    expect(trailer!.streams.map((u) => u.toString()), [
      'https://holyarrs.example:8443/api/v1/trailer/stream/abc/manifest.m3u8',
      'https://rr1.googlevideo.com/manifest.m3u8',
    ]);
    expect(trailer.silentStreams.map((u) => u.toString()), ['https://rr1.googlevideo.com/video.mp4']);
    expect(trailer.youTubeKey, 'dQw4w9WgXcQ');
    expect(trailer.expiresAt, DateTime.utc(2026, 12, 7, 21));
  });

  test('a show asks the show route, and an MP4 answer has no relay', () async {
    final paths = <String>[];
    final source = _source(
      (_) =>
          _json({'type': 'mp4', 'url': 'https://rr2.googlevideo.com/v.mp4', 'audio': true, 'key': 'abcdefghijk'}, 200),
      paths: paths,
    );

    final trailer = await source.fetchTrailer(MediaKind.show, 90228);

    expect(paths.single, '/api/v1/trailer/show/90228');
    expect(trailer!.streams.map((u) => u.toString()), ['https://rr2.googlevideo.com/v.mp4']);
    expect(trailer.silentStreams, isEmpty);
  });

  test('an MP4 with sound beside the HLS joins the streams, a picture-only MP4 answer does not', () async {
    final withSound = await _source(
      (_) => _json({
        'type': 'hls',
        'url': 'https://rr1.googlevideo.com/manifest.m3u8',
        'mp4_url': 'https://rr1.googlevideo.com/video.mp4',
        'mp4_audio': true,
      }, 200),
    ).fetchTrailer(MediaKind.movie, 1);
    expect(withSound!.streams.last.toString(), 'https://rr1.googlevideo.com/video.mp4');

    final silent = await _source(
      (_) => _json({'type': 'mp4', 'url': 'https://rr2.googlevideo.com/v.mp4', 'audio': false}, 200),
    ).fetchTrailer(MediaKind.movie, 1);
    expect(silent!.streams, isEmpty);
    expect(silent.silentStreams.map((u) => u.toString()), ['https://rr2.googlevideo.com/v.mp4']);
  });

  test('without a stream, the YouTube key of the refusal is kept', () async {
    final source = _source((_) => _json({'error': 'no direct stream', 'key': 'abcdefghijk'}, 404));

    final trailer = await source.fetchTrailer(MediaKind.movie, 1);

    expect(trailer!.streams, isEmpty);
    expect(trailer.youTubeKey, 'abcdefghijk');
  });

  test('no trailer at all, trailers turned off or another kind answer null', () async {
    var calls = 0;
    final source = _source((_) {
      calls++;
      return _json({'error': 'no trailer'}, 404);
    });

    expect(await source.fetchTrailer(MediaKind.movie, 1), isNull);
    expect(await source.fetchTrailer(MediaKind.episode, 1), isNull);
    expect(calls, 1);
  });

  test('an unreachable server answers null rather than failing the page', () async {
    final source = HolyArrsCatalogSource((method, path, {Object? jsonBody, Map<String, String>? query}) async {
      throw StateError('offline');
    }, baseUrl: 'https://holyarrs.example:8443');

    expect(await source.fetchTrailer(MediaKind.movie, 1), isNull);
  });
}
