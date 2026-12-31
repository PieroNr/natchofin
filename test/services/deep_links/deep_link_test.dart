import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/ids.dart';
import 'package:natchofin/models/livetv_channel.dart';
import 'package:natchofin/profiles/profile.dart';
import 'package:natchofin/screens/video_player/live_tv_session_args.dart';
import 'package:natchofin/services/deep_links/deep_link.dart';

LiveTvChannel _channel(String key, {String? identifier, String? number, String? callSign}) =>
    LiveTvChannel(key: key, identifier: identifier, number: number, callSign: callSign, hd: false);

Profile _local(String id, String name) => Profile.local(id: id, displayName: name, createdAt: DateTime(2026));

void main() {
  group('DeepLink.tryParse', () {
    test('ignores links meant for Natchofin', () {
      expect(DeepLink.tryParse('plezy://play?server=abc123&id=42'), isNull);
      expect(DeepLink.tryParse('plezy://open'), isNull);
    });

    test('reads an item on a server, of any backend', () {
      final link = DeepLink.tryParse('natchofin://play?server=abc123&id=42&mode=shuffle&profile=Kids') as PlayLink;
      expect(link.target, ItemPlayTarget(serverId: ServerId('abc123'), itemId: '42'));
      expect(link.mode, PlayMode.shuffle);
      expect(link.profile, 'Kids');
    });

    test('reads the launcher shelf content id', () {
      final link = DeepLink.tryParse('natchofin://play?content_id=natchofin_abc123_42') as PlayLink;
      expect(link.target, ItemPlayTarget(serverId: ServerId('abc123'), itemId: '42'));
      expect(link.mode, PlayMode.next);
    });

    test('reads a live channel', () {
      final link = DeepLink.tryParse('natchofin://live?channel=4.1&server=abc123&start=beginning') as LiveLink;
      expect(link.channel, '4.1');
      expect(link.serverId, 'abc123');
      expect(link.startPosition, LiveTvStartPosition.beginning);
      expect((DeepLink.tryParse('natchofin://live?channel=KNTV')! as LiveLink).startPosition, LiveTvStartPosition.ask);
      expect(
        (DeepLink.tryParse('natchofin://live?channel=4&start=live')! as LiveLink).startPosition,
        LiveTvStartPosition.live,
      );
    });

    test('reads open with and without a profile', () {
      expect((DeepLink.tryParse('natchofin://open')! as OpenLink).profile, isNull);
      expect((DeepLink.tryParse('natchofin://open?profile=%20Kids%20')! as OpenLink).profile, 'Kids');
      expect(DeepLink.tryParse('NATCHOFIN://OPEN'), isA<OpenLink>());
    });

    test('keeps an external player return link whole', () {
      const url = 'natchofin://external-player/success/s1?position=12.5&duration=1420.016';
      final link = DeepLink.tryParse(url) as ExternalPlayerReturnLink;
      expect(link.uri.toString(), url);
    });
  });

  group('LiveLink.selectChannel', () {
    final channels = [
      _channel('k1', identifier: '004.1', number: '4.1', callSign: 'KNTVDT'),
      _channel('k2', identifier: '011.1', number: '11.1', callSign: 'KNTVDT2'),
      _channel('k3', identifier: '036.1', number: '4.1', callSign: 'KICU'),
    ];

    LiveTvChannel? select(String channel) => LiveLink(channel: channel).selectChannel(channels);

    test('matches key, identifier, unique number and case-insensitive call sign', () {
      expect(select('k2')?.key, 'k2');
      expect(select('036.1')?.key, 'k3');
      expect(select('11.1')?.key, 'k2');
      expect(select('kntvdt')?.key, 'k1');
    });

    test('returns null for ambiguous or unknown channels', () {
      expect(select('4.1'), isNull);
      expect(select('999'), isNull);
    });
  });

  group('resolveLinkProfile', () {
    final max = _local('local-max', 'Max');
    final kids = _local('local-1', 'Kids');
    final leo = _local('local-leo', 'Leo');

    test('an id beats a display name that happens to equal it', () {
      final named = _local('local-2', 'local-1');
      expect(resolveLinkProfile([named, kids], 'local-1'), kids);
    });

    test('returns null for an unknown or ambiguous reference', () {
      expect(resolveLinkProfile([max, kids], 'Nobody'), isNull);
      expect(resolveLinkProfile([kids, _local('local-3', 'KIDS')], 'kids'), isNull);
    });

    test('generated references resolve to the same profile', () {
      final profiles = [max, kids, leo];
      for (final profile in profiles) {
        expect(resolveLinkProfile(profiles, linkProfileRef(profile)), profile);
      }
    });
  });
}
