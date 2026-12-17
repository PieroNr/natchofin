import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';

import '../platform/io.dart';
import '../utils/app_logger.dart';

QueryExecutor createDatabaseExecutor(File file) => throw UnsupportedError('no file database in a browser');

/// Base SQLite du navigateur. `sqlite3.wasm` et `drift_worker.js` sont servis
/// avec l'app et doivent suivre les versions de `pubspec.lock`.
Future<QueryExecutor>? openBrowserDatabase() async {
  final result = await WasmDatabase.open(
    databaseName: 'natchofin',
    sqlite3Uri: Uri.parse('sqlite3.wasm'),
    driftWorkerUri: Uri.parse('drift_worker.js'),
  );
  appLogger.i('Browser database: ${result.chosenImplementation.name}');
  return result.resolvedExecutor;
}
