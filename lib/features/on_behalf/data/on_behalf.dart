import 'package:drift/drift.dart';

import '../../../data/database.dart';

enum OnBehalfOutcome { pending, returned, kept, reimbursed, balanced }

OnBehalfOutcome onBehalfOutcomeOf(String value) => switch (value) {
  'returned' => OnBehalfOutcome.returned,
  'kept' => OnBehalfOutcome.kept,
  'reimbursed' => OnBehalfOutcome.reimbursed,
  'balanced' => OnBehalfOutcome.balanced,
  _ => OnBehalfOutcome.pending,
};

extension OnBehalfPurchaseMath on OnBehalfPurchaseRow {
  int get differenceMinor => advanceMinor - purchaseMinor;

  int get returnMinor => differenceMinor > 0 ? differenceMinor : 0;

  int get reimbursementMinor => differenceMinor < 0 ? -differenceMinor : 0;

  int get settlementTargetMinor =>
      returnMinor > 0 ? returnMinor : reimbursementMinor;

  int get settlementRemainingMinor {
    final remaining = settlementTargetMinor - settledMinor;
    return remaining > 0 ? remaining : 0;
  }

  OnBehalfOutcome get settlementOutcome => onBehalfOutcomeOf(outcome);

  bool get isSettled =>
      settlementOutcome == OnBehalfOutcome.balanced ||
      settlementOutcome == OnBehalfOutcome.kept ||
      settlementRemainingMinor == 0;

  String get statusLabel {
    if (settlementOutcome == OnBehalfOutcome.balanced) return 'Balanced';
    if (settlementOutcome == OnBehalfOutcome.kept) return 'Remainder kept';
    if (settlementOutcome == OnBehalfOutcome.returned && isSettled) {
      return 'Returned';
    }
    if (settlementOutcome == OnBehalfOutcome.reimbursed && isSettled) {
      return 'Reimbursed';
    }
    if (reimbursementMinor > 0) return 'Reimbursement due';
    return 'Return pending';
  }
}

extension OnBehalfPurchaseWrites on AppDatabase {
  Stream<List<OnBehalfPurchaseRow>> watchOnBehalfPurchases() {
    final q = select(onBehalfPurchases)
      ..orderBy([
        (p) => OrderingTerm.desc(p.occurredAt),
        (p) => OrderingTerm.desc(p.createdAt),
      ]);
    return q.watch();
  }

  Future<void> saveOnBehalfPurchase({
    required String id,
    required String person,
    required String purpose,
    required int advanceMinor,
    required int purchaseMinor,
    required DateTime occurredAt,
    String? note,
  }) async {
    final target = (advanceMinor - purchaseMinor).abs();
    final outcome = target == 0 ? 'balanced' : 'pending';
    await into(onBehalfPurchases).insertOnConflictUpdate(
      OnBehalfPurchasesCompanion.insert(
        id: Value(id),
        person: person.trim(),
        purpose: purpose.trim(),
        advanceMinor: advanceMinor,
        purchaseMinor: purchaseMinor,
        outcome: Value(outcome),
        settledMinor: const Value(0),
        settledAt: const Value(null),
        note: Value(note?.trim().isEmpty == true ? null : note?.trim()),
        occurredAt: occurredAt,
      ),
    );
  }

  Future<void> settleOnBehalfPurchase({
    required String id,
    required OnBehalfOutcome action,
    int? amountMinor,
  }) async {
    final row = await (select(
      onBehalfPurchases,
    )..where((p) => p.id.equals(id))).getSingle();
    final target = row.differenceMinor.abs();
    if (target == 0) return;
    if (action == OnBehalfOutcome.kept) {
      await (update(onBehalfPurchases)..where((p) => p.id.equals(id))).write(
        OnBehalfPurchasesCompanion(
          outcome: const Value('kept'),
          settledMinor: Value(target),
          settledAt: Value(DateTime.now()),
        ),
      );
      return;
    }
    if (action != OnBehalfOutcome.returned &&
        action != OnBehalfOutcome.reimbursed) {
      throw ArgumentError('Unsupported on-behalf settlement action');
    }
    final amount = amountMinor ?? target - row.settledMinor;
    if (amount <= 0 || amount > target - row.settledMinor) {
      throw ArgumentError('Settlement amount is outside the remaining balance');
    }
    final next = row.settledMinor + amount;
    await (update(onBehalfPurchases)..where((p) => p.id.equals(id))).write(
      OnBehalfPurchasesCompanion(
        outcome: Value(action.name),
        settledMinor: Value(next),
        settledAt: Value(next >= target ? DateTime.now() : null),
      ),
    );
  }
}
