import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// The phone's database file, `<documents>/<name>.sqlite`. Each account has
/// its own file (`xpense-<userId>`); `xpense` is the pre-account file.
QueryExecutor openAppConnection(String name) => LazyDatabase(() async {
  final dir = await getApplicationDocumentsDirectory();
  final file = File(p.join(dir.path, '$name.sqlite'));
  await _adoptLegacy(dir, file, name);
  return NativeDatabase.createInBackground(file);
});

/// The first account to sign in on a phone that already has records takes
/// them over: `xpense.sqlite` becomes theirs. Later accounts start empty, so
/// one person's ledger never appears under another's sign-in.
Future<void> _adoptLegacy(Directory dir, File target, String name) async {
  if (name == 'xpense' || await target.exists()) return;
  final legacy = File(p.join(dir.path, 'xpense.sqlite'));
  if (!await legacy.exists()) return;
  final claimed = await dir.list().any(
    (e) =>
        p.basename(e.path).startsWith('xpense-') && e.path.endsWith('.sqlite'),
  );
  if (claimed) return;
  await legacy.rename(target.path);
  for (final side in ['-wal', '-shm']) {
    final f = File('${legacy.path}$side');
    if (await f.exists()) await f.rename('${target.path}$side');
  }
}
