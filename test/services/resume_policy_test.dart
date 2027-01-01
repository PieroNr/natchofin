import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_item.dart';
import 'package:natchofin/services/resume_policy.dart';

void main() {
  final now = DateTime(2027, 1, 1, 12);
  int secondsAgo(Duration d) => now.subtract(d).millisecondsSinceEpoch ~/ 1000;
  MediaItem item({required int offsetMin, int durationMin = 120, Duration idle = const Duration(days: 1)}) =>
      MediaItem.fromJson({
        'id': 'x',
        'backend': 'jellyfin',
        'kind': 'movie',
        'title': 'Film',
        'viewOffsetMs': offsetMin * 60000,
        'durationMs': durationMin * 60000,
        'lastViewedAt': secondsAgo(idle),
      });

  test('un arrêt avant 3 minutes ne laisse pas de reprise', () {
    expect(ResumePolicy.stopPosition(const Duration(minutes: 1)), Duration.zero);
    expect(ResumePolicy.stopPosition(const Duration(minutes: 12)), const Duration(minutes: 12));
  });

  test('une reprise de moins de 3 minutes sort de la rangée', () {
    expect(ResumePolicy.keepInContinueWatching(item(offsetMin: 2, durationMin: 22), now), isFalse);
  });

  test('un film récent, même à peine commencé, reste', () {
    expect(ResumePolicy.keepInContinueWatching(item(offsetMin: 10), now), isTrue);
  });

  test('un film à peine commencé et délaissé depuis 30 jours sort', () {
    expect(ResumePolicy.keepInContinueWatching(item(offsetMin: 10, idle: const Duration(days: 40)), now), isFalse);
  });

  test('un film bien entamé reste même après longtemps', () {
    expect(ResumePolicy.keepInContinueWatching(item(offsetMin: 60, idle: const Duration(days: 90)), now), isTrue);
  });
}
