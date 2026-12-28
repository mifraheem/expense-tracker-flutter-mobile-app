import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/currency.dart';
import '../../../data/database.dart';
import '../../../data/providers.dart';
import '../../../data/screen_common.dart';
import '../../../data/settings_repo.dart';
import '../../account/data/account_providers.dart';

/// Thrown with a message the Ask box can show as is.
class AskException implements Exception {
  const AskException(this.message);
  final String message;
}

/// Asks the `ai-chat` function about the user's money. The phone builds the
/// summary from its own records, so the server never holds the ledger.
Future<String> askXpense(ProviderContainer c, String question) async {
  final client = c.read(supabaseClientProvider);
  if (client == null || !c.read(isSignedInProvider)) {
    throw const AskException('Sign in to ask Xpense.');
  }
  final context = await buildAiContext(c);
  try {
    final res = await client.functions.invoke(
      'ai-chat',
      body: {'question': question, 'context': context},
    );
    final data = res.data as Map?;
    switch (data?['error']) {
      case 'no_keys':
        throw const AskException(
            'Add a Groq or OpenRouter key in Settings → AI keys first.');
      case 'bad_keys':
        throw const AskException(
            'Your AI key was refused. Check it in Settings → AI keys.');
      case 'ai_unavailable':
        throw const AskException(
            'Groq and OpenRouter are both busy. Try again in a minute.');
    }
    final answer = data?['answer'] as String?;
    if (answer == null || answer.trim().isEmpty) {
      throw const AskException("Couldn't get an answer. Try again.");
    }
    return answer.trim();
  } on AskException {
    rethrow;
  } catch (e) {
    throw const AskException(
        "Xpense couldn't answer right now. Check your connection.");
  }
}

/// A plain-text summary of the last 90 days: balance, this and last month by
/// category, open loans, and the recent entries. Amounts are formatted in
/// the app currency so the AI can quote them exactly.
Future<String> buildAiContext(ProviderContainer c) async {
  final db = c.read(databaseProvider);
  final currency = c.read(currencyProvider);
  final now = c.read(clockProvider)();
  final cats = {
    for (final cat in await db.watchCategories().first) cat.id: cat.name,
  };
  final stats = await c.read(dashboardStatsProvider.future);
  final since = DateTime(now.year, now.month - 2);
  final rows = await db.watchRecords(from: since).first;
  String m(int minor) => formatMoney(minor, currency);
  final day = DateFormat('d MMM yyyy');

  Map<String, int> byCategory(DateTime from, DateTime to) {
    final out = <String, int>{};
    for (final r in rows) {
      if (r.type != RecordType.expense) continue;
      if (r.occurredAt.isBefore(from) || !r.occurredAt.isBefore(to)) continue;
      final name = cats[r.categoryId] ?? 'Uncategorised';
      out[name] = (out[name] ?? 0) + r.amountMinor;
    }
    return out;
  }

  String block(String title, Map<String, int> map) {
    if (map.isEmpty) return '$title: nothing spent';
    final sorted = map.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return '$title:\n${sorted.map((e) => '- ${e.key}: ${m(e.value)}').join('\n')}';
  }

  final thisMonth = DateTime(now.year, now.month);
  final lastMonth = DateTime(now.year, now.month - 1);
  final loans = (await db
          .watchRecords(
            typesIn: {RecordType.loanGiven, RecordType.loanTaken},
            loanReturned: false,
          )
          .first)
      .map((r) => '- ${r.type == RecordType.loanGiven ? 'Lent to' : 'Borrowed from'} '
          '${r.counterparty ?? 'someone'}: ${m(r.amountMinor)}'
          '${r.expectedReturnAt == null ? '' : ', due ${day.format(r.expectedReturnAt!)}'}')
      .join('\n');

  final recent = rows.take(40).map((r) {
    final sign = r.type == RecordType.income || r.type == RecordType.loanTaken
        ? '+'
        : '-';
    final what = r.description ?? cats[r.categoryId] ?? r.type.name;
    return '- ${day.format(r.occurredAt)} $sign${m(r.amountMinor)} $what'
        '${r.categoryId != null ? ' [${cats[r.categoryId]}]' : ''}';
  }).join('\n');

  return [
    'Today: ${day.format(now)}. Currency: ${currency.code}.',
    'Available balance: ${m(stats.availableBalance)}.',
    'This month: income ${m(stats.monthIncomeMinor)}, '
        'spent ${m(stats.monthExpenseMinor)}.',
    block('Spent this month by category', byCategory(thisMonth, now.add(const Duration(days: 1)))),
    block('Spent last month by category', byCategory(lastMonth, thisMonth)),
    'Open loans:\n${loans.isEmpty ? 'none' : loans}',
    'Recent entries (newest first):\n${recent.isEmpty ? 'none' : recent}',
  ].join('\n\n');
}

/// The last 4 characters of each saved key, or null when none is saved.
/// The keys themselves never come back to the phone.
typedef AiKeyStatus = ({String? groq, String? openrouter});

final aiKeysStatusProvider = FutureProvider<AiKeyStatus>((ref) async {
  final client = ref.watch(supabaseClientProvider);
  final uid = ref.watch(
    authSessionProvider.select((s) => s.valueOrNull?.user.id),
  );
  if (client == null || uid == null) return (groq: null, openrouter: null);
  final m = await client.rpc<Map<String, dynamic>>('ai_keys_status');
  return (
    groq: m['groq'] as String?,
    openrouter: m['openrouter'] as String?,
  );
});

/// Saves keys to the account on Supabase. null leaves a key unchanged,
/// '' removes it.
Future<void> saveAiKeys(ProviderContainer c,
    {String? groq, String? openrouter}) async {
  final client = c.read(supabaseClientProvider);
  if (client == null) return;
  await client.rpc<void>('set_ai_keys',
      params: {'groq': groq, 'openrouter': openrouter});
  c.invalidate(aiKeysStatusProvider);
}
