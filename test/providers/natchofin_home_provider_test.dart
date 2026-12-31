import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/providers/natchofin_home_provider.dart';

import '../test_helpers/media_items.dart';

void main() {
  final now = DateTime.utc(2026, 12, 31, 12);
  int daysAgo(int d) => now.subtract(Duration(days: d)).millisecondsSinceEpoch ~/ 1000;
  final known = {NewEpisodesRegistry.keyOf('srv', 'show-1')};

  test('une série suivie qui a reçu des épisodes porte « Nouveaux épisodes »', () {
    final show = testMediaItem(id: 'show-1', kind: MediaKind.show, serverId: 'srv', viewedLeafCount: 3);
    expect(NewEpisodesRegistry.badgeFor(show, known, now: now), NewEpisodesBadge.series);
    expect(NewEpisodesRegistry.badgeFor(show, const {}, now: now), isNull);
  });

  test('le prochain épisode pas commencé porte « Nouvel épisode », pas un épisode entamé', () {
    final next = testMediaItem(id: 'e', kind: MediaKind.episode, serverId: 'srv', grandparentId: 'show-1');
    final started = testMediaItem(
      id: 'e2',
      kind: MediaKind.episode,
      serverId: 'srv',
      grandparentId: 'show-1',
      viewOffsetMs: 60000,
    );
    expect(NewEpisodesRegistry.badgeFor(next, known, now: now), NewEpisodesBadge.episode);
    expect(NewEpisodesRegistry.badgeFor(started, known, now: now), isNull);
  });

  test('un film ou une série arrivés cette semaine et jamais vus sont « Nouveau »', () {
    expect(
      NewEpisodesRegistry.badgeFor(
        testMediaItem(id: 'm', addedAt: daysAgo(2)),
        const {},
        now: now,
      ),
      NewEpisodesBadge.newTitle,
    );
    expect(
      NewEpisodesRegistry.badgeFor(
        testMediaItem(id: 'm', addedAt: daysAgo(9)),
        const {},
        now: now,
      ),
      isNull,
    );
    expect(
      NewEpisodesRegistry.badgeFor(
        testMediaItem(id: 'm', addedAt: daysAgo(2), viewCount: 1),
        const {},
        now: now,
      ),
      isNull,
    );
    final freshShow = testMediaItem(id: 's', kind: MediaKind.show, addedAt: daysAgo(1), viewedLeafCount: 0);
    expect(NewEpisodesRegistry.badgeFor(freshShow, const {}, now: now), NewEpisodesBadge.newTitle);
  });
}
