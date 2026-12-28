@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:xpense_traker/features/contacts/data/google_contacts_authorization_web.dart';

void main() {
  test(
    'opens the default or additional account without Xpense sign-in scopes',
    () async {
      const contactsScope = 'https://www.googleapis.com/auth/contacts.readonly';
      final original = globalContext.getProperty<JSAny?>('google'.toJS);
      final prompts = <(String?, String?)>[];

      final oauth = JSObject()
        ..setProperty(
          'initTokenClient'.toJS,
          ((JSObject config) {
            String? read(String key) =>
                config.getProperty<JSString?>(key.toJS)?.toDart;
            expect(read('scope')?.split(' '), [
              'openid',
              'email',
              contactsScope,
            ]);
            expect(
              config
                  .getProperty<JSBoolean>('include_granted_scopes'.toJS)
                  .toDart,
              isFalse,
            );
            prompts.add((read('login_hint'), read('prompt')));
            return JSObject()..setProperty(
              'requestAccessToken'.toJS,
              (() {
                config.callMethod<JSAny?>(
                  'callback'.toJS,
                  {
                    'access_token': 'synthetic-token',
                    'scope': contactsScope,
                  }.jsify(),
                );
              }).toJS,
            );
          }).toJS,
        );
      final accounts = JSObject()..setProperty('oauth2'.toJS, oauth);
      globalContext.setProperty(
        'google'.toJS,
        JSObject()..setProperty('accounts'.toJS, accounts),
      );
      addTearDown(() => globalContext.setProperty('google'.toJS, original));

      expect(
        await authorizeGoogleContacts(email: 'primary@example.com'),
        'synthetic-token',
      );
      expect(await authorizeGoogleContacts(), 'synthetic-token');
      expect(prompts, [('primary@example.com', ''), (null, 'select_account')]);
    },
  );
}
