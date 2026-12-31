import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/mpv/models.dart';
import 'package:natchofin/mpv/player/player.dart';
import 'package:natchofin/mpv/player/player_streams.dart';
import 'package:natchofin/screens/trailer_player_screen.dart';

class _FakePlayer implements Player {
  final opened = <Media>[];
  final restart = StreamController<void>.broadcast();
  final failed = StreamController<void>.broadcast();
  final completed = StreamController<bool>.broadcast();
  final errors = StreamController<PlayerError>.broadcast();
  var toggles = 0;
  @override
  var disposed = false;

  /// What each open does: start playing, fail, or nothing (left hanging).
  final List<String> outcomes;
  _FakePlayer(this.outcomes);

  @override
  late final PlayerStreams streams = PlayerStreams(
    playing: const Stream.empty(),
    completed: completed.stream,
    buffering: const Stream.empty(),
    position: const Stream.empty(),
    duration: const Stream.empty(),
    seekable: const Stream.empty(),
    buffer: const Stream.empty(),
    volume: const Stream.empty(),
    rate: const Stream.empty(),
    tracks: const Stream.empty(),
    track: const Stream.empty(),
    log: const Stream.empty(),
    error: errors.stream,
    audioDevice: const Stream.empty(),
    audioDevices: const Stream.empty(),
    bufferRanges: const Stream.empty(),
    playbackRestart: restart.stream,
    fileLoadFailed: failed.stream,
    backendSwitched: const Stream.empty(),
  );

  @override
  Future<void> open(
    Media media, {
    bool play = true,
    bool isLive = false,
    List<SubtitleTrack>? externalSubtitles,
    Duration? timelineDuration,
    Duration timelineOffset = Duration.zero,
  }) async {
    final outcome = opened.length < outcomes.length ? outcomes[opened.length] : 'hang';
    opened.add(media);
    scheduleMicrotask(() {
      if (outcome == 'play') restart.add(null);
      if (outcome == 'fail') failed.add(null);
      // Comme le lecteur réel : un échec de chargement émet aussi une erreur.
      if (outcome == 'failWithError') {
        failed.add(null);
        errors.add(const PlayerError('HTTP 502'));
      }
      if (outcome == 'errorOnly') errors.add(const PlayerError('Failed to set video rect'));
    });
  }

  @override
  Future<void> playOrPause() async => toggles++;

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose({bool preserveDisplayMode = false}) async => disposed = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<bool?> _play(
  WidgetTester tester,
  _FakePlayer player,
  List<Uri> sources, {
  Map<String, String> Function(Uri uri)? headersFor,
}) async {
  bool? result;
  var done = false;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => TrailerPlayerScreen(
                  sources: sources,
                  createPlayer: () => player,
                  videoBuilder: (_) => const SizedBox.expand(),
                  headersFor: headersFor ?? (_) => const {},
                  attemptTimeout: const Duration(seconds: 5),
                ),
              ),
            );
            done = true;
          },
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump();
  return done ? result : null;
}

final _relay = Uri.parse('https://holyarrs.example:8443/api/v1/trailer/stream/a/manifest.m3u8');
final _direct = Uri.parse('https://rr1.googlevideo.com/manifest.m3u8');
final _mp4 = Uri.parse('https://rr1.googlevideo.com/video.mp4');

void main() {
  testWidgets('the relay plays first, with the session cookie for HolyArrs only', (tester) async {
    final player = _FakePlayer(['play']);
    await _play(tester, player, [
      _relay,
      _direct,
    ], headersFor: (uri) => uri.host == 'holyarrs.example' ? const {'Cookie': 's=1'} : const {});
    await tester.pump();

    expect(player.opened.map((m) => m.uri), [_relay.toString()]);
    expect(player.opened.single.headers, {'Cookie': 's=1'});
    expect(find.byType(TrailerPlayerScreen), findsOneWidget);
  });

  testWidgets('once the picture starts, the screen lets the video surface show through', (tester) async {
    final player = _FakePlayer(['hang', 'play']);
    await _play(tester, player, [_relay, _direct]);
    Color background() => tester.widget<ColoredBox>(find.byKey(TrailerPlayerScreen.backgroundKey)).color;
    expect(background(), Colors.black);

    await tester.pump(const Duration(seconds: 6));
    await tester.pump();

    expect(background(), Colors.transparent);
  });

  testWidgets('a source that fails or never starts hands over to the next', (tester) async {
    final player = _FakePlayer(['fail', 'hang', 'play']);
    await _play(tester, player, [_relay, _direct, _mp4]);
    await tester.pump();
    expect(player.opened.length, 2);

    await tester.pump(const Duration(seconds: 6));
    await tester.pump();

    expect(player.opened.map((m) => m.uri), [_relay, _direct, _mp4].map((u) => u.toString()));
    expect(find.byType(TrailerPlayerScreen), findsOneWidget);
  });

  testWidgets('one failure reported twice by the player moves on by one source only', (tester) async {
    final player = _FakePlayer(['failWithError', 'play']);
    await _play(tester, player, [_relay, _direct]);
    await tester.pump();
    await tester.pump();

    expect(player.opened.map((m) => m.uri), [_relay.toString(), _direct.toString()]);
    expect(find.byType(TrailerPlayerScreen), findsOneWidget);
  });

  testWidgets('an error that is not a load failure leaves the source loading', (tester) async {
    final player = _FakePlayer(['errorOnly']);
    await _play(tester, player, [_relay, _direct]);
    await tester.pump();
    await tester.pump();

    expect(player.opened, hasLength(1));
  });

  testWidgets('when nothing plays, the screen closes and says so', (tester) async {
    final player = _FakePlayer(['fail', 'fail']);
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => TrailerPlayerScreen(
                  sources: [_relay, _direct],
                  createPlayer: () => player,
                  videoBuilder: (_) => const SizedBox.expand(),
                  headersFor: (_) => const {},
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(result, isFalse);
    expect(find.byType(TrailerPlayerScreen), findsNothing);
    expect(player.disposed, isTrue);
  });

  testWidgets('the end of the trailer closes the screen as played', (tester) async {
    final player = _FakePlayer(['play']);
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => TrailerPlayerScreen(
                  sources: [_relay],
                  createPlayer: () => player,
                  videoBuilder: (_) => const SizedBox.expand(),
                  headersFor: (_) => const {},
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    player.completed.add(true);
    await tester.pumpAndSettle();

    expect(result, isTrue);
    expect(player.disposed, isTrue);
  });

  testWidgets('the remote pauses with Select and leaves with Back', (tester) async {
    final player = _FakePlayer(['play']);
    await _play(tester, player, [_relay]);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
    expect(player.toggles, 2);

    // Le Retour de la télécommande arrive comme un retour système.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TrailerPlayerScreen), findsNothing);
    expect(player.disposed, isTrue);
  });
}
