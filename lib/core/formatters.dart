import 'package:intl/intl.dart';

import 'currency.dart';

final _date = DateFormat('d MMM yyyy');
final _dayHeader = DateFormat('EEE, d MMM');
final _shortDate = DateFormat('d MMM');

String formatMoneyWith(int minor, CurrencyOption c) => formatMoney(minor, c);

String formatMoneySignedWith(int minor, CurrencyOption c,
        {required bool negative}) =>
    formatMoneySigned(minor, c, negative: negative);

String formatDate(DateTime d) => _date.format(d);
String formatDayHeader(DateTime d) => _dayHeader.format(d);
String formatShortDate(DateTime d) => _shortDate.format(d);

/// A bank draft's local transaction time, with a compact day label.
///
/// The parser's transaction time is passed here when available. Callers use
/// the email arrival time as the fallback, so the review never shows the
/// device's current time for an older payment.
String formatDraftDateTime(DateTime value, {DateTime? now}) {
  final reference = now ?? DateTime.now();
  final day = DateTime(value.year, value.month, value.day);
  final today = DateTime(reference.year, reference.month, reference.day);
  final dayLabel = day == today
      ? 'Today'
      : day == today.subtract(const Duration(days: 1))
      ? 'Yesterday'
      : formatShortDate(value);
  final time = DateFormat.jm().format(value).replaceAll('\u202f', ' ');
  return '$dayLabel · $time';
}

bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// "just now", "5m ago", "2h ago", "3d ago", "2mo ago".
String timeAgo(DateTime t, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  if (d.inDays < 30) return '${d.inDays}d ago';
  return '${(d.inDays / 30).floor()}mo ago';
}
