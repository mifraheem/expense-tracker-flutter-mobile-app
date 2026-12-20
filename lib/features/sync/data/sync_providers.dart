import 'dart:async';
import 'dart:math' as math;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/database.dart';
import '../../../data/providers.dart';
import '../../account/data/account_providers.dart';
import '../../groups/data/group_providers.dart' show currentUserIdProvider;
import 'personal_sync.dart';

/// Personal sync for the signed-in account, running while something watches
/// it (the shell does). Null when signed out or Supabase is not configured:
/// the app is then local-only, as before.
///
/// Uploads about a second after any change to a synced table; pulls on
/// start, when realtime reports a change, and when the device comes back
/// online (the shell also syncs on resume). A failed run retries after
/// 30 s, doubling to 10 min.
final personalSyncProvider = Provider<PersonalSync?>((ref) {
  final client = ref.watch(supabaseClientProvider);
  final uid = ref.watch(currentUserIdProvider);
  if (client == null || uid == null) return null;
  final db = ref.watch(databaseProvider);
  final sync = PersonalSync(db, SupabaseRowsRemote(client, uid));

  Timer? pushTimer, pullTimer, retryTimer;
  var backoff = const Duration(seconds: 30);
  var disposed = false;
  Future<void> run(Future<bool> Function() job) async {
    final ok = await job();
    if (disposed) return;
    retryTimer?.cancel();
    if (ok) {
      backoff = const Duration(seconds: 30);
    } else {
      retryTimer = Timer(backoff, () => run(sync.sync));
      backoff = Duration(
        seconds: math.min(
          backoff.inSeconds * 2,
          const Duration(minutes: 10).inSeconds,
        ),
      );
    }
  }

  final synced = [
    for (final t in db.allTables)
      if (kSyncedTables.contains(t.actualTableName)) t,
  ];
  final changes = db.tableUpdates(TableUpdateQuery.onAllTables(synced)).listen((
    _,
  ) {
    pushTimer?.cancel();
    pushTimer = Timer(const Duration(seconds: 1), () => run(sync.push));
  });
  final unsubscribe = sync.remote.subscribe(() {
    pullTimer?.cancel();
    pullTimer = Timer(const Duration(seconds: 1), () => run(sync.sync));
  });
  ref.listen<AsyncValue<List<ConnectivityResult>>>(connectivityProvider, (
    prev,
    next,
  ) {
    bool online(AsyncValue<List<ConnectivityResult>>? v) =>
        v?.valueOrNull?.any((r) => r != ConnectivityResult.none) ?? false;
    if (online(next) && !online(prev)) run(sync.sync);
  });

  run(sync.sync);
  ref.onDispose(() {
    disposed = true;
    pushTimer?.cancel();
    pullTimer?.cancel();
    retryTimer?.cancel();
    changes.cancel();
    unsubscribe();
  });
  return sync;
});
