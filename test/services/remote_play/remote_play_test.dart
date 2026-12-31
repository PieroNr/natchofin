import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/services/remote_play/remote_play.dart';

void main() {
  group('ordres reçus par la télé', () {
    test('« Lire » donne les titres et le point de départ', () {
      final request = parseRemoteFrame('Play', {
        'ItemIds': ['abc', 'def'],
        'StartPositionTicks': 1234560000,
        'PlayCommand': 'PlayNow',
      });
      expect(request, isA<RemotePlayRequest>());
      request as RemotePlayRequest;
      expect(request.itemIds, ['abc', 'def']);
      expect(request.start, const Duration(seconds: 123, milliseconds: 456));
    });

    test('« Lire ensuite » et une liste vide sont ignorés', () {
      expect(
        parseRemoteFrame('Play', {
          'ItemIds': ['abc'],
          'PlayCommand': 'PlayNext',
        }),
        isNull,
      );
      expect(parseRemoteFrame('Play', {'ItemIds': <String>[], 'PlayCommand': 'PlayNow'}), isNull);
    });

    test('les commandes de lecture, avec la position d’un saut', () {
      final seek = parseRemoteFrame('Playstate', {'Command': 'Seek', 'SeekPositionTicks': 600000000});
      expect(seek, const RemotePlaystate(RemotePlaystateCommand.seek, position: Duration(seconds: 60)));
      expect(
        parseRemoteFrame('Playstate', {'Command': 'Unpause'}),
        const RemotePlaystate(RemotePlaystateCommand.unpause),
      );
      expect(parseRemoteFrame('Playstate', {'Command': 'Seek'}), isNull);
      expect(parseRemoteFrame('Playstate', {'Command': 'Inconnue'}), isNull);
      expect(parseRemoteFrame('LibraryChanged', {}), isNull);
    });
  });

  group('écrans proposés au téléphone', () {
    Map<String, Object?> session(String id, {String device = 'tv', bool remote = true, Object? playing}) => {
      'Id': id,
      'DeviceId': device,
      'DeviceName': 'Salon $id',
      'Client': 'Natchofin Android TV',
      'SupportsRemoteControl': remote,
      'PlayableMediaTypes': ['Video', 'Audio'],
      if (playing != null) 'NowPlayingItem': playing,
      'PlayState': {'PositionTicks': 300000000, 'IsPaused': true},
    };

    test('seuls les autres appareils pilotables qui lisent la vidéo', () {
      final screens = parseRemoteScreens([
        session('a'),
        session('b', device: 'moi'),
        session('c', remote: false),
        {
          ...session('d'),
          'PlayableMediaTypes': ['Audio'],
        },
        'pas une session',
      ], ownDeviceId: 'moi');
      expect(screens.map((s) => s.id), ['a']);
      expect(screens.single.name, 'Salon a');
    });

    test('l’état de lecture d’un écran', () {
      final state = parseRemoteScreenState(
        session('a', playing: {'Id': 'x', 'Name': 'Chihiro', 'RunTimeTicks': 72000000000}),
      );
      expect(state, (
        itemId: 'x',
        title: 'Chihiro',
        position: const Duration(seconds: 30),
        duration: const Duration(hours: 2),
        paused: true,
      ));
      expect(parseRemoteScreenState(session('a')), isNull);
    });
  });
}
