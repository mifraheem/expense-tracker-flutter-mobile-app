import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/currency.dart';
import '../../../core/env.dart';
import '../../../data/database.dart';
import '../../../data/providers.dart';
import '../../../data/settings_repo.dart';
import '../../account/data/account_providers.dart';

/// An entry the email agent read from a bank alert (or a notice, such as
/// Gmail's forwarding confirmation). Not a record: it counts in no total
/// until the user confirms it, and then it becomes an ordinary record.
class EmailDraft {
  const EmailDraft({
    required this.id,
    required this.isNotice,
    required this.merchant,
    required this.amountMinor,
    required this.cashIn,
    required this.receivedAt,
    this.occurredAt,
    this.account,
    this.suggestedCategory,
    this.note,
    this.foreignCurrency,
  });

  final String id;
  final bool isNotice;
  final String merchant;
  final int amountMinor;
  final bool cashIn;
  final DateTime receivedAt;
  final DateTime? occurredAt;
  final String? account;
  final String? suggestedCategory;
  final String? note;

  /// Set when the email's currency is not the app's: the amount is then
  /// shown as written and the user checks it before saving.
  final String? foreignCurrency;

  static EmailDraft fromRow(Map<String, dynamic> r, CurrencyOption currency) {
    final code = (r['currency'] as String?)?.toUpperCase();
    final amount = r['amount'];
    return EmailDraft(
      id: r['id'] as String,
      isNotice: r['kind'] == 'notice',
      merchant: (r['merchant'] as String?)?.trim().isNotEmpty == true
          ? r['merchant'] as String
          : (r['subject'] as String? ?? 'Bank email'),
      amountMinor: amount == null
          ? 0
          : parseMoneyMinor(amount.toString(), currency) ?? 0,
      cashIn: r['direction'] == 'in',
      receivedAt: DateTime.parse(r['created_at'] as String).toLocal(),
      occurredAt: (r['occurred_at'] as String?) == null
          ? null
          : DateTime.parse(r['occurred_at'] as String).toLocal(),
      account: r['account'] as String?,
      suggestedCategory: (r['suggested_category'] as String?)?.trim()
                  .isNotEmpty ==
              true
          ? r['suggested_category'] as String
          : null,
      note: r['note'] as String?,
      foreignCurrency:
          code != null && code.isNotEmpty && code != currency.code ? code : null,
    );
  }
}

/// How long after the drafts stream dies before it is opened again.
@visibleForTesting
Duration draftsRetryDelay = const Duration(seconds: 10);

/// The signed-in user's pending drafts, newest first, live over realtime.
/// Empty when signed out or Supabase is not configured.
///
/// Supabase closes the stream for good when one reload fails (a phone waking
/// before its network is up), so a closed stream is reopened here. The shell
/// (resume, back online) and pull-to-refresh also reopen it.
final emailDraftsProvider = StreamProvider<List<EmailDraft>>((ref) {
  final client = ref.watch(supabaseClientProvider);
  final uid = ref.watch(
    authSessionProvider.select((s) => s.valueOrNull?.user.id),
  );
  if (client == null || uid == null) return Stream.value(const []);
  final currency = ref.watch(currencyProvider);
  final hidden = ref.watch(hiddenDraftsProvider);
  Timer? retry;
  ref.onDispose(() => retry?.cancel());
  // Filtered by user, not by status: realtime drops an update whose new row
  // no longer matches the filter, so a dismissed draft would never leave.
  return client
      .from('email_drafts')
      .stream(primaryKey: ['id'])
      .eq('user_id', uid)
      .order('created_at')
      .map((rows) => [
            for (final r in rows)
              if (r['status'] == 'pending' && !hidden.contains(r['id']))
                EmailDraft.fromRow(r, currency),
          ])
      .transform(
        StreamTransformer.fromHandlers(
          handleDone: (sink) {
            retry = Timer(draftsRetryDelay, ref.invalidateSelf);
            sink.close();
          },
        ),
      );
});

/// Drafts confirmed or dismissed on this device: hidden at once, before
/// the server's update comes back.
final hiddenDraftsProvider = StateProvider<Set<String>>((ref) => const {});

final savedDraftIdsProvider = StreamProvider<Set<String>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.select(db.savedEmailDrafts).watch().map(
        (rows) => {for (final row in rows) row.id},
      );
});

/// Acknowledge a local save once the app can reach Supabase again.
final draftAcknowledgementsProvider = Provider<void>((ref) {
  final client = ref.watch(supabaseClientProvider);
  final uid = ref.watch(authSessionProvider.select((s) => s.valueOrNull?.user.id));
  if (client == null || uid == null) return;
  final db = ref.watch(databaseProvider);
  final pending = db.select(db.savedEmailDrafts)
    ..where((d) => d.acknowledged.equals(false));
  Timer? retry;
  var disposed = false;
  var running = false;

  Future<void> flush() async {
    if (disposed || running) return;
    running = true;
    retry?.cancel();
    try {
      while (!disposed && client.auth.currentUser?.id == uid) {
        final rows = await pending.get();
        if (rows.isEmpty) break;
        for (final row in rows) {
          if (disposed || client.auth.currentUser?.id != uid) return;
          await client.from('email_drafts').update({'status': 'done'})
              .eq('id', row.id).eq('user_id', uid);
          if (disposed) return;
          await (db.update(db.savedEmailDrafts)..where((d) => d.id.equals(row.id)))
              .write(const SavedEmailDraftsCompanion(acknowledged: Value(true)));
        }
      }
    } catch (_) {
      if (!disposed) retry = Timer(const Duration(seconds: 10), flush);
    } finally {
      running = false;
    }
  }

  final changes = pending.watch().listen((rows) {
    if (rows.isNotEmpty && !(retry?.isActive ?? false)) unawaited(flush());
  });
  ref.listen(connectivityProvider, (_, next) {
    if (next.hasValue) unawaited(flush());
  });
  ref.onDispose(() {
    disposed = true;
    retry?.cancel();
    unawaited(changes.cancel());
  });
});

/// Marks a draft done (saved as a record) or dismissed. RLS lets a user
/// change only the status of their own drafts.
Future<void> setDraftStatus(
  ProviderContainer container,
  String id,
  String status,
) async {
  final hidden = container.read(hiddenDraftsProvider.notifier);
  hidden.state = {...hidden.state, id};
  final client = container.read(supabaseClientProvider);
  if (client == null) return;
  await client.from('email_drafts').update({'status': status}).eq('id', id);
}

/// This account's forwarding address, created on first ask.
final inboxAddressProvider = FutureProvider<String?>((ref) async {
  final client = ref.watch(supabaseClientProvider);
  final uid = ref.watch(
    authSessionProvider.select((s) => s.valueOrNull?.user.id),
  );
  if (client == null || uid == null) return null;
  final alias = await client.rpc<String>('my_inbox_alias');
  return '$alias@${Env.inboxDomain}';
});
