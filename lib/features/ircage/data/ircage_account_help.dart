/// Account help that needs no sign-in: the password reset email, the new
/// password, and whether a name is free. IRCage's server only lets in
/// signed-in accounts, so these go through the IRCage service at
/// push.ircage.com, which asks the server's NickServ
/// (`server/push-relay/src/account.js`).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

enum ResetEmailResult {
  sent,

  /// No account has that name.
  unknown,

  /// The account was never confirmed (its sign-up code is still needed).
  unconfirmed,

  /// The account has no email address (accounts made before email
  /// was required).
  noEmail,

  /// One was sent within the hour; that one still works.
  later,

  failed,
}

enum ResetPasswordResult { done, wrongCode, badPassword, unknown, failed }

class IrcageAccountHelp {
  IrcageAccountHelp({http.Client? client, Uri? service})
    : _client = client ?? http.Client(),
      service = service ?? defaultService;

  static final Uri defaultService = Uri.parse('https://push.ircage.com');

  final Uri service;
  final http.Client _client;

  static const _timeout = Duration(seconds: 20);

  /// The code from what was pasted: the code itself, or the whole
  /// `/MSG NickServ RESETPASS name code new_password` line from the email.
  static String codeFrom(String pasted) {
    final words = pasted.trim().split(RegExp(r'\s+'));
    final at = words.indexWhere((w) => w.toUpperCase() == 'RESETPASS');
    if (at >= 0 && at + 2 < words.length) return words[at + 2];
    return words.isEmpty ? '' : words.last;
  }

  /// Emails [account]'s address a code to set a new password.
  Future<ResetEmailResult> sendResetEmail(String account) async {
    final body = await _post('/v1/account/reset', {'account': account});
    return switch (body?['result']) {
      'sent' => ResetEmailResult.sent,
      'unknown' => ResetEmailResult.unknown,
      'unconfirmed' => ResetEmailResult.unconfirmed,
      'no-email' => ResetEmailResult.noEmail,
      'later' => ResetEmailResult.later,
      _ => ResetEmailResult.failed,
    };
  }

  /// Sets [password] with the [code] from the reset email.
  Future<ResetPasswordResult> resetPassword({
    required String account,
    required String code,
    required String password,
  }) async {
    final body = await _post('/v1/account/reset/confirm', {
      'account': account,
      'code': codeFrom(code),
      'password': password,
    });
    return switch (body?['result']) {
      'done' => ResetPasswordResult.done,
      'wrong-code' => ResetPasswordResult.wrongCode,
      'bad-password' => ResetPasswordResult.badPassword,
      'unknown' => ResetPasswordResult.unknown,
      _ => ResetPasswordResult.failed,
    };
  }

  /// Whether nobody has [name] yet; null when it couldn't be checked.
  Future<bool?> isAvailable(String name) async {
    try {
      final response = await _client
          .get(
            service.replace(
              path: '/v1/account/available',
              queryParameters: {'name': name},
            ),
          )
          .timeout(_timeout);
      if (response.statusCode != 200) return null;
      final available = (jsonDecode(response.body) as Map)['available'];
      return available is bool ? available : null;
    } on Object {
      return null;
    }
  }

  Future<Map<String, Object?>?> _post(
    String path,
    Map<String, String> body,
  ) async {
    try {
      final response = await _client
          .post(
            service.resolve(path),
            headers: {'content-type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(_timeout);
      if (response.statusCode != 200) return null;
      return jsonDecode(response.body) as Map<String, Object?>;
    } on Object {
      return null;
    }
  }

  void dispose() => _client.close();
}

final ircageAccountHelpProvider = Provider<IrcageAccountHelp>((ref) {
  final help = IrcageAccountHelp();
  ref.onDispose(help.dispose);
  return help;
});
