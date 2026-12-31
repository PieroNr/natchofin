import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/utils/ready_ask_announcer.dart';

import '../test_helpers/media_items.dart';
import '../test_helpers/prefs.dart';

void main() {
  setUp(resetSharedPreferencesForTest);

  test('le premier passage note les demandes déjà prêtes sans les annoncer', () async {
    final dune = testMediaItem(id: 'dune', serverId: 's');
    expect(await ReadyAskAnnouncer.takeUnannounced([dune]), isEmpty);
    expect(await ReadyAskAnnouncer.takeUnannounced([dune]), isEmpty);
  });

  test('une demande arrivée ensuite est annoncée une seule fois', () async {
    final dune = testMediaItem(id: 'dune', serverId: 's');
    final heat = testMediaItem(id: 'heat', serverId: 's');
    await ReadyAskAnnouncer.takeUnannounced([dune]);
    expect((await ReadyAskAnnouncer.takeUnannounced([heat, dune])).map((i) => i.id), ['heat']);
    expect(await ReadyAskAnnouncer.takeUnannounced([heat, dune]), isEmpty);
  });
}
