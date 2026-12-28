import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/env.dart';
import '../../account/data/account_providers.dart';
import '../../account/data/account_repo.dart';
import 'google_contacts_authorization_stub.dart'
    if (dart.library.js_interop) 'google_contacts_authorization_web.dart';
import 'google_contacts_exception.dart';

final googleContactsProvider = Provider<GoogleContacts?>((ref) {
  if (!kIsWeb || Env.googleServerClientId.isEmpty) return null;
  final owner = ref.watch(
    authSessionProvider.select((session) {
      final user = session.valueOrNull?.user;
      return user == null ? null : (id: user.id, email: user.email);
    }),
  );
  if (owner == null) return null;
  final client = http.Client();
  final contacts = GoogleContacts(
    ownerId: owner.id,
    signedInEmail: owner.email,
    client: client,
    authorize: authorizeGoogleContacts,
  );
  ref.onDispose(() {
    contacts.dispose();
    client.close();
  });
  return contacts;
});

typedef AuthorizeContacts = Future<String?> Function({String? email});
typedef GoogleContact = ({String name, String accountEmail});

/// Remember account emails per Xpense user. Access tokens and contact results
/// are held only in memory, and only chosen names enter the group ledger.
class GoogleContacts extends ChangeNotifier {
  GoogleContacts({
    required String ownerId,
    required String? signedInEmail,
    required http.Client client,
    required AuthorizeContacts authorize,
  }) : _key = 'google_contacts_accounts.$ownerId',
       primaryEmail = signedInEmail == null
           ? null
           : AccountRepo.normalizeEmail(signedInEmail),
       _client = client,
       _authorize = authorize {
    ready = _load();
  }

  final String _key;
  final String? primaryEmail;
  final http.Client _client;
  final AuthorizeContacts _authorize;
  final _additional = <String>{};
  final _contacts = <String, List<GoogleContact>>{};
  late final Future<void> ready;
  bool _disposed = false;

  bool loading = true;
  bool busy = false;
  String? error;

  Iterable<String> get emails => [?primaryEmail, ..._additional];

  List<GoogleContact>? contactsFor(String email) => _contacts[email];

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _additional.addAll(
        (prefs.getStringList(_key) ?? const []).where((e) => e != primaryEmail),
      );
    } catch (_) {
      error = 'Couldn’t load your saved contact accounts.';
    } finally {
      loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> connect({String? email}) async {
    if (busy || loading || _disposed) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final token = await _authorize(email: email);
      if (token == null || _disposed) return;

      final headers = {'Authorization': 'Bearer $token'};
      final profile = await _get(
        Uri.https('openidconnect.googleapis.com', '/v1/userinfo'),
        headers,
      );
      final account = AccountRepo.normalizeEmail(
        profile['email'] as String? ?? '',
      );
      if (!AccountRepo.isValidEmail(account) ||
          profile['email_verified'] != true) {
        throw const GoogleContactsException(
          'Google didn’t verify this account’s email.',
        );
      }
      if (email != null && account != email) {
        throw GoogleContactsException(
          'Choose $email in the Google account picker.',
        );
      }

      final list = await _readNames(account, headers);
      if (_disposed) return;

      if (account != primaryEmail && !_additional.contains(account)) {
        final prefs = await SharedPreferences.getInstance();
        if (_disposed) return;
        if (!await prefs.setStringList(_key, [..._additional, account])) {
          throw const GoogleContactsException(
            'Couldn’t save this contact account.',
          );
        }
        if (_disposed) return;
        _additional.add(account);
      }
      _contacts[account] = list;
    } on GoogleContactsException catch (e) {
      error = e.message;
    } catch (_) {
      error =
          'Couldn’t load Google Contacts. Check your connection and try again.';
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> remove(String email) async {
    if (busy || _disposed || !_additional.contains(email)) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final remaining = _additional
          .where((account) => account != email)
          .toList();
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setStringList(_key, remaining)) {
        throw StateError('Could not save contact accounts.');
      }
      _additional.remove(email);
      _contacts.remove(email);
    } catch (_) {
      error = 'Couldn’t remove this contact account. Try again.';
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<List<GoogleContact>> _readNames(
    String account,
    Map<String, String> headers,
  ) async {
    final names = <GoogleContact>[];
    String? pageToken;
    do {
      if (_disposed) return const [];
      final data = await _get(
        Uri.https('people.googleapis.com', '/v1/people/me/connections', {
          'personFields': 'names',
          'sources': 'READ_SOURCE_TYPE_CONTACT',
          'pageSize': '1000',
          'pageToken': ?pageToken,
        }),
        headers,
      );
      for (final connection in data['connections'] as List? ?? const []) {
        final variants = (connection['names'] as List? ?? const [])
            .cast<Map<String, dynamic>>();
        final primary = variants.where(
          (n) => n['metadata']?['primary'] == true,
        );
        final name =
            (primary.firstOrNull ?? variants.firstOrNull)?['displayName']
                as String?;
        if (name != null && name.trim().isNotEmpty) {
          names.add((name: name.trim(), accountEmail: account));
        }
      }
      pageToken = data['nextPageToken'] as String?;
    } while (pageToken != null);
    names.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return List.unmodifiable(names);
  }

  Future<Map<String, dynamic>> _get(
    Uri url,
    Map<String, String> headers,
  ) async {
    final response = await _client
        .get(url, headers: headers)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode == 401) {
      throw const GoogleContactsException(
        'Google access expired. Connect again.',
      );
    }
    if (response.statusCode == 403) {
      throw const GoogleContactsException(
        'Google denied contact access. Check the app’s permissions and try again.',
      );
    }
    if (response.statusCode != 200) {
      throw StateError('Google Contacts request failed.');
    }
    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  }

  @override
  void dispose() {
    _disposed = true;
    _contacts.clear();
    super.dispose();
  }
}
