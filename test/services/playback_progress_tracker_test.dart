import 'dart:async';
import 'package:natchofin/media/ids.dart';

import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/database/app_database.dart';
import 'package:natchofin/exceptions/media_server_exceptions.dart';
import 'package:natchofin/media/media_backend.dart';
import 'package:natchofin/media/media_item.dart';
import 'package:natchofin/media/media_server_client.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/media/playback_report_metadata.dart';
import 'package:natchofin/mpv/mpv.dart';
import 'package:natchofin/services/multi_server_manager.dart';
import 'package:natchofin/services/offline_watch_sync_service.dart';
import 'package:natchofin/services/playback_progress_tracker.dart';
import 'package:natchofin/utils/watch_state_notifier.dart';

import '../test_helpers/prefs.dart';
import '../test_helpers/media_items.dart';
import '../test_helpers/playback_report_fakes.dart';

// fake_async drives periodic routing, threshold, scrobble, coalescing, backoff,
// resume, and disposal behavior through observable calls.

/// Fake Player whose state is mutable from the test.
class _FakePlayer implements Player {
  PlayerState _state;
  final PlayerStreams _streams = const PlayerStreams(
    playing: Stream<bool>.empty(),
    completed: Stream<bool>.empty(),
    buffering: Stream<bool>.empty(),
    position: Stream<Duration>.empty(),
    duration: Stream<Duration>.empty(),
    seekable: Stream<bool>.empty(),
    buffer: Stream<Duration>.empty(),
    volume: Stream<double>.empty(),
    rate: Stream<double>.empty(),
    tracks: Stream<Tracks>.empty(),
    track: Stream<TrackSelection>.empty(),
    log: Stream<PlayerLog>.empty(),
    error: Stream<PlayerError>.empty(),
    audioDevice: Stream<AudioDevice>.empty(),
    audioDevices: Stream<List<AudioDevice>>.empty(),
    bufferRanges: Stream<List<BufferRange>>.empty(),
    playbackRestart: Stream<void>.empty(),
    backendSwitched: Stream<void>.empty(),
  );

  _FakePlayer({
    Duration position = Duration.zero,
    Duration duration = Duration.zero,
    bool playing = true,
    Tracks tracks = const Tracks(),
    TrackSelection track = const TrackSelection(),
  }) : _state = PlayerState(playing: playing, duration: duration, position: position, tracks: tracks, track: track);

  @override
  PlayerState get state => _state;

  @override
  PlayerStreams get streams => _streams;

  set position(Duration value) {
    _state = _state.copyWith(position: value);
  }

  set duration(Duration value) {
    _state = _state.copyWith(duration: value);
  }

  set playing(bool value) {
    _state = _state.copyWith(playing: value);
  }

  set completed(bool value) {
    _state = _state.copyWith(completed: value);
  }

  set track(TrackSelection value) {
    _state = _state.copyWith(track: value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const Object _defaultServerId = Object();

MediaItem _meta({
  String ratingKey = '42',
  Object? serverId = _defaultServerId,
  String? type = 'movie',
  int? viewOffsetMs,
}) => testMediaItem(
  id: ratingKey,
  backend: MediaBackend.jellyfin,
  kind: MediaKind.fromString(type),
  title: 'Test Item',
  serverId: identical(serverId, _defaultServerId) ? ServerId('srv') : serverId as ServerId?,
  viewOffsetMs: viewOffsetMs,
);

class _FakeClient with PlaybackReportRecorder implements MediaServerClient, ScopedMediaServerClient {
  // ignore: unused_element_parameter
  _FakeClient({this.thresholdPercent = 90});

  /// Watched-threshold percentage to report. Defaults to 90 (matches
  /// production fallback).
  final int thresholdPercent;

  /// markWatchedFromPlaybackStop resolves the event's cacheServerId from
  /// [serverId] after the transport call.
  @override
  ServerId get serverId => ServerId('scrobbler');
  String profileScopeId = 'scrobbler/profile-a';

  @override
  String get scopedServerId => profileScopeId;

  @override
  double get watchedThreshold => thresholdPercent / 100.0;

  /// This fake relies on the explicit markWatched call (no auto-mark from the stop
  /// report), so the scrobble path hits [markWatched].
  @override
  bool get marksWatchedOnPlaybackStopped => false;

  /// (ratingKey, time, state, duration) tuples for every updateProgress call.
  final List<({String ratingKey, int time, String state, int? duration})> updateProgressCalls = [];

  /// Rating keys passed to markWatched.
  final List<String> markWatchedCalls = [];

  /// PlaySessionIds forwarded through the reportPlayback* methods.
  final List<String?> playbackSessionIds = [];

  final List<({String? mediaSourceId, int? audioStreamIndex, int? subtitleStreamIndex})> playbackStreamSelections = [];

  /// If non-null, the next reportPlayback*/markWatched call throws this.
  Object? throwOnNextCall;

  Future<void> updateProgress(
    String ratingKey, {
    required int time,
    required String state,
    int? duration,
    String? sessionIdentifier,
    PlaybackReportMetadata report = const PlaybackReportMetadata.live(),
  }) async {
    if (throwOnNextCall != null) {
      final err = throwOnNextCall!;
      throwOnNextCall = null;
      throw err;
    }
    updateProgressCalls.add((ratingKey: ratingKey, time: time, state: state, duration: duration));
  }

  // The interface report* methods delegate to updateProgress so existing
  // assertions on `updateProgressCalls` keep working.
  @override
  Future<void> onPlaybackReport(PlaybackReportCall call) {
    playbackSessionIds.add(call.playSessionId);
    playbackStreamSelections.add((
      mediaSourceId: call.mediaSourceId,
      audioStreamIndex: call.audioStreamIndex,
      subtitleStreamIndex: call.subtitleStreamIndex,
    ));
    return updateProgress(
      call.itemId,
      time: call.position.inMilliseconds,
      state: switch (call.kind) {
        PlaybackReportKind.started => 'playing',
        PlaybackReportKind.progress => call.isPaused ? 'paused' : 'playing',
        PlaybackReportKind.stopped => 'stopped',
      },
      duration: call.duration?.inMilliseconds,
    );
  }

  // Transport-only, like production: the single watch event for the stop
  // flow is emitted by markWatchedFromPlaybackStop after this returns.
  @override
  Future<void> markWatched(MediaItem item) async {
    if (throwOnNextCall != null) {
      final err = throwOnNextCall!;
      throwOnNextCall = null;
      throw err;
    }
    markWatchedCalls.add(item.id);
  }

  Future<void> markAsWatched(String ratingKey) async {
    if (throwOnNextCall != null) {
      final err = throwOnNextCall!;
      throwOnNextCall = null;
      throw err;
    }
    markWatchedCalls.add(ratingKey);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DelayedStartClient extends _FakeClient {
  final Completer<void> startCompleter = Completer<void>();

  @override
  Future<void> reportPlaybackStarted({
    required String itemId,
    required Duration position,
    Duration? duration,
    String? playSessionId,
    String? playMethod,
    String? liveStreamId,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {
    await startCompleter.future;
    await super.reportPlaybackStarted(
      itemId: itemId,
      position: position,
      duration: duration,
      playSessionId: playSessionId,
      playMethod: playMethod,
      liveStreamId: liveStreamId,
      mediaSourceId: mediaSourceId,
      audioStreamIndex: audioStreamIndex,
      subtitleStreamIndex: subtitleStreamIndex,
    );
  }
}

/// Jellyfin-style backend: the playback-stopped report marks the item played
/// server-side, so the in-player scrobble path must emit only the local watch
/// event and skip the explicit server mark (#1287).
class _StopMarksWatchedClient extends _FakeClient {
  @override
  bool get marksWatchedOnPlaybackStopped => true;

  @override
  ServerId get serverId => ServerId('srv');
}

/// A more precise fake than [_FakeClient]: lets the test independently
/// fail the scrobble (markWatched) without touching the progress signals.
class _ScrobblePreciseClient with PlaybackReportRecorder implements MediaServerClient, ScopedMediaServerClient {
  _ScrobblePreciseClient({this.thresholdPercent = 90, this.failScrobbleFirstTime = false});

  final int thresholdPercent;

  /// markWatchedFromPlaybackStop resolves the event's cacheServerId from
  /// [serverId] after the transport call — without this override the
  /// notify step throws NoSuchMethodError and a successful markWatched
  /// still registers as a failed scrobble.
  @override
  ServerId get serverId => ServerId('scrobbler');
  String profileScopeId = 'scrobbler/profile-a';

  @override
  String get scopedServerId => profileScopeId;

  @override
  double get watchedThreshold => thresholdPercent / 100.0;

  @override
  bool get marksWatchedOnPlaybackStopped => false;

  bool failScrobbleFirstTime;
  int markWatchedAttempts = 0;
  int markWatchedSuccesses = 0;

  /// When set, [markWatched] blocks on this so a test can observe whether the
  /// caller awaits the mark.
  Completer<void>? markGate;
  Future<void> updateProgress(
    String ratingKey, {
    required int time,
    required String state,
    int? duration,
    String? sessionIdentifier,
    PlaybackReportMetadata report = const PlaybackReportMetadata.live(),
  }) async {}

  @override
  Future<void> onPlaybackReport(PlaybackReportCall call) async {}

  @override
  Future<void> markWatched(MediaItem item) async {
    markWatchedAttempts++;
    final gate = markGate;
    if (gate != null) await gate.future;
    if (failScrobbleFirstTime) {
      failScrobbleFirstTime = false;
      throw StateError('simulated scrobble failure');
    }
    markWatchedSuccesses++;
  }

  Future<void> markAsWatched(String ratingKey, {MediaItem? item}) async {
    markWatchedAttempts++;
    if (failScrobbleFirstTime) {
      failScrobbleFirstTime = false;
      throw StateError('simulated scrobble failure');
    }
    markWatchedSuccesses++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Answers one progress report with a server-side termination (#1916) and
/// records report kinds so the fresh-session re-open is observable.
class _TerminatingProgressClient extends _FakeClient {
  final List<PlaybackReportKind> reportKinds = [];
  bool terminateNextProgress = false;

  @override
  Future<void> onPlaybackReport(PlaybackReportCall call) async {
    reportKinds.add(call.kind);
    if (call.kind == PlaybackReportKind.progress && terminateNextProgress) {
      terminateNextProgress = false;
      throw PlaybackSessionTerminatedException(code: 2006, reason: 'Admin terminated playback with reason: Go Away');
    }
    await super.onPlaybackReport(call);
  }
}

class _FailingProgressClient extends _FakeClient {
  _FailingProgressClient({required this.failuresRemaining});

  int failuresRemaining;
  int progressAttempts = 0;

  @override
  Future<void> reportPlaybackProgress({
    required String itemId,
    required Duration position,
    required Duration duration,
    bool isPaused = false,
    String? playSessionId,
    String? playMethod,
    String? liveStreamId,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {
    progressAttempts++;
    if (failuresRemaining > 0) {
      failuresRemaining--;
      throw StateError('planned progress failure');
    }
    await super.reportPlaybackProgress(
      itemId: itemId,
      position: position,
      duration: duration,
      isPaused: isPaused,
      playSessionId: playSessionId,
      playMethod: playMethod,
      liveStreamId: liveStreamId,
      mediaSourceId: mediaSourceId,
      audioStreamIndex: audioStreamIndex,
      subtitleStreamIndex: subtitleStreamIndex,
    );
  }
}

class _DelayedProgressClient extends _FakeClient {
  final List<int> progressAttempts = [];
  final List<Completer<void>> progressGates = [];

  @override
  Future<void> reportPlaybackProgress({
    required String itemId,
    required Duration position,
    required Duration duration,
    bool isPaused = false,
    String? playSessionId,
    String? playMethod,
    String? liveStreamId,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {
    progressAttempts.add(position.inMilliseconds);
    final gate = Completer<void>();
    progressGates.add(gate);
    await gate.future;
    await super.reportPlaybackProgress(
      itemId: itemId,
      position: position,
      duration: duration,
      isPaused: isPaused,
      playSessionId: playSessionId,
      playMethod: playMethod,
      liveStreamId: liveStreamId,
      mediaSourceId: mediaSourceId,
      audioStreamIndex: audioStreamIndex,
      subtitleStreamIndex: subtitleStreamIndex,
    );
  }
}

void main() {
  setUp(resetSharedPreferencesForTest);

  group('constructor assertions', () {
    test('offline=true requires offlineWatchService', () {
      expect(
        () => PlaybackProgressTracker(client: null, metadata: _meta(), player: _FakePlayer(), isOffline: true),
        throwsA(isA<AssertionError>()),
      );
    });

    test('offline=false requires client', () {
      expect(
        () => PlaybackProgressTracker(client: null, metadata: _meta(), player: _FakePlayer(), isOffline: false),
        throwsA(isA<AssertionError>()),
      );
    });
  });

  group('sendProgress: playback readiness', () {});

  group('sendProgress: online', () {
    test('coalesces concurrent start reports while the first start is in flight', () async {
      final client = _DelayedStartClient();
      final player = _FakePlayer(position: const Duration(seconds: 5), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(client: client, metadata: _meta(), player: player, isOffline: false);
      addTearDown(tracker.dispose);

      await tracker.sendProgress('playing');
      await tracker.sendProgress('playing');
      await Future<void>.delayed(Duration.zero);
      expect(client.updateProgressCalls, isEmpty);

      client.startCompleter.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(client.updateProgressCalls.map((call) => call.state), ['playing']);
    });

    test('orders stopped after an in-flight start report', () async {
      final client = _DelayedStartClient();
      final player = _FakePlayer(position: const Duration(seconds: 5), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(client: client, metadata: _meta(), player: player, isOffline: false);
      addTearDown(tracker.dispose);

      await tracker.sendProgress('playing');
      await Future<void>.delayed(Duration.zero);

      final stopFuture = tracker.sendProgress('stopped');
      await Future<void>.delayed(Duration.zero);
      expect(client.updateProgressCalls, isEmpty);

      client.startCompleter.complete();
      await stopFuture;

      expect(client.updateProgressCalls.map((call) => call.state), ['playing', 'stopped']);
    });

    test('does not send queued progress after terminal stopped state', () async {
      final client = _DelayedStartClient();
      final player = _FakePlayer(position: const Duration(seconds: 5), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(client: client, metadata: _meta(), player: player, isOffline: false);
      addTearDown(tracker.dispose);

      await tracker.sendProgress('playing');
      await tracker.sendProgress('playing');
      await Future<void>.delayed(Duration.zero);

      final stopFuture = tracker.sendProgress('stopped');
      client.startCompleter.complete();
      await stopFuture;

      await tracker.sendProgress('playing');
      await Future<void>.delayed(Duration.zero);

      expect(client.updateProgressCalls.map((call) => call.state), ['playing', 'stopped']);
    });
  });

  group('threshold gating', () {
    test('backend that marks watched on stop skips the explicit server mark (#1287)', () async {
      // Jellyfin: /Sessions/Playing/Stopped marks the item played server-side,
      // so an explicit markWatched here would double-scrobble via the Trakt
      // plugin. The local watch event must still fire (UI + Natchofin's own Trakt
      // sync, which key on `watched` events, not progress).
      final client = _StopMarksWatchedClient();
      final player = _FakePlayer(position: const Duration(seconds: 95), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(
        client: client,
        metadata: _meta(ratingKey: '42'),
        player: player,
        isOffline: false,
      );
      addTearDown(tracker.dispose);

      final watched = <WatchStateEvent>[];
      final sub = WatchStateNotifier().stream
          .where((e) => e.affectsItem('42') && e.changeType == WatchStateChangeType.watched)
          .listen(watched.add);
      addTearDown(sub.cancel);

      await tracker.sendProgress('stopped');
      await Future<void>.delayed(Duration.zero);

      expect(client.markWatchedCalls, isEmpty);
      expect(watched, hasLength(1));
    });

    test('a failed explicit mark is retried on the next session end', () async {
      // The mark is only attempted once a session ends with no crossing the
      // backend could see. A failure must leave it unsettled so the next
      // terminal report tries again.
      final player = _FakePlayer(position: const Duration(seconds: 95), duration: const Duration(seconds: 100));
      final precise = _ScrobblePreciseClient(thresholdPercent: 90, failScrobbleFirstTime: true);
      final tracker = PlaybackProgressTracker(
        client: precise,
        metadata: _meta(ratingKey: '42'),
        player: player,
        isOffline: false,
      );
      addTearDown(tracker.dispose);

      await tracker.sendProgress('stopped');
      await pumpEventQueue();
      expect(precise.markWatchedAttempts, 1);
      expect(precise.markWatchedSuccesses, 0);

      tracker.resumeAfterStoppedReport();
      await tracker.sendProgress('stopped');
      await pumpEventQueue();
      expect(precise.markWatchedAttempts, 2);
      expect(precise.markWatchedSuccesses, 1);
    });

    test('onScrobbled waits for the explicit mark and never runs ahead of it (#1500)', () async {
      // The hook marks same-file siblings with real server writes, so it must
      // not run while this item's own mark is still pending: a hard kill in
      // between would leave the siblings watched and the episode actually
      // played unwatched.
      final precise = _ScrobblePreciseClient(thresholdPercent: 90);
      final player = _FakePlayer(position: const Duration(seconds: 95), duration: const Duration(seconds: 100));
      var hookCalls = 0;
      final tracker = PlaybackProgressTracker(
        client: precise,
        metadata: _meta(ratingKey: '42'),
        player: player,
        isOffline: false,
        onScrobbled: () async => hookCalls++,
      );
      addTearDown(tracker.dispose);

      await tracker.sendProgress('playing');
      await pumpEventQueue();
      expect(precise.markWatchedAttempts, 0, reason: 'the mark waits for the session to end');
      expect(hookCalls, 0, reason: 'and the siblings wait for the mark');

      await tracker.sendProgress('stopped');
      await pumpEventQueue();
      expect(precise.markWatchedSuccesses, 1);
      expect(hookCalls, 1);
    });

    test('onScrobbled does not run when the explicit mark fails, and runs on the retry', () async {
      // The exact inconsistency to avoid: siblings marked watched while the
      // primary episode is still unmarked on the server.
      final precise = _ScrobblePreciseClient(thresholdPercent: 90, failScrobbleFirstTime: true);
      final player = _FakePlayer(position: const Duration(seconds: 95), duration: const Duration(seconds: 100));
      var hookCalls = 0;
      final tracker = PlaybackProgressTracker(
        client: precise,
        metadata: _meta(ratingKey: '42'),
        player: player,
        isOffline: false,
        onScrobbled: () async => hookCalls++,
      );
      addTearDown(tracker.dispose);

      await tracker.sendProgress('stopped');
      await pumpEventQueue();
      expect(precise.markWatchedAttempts, 1);
      expect(precise.markWatchedSuccesses, 0);
      expect(hookCalls, 0, reason: 'siblings must not be marked while the primary is not');

      tracker.resumeAfterStoppedReport();
      await tracker.sendProgress('stopped');
      await pumpEventQueue();
      expect(precise.markWatchedSuccesses, 1);
      expect(hookCalls, 1);
    });

    // ----------------------------------------------------------
    // Server-side crossing detection (#1740)
    //
    // Both backends mark an item played from a watched-threshold crossing they
    // observe inside one reporting session: a report below the threshold
    // followed by one at or above it. Verified against PMS 1.43 — consecutive
    // above-threshold reports mark nothing, and a resume point from an earlier
    // session does not arm a new one. The explicit mark must therefore be sent
    // only when the backend had no crossing to observe.
    // ----------------------------------------------------------

    test('the explicit mark completes with the stopped report future', () async {
      // The mark is resolved at session end, so it must ride the terminal
      // report rather than race teardown: callers await the stop and then
      // dispose the tracker.
      final client = _ScrobblePreciseClient(thresholdPercent: 90)..markGate = Completer<void>();
      final player = _FakePlayer(position: const Duration(seconds: 95), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(
        client: client,
        metadata: _meta(ratingKey: '42'),
        player: player,
        isOffline: false,
      );
      addTearDown(tracker.dispose);

      await tracker.sendProgress('playing');
      await pumpEventQueue();

      var stopDone = false;
      final stop = tracker.sendStoppedProgressOnce().then((_) => stopDone = true);
      await pumpEventQueue();
      expect(client.markWatchedAttempts, 1);
      expect(stopDone, isFalse, reason: 'the stopped future must wait for the mark it triggered');

      client.markGate!.complete();
      await stop;
      expect(client.markWatchedSuccesses, 1);
    });

    test('a below-threshold report dropped during startup does not arm the crossing', () async {
      // The start report (95%) is in flight; a same-state 50% heartbeat arriving
      // meanwhile is coalesced away by PlaybackReportSession even though its
      // future resolves true. The server only ever saw 95%, so there is no
      // crossing and the explicit mark must still go out.
      final client = _DelayedStartClient();
      final player = _FakePlayer(position: const Duration(seconds: 95), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(
        client: client,
        metadata: _meta(ratingKey: '42'),
        player: player,
        isOffline: false,
      );
      addTearDown(tracker.dispose);

      final crossing = tracker.sendProgress('playing');
      await pumpEventQueue();
      player.position = const Duration(seconds: 50);
      final dropped = tracker.sendProgress('playing');
      await pumpEventQueue();

      client.startCompleter.complete();
      await Future.wait([crossing, dropped]);
      await pumpEventQueue();

      expect(client.updateProgressCalls.map((c) => c.time), [95000], reason: 'the 50% snapshot was never sent');

      await tracker.sendProgress('stopped');
      await pumpEventQueue();
      expect(client.markWatchedCalls, ['42']);
    });

    test('a dropped crossing followed by a seek back below the threshold marks explicitly', () async {
      // The crossing snapshot is coalesced away, so the server never sees an
      // at-or-above report; playback then seeks back and the terminal stop
      // carries a sub-threshold position. Deciding at the crossing would have
      // lost this watch entirely.
      final client = _DelayedStartClient();
      final player = _FakePlayer(position: const Duration(seconds: 50), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(
        client: client,
        metadata: _meta(ratingKey: '42'),
        player: player,
        isOffline: false,
      );
      addTearDown(tracker.dispose);

      final below = tracker.sendProgress('playing');
      await pumpEventQueue();
      player.position = const Duration(seconds: 95);
      final dropped = tracker.sendProgress('playing');
      await pumpEventQueue();

      client.startCompleter.complete();
      await Future.wait([below, dropped]);
      await pumpEventQueue();

      expect(client.updateProgressCalls.map((c) => c.time), [50000], reason: 'the crossing snapshot was dropped');
      expect(client.markWatchedCalls, isEmpty, reason: 'the decision is deferred, not made');

      player.position = const Duration(seconds: 50);
      await tracker.sendProgress('stopped');
      await pumpEventQueue();

      expect(client.markWatchedCalls, ['42'], reason: 'the session ended with no crossing the server could see');
    });

    test('a dropped crossing settles as server-marked once a later report is delivered', () async {
      final client = _DelayedStartClient();
      final player = _FakePlayer(position: const Duration(seconds: 50), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(
        client: client,
        metadata: _meta(ratingKey: '42'),
        player: player,
        isOffline: false,
      );
      addTearDown(tracker.dispose);

      final below = tracker.sendProgress('playing');
      await pumpEventQueue();
      player.position = const Duration(seconds: 95);
      final dropped = tracker.sendProgress('playing');
      await pumpEventQueue();

      client.startCompleter.complete();
      await Future.wait([below, dropped]);
      await pumpEventQueue();
      expect(client.markWatchedCalls, isEmpty);

      player.position = const Duration(seconds: 96);
      await tracker.sendProgress('playing');
      await pumpEventQueue();
      player.position = const Duration(seconds: 100);
      await tracker.sendProgress('stopped');
      await pumpEventQueue();

      expect(client.markWatchedCalls, isEmpty, reason: 'the later delivery completed the crossing server-side');
    });
  });

  group('sendProgress: offline', () {
    Future<({OfflineWatchSyncService svc, AppDatabase db, MultiServerManager mgr})> makeOfflineService() async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final mgr = MultiServerManager();
      final svc = OfflineWatchSyncService(database: db, serverManager: mgr);
      return (svc: svc, db: db, mgr: mgr);
    }

    test('queues a progress update via the offline service', () async {
      final (svc: svc, db: db, mgr: mgr) = await makeOfflineService();
      addTearDown(() async {
        svc.dispose();
        mgr.dispose();
        await db.close();
      });

      final player = _FakePlayer(position: const Duration(seconds: 12), duration: const Duration(seconds: 60));
      final tracker = PlaybackProgressTracker(
        client: null,
        metadata: _meta(ratingKey: '42', serverId: ServerId('srv')),
        player: player,
        isOffline: true,
        offlineWatchService: svc,
      );
      addTearDown(tracker.dispose);

      await tracker.sendProgress('playing');

      // Local DB now has a progress row for srv:42.
      final action = await db.getLatestWatchAction('srv:42');
      expect(action, isNotNull);
      expect(action!.actionType, 'progress');
      expect(action.viewOffset, 12000); // 12s in ms
      expect(action.duration, 60000);
    });

    test('does not queue offline playing progress before playback output is ready', () async {
      final (svc: svc, db: db, mgr: mgr) = await makeOfflineService();
      addTearDown(() async {
        svc.dispose();
        mgr.dispose();
        await db.close();
      });

      final player = _FakePlayer(position: const Duration(seconds: 12), duration: const Duration(seconds: 60));
      var ready = false;
      final tracker = PlaybackProgressTracker(
        client: null,
        metadata: _meta(ratingKey: '42', serverId: ServerId('srv')),
        player: player,
        isOffline: true,
        offlineWatchService: svc,
        canReportPlayback: () => ready,
      );
      addTearDown(tracker.dispose);

      await tracker.sendProgress('playing');
      expect(await db.getLatestWatchAction('srv:42'), isNull);

      ready = true;
      await tracker.sendProgress('playing');
      expect(await db.getLatestWatchAction('srv:42'), isNotNull);
    });

    test('offline + null serverId is a no-op (does NOT throw, does NOT queue)', () async {
      final (svc: svc, db: db, mgr: mgr) = await makeOfflineService();
      addTearDown(() async {
        svc.dispose();
        mgr.dispose();
        await db.close();
      });

      final player = _FakePlayer(position: const Duration(seconds: 5), duration: const Duration(seconds: 60));
      final tracker = PlaybackProgressTracker(
        client: null,
        metadata: _meta(ratingKey: '42', serverId: null), // <— no serverId
        player: player,
        isOffline: true,
        offlineWatchService: svc,
      );
      addTearDown(tracker.dispose);

      await tracker.sendProgress('playing');
      expect(await svc.getPendingSyncCount(), 0);
    });
  });

  group('WatchStateNotifier event on "stopped"', () {});

  group('periodic tracking', () {
    test('coalesces timer ticks while a progress report is in flight', () {
      fakeAsync((async) {
        final client = _DelayedProgressClient();
        final player = _FakePlayer(position: const Duration(seconds: 5), duration: const Duration(seconds: 100));
        final tracker = PlaybackProgressTracker(
          client: client,
          metadata: _meta(),
          player: player,
          isOffline: false,
          updateInterval: const Duration(seconds: 1),
        );

        tracker.startTracking();
        async.flushMicrotasks();
        expect(client.updateProgressCalls, hasLength(1));

        player.position = const Duration(seconds: 10);
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(client.progressAttempts, [10000]);

        player.position = const Duration(seconds: 20);
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        player.position = const Duration(seconds: 30);
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(client.progressAttempts, [10000]);

        client.progressGates.first.complete();
        async.flushMicrotasks();
        expect(client.progressAttempts, [10000, 30000]);

        client.progressGates.last.complete();
        async.flushMicrotasks();
        expect(client.updateProgressCalls.map((call) => call.time), [5000, 10000, 30000]);

        tracker.dispose();
      });
    });

    test('backs off by one then two ticks and resumes after success', () {
      fakeAsync((async) {
        final client = _FailingProgressClient(failuresRemaining: 2);
        final player = _FakePlayer(position: const Duration(seconds: 5), duration: const Duration(seconds: 100));
        final tracker = PlaybackProgressTracker(
          client: client,
          metadata: _meta(),
          player: player,
          isOffline: false,
          updateInterval: const Duration(seconds: 1),
        );

        tracker.startTracking();
        async.flushMicrotasks();
        expect(client.updateProgressCalls, hasLength(1));

        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(client.progressAttempts, 1);

        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(client.progressAttempts, 1);

        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(client.progressAttempts, 2);

        async.elapse(const Duration(seconds: 2));
        async.flushMicrotasks();
        expect(client.progressAttempts, 2);

        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(client.progressAttempts, 3);
        expect(client.updateProgressCalls, hasLength(2));

        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(client.progressAttempts, 4);
        expect(client.updateProgressCalls, hasLength(3));

        tracker.dispose();
      });
    });
  });

  group('server-side session termination (#1916)', () {
    test('terminated paused session sends one final stop, goes silent, and re-opens on resume', () {
      fakeAsync((async) {
        final client = _TerminatingProgressClient();
        final player = _FakePlayer(position: const Duration(seconds: 5), duration: const Duration(seconds: 100));
        var pausedKeepalives = 0;
        final tracker = PlaybackProgressTracker(
          client: client,
          metadata: _meta(),
          player: player,
          isOffline: false,
          updateInterval: const Duration(seconds: 1),
          onPausedKeepalive: () async => pausedKeepalives++,
        );

        tracker.startTracking();
        async.flushMicrotasks();
        player.playing = false;
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(client.updateProgressCalls.map((call) => call.state), ['playing', 'paused']);
        expect(pausedKeepalives, 1);

        // The server answers the next paused heartbeat with a termination:
        // the tracker closes the session with one stop at the current
        // playhead instead of retrying/queueing.
        client.terminateNextProgress = true;
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(client.updateProgressCalls.map((call) => call.state), ['playing', 'paused', 'stopped']);
        expect(client.updateProgressCalls.last.time, 5000);

        // Continued pause: no heartbeats re-registering the zombie session and
        // no transcode keepalives. (The keepalive count includes the detection
        // tick, whose ping raced the not-yet-latched termination.)
        async.elapse(const Duration(seconds: 5));
        async.flushMicrotasks();
        expect(client.updateProgressCalls, hasLength(3));
        expect(pausedKeepalives, 2);

        // Unpause: real consumption again — a fresh session opens with a new
        // started report, immediately (a failure-style backoff would skip
        // this tick).
        player.playing = true;
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(client.reportKinds, [
          PlaybackReportKind.started,
          PlaybackReportKind.progress,
          PlaybackReportKind.progress, // the terminated attempt
          PlaybackReportKind.stopped,
          PlaybackReportKind.started, // fresh session
        ]);

        // The new session pauses normally: heartbeats and keepalives resume.
        player.playing = false;
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(client.updateProgressCalls.last.state, 'paused');
        expect(pausedKeepalives, 3);

        tracker.dispose();
      });
    });

    test('terminated while playing: buffered playback keeps the session closed until the viewer resumes', () {
      fakeAsync((async) {
        final client = _TerminatingProgressClient();
        final player = _FakePlayer(position: const Duration(seconds: 5), duration: const Duration(seconds: 100));
        final tracker = PlaybackProgressTracker(
          client: client,
          metadata: _meta(),
          player: player,
          isOffline: false,
          updateInterval: const Duration(seconds: 1),
        );

        tracker.startTracking();
        async.flushMicrotasks();

        // An admin stop lands on a playing heartbeat.
        client.terminateNextProgress = true;
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(tracker.stoppedByServer, isTrue);

        // Buffered playback carries on; its heartbeats must not re-open the
        // session the admin just ended.
        player.position = const Duration(seconds: 30);
        async.elapse(const Duration(seconds: 5));
        async.flushMicrotasks();
        expect(client.reportKinds, [
          PlaybackReportKind.started,
          PlaybackReportKind.progress, // the terminated attempt
          PlaybackReportKind.stopped,
        ]);
        expect(tracker.stoppedByServer, isTrue);

        // A pause and resume is a person at the screen: a fresh session opens.
        player.playing = false;
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        player.playing = true;
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(client.reportKinds.last, PlaybackReportKind.started);
        expect(tracker.stoppedByServer, isFalse);

        tracker.dispose();
      });
    });

    test('the terminal report after a termination records where playback ended and marks the item watched', () async {
      final client = _TerminatingProgressClient();
      final player = _FakePlayer(position: const Duration(seconds: 50), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(client: client, metadata: _meta(), player: player, isOffline: false);
      addTearDown(tracker.dispose);

      await tracker.sendProgress('playing');
      await pumpEventQueue();
      client.terminateNextProgress = true;
      await tracker.sendProgress('playing');
      await pumpEventQueue();

      // Buffered playback runs to the end with nobody touching it.
      player.position = const Duration(seconds: 100);
      await tracker.sendProgress('playing');
      await tracker.sendStoppedProgressOnce(positionOverride: const Duration(seconds: 100));
      await pumpEventQueue();

      expect(client.updateProgressCalls.map((call) => (call.state, call.time)), [
        ('playing', 50000),
        ('stopped', 50000),
        ('stopped', 100000),
      ]);
      expect(client.markWatchedCalls, ['42']);
      // Finishing the item is not a viewer action: the next item still waits
      // for a person.
      expect(tracker.stoppedByServer, isTrue);
    });

    test('termination is not a report failure: nothing is queued for offline replay', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final mgr = MultiServerManager();
      final svc = OfflineWatchSyncService(database: db, serverManager: mgr);
      addTearDown(() async {
        svc.dispose();
        mgr.dispose();
        await db.close();
      });

      final client = _TerminatingProgressClient();
      final player = _FakePlayer(position: const Duration(seconds: 10), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(
        client: client,
        metadata: _meta(ratingKey: '42', serverId: ServerId('srv')),
        player: player,
        isOffline: false,
        offlineWatchService: svc,
        queueOnOnlineFailure: true,
      );
      addTearDown(tracker.dispose);

      await tracker.sendProgress('playing');
      await pumpEventQueue();
      client.terminateNextProgress = true;
      await tracker.sendProgress('paused');
      await pumpEventQueue();

      expect(client.updateProgressCalls.map((call) => call.state), ['playing', 'stopped']);
      expect(await svc.getPendingSyncCount(), 0);
    });
  });

  group('lifecycle', () {});

  // A report-derived crossing writes an unacknowledged overlay patch, which the
  // store never suppresses. Unless the settled server-side watch promotes it,
  // it pins `watched` for the rest of the session and no refresh can clear it.
  group('watched-patch promotion', () {
    List<WatchPatchId> listenForPromotions() {
      final seen = <WatchPatchId>[];
      final sub = WatchPatchPromotionNotifier().stream.listen((p) => seen.add(p.patchId));
      addTearDown(sub.cancel);
      return seen;
    }

    /// Watched events prove the crossing actually latched and created a patch,
    /// so a "did not promote" assertion cannot pass vacuously.
    List<WatchStateEvent> listenForWatchedEvents() {
      final seen = <WatchStateEvent>[];
      final sub = WatchStateNotifier().stream.listen((e) {
        if (e.changeType == WatchStateChangeType.watched) seen.add(e);
      });
      addTearDown(sub.cancel);
      return seen;
    }

    test('a delivered stop promotes the crossing on a backend that marks on stop', () async {
      final promotions = listenForPromotions();
      final client = _StopMarksWatchedClient();
      final player = _FakePlayer(position: const Duration(seconds: 95), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(client: client, metadata: _meta(), player: player, isOffline: false);
      addTearDown(tracker.dispose);

      // A MediaBrowser stop only counts for a session the server opened.
      await tracker.sendProgress('playing');
      await tracker.sendProgress('stopped');
      await Future<void>.delayed(Duration.zero);

      expect(promotions, hasLength(1));
      // The #1287 contract is unchanged: still no explicit mark.
      expect(client.markWatchedCalls, isEmpty);
    });

    test('a MediaBrowser stop for a session that never opened does not promote', () async {
      // Jellyfin drops a stop for a session it never opened, so the watch it
      // would have recorded never happened and the patch is still owed.
      final promotions = listenForPromotions();
      final watched = listenForWatchedEvents();
      final client = _StopMarksWatchedClient();
      final player = _FakePlayer(position: const Duration(seconds: 95), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(
        client: client,
        metadata: testMediaItem(
          id: '42',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.movie,
          serverId: ServerId('srv'),
        ),
        player: player,
        isOffline: false,
      );
      addTearDown(tracker.dispose);

      await tracker.sendProgress('stopped');
      await Future<void>.delayed(Duration.zero);

      // The crossing latched locally, so there is a patch to leave owed.
      expect(watched, hasLength(1));
      expect(promotions, isEmpty);
    });

    test('a MediaBrowser stop into an opened session promotes', () async {
      final promotions = listenForPromotions();
      final client = _StopMarksWatchedClient();
      final player = _FakePlayer(position: const Duration(seconds: 10), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(
        client: client,
        metadata: testMediaItem(
          id: '42',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.movie,
          serverId: ServerId('srv'),
        ),
        player: player,
        isOffline: false,
      );
      addTearDown(tracker.dispose);

      await tracker.sendProgress('playing');
      player.position = const Duration(seconds: 95);
      await tracker.sendProgress('stopped');
      await Future<void>.delayed(Duration.zero);

      expect(promotions, hasLength(1));
    });

    test('a failed explicit mark leaves the patch owed', () async {
      final promotions = listenForPromotions();
      final watched = listenForWatchedEvents();
      final client = _ScrobblePreciseClient(thresholdPercent: 90, failScrobbleFirstTime: true);
      final player = _FakePlayer(position: const Duration(seconds: 95), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(client: client, metadata: _meta(), player: player, isOffline: false);
      addTearDown(tracker.dispose);

      await tracker.sendProgress('stopped');
      await Future<void>.delayed(Duration.zero);

      // The crossing latched locally, so there is a patch to leave owed.
      expect(watched, hasLength(1));
      // The write never landed, so nothing may retire the local patch.
      expect(promotions, isEmpty);
    });

    test('a re-armed session does not promote off the previous stop', () async {
      final promotions = listenForPromotions();
      final client = _StopMarksWatchedClient();
      final player = _FakePlayer(position: const Duration(seconds: 10), duration: const Duration(seconds: 100));
      final tracker = PlaybackProgressTracker(
        client: client,
        metadata: testMediaItem(
          id: '42',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.movie,
          serverId: ServerId('srv'),
        ),
        player: player,
        isOffline: false,
      );
      addTearDown(tracker.dispose);

      await tracker.sendProgress('playing');
      player.position = const Duration(seconds: 95);
      await tracker.sendProgress('stopped');
      await Future<void>.delayed(Duration.zero);
      expect(promotions, hasLength(1));

      // A new server-side session must earn its own delivered stop.
      tracker.resumeAfterStoppedReport();
      await Future<void>.delayed(Duration.zero);
      expect(promotions, hasLength(1));
    });
  });
}
