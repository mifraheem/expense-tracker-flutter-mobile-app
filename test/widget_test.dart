import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:xpense_traker/app.dart';

void main() {
  testWidgets('Fresh install shows sign-in, then onboarding', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const ProviderScope(child: XpenseApp()));
    // The brand mark's neon never settles, so pump fixed frames.
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Send me a code'), findsOneWidget);

    // No Supabase in tests: the preview link opens the app.
    await tester.ensureVisible(find.text('Preview without an account'));
    await tester.tap(find.text('Preview without an account'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Welcome to Xpense Tracker'), findsOneWidget);
  });
}
