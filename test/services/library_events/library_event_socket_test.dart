import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/ids.dart';
import 'package:plezy/media/library_change_event.dart';
import 'package:plezy/media/media_browser_dialect.dart';
import 'package:plezy/services/library_events/media_browser_library_event_socket.dart';
import 'package:plezy/services/remote_play/remote_play.dart';

/// Ephemeral loopback websocket server standing in for a media server's
/// notification endpoint. Real protocol boundary, torn down unconditionally.
class _NotificationServer {
  _NotificationServer._(this._server);

  final HttpServer _server;
  final List<WebSocket> sockets = [];
  final List<Uri> requestUris = [];
  final List<Map<String, dynamic>> received = [];
  final _connections = StreamController<WebSocket>.broadcast();

  String get baseUrl => 'http://${_server.address.address}:${_server.port}';

  static Future<_NotificationServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final notification = _NotificationServer._(server);
    server.listen((request) async {
      notification.requestUris.add(request.uri);
      final socket = await WebSocketTransformer.upgrade(request);
      notification.sockets.add(socket);
      socket.listen((data) {
        notification.received.add((jsonDecode(data as String) as Map).cast<String, dynamic>());
      }, onDone: socket.close);
      notification._connections.add(socket);
    });
    return notification;
  }

  /// The next socket to connect (or an already-connected one).
  Future<WebSocket> nextConnection() async {
    if (sockets.isNotEmpty) return sockets.last;
    return _connections.stream.first;
  }

  void send(WebSocket socket, Map<String, dynamic> message) => socket.add(jsonEncode(message));

  Future<void> close() async {
    for (final socket in sockets) {
      await socket.close();
    }
    await _server.close(force: true);
    await _connections.close();
  }
}

/// LibraryChanged as captured from Jellyfin 10.11 / Emby 4.9.5.
const _libraryChangedFrame = {
  'MessageType': 'LibraryChanged',
  'Data': {
    'FoldersAddedTo': ['ba9c5cad4ccd875366bf54fd50e04928'],
    'FoldersRemovedFrom': <String>[],
    'ItemsAdded': ['6f91bbba468dfbb00984986c4e5d0a74'],
    'ItemsRemoved': <String>[],
    'ItemsUpdated': <String>[],
    'CollectionFolders': ['f137a2dd21bbc1b99aa5c0f6bf02a805', '1071671e7bffa0532e930debee501d2e'],
    'IsEmpty': false,
  },
};

void main() {
  final servers = <_NotificationServer>[];
  final channels = <LibraryEventChannel>[];

  Future<_NotificationServer> startServer() async {
    final server = await _NotificationServer.start();
    servers.add(server);
    return server;
  }

  T track<T extends LibraryEventChannel>(T channel) {
    channels.add(channel);
    return channel;
  }

  tearDown(() async {
    for (final channel in channels) {
      channel.dispose();
    }
    channels.clear();
    for (final server in servers) {
      await server.close();
    }
    servers.clear();
  });

  MediaBrowserLibraryEventSocket mediaBrowserSocket(
    _NotificationServer server, {
    MediaBrowserDialect dialect = MediaBrowserDialect.jellyfin,
    Future<void> Function()? registerCapabilities,
  }) => track(
    MediaBrowserLibraryEventSocket(
      serverId: ServerId('mb_1'),
      dialect: dialect,
      baseUrl: () => server.baseUrl,
      accessToken: 'access-1',
      deviceId: 'device-1',
      registerCapabilities: registerCapabilities,
      debounce: const Duration(milliseconds: 100),
      retryBaseDelay: const Duration(milliseconds: 50),
    ),
  );

  group('MediaBrowserLibraryEventSocket', () {
    test('connects to the dialect path and answers ForceKeepAlive', () async {
      final server = await startServer();
      final channel = mediaBrowserSocket(server);
      channel.start();
      final socket = await server.nextConnection();

      expect(server.requestUris.single.path, '/socket');
      expect(server.requestUris.single.queryParameters, containsPair('ApiKey', 'access-1'));
      expect(server.requestUris.single.queryParameters.containsKey('api_key'), isFalse);
      expect(server.requestUris.single.queryParameters, containsPair('deviceId', 'device-1'));

      server.send(socket, {'MessageId': 'x', 'Data': 60, 'MessageType': 'ForceKeepAlive'});
      await _waitFor(() => server.received.any((m) => m['MessageType'] == 'KeepAlive'));
    });

    test('maps LibraryChanged to a coalesced event', () async {
      final server = await startServer();
      final channel = mediaBrowserSocket(server);
      channel.start();
      final socket = await server.nextConnection();

      server.send(socket, _libraryChangedFrame);

      final event = await channel.events.first.timeout(const Duration(seconds: 5));
      expect(event.serverId, 'mb_1');
      expect(event.itemsAdded, isTrue);
      expect(event.itemsRemoved, isFalse);
      expect(event.itemsUpdated, isFalse);
      expect(event.libraryIds, {'f137a2dd21bbc1b99aa5c0f6bf02a805', '1071671e7bffa0532e930debee501d2e'});
    });

    test('a LibraryChanged without CollectionFolders widens the window to the whole server', () async {
      final server = await startServer();
      final channel = mediaBrowserSocket(server);
      final events = <LibraryChangeEvent>[];
      channel.events.listen(events.add);
      channel.start();
      final socket = await server.nextConnection();

      server.send(socket, _libraryChangedFrame);
      await channel.events.first.timeout(const Duration(seconds: 5));

      // Jellyfin derives CollectionFolders from each item's top parent; an
      // update outside any collection folder names items but no folder.
      server.send(socket, {
        'MessageType': 'LibraryChanged',
        'Data': {
          'FoldersAddedTo': <String>[],
          'FoldersRemovedFrom': <String>[],
          'ItemsAdded': <String>[],
          'ItemsRemoved': <String>[],
          'ItemsUpdated': ['6f91bbba468dfbb00984986c4e5d0a74'],
          'CollectionFolders': <String>[],
          'IsEmpty': false,
        },
      });
      server.send(socket, _libraryChangedFrame);

      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(events, hasLength(2));
      expect(events[1].targetsWholeServer, isTrue);
      expect(events[1].itemsAdded, isTrue);
      expect(events[1].itemsUpdated, isTrue);
    });

    test('LibraryChanged removals carry the removed item ids', () async {
      final server = await startServer();
      final channel = mediaBrowserSocket(server);
      channel.start();
      final socket = await server.nextConnection();

      server.send(socket, {
        'MessageType': 'LibraryChanged',
        'Data': {
          'FoldersAddedTo': <String>[],
          'FoldersRemovedFrom': <String>[],
          'ItemsAdded': <String>[],
          'ItemsRemoved': ['b44f297fb12dbc4dad50bb49f8475520', '6f91bbba468dfbb00984986c4e5d0a74'],
          'ItemsUpdated': <String>[],
          'CollectionFolders': ['f137a2dd21bbc1b99aa5c0f6bf02a805'],
          'IsEmpty': false,
        },
      });

      final event = await channel.events.first.timeout(const Duration(seconds: 5));
      expect(event.itemsRemoved, isTrue);
      expect(event.removedItemIds, {'b44f297fb12dbc4dad50bb49f8475520', '6f91bbba468dfbb00984986c4e5d0a74'});
    });

    test('an empty LibraryChanged emits nothing', () async {
      final server = await startServer();
      final channel = mediaBrowserSocket(server);
      final events = <LibraryChangeEvent>[];
      channel.events.listen(events.add);
      channel.start();
      final socket = await server.nextConnection();

      server.send(socket, {
        'MessageType': 'LibraryChanged',
        'Data': {
          'FoldersAddedTo': <String>[],
          'FoldersRemovedFrom': <String>[],
          'ItemsAdded': <String>[],
          'ItemsRemoved': <String>[],
          'ItemsUpdated': <String>[],
          'CollectionFolders': <String>[],
          'IsEmpty': true,
        },
      });

      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(events, isEmpty);
    });

    test('Emby registers capabilities before every connect; Jellyfin only when it is given one (a TV)', () async {
      final server = await startServer();
      var registrations = 0;
      final emby = mediaBrowserSocket(
        server,
        dialect: MediaBrowserDialect.emby,
        registerCapabilities: () async => registrations++,
      );
      emby.start();
      final first = await server.nextConnection();
      expect(registrations, 1);
      expect(server.requestUris.single.path, '/embywebsocket');
      expect(server.requestUris.single.queryParameters, containsPair('api_key', 'access-1'));
      expect(server.requestUris.single.queryParameters.containsKey('ApiKey'), isFalse);

      // A drop re-registers on the reconnect attempt.
      await first.close();
      await _waitFor(() => registrations >= 2);
      emby.dispose();

      final jellyfinServer = await startServer();
      var jellyfinRegistrations = 0;
      final jellyfin = mediaBrowserSocket(jellyfinServer, registerCapabilities: () async => jellyfinRegistrations++);
      jellyfin.start();
      await jellyfinServer.nextConnection();
      expect(jellyfinRegistrations, 1);

      final plainServer = await startServer();
      mediaBrowserSocket(plainServer).start();
      await plainServer.nextConnection();
    });

    test('playback orders from the server reach the remote play receiver', () async {
      final server = await startServer();
      final received = <(ServerId, Object)>[];
      final receiver = RemotePlayReceiver.instance;
      receiver.onPlay = (serverId, request) => received.add((serverId, request));
      receiver.onPlaystate = (command) => received.add((ServerId('none'), command));
      addTearDown(
        () => receiver
          ..onPlay = null
          ..onPlaystate = null,
      );
      final channel = mediaBrowserSocket(server);
      channel.start();
      final socket = await server.nextConnection();
      server.send(socket, {
        'MessageType': 'Play',
        'Data': {
          'ItemIds': ['abc'],
          'PlayCommand': 'PlayNow',
          'StartPositionTicks': 50000000,
        },
      });
      server.send(socket, {
        'MessageType': 'Playstate',
        'Data': {'Command': 'Pause'},
      });
      await _waitFor(() => received.length == 2);
      expect(received[0].$1, ServerId('mb_1'));
      expect((received[0].$2 as RemotePlayRequest).itemIds, ['abc']);
      expect((received[0].$2 as RemotePlayRequest).start, const Duration(seconds: 5));
      expect(received[1].$2, const RemotePlaystate(RemotePlaystateCommand.pause));
    });

    test('a failing capabilities registration retries and then connects', () async {
      final server = await startServer();
      var registrations = 0;
      final channel = mediaBrowserSocket(
        server,
        dialect: MediaBrowserDialect.emby,
        registerCapabilities: () async {
          registrations++;
          if (registrations == 1) throw Exception('server busy');
        },
      );
      channel.start();
      await server.nextConnection();
      expect(registrations, 2, reason: 'first attempt failed, retry connected');
    });
  });
}

Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('condition not reached within 5s');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
