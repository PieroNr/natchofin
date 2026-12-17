import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import '../platform/io.dart';

QueryExecutor createDatabaseExecutor(File file) {
  return NativeDatabase.createInBackground(
    file,
    setup: (db) {
      db.execute('PRAGMA journal_mode=WAL');
      db.execute('PRAGMA synchronous=NORMAL');
      // Enforce ProfileConnections → Connections cascades.
      // SQLite requires this on every connection — it is not persisted.
      db.execute('PRAGMA foreign_keys = ON');
    },
  );
}

/// Le navigateur est le seul à ouvrir sa base autrement que par un fichier.
Future<QueryExecutor>? openBrowserDatabase() => null;
