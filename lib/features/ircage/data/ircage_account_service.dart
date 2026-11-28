/// Accounts on IRCage's own network (irc.ircage.com): sign up, confirm the
/// emailed code, and check a sign-in, each over a short connection of its
/// own before the real one opens.
///
/// The server only lets in logged-in accounts, so sign-up happens before a
/// connection completes (IRCv3 `draft/account-registration`): `REGISTER`
/// then `VERIFY` with the code from the email. See docs/server.md.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irc_client/core/irc/irc_message.dart';
import 'package:irc_client/core/irc/irc_transport.dart';
import 'package:irc_client/core/irc/networks.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';

/// IRCage's own network.
const IrcNetwork ircageNetwork = IrcNetwork(
  name: 'IRCage',
  host: 'irc.ircage.com',
  description: 'Our own network: you stay online, even with the app closed.',
);

/// Rooms every IRCage account joins.
const List<String> ircageStarterRooms = ['#ircage', '#help'];

/// Whether [host] is IRCage's network.
bool isIrcage(String host) =>
    host.toLowerCase() == ircageNetwork.host.toLowerCase();

/// How a sign-up went.
enum SignUpResult {
  /// Created; a code was emailed and must be entered (`VERIFY`).
  needsCode,

  /// Created and ready (servers that don't verify email).
  done,

  accountTaken,
  badName,
  badEmail,
  badPassword,

  /// No answer, no connection, or an error the server didn't explain.
  failed,
}

enum VerifyResult { done, wrongCode, failed }

enum SignInResult { ok, wrongPassword, needsCode, failed }

class SignUpOutcome {
  const SignUpOutcome(this.result, [this.message]);

  final SignUpResult result;

  /// The server's own words, for [SignUpResult.failed].
  final String? message;
}

class IrcageAccountService {
  IrcageAccountService({
    required this.transportFactory,
    this.network = ircageNetwork,
    this.timeout = const Duration(seconds: 20),
  });

  final IrcTransportFactory transportFactory;
  final IrcNetwork network;
  final Duration timeout;

  /// The code from what was pasted: the code itself, or the whole
  /// `/MSG NickServ VERIFY name code` line from the email.
  static String codeFrom(String pasted) {
    final words = pasted.trim().split(RegExp(r'\s+'));
    return words.isEmpty ? '' : words.last;
  }

  Future<SignUpOutcome> signUp({
    required String account,
    required String email,
    required String password,
  }) => _session(account, (s) async {
    s.send('REGISTER $account $email $password');
    final m = await s.next(
      (m) =>
          (m.command == 'REGISTER' ||
              (m.command == 'FAIL' && m.params.firstOrNull == 'REGISTER')) &&
          m.params.isNotEmpty,
    );
    if (m == null) return const SignUpOutcome(SignUpResult.failed);
    if (m.command == 'REGISTER') {
      return SignUpOutcome(switch (m.params.first) {
        'SUCCESS' => SignUpResult.done,
        'VERIFICATION_REQUIRED' => SignUpResult.needsCode,
        _ => SignUpResult.failed,
      });
    }
    final code = m.params.length > 1 ? m.params[1] : '';
    return SignUpOutcome(switch (code) {
      'ACCOUNT_EXISTS' || 'ALREADY_REGISTERED' => SignUpResult.accountTaken,
      'INVALID_USERNAME' || 'ACCOUNT_NAME_MUST_BE_NICK' => SignUpResult.badName,
      'INVALID_EMAIL' || 'UNACCEPTABLE_EMAIL' => SignUpResult.badEmail,
      'INVALID_PASSWORD' => SignUpResult.badPassword,
      _ => SignUpResult.failed,
    }, m.trailing);
  }, onError: const SignUpOutcome(SignUpResult.failed));

  Future<VerifyResult> verify({
    required String account,
    required String code,
  }) => _session(account, (s) async {
    s.send('VERIFY $account ${codeFrom(code)}');
    final m = await s.next(
      (m) =>
          m.command == 'VERIFY' ||
          (m.command == 'FAIL' && m.params.firstOrNull == 'VERIFY'),
    );
    if (m == null) return VerifyResult.failed;
    if (m.command == 'VERIFY') {
      return m.params.firstOrNull == 'SUCCESS'
          ? VerifyResult.done
          : VerifyResult.failed;
    }
    return m.params.contains('INVALID_CODE')
        ? VerifyResult.wrongCode
        : VerifyResult.failed;
  }, onError: VerifyResult.failed);

  /// Logs in with SASL PLAIN and disconnects: is the password right, and is
  /// the account confirmed?
  Future<SignInResult> checkSignIn({
    required String account,
    required String password,
  }) => _session(account, (s) async {
    s.send('CAP REQ :sasl');
    // The server lists its features (CAP LS) first; wait for the answer.
    final ack = await s.next(
      (m) =>
          m.command == 'CAP' &&
          (m.params.contains('ACK') || m.params.contains('NAK')),
    );
    if (ack == null || !ack.params.contains('ACK')) return SignInResult.failed;
    s.send('AUTHENTICATE PLAIN');
    if (await s.next((m) => m.command == 'AUTHENTICATE') == null) {
      return SignInResult.failed;
    }
    final plain = base64.encode(utf8.encode('\u0000$account\u0000$password'));
    s.send('AUTHENTICATE $plain');
    var unverified = false;
    final m = await s.next((m) {
      if (m.command == 'NOTE' && m.params.contains('VERIFICATION_REQUIRED')) {
        unverified = true;
      }
      return m.command == '903' || m.command == '904' || m.command == '905';
    });
    if (unverified) return SignInResult.needsCode;
    return switch (m?.command) {
      '903' => SignInResult.ok,
      '904' => SignInResult.wrongPassword,
      _ => SignInResult.failed,
    };
  }, onError: SignInResult.failed);

  /// Opens a connection, introduces itself as [nick] without finishing
  /// registration, runs [body], and always disconnects.
  Future<T> _session<T>(
    String nick,
    Future<T> Function(_Session s) body, {
    required T onError,
  }) async {
    final transport = transportFactory(
      network.host,
      network.port,
      useTls: network.useTls,
    );
    final session = _Session(transport, timeout);
    try {
      await transport.connect().timeout(timeout);
      session
        ..listen()
        ..send('CAP LS 302')
        ..send('NICK $nick')
        ..send('USER $nick 0 * :$nick');
      return await body(session);
    } on Object {
      return onError;
    } finally {
      await (session..send('QUIT')).close();
    }
  }
}

/// One short connection: send lines, wait for a matching message.
class _Session {
  _Session(this._transport, this._timeout);

  final IrcTransport _transport;
  final Duration _timeout;
  final List<IrcMessage> _received = [];
  final StreamController<void> _changed = StreamController.broadcast();
  StreamSubscription<String>? _sub;
  bool _closed = false;

  void listen() {
    _sub = _transport.lines.listen(
      (line) {
        try {
          final m = IrcMessage.parse(line);
          if (m.command == 'PING') {
            send('PONG :${m.trailing ?? ''}');
          }
          _received.add(m);
        } on Object {
          return;
        }
        _changed.add(null);
      },
      onDone: () {
        _closed = true;
        _changed.add(null);
      },
      onError: (Object _) {
        _closed = true;
        _changed.add(null);
      },
    );
  }

  void send(String line) {
    if (_closed) return;
    try {
      _transport.writeLine(line);
    } on Object {
      _closed = true;
    }
  }

  /// The first message not yet looked at that passes [test], or null when
  /// the connection closes or nothing comes in time.
  Future<IrcMessage?> next(bool Function(IrcMessage m) test) async {
    final deadline = DateTime.now().add(_timeout);
    var seen = 0;
    while (true) {
      while (seen < _received.length) {
        final m = _received[seen++];
        if (test(m)) {
          _received.removeRange(0, seen);
          return m;
        }
      }
      final left = deadline.difference(DateTime.now());
      if (_closed || left.isNegative) return null;
      await _changed.stream.first.timeout(left, onTimeout: () {});
    }
  }

  Future<void> close() async {
    _closed = true;
    await _sub?.cancel();
    await _changed.close();
    try {
      await _transport.close();
    } on Object {
      return;
    }
  }
}

final ircageAccountServiceProvider = Provider<IrcageAccountService>(
  (ref) => IrcageAccountService(
    transportFactory: ref.watch(transportFactoryProvider),
  ),
);
