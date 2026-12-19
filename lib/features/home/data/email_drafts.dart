import 'package:flutter_riverpod/flutter_riverpod.dart';

/// An entry the email agent read from a bank alert, waiting for the user to
/// add its purpose. Not a record yet: it never counts in any total.
class EmailDraft {
  const EmailDraft({
    required this.id,
    required this.merchant,
    required this.amountMinor,
    required this.cashIn,
    required this.receivedAt,
    this.account,
    this.suggestedCategory,
  });

  final String id;
  final String merchant;
  final int amountMinor;
  final bool cashIn;
  final DateTime receivedAt;
  final String? account;
  final String? suggestedCategory;
}

// ponytail: UI preview only. Sample drafts until the Supabase email agent
// exists; replace with a stream of the drafts table then.
const kPreviewEmailDrafts = true;

final emailDraftsProvider = Provider<List<EmailDraft>>((ref) {
  if (!kPreviewEmailDrafts) return const [];
  final now = DateTime.now();
  return [
    EmailDraft(
      id: 'preview-1',
      merchant: 'KFC Gulberg',
      amountMinor: 185000,
      cashIn: false,
      receivedAt: now.subtract(const Duration(minutes: 40)),
      account: 'Meezan ••21',
      suggestedCategory: 'Food',
    ),
    EmailDraft(
      id: 'preview-2',
      merchant: 'Transfer from Ali Khan',
      amountMinor: 2500000,
      cashIn: true,
      receivedAt: now.subtract(const Duration(hours: 3)),
      account: 'HBL ••07',
    ),
  ];
});
