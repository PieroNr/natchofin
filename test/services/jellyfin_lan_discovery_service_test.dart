import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_browser_dialect.dart';
import 'package:natchofin/services/jellyfin_lan_discovery_service.dart';
import 'package:natchofin/utils/udp_broadcast_sockets.dart';

void main() {
  group('JellyfinLanDiscoveryService', () {
    test('parses Jellyfin UDP discovery responses', () {
      final server = JellyfinLanDiscoveryService.parseDiscoveryResponse(
        utf8.encode(jsonEncode({'Address': 'http://192.168.1.20:8096/', 'Id': 'srv-1', 'Name': 'Home'})),
        dialect: MediaBrowserDialect.jellyfin,
      );

      expect(server, isNotNull);
      expect(server!.address, 'http://192.168.1.20:8096');
      expect(server.id, 'srv-1');
      expect(server.name, 'Home');
      expect(server.dialect, MediaBrowserDialect.jellyfin);
    });

    test('does not expand bare discovery addresses while parsing', () {
      final server = JellyfinLanDiscoveryService.parseDiscoveryResponse(
        utf8.encode(jsonEncode({'Address': '192.168.1.20', 'Id': 'srv-1', 'Name': 'Home'})),
        dialect: MediaBrowserDialect.jellyfin,
      );

      expect(server?.address, '192.168.1.20');
    });

    test('ignores malformed discovery responses', () {
      expect(
        JellyfinLanDiscoveryService.parseDiscoveryResponse(
          utf8.encode('not json'),
          dialect: MediaBrowserDialect.jellyfin,
        ),
        isNull,
      );
      expect(
        JellyfinLanDiscoveryService.parseDiscoveryResponse(
          utf8.encode(jsonEncode({'Address': 'http://x'})),
          dialect: MediaBrowserDialect.jellyfin,
        ),
        isNull,
      );
    });

    test('listenDatagrams receives queued loopback datagrams', () async {
      final receiver = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      final sender = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      final received = <String>[];
      final subscription = receiver.listenDatagrams(
        (datagram) => received.add(utf8.decode(datagram.data)),
        debugLabel: 'JellyfinLanDiscoveryService test',
      );

      try {
        sender.send(utf8.encode('one'), InternetAddress.loopbackIPv4, receiver.port);
        sender.send(utf8.encode('two'), InternetAddress.loopbackIPv4, receiver.port);

        await _waitFor(() => received.length >= 2);

        expect(received, containsAll(['one', 'two']));
      } finally {
        await subscription.cancel();
        receiver.close();
        sender.close();
      }
    });

    test('UdpBroadcastSocketSet close cancels owned datagram listeners and closes every socket', () async {
      final socketSet = await UdpBroadcastSockets.bind();
      socketSet.listen((_) {}, debugLabel: 'JellyfinLanDiscoveryService test');

      await socketSet.close();

      // A closed RawDatagramSocket drops sends (returns 0 bytes) instead of
      // transmitting; every socket in the set must be in that state.
      for (final socket in socketSet.sockets) {
        expect(socket.send(utf8.encode('ping'), InternetAddress.loopbackIPv4, 9), 0);
      }
    });
  });
}

Future<void> _waitFor(bool Function() condition) async {
  for (var i = 0; i < 50; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Timed out waiting for condition');
}
