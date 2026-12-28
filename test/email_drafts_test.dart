import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:xpense_traker/features/account/data/account_providers.dart';
import 'package:xpense_traker/features/home/data/email_drafts.dart';

void main() {
  test('drafts come back after a reload fails and closes the stream', () async {
    final delay = draftsRetryDelay;
    draftsRetryDelay = const Duration(milliseconds: 50);
    addTearDown(() => draftsRetryDelay = delay);

    var loads = 0;
    final client = SupabaseClient(
      'http://127.0.0.1:9',
      'key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((req) async {
        const json = {'content-type': 'application/json'};
        if (++loads == 1) {
          return http.Response('{"message":"down"}', 400,
              headers: json, request: req);
        }
        return http.Response(
          jsonEncode([
            {
              'id': 'd1',
              'user_id': 'u1',
              'kind': 'entry',
              'status': 'pending',
              'merchant': 'Shop',
              'amount': 100,
              'currency': 'PKR',
              'direction': 'out',
              'created_at': '2026-12-22T08:26:45Z',
            },
          ]),
          200,
          headers: json,
          request: req,
        );
      }),
    );
    final session = Session(
      accessToken: 'a',
      tokenType: 'bearer',
      user: const User(
        id: 'u1',
        appMetadata: {},
        userMetadata: {},
        aud: 'authenticated',
        createdAt: '2026-01-01T00:00:00Z',
      ),
    );
    final container = ProviderContainer(overrides: [
      supabaseClientProvider.overrideWithValue(client),
      authSessionProvider.overrideWith((ref) => Stream.value(session)),
    ]);
    addTearDown(client.dispose);
    addTearDown(container.dispose);

    var ids = <String>[];
    container.listen(emailDraftsProvider, (_, next) {
      ids = [for (final d in next.valueOrNull ?? const <EmailDraft>[]) d.id];
    });
    for (var i = 0; i < 60 && ids.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(loads, greaterThan(1));
    expect(ids, ['d1']);
  });
}
