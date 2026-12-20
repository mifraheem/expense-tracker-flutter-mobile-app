import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/currency.dart';
import '../../../core/env.dart';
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

/// The signed-in user's pending drafts, newest first, live over realtime.
/// Empty when signed out or Supabase is not configured.
final emailDraftsProvider = StreamProvider<List<EmailDraft>>((ref) {
  final client = ref.watch(supabaseClientProvider);
  final uid = ref.watch(
    authSessionProvider.select((s) => s.valueOrNull?.user.id),
  );
  if (client == null || uid == null) return Stream.value(const []);
  final currency = ref.watch(currencyProvider);
  final hidden = ref.watch(hiddenDraftsProvider);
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
          ]);
});

/// Drafts confirmed or dismissed on this device: hidden at once, before
/// the server's update comes back.
final hiddenDraftsProvider = StateProvider<Set<String>>((ref) => const {});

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
