import 'dart:typed_data';

import 'backup_format.dart';

/// "SQLite format 3" followed by a NUL: the first 16 bytes of every SQLite file.
bool looksLikeSqlite(Uint8List bytes) {
  const magic = 'SQLite format 3';
  if (bytes.length < 16) return false;
  for (var i = 0; i < magic.length; i++) {
    if (bytes[i] != magic.codeUnitAt(i)) return false;
  }
  return bytes[15] == 0;
}

/// What was read out of an old-style backup file.
class SqliteDump {
  const SqliteDump({required this.tables, required this.userVersion});
  final Map<String, TableRows> tables;

  /// The drift schema version the file was written at (v7 for v1.0.x, v8 for
  /// v2.0.0, and so on). Informational: the import never branches on it.
  final int userVersion;
}

/// Shown when an old `.sqlite` backup is picked in the web version.
const kSqliteNeedsAndroid =
    'This is an older backup format. Restore it in the Android app, then '
    'export a new backup file from there.';
