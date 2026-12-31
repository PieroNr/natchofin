import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/media/media_item.dart';
import 'package:natchofin/media/media_browser_dialect.dart';
import 'package:natchofin/media/media_item_labels.dart';
import 'package:natchofin/media/media_kind.dart';

void main() {
  MediaItem item({
    MediaKind kind = MediaKind.movie,
    String? grandparentTitle,
    int? parentIndex,
    int? index,
    int? year,
  }) => MediaItem.jellyfin(
    dialect: MediaBrowserDialect.jellyfin,
    id: 'item',
    kind: kind,
    grandparentTitle: grandparentTitle,
    parentIndex: parentIndex,
    index: index,
    year: year,
  );

  test('formats episodes with show and season/episode numbers', () {
    expect(
      formatQueueItemSubtitle(item(kind: MediaKind.episode, grandparentTitle: 'Show', parentIndex: 2, index: 3)),
      'Show \u00b7 S2E3',
    );
  });

  test('falls back through show, year, then media kind', () {
    expect(formatQueueItemSubtitle(item(grandparentTitle: 'Show')), 'Show');
    expect(formatQueueItemSubtitle(item(year: 2026)), '2026');
    expect(formatQueueItemSubtitle(item()), t.common.mediaKind.movie);
  });
}
