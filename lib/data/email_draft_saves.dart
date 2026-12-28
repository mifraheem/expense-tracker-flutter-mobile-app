import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/balances.dart';
import 'database.dart';
import 'screen_common.dart' show personKey;

typedef DraftShare = ({String name, int amountMinor});

extension EmailDraftSaves on AppDatabase {
  /// Commit the ledger change and the receipt together. A draft that reappears
  /// after an offline save cannot create a second transaction on this device.
  Future<void> saveEmailDraftOnce(String id, Future<void> Function() write) {
    return transaction(() async {
      final existing = await (select(
        savedEmailDrafts,
      )..where((d) => d.id.equals(id))).getSingleOrNull();
      if (existing != null) return;
      await write();
      await into(
        savedEmailDrafts,
      ).insert(SavedEmailDraftsCompanion.insert(id: id));
    });
  }

  Future<void> saveQuickDraftSplit({
    required String draftId,
    required int totalMinor,
    required List<DraftShare> shares,
    required DateTime occurredAt,
    String? description,
    String? categoryId,
  }) {
    final owed = shares.fold(0, (sum, share) => sum + share.amountMinor);
    final names = shares.map((share) => personKey(share.name)).toSet();
    if (shares.isEmpty ||
        shares.any((share) => share.amountMinor <= 0) ||
        names.contains('') ||
        names.length != shares.length ||
        owed > totalMinor) {
      throw ArgumentError(
        'Enter a different name and a valid share for each person.',
      );
    }

    return saveEmailDraftOnce(draftId, () async {
      final mine = totalMinor - owed;
      if (mine > 0) {
        await into(records).insertOnConflictUpdate(
          RecordsCompanion.insert(
            id: Value(draftId),
            amountMinor: mine,
            type: RecordType.expense,
            occurredAt: occurredAt,
            description: Value(description),
            categoryId: Value(categoryId),
          ),
        );
      }
      for (final share in shares) {
        await into(records).insertOnConflictUpdate(
          RecordsCompanion.insert(
            id: Value(
              const Uuid().v5(
                Namespace.url.value,
                'xpense/email-drafts/$draftId/${personKey(share.name)}',
              ),
            ),
            amountMinor: share.amountMinor,
            type: RecordType.loanGiven,
            occurredAt: occurredAt,
            description: Value(
              description == null ? 'Split expense' : 'Split · $description',
            ),
            counterparty: Value(share.name.trim()),
          ),
        );
      }
    });
  }

  Future<void> saveDraftLoanRepayment({
    required String draftId,
    required String loanId,
    required int amountMinor,
    required DateTime occurredAt,
    String? note,
  }) {
    return saveEmailDraftOnce(draftId, () async {
      final loan = await (select(
        records,
      )..where((r) => r.id.equals(loanId))).getSingleOrNull();
      if (loan == null ||
          loan.type != RecordType.loanGiven ||
          loan.returned ||
          amountMinor <= 0 ||
          amountMinor > loan.amountMinor - await repaidTotal(loanId)) {
        throw StateError(
          'The payment no longer fits this outstanding balance.',
        );
      }
      await addLoanPayment(
        id: draftId,
        loanId: loanId,
        amountMinor: amountMinor,
        note: note,
        paidAt: occurredAt,
      );
    });
  }

  Future<void> saveDraftGroupRepayment({
    required String draftId,
    required String groupId,
    required String fromMemberId,
    required String currencyCode,
    required int amountMinor,
    required DateTime occurredAt,
  }) {
    return saveEmailDraftOnce(draftId, () async {
      final group = await (select(
        groups,
      )..where((g) => g.id.equals(groupId))).getSingleOrNull();
      final me = group?.myMemberId;
      final userId = opUserId?.call();
      if (group == null ||
          group.deletedAt != null ||
          me == null ||
          group.currency != currencyCode ||
          userId == null) {
        throw StateError('This group is no longer available.');
      }
      final member =
          await (select(groupMembers)..where(
                (m) =>
                    m.id.equals(me) &
                    m.groupId.equals(groupId) &
                    m.userId.equals(userId) &
                    m.leftAt.isNull(),
              ))
              .getSingleOrNull();
      if (member == null) throw StateError('This group is no longer writable.');
      final input = await watchGroupBalanceInputs(groupId).first;
      final transfers = group.simplifyDebts
          ? simplifyDebts(
              netBalances(
                expenses: input.expenses,
                settlements: input.settlements,
              ),
            )
          : pairwiseDebts(
              expenses: input.expenses,
              settlements: input.settlements,
            );
      final owed = transfers
          .where((t) => t.from == fromMemberId && t.to == me)
          .fold(0, (sum, t) => sum + t.amountMinor);
      if (amountMinor <= 0 || amountMinor > owed) {
        throw StateError(
          'The payment no longer fits this outstanding balance.',
        );
      }
      await recordSettlement(
        id: draftId,
        groupId: groupId,
        fromMemberId: fromMemberId,
        toMemberId: me,
        amountMinor: amountMinor,
        occurredAt: occurredAt,
      );
    });
  }
}
