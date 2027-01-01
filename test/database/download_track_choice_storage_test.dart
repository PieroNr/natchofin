import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/database/app_database.dart';
import 'package:natchofin/database/download_operations.dart';
import 'package:natchofin/media/ids.dart';
import 'package:natchofin/models/download_models.dart';

import '../test_helpers/download_fixtures.dart';

void main() {
  test('insertQueuedDownload stocke trackChoice et setTrackChoice le remplace', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await db.insertQueuedDownload(
      serverId: ServerId('srv'),
      ratingKey: 'ep-1',
      globalKey: 'srv:ep-1',
      type: 'episode',
      trackChoice: '{"a":"fr","off":true}',
    );
    expect((await db.getDownloadedMedia('srv:ep-1'))?.trackChoice, '{"a":"fr","off":true}');

    await db.setTrackChoice('srv:ep-1', '{"a":"en","off":true}');
    expect((await db.getDownloadedMedia('srv:ep-1'))?.trackChoice, '{"a":"en","off":true}');
  });

  test('migration 25 → 26 garde les lignes et ajoute trackChoice nul', () async {
    final tempDir = await Directory.systemTemp.createTemp('natchofin_db_v26_migration_test_');
    final file = File('${tempDir.path}/plezy_downloads.db');
    AppDatabase? seeded;
    AppDatabase? reopened;
    try {
      seeded = AppDatabase.forTesting(NativeDatabase(file));
      await seeded.insertDownload(
        serverId: ServerId('srv'),
        ratingKey: 'movie-1',
        globalKey: 'srv:movie-1',
        type: 'movie',
        status: DownloadStatus.completed.index,
      );
      await seeded.updateVideoFilePath('srv:movie-1', 'downloads/Movies/Movie/Movie.mkv');
      await seeded.customStatement('ALTER TABLE downloaded_media DROP COLUMN track_choice');
      await seeded.customStatement('PRAGMA user_version = 25');
      await seeded.close();
      seeded = null;

      reopened = AppDatabase.forTesting(NativeDatabase(file));
      final columns = (await reopened.customSelect("PRAGMA table_info('downloaded_media')").get())
          .map((row) => row.read<String>('name'))
          .toSet();
      expect(columns, contains('track_choice'));
      final row = await reopened.getDownloadedMedia('srv:movie-1');
      expect(row?.videoFilePath, 'downloads/Movies/Movie/Movie.mkv');
      expect(row?.trackChoice, isNull);
    } finally {
      await reopened?.close();
      await seeded?.close();
      await tempDir.delete(recursive: true);
    }
  });
}
