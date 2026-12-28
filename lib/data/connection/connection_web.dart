import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';
import 'package:flutter/foundation.dart';

/// The browser's database: SQLite compiled to WebAssembly, stored in the
/// browser (OPFS or IndexedDB, whichever drift finds works). `sqlite3.wasm` and
/// `drift_worker.js` live in `web/`.
/// One browser database per account ([name]); signing in as someone else
/// never shows the previous account's records.
QueryExecutor openAppConnection(String name) => LazyDatabase(() async {
  final result = await WasmDatabase.open(
    databaseName: name,
    sqlite3Uri: Uri.parse('sqlite3.wasm'),
    driftWorkerUri: Uri.parse('drift_worker.js'),
  );
  if (result.missingFeatures.isNotEmpty) {
    debugPrint(
      '[db] web storage ${result.chosenImplementation}, '
      'missing ${result.missingFeatures}',
    );
  }
  return result.resolvedExecutor;
});
