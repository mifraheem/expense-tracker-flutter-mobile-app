import 'package:drift/drift.dart' show TableInfo;

import 'backup_format.dart';
import 'sqlite_sniff.dart';

export 'sqlite_sniff.dart';

/// The web build has no native SQLite to read an old `.sqlite` backup with.
SqliteDump readSqliteDump(String path, Iterable<TableInfo> schema) =>
    throw const BackupFormatException(kSqliteNeedsAndroid);
