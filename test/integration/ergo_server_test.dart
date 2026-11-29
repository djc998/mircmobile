// Checks IRCage's own network config (server/irc/ircd.yaml) against a real
// Ergo: sign-up before connecting, SASL required, always-on, history,
// several devices on one account, and turning always-on off for an account.
//
// Needs a local Ergo: run `tool/ergo_test_server.sh`, then
//   IRCAGE_ERGO_PORT=16667 flutter test test/integration
// Without IRCAGE_ERGO_PORT these tests are skipped.
@Tags(['ergo'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:irc_client/core/irc/cap_negotiator.dart';
import 'package:irc_client/core/irc/irc_client.dart';
import 'package:irc_client/core/irc/irc_events.dart';
import 'package:irc_client/core/irc/irc_transport.dart';
import 'package:irc_client/core/irc/networks.dart';
import 'package:irc_client/features/ircage/data/ircage_account_service.dart';

final String? _port = Platform.environment['IRCAGE_ERGO_PORT'];
final int port = int.tryParse(_port ?? '') ?? 0;
const host = '127.0.0.1';
const password = 'correct-horse-9';

/// A different account name every call (and every run, so a test server
/// that keeps running between runs works).
final String _run = Random().nextInt(1 << 30).toRadixString(36);
int _count = 0;
String account(String name) => '$name$_run${_count++}';

/// A bare IRC connection: write lines, wait for lines.
class Line {
  Line._(this._socket) {
    _socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (l) {
            lines.add(l);
            _changed.add(null);
          },
          onDone: () {
            closed = true;
            _changed.add(null);
          },
        );
  }

  static Future<Line> connect() async =>
      Line._(await Socket.connect(host, port));

  final Socket _socket;
  final List<String> lines = [];
  final StreamController<void> _changed = StreamController.broadcast();
  bool closed = false;

  void send(String line) => _socket.write('$line\r\n');

  /// The first line (from [from] on) that matches, within [timeout].
  Future<String> waitFor(
    bool Function(String line) test, {
    int from = 0,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      for (var i = from; i < lines.length; i++) {
        if (test(lines[i])) return lines[i];
      }
      final left = deadline.difference(DateTime.now());
      if (left.isNegative || closed) {
        throw TimeoutException(
          'No matching line. Got:\n${lines.skip(from).join('\n')}',
        );
      }
      await _changed.stream.first.timeout(left, onTimeout: () {});
    }
  }

  /// Registers [name] before connecting (IRCv3 draft/account-registration),
  /// as the app's sign-up will.
  static Future<Line> register(String name) async {
    final c = await connect();
    c
      ..send('CAP LS 302')
      ..send('NICK $name')
      ..send('USER $name 0 * :$name')
      ..send('REGISTER * * $password');
    await c.waitFor((l) => l.contains('REGISTER SUCCESS'));
    c.send('CAP END');
    await c.waitFor((l) => l.contains(' 001 '));
    return c;
  }

  /// Logs in to [name] with SASL PLAIN, as the app does.
  static Future<Line> login(String name, {List<String> caps = const []}) async {
    final c = await connect();
    c
      ..send('CAP LS 302')
      ..send('NICK $name')
      ..send('USER $name 0 * :$name')
      ..send('CAP REQ :${['sasl', ...caps].join(' ')}');
    await c.waitFor((l) => l.contains('CAP * ACK'));
    c.send('AUTHENTICATE PLAIN');
    await c.waitFor((l) => l.startsWith('AUTHENTICATE +'));
    final plain = base64.encode(utf8.encode('\u0000$name\u0000$password'));
    c.send('AUTHENTICATE $plain');
    await c.waitFor((l) => l.contains(' 903 '));
    c.send('CAP END');
    await c.waitFor((l) => l.contains(' 001 '));
    return c;
  }

  /// Who is in [channel], by NAMES.
  Future<Set<String>> names(String channel) async {
    final from = lines.length;
    send('NAMES $channel');
    await waitFor((l) => l.contains(' 366 '), from: from);
    return {
      for (final l in lines.skip(from).where((l) => l.contains(' 353 ')))
        ...l
            .split(' :')
            .last
            .split(' ')
            .map((n) => n.replaceFirst(RegExp('^[~&@%+]+'), '')),
    };
  }

  /// A NickServ command's NOTICE replies.
  Future<String> nickServ(String command) async {
    final from = lines.length;
    send('PRIVMSG NickServ :$command');
    await waitFor((l) => l.contains('NOTICE'), from: from);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return lines.skip(from).where((l) => l.contains('NOTICE')).join('\n');
  }

  Future<void> close() async {
    send('QUIT');
    await _socket.close();
    _socket.destroy();
  }
}

void main() {
  final skip = port == 0
      ? 'Set IRCAGE_ERGO_PORT (run tool/ergo_test_server.sh first)'
      : null;

  test('a connection without an account is refused', () async {
    final c = await Line.connect();
    c
      ..send('NICK nobody$_run')
      ..send('USER x 0 * :x');
    final line = await c.waitFor(
      (l) => l.startsWith('ERROR') || l.contains('FAIL'),
    );
    expect(line, contains('SASL'));
    await c.close();
  }, skip: skip);

  test('sign up before connecting, then log in with SASL', () async {
    final name = account('ann');
    final signup = await Line.register(name);
    await signup.close();
    final again = await Line.login(name);
    expect(again.lines.join('\n'), contains('You are now logged in as $name'));
    await again.close();
  }, skip: skip);

  test('an account stays in its rooms after its app disconnects', () async {
    final ann = account('ann');
    final bob = account('bob');
    final a = await Line.register(ann);
    final b = await Line.register(bob);
    final room = '#ircage$_run';
    a.send('JOIN $room');
    b.send('JOIN $room');
    await b.waitFor((l) => l.contains('JOIN') && l.contains(bob));
    await a.close();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(await b.names(room), contains(ann));

    // A private message to the away account is accepted, not refused.
    final from = b.lines.length;
    b.send('PRIVMSG $ann :are you there?');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(b.lines.skip(from).where((l) => l.contains(' 401 ')), isEmpty);
    await b.close();
  }, skip: skip);

  test(
    'the app catches up on what it missed (IrcClient + CHATHISTORY)',
    () async {
      final ann = account('ann');
      final bob = account('bob');
      final room = '#catchup$_run';
      final a = await Line.register(ann);
      a.send('JOIN $room');
      await a.waitFor((l) => l.contains('JOIN'));
      await a.close();
      final b = await Line.register(bob);
      b
        ..send('JOIN $room')
        ..send('PRIVMSG $room :hello while you were away')
        ..send('PRIVMSG $ann :a private hello');
      await Future<void>.delayed(const Duration(milliseconds: 500));

      final client = IrcClient(
        IrcConnectionConfig(
          host: host,
          port: port,
          useTls: false,
          nick: ann,
          sasl: SaslCredentials(account: ann, password: password),
          autoReconnect: false,
        ),
      );
      final messages = <MessageEvent>[];
      final registered = Completer<void>();
      final batches = StreamController<HistoryBatchEvent>.broadcast();
      final sub = client.events.listen((e) {
        if (e is RegisteredEvent && !registered.isCompleted) {
          registered.complete();
        }
        if (e is MessageEvent) messages.add(e);
        if (e is HistoryBatchEvent) batches.add(e);
      });
      await client.connect();
      await registered.future.timeout(const Duration(seconds: 5));
      expect(client.supportsHistory, isTrue);

      for (final target in [room, bob]) {
        final done = batches.stream.first;
        client.requestHistory(target);
        await done.timeout(const Duration(seconds: 5));
      }
      expect(
        messages.where((m) => m.history).map((m) => m.text),
        containsAll(['hello while you were away', 'a private hello']),
      );
      await sub.cancel();
      await client.dispose();
      await b.close();
    },
    skip: skip,
  );

  test('a phone and a Mac share one account', () async {
    final ann = account('ann');
    final bob = account('bob');
    final room = '#devices$_run';
    final phone = await Line.register(ann);
    final mac = await Line.login(ann);
    phone.send('JOIN $room');
    await mac.waitFor((l) => l.contains('JOIN') && l.contains(room));
    final b = await Line.register(bob);
    b
      ..send('JOIN $room')
      ..send('PRIVMSG $room :both of you?');
    for (final device in [phone, mac]) {
      await device.waitFor((l) => l.contains('both of you?'));
    }
    for (final c in [phone, mac, b]) {
      await c.close();
    }
  }, skip: skip);

  test('turning always-on off takes an away account offline', () async {
    final ann = account('ann');
    final op = account('op');
    final room = '#window$_run';
    final a = await Line.register(ann);
    a.send('JOIN $room');
    await a.waitFor((l) => l.contains('JOIN'));
    await a.close();

    // What the tier-sync service does when a free window ends.
    final o = await Line.register(op);
    o.send('OPER admin testoper');
    await o.waitFor((l) => l.contains(' 381 '));
    o.send('JOIN $room');
    await o.waitFor((l) => l.contains('JOIN') && l.contains(op));
    expect(await o.names(room), contains(ann));
    final reply = await o.nickServ('SASET $ann always-on false');
    expect(reply, contains('Successfully changed'));
    // The setting alone leaves the away account where it is...
    expect(await o.names(room), contains(ann));
    // ...until its (zero) sessions are logged out.
    await o.nickServ('CLIENTS LOGOUT $ann all');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(await o.names(room), isNot(contains(ann)));

    // Now a private message to them fails, as the spec says.
    final from = o.lines.length;
    o.send('PRIVMSG $ann :hello?');
    await o.waitFor((l) => l.contains(' 401 '), from: from);

    // Opening the app (logging in) and turning it back on works.
    final back = await Line.login(ann);
    expect(await back.nickServ('SET always-on true'), contains('Successfully'));
    await back.close();
    await o.close();
  }, skip: skip);

  test('a phone registers for push notifications (WEBPUSH)', () async {
    final name = account('ann');
    await (await Line.register(name)).close();
    final c = await Line.login(name, caps: ['draft/webpush']);
    // The server's key, which the push relay checks its pushes against
    // (ISUPPORT can arrive just after the welcome, so wait for it).
    expect(await c.waitFor((l) => l.contains('VAPID=')), contains('VAPID='));
    // RFC 8291's example subscription keys (any valid P-256 key works).
    // Ergo sends a test push to the endpoint first and refuses it if that
    // fails; it only sends to public HTTPS addresses, so this one (which
    // can't be reached) is refused, after Ergo accepted the keys.
    const endpoint =
        'https://push.ircage.invalid/v1/push/AAAAAAAAAAAAAAAAAAAAAA';
    const keys =
        'p256dh=BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4'
        'bjyPjs7Vd8pZGH6SRpkNtoIAiw4;auth=BTBZMqHH6r4Tts7J_aSIgg';
    final from = c.lines.length;
    c.send('WEBPUSH REGISTER $endpoint $keys');
    expect(
      await c.waitFor(
        (l) => l.contains('WEBPUSH'),
        from: from,
        timeout: const Duration(seconds: 20),
      ),
      contains('Test push message failed to send'),
    );
    await c.close();
  }, skip: skip);

  test("the app's account service signs up and checks sign-ins", () async {
    // The test server sends no email, so sign-up finishes at once.
    final service = IrcageAccountService(
      transportFactory: defaultTransportFactory,
      network: IrcNetwork(
        name: 'test',
        host: host,
        port: port,
        useTls: false,
        description: '',
      ),
    );
    final name = account('app');
    final outcome = await service.signUp(
      account: name,
      email: '$name@example.com',
      password: password,
    );
    expect(outcome.result, SignUpResult.done);
    expect(
      (await service.signUp(
        account: name,
        email: 'other@example.com',
        password: password,
      )).result,
      SignUpResult.accountTaken,
    );
    expect(
      await service.checkSignIn(account: name, password: password),
      SignInResult.ok,
    );
    expect(
      await service.checkSignIn(account: name, password: 'not-it-123'),
      SignInResult.wrongPassword,
    );
  }, skip: skip);
}
