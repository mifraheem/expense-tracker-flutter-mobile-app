import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/database.dart';
import '../../groups/data/group_sync.dart' show SyncFailure, classifySyncError;

/// One row of `public.user_rows` as pulled.
class RemoteRow {
  const RemoteRow({
    required this.tbl,
    required this.id,
    required this.data,
    required this.deleted,
    required this.updatedAt,
  });

  final String tbl;
  final String id;
  final Map<String, Object?>? data;
  final bool deleted;

  /// The server's stamp, kept as the ISO string it sent (microseconds), so
  /// paging never loses precision.
  final String updatedAt;
}

/// The server side of personal sync. [SupabaseRowsRemote] in the app, a fake
/// in tests.
abstract class RowsRemote {
  /// Upserts `{tbl, id, data, deleted}` rows for the signed-in user.
  Future<void> upsert(List<Map<String, Object?>> rows);

  /// Rows stamped after [after] (an ISO time; null for everything), oldest
  /// first, at most [limit].
  Future<List<RemoteRow>> changedAfter(String? after, int limit);

  /// Calls [onChange] when any of the user's rows change. Returns the
  /// unsubscribe.
  void Function() subscribe(void Function() onChange);
}

class SupabaseRowsRemote implements RowsRemote {
  SupabaseRowsRemote(this._client, this._userId);
  final SupabaseClient _client;
  final String _userId;

  @override
  Future<void> upsert(List<Map<String, Object?>> rows) =>
      _client.from('user_rows').upsert([
        for (final r in rows) {...r, 'user_id': _userId},
      ], onConflict: 'user_id,tbl,id');

  @override
  Future<List<RemoteRow>> changedAfter(String? after, int limit) async {
    var q = _client
        .from('user_rows')
        .select('tbl,id,data,deleted,updated_at')
        .eq('user_id', _userId);
    if (after != null) q = q.gt('updated_at', after);
    final rows = await q.order('updated_at').limit(limit);
    return [
      for (final r in rows)
        RemoteRow(
          tbl: r['tbl'] as String,
          id: r['id'] as String,
          data: (r['data'] as Map?)?.cast<String, Object?>(),
          deleted: r['deleted'] == true,
          updatedAt: r['updated_at'] as String,
        ),
    ];
  }

  @override
  void Function() subscribe(void Function() onChange) {
    final channel = _client.channel('user-rows-$_userId')
      ..onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'user_rows',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'user_id',
          value: _userId,
        ),
        callback: (_) => onChange(),
      )
      ..subscribe();
    return () => _client.removeChannel(channel);
  }
}

/// Syncs this account's local database with Supabase.
///
/// The screens always read the local database (instant, and it works
/// offline). Writes are captured by triggers into `sync_changes`; [push]
/// uploads them, [pull] brings other devices' changes down. Server wins on
/// pull except for rows with a local change still queued, which upload next.
/// Push and pull never overlap.
class PersonalSync {
  PersonalSync(this.db, this.remote);

  final AppDatabase db;
  final RowsRemote remote;

  static const _batch = 200;
  static const _cursorKey = 'user_rows';

  /// Overlap on the pull cursor: a row committed late can carry a stamp just
  /// behind one already seen (same as the group pull).
  static const _skew = Duration(seconds: 5);

  Future<void> _tail = Future.value();
  Future<void> _serial(Future<void> Function() f) =>
      _tail = _tail.then((_) => f()).catchError((Object _) {});

  /// Push, then pull. Throws nothing: a failure is logged and the next
  /// trigger tries again.
  Future<bool> sync() async {
    var ok = true;
    await _serial(() async {
      try {
        await _push();
        await _pull();
      } catch (e) {
        ok = false;
        debugPrint('[sync] failed: $e');
      }
    });
    return ok;
  }

  Future<bool> push() async {
    var ok = true;
    await _serial(() async {
      try {
        await _push();
      } catch (e) {
        ok = false;
        debugPrint('[sync] upload failed: $e');
      }
    });
    return ok;
  }

  Future<int> queuedCount() async =>
      (await db
              .customSelect('SELECT COUNT(*) AS c FROM sync_changes')
              .getSingle())
          .read<int>('c');

  Future<void> _push() async {
    while (true) {
      final queued = await db
          .customSelect(
            'SELECT tbl, row_id, seq FROM sync_changes '
            'ORDER BY seq LIMIT $_batch',
          )
          .get();
      if (queued.isEmpty) return;
      final rows = <Map<String, Object?>>[];
      for (final q in queued) {
        final tbl = q.read<String>('tbl');
        final id = q.read<String>('row_id');
        final local = await _localRow(tbl, id);
        rows.add({
          'tbl': tbl,
          'id': id,
          'data': local,
          'deleted': local == null,
        });
      }
      final done = <QueryRow>[];
      try {
        await remote.upsert(rows);
        done.addAll(queued);
      } catch (e) {
        if (classifySyncError(e) != SyncFailure.permanent) rethrow;
        // One row the server refuses must not block the rest: send them
        // one by one and drop the refused ones.
        for (var i = 0; i < rows.length; i++) {
          try {
            await remote.upsert([rows[i]]);
          } catch (e) {
            if (classifySyncError(e) != SyncFailure.permanent) rethrow;
            debugPrint('[sync] rejected ${rows[i]['tbl']}: $e');
          }
          done.add(queued[i]);
        }
      }
      // By seq: a row changed again during the upload has a higher seq and
      // stays queued.
      await db.batch((b) {
        for (final q in done) {
          b.customStatement(
            'DELETE FROM sync_changes WHERE tbl = ? AND row_id = ? AND seq = ?',
            [q.read<String>('tbl'), q.read<String>('row_id'), q.read<int>('seq')],
          );
        }
      });
    }
  }

  Future<void> _pull() async {
    final last = await db.lastPulledAt(_cursorKey);
    String? after = last?.subtract(_skew).toUtc().toIso8601String();
    DateTime? newest;
    while (true) {
      final page = await remote.changedAfter(after, 500);
      if (page.isEmpty) break;
      await _apply(page);
      after = page.last.updatedAt;
      newest = DateTime.parse(after);
      if (page.length < 500) break;
    }
    if (newest != null) await db.setLastPulledAt(_cursorKey, newest);
  }

  /// Writes pulled rows locally, skipping rows with a queued local change,
  /// and clears the queue entries the writes' own triggers add.
  Future<void> _apply(List<RemoteRow> page) async {
    final touched = <String>{};
    await db.transaction(() async {
      final queued = {
        for (final r
            in await db
                .customSelect('SELECT tbl, row_id FROM sync_changes')
                .get())
          '${r.read<String>('tbl')}/${r.read<String>('row_id')}',
      };
      for (final r in page) {
        if (!kSyncedTables.contains(r.tbl)) continue;
        if (queued.contains('${r.tbl}/${r.id}')) continue;
        final local = await _localRow(r.tbl, r.id);
        if (r.deleted || r.data == null) {
          if (local == null) continue;
          await db.customStatement('DELETE FROM ${r.tbl} WHERE id = ?', [r.id]);
        } else {
          final cols = await _columns(r.tbl);
          final data = {
            for (final e in r.data!.entries)
              if (cols.contains(e.key)) e.key: e.value,
          };
          if (data['id'] != r.id) continue;
          if (local != null && data.keys.every((k) => local[k] == data[k])) {
            continue; // our own upload coming back
          }
          final keys = data.keys.toList();
          await db.customStatement(
            'INSERT OR REPLACE INTO ${r.tbl} (${keys.join(', ')}) '
            'VALUES (${List.filled(keys.length, '?').join(', ')})',
            [for (final k in keys) data[k]],
          );
        }
        touched.add(r.tbl);
        await db.customStatement(
          'DELETE FROM sync_changes WHERE tbl = ? AND row_id = ?',
          [r.tbl, r.id],
        );
      }
    });
    if (touched.isNotEmpty) {
      db.markTablesUpdated({
        for (final t in db.allTables)
          if (touched.contains(t.actualTableName)) t,
      });
    }
  }

  Future<Map<String, Object?>?> _localRow(String tbl, String id) async {
    final r = await db
        .customSelect(
          'SELECT * FROM $tbl WHERE id = ?',
          variables: [Variable.withString(id)],
        )
        .getSingleOrNull();
    return r == null ? null : Map<String, Object?>.of(r.data);
  }

  final _columnCache = <String, Set<String>>{};
  Future<Set<String>> _columns(String tbl) async => _columnCache[tbl] ??= {
    for (final r
        in await db
            .customSelect(
              'SELECT name FROM pragma_table_info(?)',
              variables: [Variable.withString(tbl)],
            )
            .get())
      r.read<String>('name'),
  };

  /// For logs and tests: the queue as `tbl/id` strings.
  Future<List<String>> debugQueue() async => [
    for (final r
        in await db
            .customSelect('SELECT tbl, row_id FROM sync_changes ORDER BY rowid')
            .get())
      '${r.read<String>('tbl')}/${r.read<String>('row_id')}',
  ];
}
