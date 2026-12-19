import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xpense_traker/data/database.dart';

void main() {
  test('opening balances are the start of the available balance', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    await db.saveMoneyAccount(
        name: 'Meezan', kind: 'bank', openingBalanceMinor: 5000000);
    await db.saveMoneyAccount(
        name: 'Cash', kind: 'cash', openingBalanceMinor: 300000);
    await db.upsertRecord(RecordsCompanion(
      amountMinor: const Value(100000),
      type: const Value(RecordType.expense),
      occurredAt: Value(DateTime(2026, 12, 1)),
    ));

    var stats = await db.watchStats().first;
    expect(stats.openingBalanceMinor, 5300000);
    expect(stats.availableBalance, 5300000 - 100000);

    // Editing keeps the row (and its place); removing takes it off.
    final meezan = (await db.watchMoneyAccounts().first).first;
    await db.saveMoneyAccount(
        id: meezan.id, name: 'Meezan', kind: 'bank', openingBalanceMinor: 1);
    final after = await db.watchMoneyAccounts().first;
    expect(after.map((a) => a.id).first, meezan.id);
    expect(after.first.createdAt, meezan.createdAt);

    await db.deleteMoneyAccount(meezan.id);
    stats = await db.watchStats().first;
    expect(stats.availableBalance, 300000 - 100000);
  });

  test('a v9 database upgrades with an empty accounts table', () async {
    final executor = NativeDatabase.memory(setup: (raw) {
      raw.execute(
          'CREATE TABLE "records" ("id" TEXT NOT NULL, "amount_minor" INTEGER NOT NULL, "type" TEXT NOT NULL, "description" TEXT NULL, "occurred_at" INTEGER NOT NULL, "created_at" INTEGER NOT NULL, "counterparty" TEXT NULL, "expected_return_at" INTEGER NULL, "returned" INTEGER NOT NULL DEFAULT 0, "returned_at" INTEGER NULL, "category_id" TEXT NULL, "project_payment_id" TEXT NULL, "group_expense_id" TEXT NULL, PRIMARY KEY ("id"))');
      raw.execute(
          "INSERT INTO records (id, amount_minor, type, occurred_at, created_at) VALUES ('r1', 700, 'income', 1700000000, 1700000001)");
      raw.execute('PRAGMA user_version = 9');
    });
    final db = AppDatabase.forTesting(executor);
    addTearDown(db.close);

    expect(await db.watchMoneyAccounts().first, isEmpty);
    expect((await db.select(db.records).get()).single.amountMinor, 700);
  });
}
