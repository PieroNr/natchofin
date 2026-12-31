import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/providers/playback_state_provider.dart';

void main() {
  group('PlaybackStateProvider', () {
    test('getNextEpisode reports unavailable with no active queue', () async {
      final p = PlaybackStateProvider();
      final next = await p.getNextEpisode('any-key');
      expect(next.status, QueueNavigationStatus.unavailable);
      expect(next.item, isNull);
      p.dispose();
    });

    test('getPreviousEpisode without queue mode returns null', () async {
      final p = PlaybackStateProvider();
      final previous = await p.getPreviousEpisode('any-key');
      expect(previous.status, QueueNavigationStatus.unavailable);
      expect(previous.item, isNull);
      p.dispose();
    });
  });
}
