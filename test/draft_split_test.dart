import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xpense_traker/data/database.dart';
import 'package:xpense_traker/data/email_draft_saves.dart';

void main() {
  late AppDatabase db;
  final date = DateTime(2026, 12, 27);

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('quick split records my share and separate debts once', () async {
    final category = await db.addCategory('Dinner');
    Future<void> save() => db.saveQuickDraftSplit(
      draftId: 'dinner', totalMinor: 200000, occurredAt: date,
      categoryId: category.id, description: 'Dinner',
      shares: [(name: 'Ali', amountMinor: 100000), (name: 'Sara', amountMinor: 50000)],
    );
    await Future.wait([save(), save()]);

    final rows = await db.select(db.records).get();
    final expense = rows.singleWhere((r) => r.type == RecordType.expense);
    expect(expense.categoryId, category.id);
    expect(rows.where((r) => r.type == RecordType.loanGiven), hasLength(2));
    expect((await db.select(db.savedEmailDrafts).get()).single.acknowledged, isFalse);
    var stats = await db.watchStats().first;
    expect(stats.expenseMinor, 50000);
    expect(stats.outstandingLoanMinor, 150000);
    expect(stats.availableBalance, -200000);

    final loanId = rows.singleWhere((r) => r.counterparty == 'Ali').id;
    Future<void> repay(String id, int amount) => db.saveDraftLoanRepayment(
      draftId: id, loanId: loanId, amountMinor: amount, occurredAt: date,
    );
    await repay('partial', 40000);
    await repay('partial', 40000);
    expect(await db.repaidTotal(loanId), 40000);
    await expectLater(repay('too-much', 60001), throwsStateError);
    await repay('final', 60000);

    stats = await db.watchStats().first;
    expect(stats.availableBalance, -100000);
    expect(stats.outstandingLoanMinor, 50000);
    expect(stats.incomeMinor, 0);
    expect((await db.select(db.savedEmailDrafts).get()).map((d) => d.id),
        unorderedEquals(['dinner', 'partial', 'final']));
  });

  test('an invalid split and a failed write leave the draft open', () async {
    expect(() => db.saveQuickDraftSplit(
      draftId: 'dinner', totalMinor: 200000, occurredAt: date,
      shares: [(name: 'Ali', amountMinor: 100000), (name: ' ali ', amountMinor: 50000)],
    ), throwsArgumentError);
    await expectLater(db.saveEmailDraftOnce('dinner', () async {
      await db.upsertRecord(RecordsCompanion.insert(
        amountMinor: 100, type: RecordType.expense, occurredAt: date,
      ));
      throw StateError('Failed to save other shares');
    }), throwsStateError);
    expect(await db.select(db.records).get(), isEmpty);
    expect(await db.select(db.savedEmailDrafts).get(), isEmpty);
  });

  test('a group repayment settles the saved split without creating income', () async {
    db.opUserId = () => 'u1';
    final gid = await db.createGroupLocal(name: 'Friends', currency: 'PKR',
        ownerUserId: 'u1', ownerDisplayName: 'Me', placeholderNames: ['Ali']);
    final members = await db.groupMembersOnce(gid);
    final me = members.singleWhere((m) => m.userId == 'u1').id;
    final ali = members.singleWhere((m) => m.id != me).id;
    await db.saveEmailDraftOnce('taxi', () => db.saveGroupExpense(
      expense: GroupExpensesCompanion.insert(id: 'taxi', groupId: gid,
          paidByMemberId: me, amountMinor: 200000, occurredAt: date,
          categoryName: const Value('Transport'), splitMode: 'exact',
          createdByMemberId: me, updatedByMemberId: me),
      shares: {me: 50000, ali: 150000}, myMemberId: me, appCurrencyCode: 'PKR',
    ));
    final before = await db.watchStats(currencyCode: 'PKR').first;
    expect(before.availableBalance, -200000);
    expect(before.expenseMinor, 50000);
    await db.saveDraftGroupRepayment(draftId: 'transfer', groupId: gid,
        fromMemberId: ali, currencyCode: 'PKR', amountMinor: 150000, occurredAt: date);
    final after = await db.watchStats(currencyCode: 'PKR').first;
    expect(after.availableBalance, -50000);
    expect(after.incomeMinor, 0);
    expect(after.groupOwedToYou, 0);
    expect((await db.select(db.settlements).get()).single.id, 'transfer');
  });
}
