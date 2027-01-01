import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/services/holyarrs/trailer_source_health.dart';

void main() {
  final relay = Uri.parse('https://ha.example/api/v1/trailer/stream/abc/manifest.m3u8');
  final hls = Uri.parse('https://manifest.googlevideo.com/api/manifest/hls_variant/x/file/index.m3u8');
  final file = Uri.parse('https://rr1.googlevideo.com/videoplayback?mime=video%2Fmp4');

  late Map<String, dynamic> store;
  late DateTime now;
  TrailerSourceHealth health() => TrailerSourceHealth(read: () => store, write: (v) => store = v, now: () => now);

  setUp(() {
    store = {};
    now = DateTime(2027, 1, 1, 12);
  });

  test('reconnaît les trois types', () {
    expect(trailerSourceKind(relay), TrailerSourceKind.relay);
    expect(trailerSourceKind(hls), TrailerSourceKind.youTubeHls);
    expect(trailerSourceKind(file), TrailerSourceKind.youTubeFile);
  });

  test('un type qui échoue deux fois de suite est sauté', () {
    final h = health()..recordFailure(relay);
    expect(h.usable([relay, hls, file]), [relay, hls, file]);
    h.recordFailure(relay);
    expect(h.usable([relay, hls, file]), [hls, file]);
  });

  test('il est réessayé un jour plus tard', () {
    health()
      ..recordFailure(relay)
      ..recordFailure(relay);
    now = now.add(const Duration(hours: 25));
    expect(health().usable([relay, hls]), [relay, hls]);
  });

  test('une réussite efface les échecs', () {
    health()
      ..recordFailure(relay)
      ..recordSuccess(relay)
      ..recordFailure(relay);
    expect(health().usable([relay, hls]), [relay, hls]);
  });

  test('tout écarté : on essaie quand même', () {
    health()
      ..recordFailure(relay)
      ..recordFailure(relay);
    expect(health().usable([relay]), [relay]);
  });
}
