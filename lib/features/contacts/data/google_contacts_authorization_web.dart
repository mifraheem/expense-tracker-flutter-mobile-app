import 'dart:async';

import 'package:google_identity_services_web/oauth2.dart';

import '../../../core/env.dart';
import 'google_contacts_exception.dart';

const _contactsScope = 'https://www.googleapis.com/auth/contacts.readonly';

Future<String?> authorizeGoogleContacts({String? email}) {
  final result = Completer<String?>();
  try {
    // The Google sign-in web plugin loads GIS at registration. Start the
    // popup synchronously here so the original tap can open it on iOS.
    oauth2
        .initTokenClient(
          TokenClientConfig(
            client_id: Env.googleServerClientId,
            scope: const ['openid', 'email', _contactsScope],
            include_granted_scopes: false,
            login_hint: email,
            prompt: email == null ? 'select_account' : '',
            callback: (response) {
              if (result.isCompleted) return;
              final token = response.access_token;
              if (response.error == 'access_denied') {
                result.complete(null);
              } else if (token == null ||
                  !response.scope.contains(_contactsScope)) {
                result.completeError(
                  const GoogleContactsException(
                    'Approve read-only contact access in Google to continue.',
                  ),
                );
              } else {
                result.complete(token);
              }
            },
            error_callback: (error) {
              if (result.isCompleted) return;
              if (error?.type == GoogleIdentityServicesErrorType.popup_closed) {
                result.complete(null);
              } else {
                result.completeError(
                  const GoogleContactsException(
                    'Couldn’t open Google. Allow pop-ups for Xpense and try again.',
                  ),
                );
              }
            },
          ),
        )
        .requestAccessToken();
  } catch (_) {
    if (!result.isCompleted) {
      result.completeError(
        const GoogleContactsException(
          'Google Contacts is unavailable. Check your connection and try again.',
        ),
      );
    }
  }
  return result.future.timeout(
    const Duration(minutes: 3),
    onTimeout: () => throw const GoogleContactsException(
      'Google authorization timed out. Try connecting again.',
    ),
  );
}
