import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_backend.dart';
import 'package:natchofin/media/primary_trailer.dart';

import '../test_helpers/media_items.dart';

void main() {
  final featurette = testMediaItem(id: 'featurette', raw: const {'ExtraType': 'Featurette'});
  final trailer = testMediaItem(id: 'trailer', raw: const {'ExtraType': 'Trailer'});

  test('picks the first extra classified as a trailer', () {
    expect(primaryTrailer(testMediaItem(id: 'movie'), [featurette, trailer])?.id, 'trailer');
  });

  test('reads MediaBrowser extra types and returns null without a trailer', () {
    final jellyfinTrailer = testMediaItem(
      id: 'jf-trailer',
      backend: MediaBackend.jellyfin,
      raw: const {'Type': 'Trailer'},
    );

    expect(primaryTrailer(testMediaItem(id: 'movie'), [featurette, jellyfinTrailer])?.id, 'jf-trailer');
    expect(primaryTrailer(testMediaItem(id: 'movie'), [featurette]), isNull);
  });
}
