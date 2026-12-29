import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xpense_traker/data/database.dart';
import 'package:xpense_traker/features/on_behalf/data/on_behalf.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('a cheaper purchase leaves a return-or-keep remainder', () async {
    await db.saveOnBehalfPurchase(
      id: 'laptop',
      person: 'Hammad',
      purpose: 'Laptop',
      advanceMinor: 100000,
      purchaseMinor: 90000,
      occurredAt: DateTime(2026, 12, 29),
    );

    var row = (await db.watchOnBehalfPurchases().first).single;
    expect(row.returnMinor, 10000);
    expect(row.reimbursementMinor, 0);
    expect(row.statusLabel, 'Return pending');

    await db.settleOnBehalfPurchase(
      id: row.id,
      action: OnBehalfOutcome.kept,
    );
    row = (await db.watchOnBehalfPurchases().first).single;
    expect(row.isSettled, isTrue);
    expect(row.statusLabel, 'Remainder kept');
  });

  test('a more expensive purchase tracks reimbursement from the person',
      () async {
    await db.saveOnBehalfPurchase(
      id: 'phone',
      person: 'Hammad',
      purpose: 'Phone',
      advanceMinor: 100000,
      purchaseMinor: 110000,
      occurredAt: DateTime(2026, 12, 29),
    );

    var row = (await db.watchOnBehalfPurchases().first).single;
    expect(row.reimbursementMinor, 10000);
    expect(row.statusLabel, 'Reimbursement due');

    await db.settleOnBehalfPurchase(
      id: row.id,
      action: OnBehalfOutcome.reimbursed,
      amountMinor: 10000,
    );
    row = (await db.watchOnBehalfPurchases().first).single;
    expect(row.isSettled, isTrue);
    expect(row.statusLabel, 'Reimbursed');
  });

  test('an equal purchase is balanced immediately', () async {
    await db.saveOnBehalfPurchase(
      id: 'watch',
      person: 'Hammad',
      purpose: 'Watch',
      advanceMinor: 100000,
      purchaseMinor: 100000,
      occurredAt: DateTime(2026, 12, 29),
    );

    final row = (await db.watchOnBehalfPurchases().first).single;
    expect(row.isSettled, isTrue);
    expect(row.statusLabel, 'Balanced');
  });
}
