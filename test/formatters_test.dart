import 'package:flutter_test/flutter_test.dart';
import 'package:xpense_traker/core/formatters.dart';

void main() {
  test('formats draft timestamp with its date and local time', () {
    final now = DateTime(2026, 12, 28, 15, 0);
    expect(
      formatDraftDateTime(DateTime(2026, 12, 28, 15, 12), now: now),
      '28 Dec 2026 · 3:12 PM',
    );
    expect(
      formatDraftDateTime(DateTime(2026, 12, 27, 9, 5), now: now),
      '27 Dec 2026 · 9:05 AM',
    );
    expect(
      formatDraftDateTime(DateTime(2026, 12, 20, 21, 40), now: now),
      '20 Dec 2026 · 9:40 PM',
    );
  });
}
