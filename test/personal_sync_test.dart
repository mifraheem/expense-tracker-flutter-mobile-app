import 'dart:convert';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xpense_traker/data/database.dart';
import 'package:xpense_traker/features/sync/data/personal_sync.dart';

/// An in-memory stand-in for `public.user_rows`, shared by two "devices".
class FakeRows implements RowsRemote {
  final rows = <String, Map<String, Object?>>{};
  var offline = false;
  var _clock = 0;

  @override
  Future<void> upsert(List<Map<String, Object?>> batch) async {
    if (offline) throw Exception('offline');
    for (final r in batch) {
      rows['${r['tbl']}/${r['id']}'] = {
        ...r,
        // What the network does to it: JSON in, JSON out.
        'data': r['data'] == null ? null : jsonDecode(jsonEncode(r['data'])),
        'updated_at': DateTime.utc(2026, 12, 21)
            .add(Duration(seconds: _clock++))
            .toIso8601String(),
      };
    }
  }

  @override
  Future<List<RemoteRow>> changedAfter(String? after, int limit) async {
    if (offline) throw Exception('offline');
    final list = rows.values
        .where((r) => after == null || (r['updated_at'] as String).compareTo(after) > 0)
        .toList()
      ..sort((a, b) =>
          (a['updated_at'] as String).compareTo(b['updated_at'] as String));
    return [
      for (final r in list.take(limit))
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
  void Function() subscribe(void Function() onChange) => () {};
}

AppDatabase _db() => AppDatabase.forTesting(NativeDatabase.memory());

Future<void> _addExpense(AppDatabase db, String id, int minor) =>
    db.upsertRecord(RecordsCompanion.insert(
      id: Value(id),
      amountMinor: minor,
      type: RecordType.expense,
      occurredAt: DateTime(2026, 12, 20, 10),
      description: const Value('Lunch'),
    ));

Future<RecordRow?> _record(AppDatabase db, String id) =>
    (db.select(db.records)..where((r) => r.id.equals(id))).getSingleOrNull();

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FakeRows server;
  late AppDatabase phoneDb, webDb;
  late PersonalSync phone, web;

  setUp(() {
    server = FakeRows();
    phoneDb = _db();
    webDb = _db();
    phone = PersonalSync(phoneDb, server);
    web = PersonalSync(webDb, server);
  });
  tearDown(() async {
    await phoneDb.close();
    await webDb.close();
  });

  test('triggers queue every change; group mirrors are left out', () async {
    await _addExpense(phoneDb, 'r1', 500);
    await phoneDb.addCategory('Food');
    await phoneDb.into(phoneDb.records).insert(RecordsCompanion.insert(
          id: const Value('mirror'),
          amountMinor: 100,
          type: RecordType.expense,
          occurredAt: DateTime(2026, 12, 20),
          groupExpenseId: const Value('g1'),
        ));
    final q = await phone.debugQueue();
    expect(q, contains('records/r1'));
    expect(q.where((e) => e.startsWith('categories/')), hasLength(1));
    expect(q, isNot(contains('records/mirror')));
  });

  test('a record added on the phone appears on the web', () async {
    await phoneDb.addCategory('Food');
    await _addExpense(phoneDb, 'r1', 500);
    expect(await phone.sync(), isTrue);
    expect(await phone.queuedCount(), 0);

    expect(await web.sync(), isTrue);
    final r = await _record(webDb, 'r1');
    expect(r?.amountMinor, 500);
    expect(r?.description, 'Lunch');
    expect(r?.occurredAt, DateTime(2026, 12, 20, 10));
    expect(await webDb.select(webDb.categories).get(), hasLength(1));
    // Applying a pull does not queue the rows for upload again.
    expect(await web.queuedCount(), 0);
  });

  test('edits and deletes travel both ways (delete lands in the bin)',
      () async {
    await _addExpense(phoneDb, 'r1', 500);
    await phone.sync();
    await web.sync();

    await webDb.upsertRecord(RecordsCompanion(
      id: const Value('r1'),
      amountMinor: const Value(750),
      type: const Value(RecordType.expense),
      occurredAt: Value(DateTime(2026, 12, 20, 10)),
    ));
    await web.sync();
    await phone.sync();
    expect((await _record(phoneDb, 'r1'))?.amountMinor, 750);

    await phoneDb.deleteRecord('r1');
    await phone.sync();
    await web.sync();
    expect(await _record(webDb, 'r1'), isNull);
    expect(await webDb.select(webDb.trash).get(), hasLength(1));
  });

  test('offline: changes stay queued and upload when back online', () async {
    server.offline = true;
    await _addExpense(phoneDb, 'r1', 500);
    expect(await phone.sync(), isFalse);
    expect(await phone.queuedCount(), 1);
    // Still readable locally while offline.
    expect((await _record(phoneDb, 'r1'))?.amountMinor, 500);

    server.offline = false;
    expect(await phone.sync(), isTrue);
    expect(await phone.queuedCount(), 0);
    await web.sync();
    expect((await _record(webDb, 'r1'))?.amountMinor, 500);
  });

  test('a queued local edit is not overwritten by a pull, then wins',
      () async {
    await _addExpense(phoneDb, 'r1', 500);
    await phone.sync();
    await web.sync();

    // The web edits online; the phone edits the same record offline.
    await webDb.upsertRecord(RecordsCompanion(
      id: const Value('r1'),
      amountMinor: const Value(600),
      type: const Value(RecordType.expense),
      occurredAt: Value(DateTime(2026, 12, 20, 10)),
    ));
    await web.sync();
    await phoneDb.upsertRecord(RecordsCompanion(
      id: const Value('r1'),
      amountMinor: const Value(900),
      type: const Value(RecordType.expense),
      occurredAt: Value(DateTime(2026, 12, 20, 10)),
    ));

    await phone.sync(); // pushes 900 first, then pulls
    expect((await _record(phoneDb, 'r1'))?.amountMinor, 900);
    await web.sync();
    expect((await _record(webDb, 'r1'))?.amountMinor, 900);
  });

  test('two devices with different data end up with both', () async {
    await _addExpense(phoneDb, 'phone-1', 100);
    await _addExpense(webDb, 'web-1', 200);
    await phone.sync();
    await web.sync();
    await phone.sync();
    expect(await phoneDb.select(phoneDb.records).get(), hasLength(2));
    expect(await webDb.select(webDb.records).get(), hasLength(2));
  });
}
