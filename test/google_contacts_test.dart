import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xpense_traker/features/contacts/data/google_contacts.dart';

void main() {
  const primary = 'primary@example.com';
  const friends = 'friends@example.com';
  const family = 'family@example.com';

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('loads the default and additional accounts independently', () async {
    String? selectedAccount;
    final requested = <String?>[];
    final client = MockClient((request) async {
      final email = request.headers['Authorization']!.substring(7);
      final Object body;
      if (request.url.host == 'openidconnect.googleapis.com') {
        body = {'email': email, 'email_verified': true};
      } else {
        expect(request.url.host, 'people.googleapis.com');
        expect(request.url.queryParameters['personFields'], 'names');
        final secondPage = request.url.queryParameters['pageToken'] == 'next';
        body = {
          'connections': [
            {
              'names': [
                {'displayName': secondPage ? 'Óscar' : 'Ali'},
              ],
            },
          ],
          if (!secondPage) 'nextPageToken': 'next',
        };
      }
      return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
    });
    addTearDown(client.close);

    GoogleContacts makeController(String ownerId) {
      final contacts = GoogleContacts(
        ownerId: ownerId,
        signedInEmail: primary,
        client: client,
        authorize: ({email}) async {
          requested.add(email);
          return selectedAccount;
        },
      );
      addTearDown(contacts.dispose);
      return contacts;
    }

    final contacts = makeController('one');
    await contacts.ready;
    expect(contacts.emails, [primary]);
    selectedAccount = primary;
    await contacts.connect(email: contacts.primaryEmail);
    selectedAccount = friends;
    await contacts.connect();
    selectedAccount = family;
    await contacts.connect();

    expect(requested, [primary, null, null]);
    expect(contacts.emails, [primary, friends, family]);
    expect(contacts.contactsFor(primary)?.map((entry) => entry.name), [
      'Ali',
      'Óscar',
    ]);
    expect(
      contacts
          .contactsFor(friends)
          ?.singleWhere((e) => e.name == 'Ali')
          .accountEmail,
      friends,
    );
    expect(contacts.error, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {'google_contacts_accounts.one'});
    expect(prefs.getStringList('google_contacts_accounts.one'), [
      friends,
      family,
    ]);

    final reopened = makeController('one');
    final otherUser = makeController('two');
    await Future.wait([reopened.ready, otherUser.ready]);
    expect(reopened.emails, [primary, friends, family]);
    expect(reopened.contactsFor(friends), isNull);
    expect(otherUser.emails, [primary]);

    await reopened.remove(friends);
    expect(reopened.emails, [primary, family]);
    expect(prefs.getStringList('google_contacts_accounts.one'), [family]);
  });

  test('rejects an unexpected account before reading any contacts', () async {
    final requests = <String>[];
    final client = MockClient((request) async {
      requests.add(request.url.host);
      return http.Response(
        jsonEncode({'email': friends, 'email_verified': true}),
        200,
      );
    });
    addTearDown(client.close);
    final contacts = GoogleContacts(
      ownerId: 'one',
      signedInEmail: primary,
      client: client,
      authorize: ({email}) async => 'fake-google-token',
    );
    addTearDown(contacts.dispose);

    await contacts.ready;
    await contacts.connect(email: primary);
    expect(contacts.error, contains(primary));
    expect(contacts.contactsFor(primary), isNull);
    expect(contacts.emails, [primary]);
    expect(requests, ['openidconnect.googleapis.com']);
  });
}
