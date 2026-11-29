import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:irc_client/core/irc/irc_transport.dart';
import 'package:irc_client/features/ircage/data/ircage_account_help.dart';

/// A pretend irc.ircage.com for one connection: answers sign-up, the
/// emailed code and SASL the way Ergo does. Accounts live in the server's
/// `accounts`, shared by every connection from the same [FakeIrcageServer].
class FakeIrcageConnection implements IrcTransport {
  FakeIrcageConnection(this.server);

  final FakeIrcageServer server;
  final StreamController<String> _in = StreamController<String>.broadcast();
  final List<String> written = [];
  bool closed = false;

  @override
  Future<void> connect() async {
    if (server.offline) throw StateError('offline');
  }

  @override
  Stream<String> get lines => _in.stream;

  void _reply(String line) => scheduleMicrotask(() {
    if (!_in.isClosed) _in.add(line);
  });

  @override
  void writeLine(String line) {
    written.add(line);
    final words = line.split(' ');
    switch (words.first) {
      case 'REGISTER':
        final (name, email) = (words[1], words[2]);
        if (server.accounts.containsKey(name.toLowerCase())) {
          _reply(':s FAIL REGISTER ACCOUNT_EXISTS $name :Username taken');
        } else if (!email.contains('@')) {
          _reply(':s FAIL REGISTER INVALID_EMAIL $name :Bad email');
        } else {
          server.accounts[name.toLowerCase()] = (
            password: words.sublist(3).join(' '),
            verified: false,
          );
          _reply(
            ':s REGISTER VERIFICATION_REQUIRED $name :Code sent to $email',
          );
        }
      case 'VERIFY':
        final name = words[1].toLowerCase();
        final a = server.accounts[name];
        if (a != null && words[2] == server.code) {
          server.accounts[name] = (password: a.password, verified: true);
          _reply(
            ':s VERIFY SUCCESS ${words[1]} :Account successfully registered',
          );
        } else {
          _reply(':s FAIL VERIFY INVALID_CODE :Invalid verification code');
        }
      // Like Ergo: the feature list comes first, in two parts.
      case 'CAP' when words.length > 1 && words[1] == 'LS':
        _reply(':s CAP * LS * :sasl=PLAIN draft/account-registration');
        _reply(':s CAP * LS :server-time message-tags');
      case 'CAP' when words.length > 1 && words[1] == 'REQ':
        _reply(':s CAP * ACK :sasl');
      case 'AUTHENTICATE' when words[1] == 'PLAIN':
        _reply('AUTHENTICATE +');
      case 'AUTHENTICATE':
        final parts = utf8.decode(base64.decode(words[1])).split('\u0000');
        final a = server.accounts[parts[1].toLowerCase()];
        if (a == null || a.password != parts[2]) {
          _reply(':s 904 * :SASL authentication failed');
        } else if (!a.verified) {
          _reply(':s NOTE AUTHENTICATE VERIFICATION_REQUIRED * :Unverified');
          _reply(':s 904 * :SASL authentication failed');
        } else {
          _reply(':s 903 * :Authentication successful');
        }
    }
  }

  @override
  Future<void> close() async {
    closed = true;
    await _in.close();
  }
}

class FakeIrcageServer {
  final Map<String, ({String password, bool verified})> accounts = {};
  final List<FakeIrcageConnection> connections = [];

  /// The code every verification email carries.
  String code = 'c0de42';

  /// Connections fail when true.
  bool offline = false;

  /// The code every password reset email carries.
  String resetCode = 'r3set99';

  /// Names whose reset email was asked for.
  final List<String> resetEmails = [];

  /// The account help service at push.ircage.com
  /// (`server/push-relay/src/account.js`), answering from [accounts].
  IrcageAccountHelp get help => IrcageAccountHelp(
    client: MockClient((request) async {
      http.Response answer(Object body) => http.Response(jsonEncode(body), 200);
      final path = request.url.path;
      if (path == '/v1/account/available') {
        final name = request.url.queryParameters['name']!.toLowerCase();
        return answer({'available': !accounts.containsKey(name)});
      }
      final body = jsonDecode(request.body) as Map<String, Object?>;
      final name = (body['account']! as String).toLowerCase();
      final account = accounts[name];
      if (path == '/v1/account/reset') {
        if (account == null) return answer({'result': 'unknown'});
        if (!account.verified) return answer({'result': 'unconfirmed'});
        resetEmails.add(name);
        return answer({'result': 'sent'});
      }
      if (path == '/v1/account/reset/confirm') {
        if (account == null) return answer({'result': 'unknown'});
        if (body['code'] != resetCode || !resetEmails.contains(name)) {
          return answer({'result': 'wrong-code'});
        }
        accounts[name] = (
          password: body['password']! as String,
          verified: true,
        );
        return answer({'result': 'done'});
      }
      return http.Response('', 404);
    }),
  );

  IrcTransport transport(
    String host,
    int port, {
    required bool useTls,
    Set<String> trustedFingerprints = const {},
  }) {
    final c = FakeIrcageConnection(this);
    connections.add(c);
    return c;
  }
}
