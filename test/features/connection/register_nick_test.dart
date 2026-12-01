import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irc_client/app/app.dart';
import 'package:irc_client/core/irc/hide_secrets.dart';
import 'package:irc_client/core/irc/irc_transport.dart';
import 'package:irc_client/core/irc/nick_registration.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/chat/data/chat_history_store.dart';
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/ircage/application/ircage_bouncer.dart';
import 'package:irc_client/features/ircage/data/always_on_access.dart';
import 'package:irc_client/features/ircage/data/outside_networks.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/networks_screen.dart';

class _Transport implements IrcTransport {
  final StreamController<String> incoming = StreamController<String>();
  final List<String> written = [];

  @override
  Future<void> connect() async {}

  @override
  Stream<String> get lines => incoming.stream;

  @override
  void writeLine(String line) => written.add(line);

  @override
  Future<void> close() async {}
}

const _libera = OutsideNetwork(
  id: 'libera',
  name: 'Libera.Chat',
  addr: 'ircs://irc.libera.chat:6697',
  tls: true,
  ipv6: true,
  login: OutsideLogin.certificate,
  needsLogin: true,
);

class _Networks extends OutsideNetworksService {
  @override
  Future<List<OutsideNetwork>> fetch() async => [_libera];
}

class _Access extends AlwaysOnAccessService {
  @override
  Future<AlwaysOnAccess> fetch(IrcageCredentials? creds) async =>
      const AlwaysOnAccess(
        state: AlwaysOnState.open,
        networks: 1,
        anyNetwork: false,
      );
}

void main() {
  test("NickServ's replies", () {
    for (final (text, reply) in [
      (
        'An email containing nickname activation instructions has been sent '
            'to \x02a@b.c\x02.',
        RegisterReply.registered,
      ),
      (
        '\x02dj\x02 is now registered to \x02a@b.c\x02.',
        RegisterReply.registered,
      ),
      ('Nickname \x02dj\x02 registered.', RegisterReply.registered),
      ('Account created, pending verification', RegisterReply.registered),
      ('\x02dj\x02 is already registered.', RegisterReply.taken),
      (
        'You must have been using this nick for at least 30 seconds to '
            'register.',
        RegisterReply.other,
      ),
      (
        'Sending email failed, sorry! Registration aborted.',
        RegisterReply.other,
      ),
      ('You cannot use your nickname as a password.', RegisterReply.other),
    ]) {
      expect(readRegisterReply(text), reply, reason: text);
    }
    for (final (text, yes) in [
      ('\x02dj\x02 has now been verified.', true),
      ('Your email address of \x02dj\x02 has been confirmed.', true),
      ('Verification failed. Invalid key for \x02dj\x02.', false),
      ('\x02dj\x02 is not awaiting verification.', false),
      ('Your email address is not confirmed.', false),
      ('Your account is unconfirmed', false),
      ('Invalid passcode.', false),
    ]) {
      expect(saysVerified(text), yes, reason: text);
    }
  });

  test('the code, or the command from the email', () {
    String? command(String typed, [List<String> replies = const []]) =>
        verifyCommand(typed, nick: 'dj', replies: replies);
    expect(
      command('/msg NickServ VERIFY REGISTER dj abc123\n'),
      'VERIFY REGISTER dj abc123',
    );
    expect(command(' /msg NickServ confirm  xyz9 '), 'CONFIRM xyz9');
    expect(command('abc123'), 'VERIFY REGISTER dj abc123');
    expect(
      command('xyz9', ['Your email address is not confirmed.']),
      'CONFIRM xyz9',
    );
    expect(
      command('xyz9', ['Account created, pending verification']),
      'VERIFY dj xyz9',
    );
    expect(command(''), isNull);
    expect(command('two words'), isNull);
    expect(command('/quit'), isNull);
    expect(command('/msg NickServ DROP dj'), isNull);
    // No second line gets out.
    expect(
      command('/msg NickServ VERIFY REGISTER dj a1b2\r\nQUIT'),
      'VERIFY REGISTER dj a1b2 QUIT',
    );
  });

  test("a password NickServ repeats isn't shown", () {
    expect(
      hideToldSecrets(
        'Your password is \x02hunter2\x02 - remember this for later use.',
      ),
      'Your password is \x02$hiddenSecret\x02 - remember this for later use.',
    );
    expect(hideToldSecrets('Your password is too short.'), contains('short'));
  });

  Future<
    (
      List<(String, _Transport)>,
      MemoryKeyValueStore,
      MemorySecretStore,
      MemoryChatHistoryStore,
    )
  >
  launch(WidgetTester tester, {bool signedIn = true, bool added = true}) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = MemoryKeyValueStore({
      if (added) ...{
        'customNetworks':
            '[{"host":"irc.libera.chat","name":"Libera.Chat","port":6697,'
            '"useTls":true}]',
        'savedConnection':
            '{"nick":"dj","networkHost":"irc.libera.chat",'
            '"networkHosts":["irc.libera.chat"]}',
      },
    });
    final secrets = MemorySecretStore();
    final history = MemoryChatHistoryStore();
    if (signedIn) {
      await IrcageAccountRepository(
        store,
        secrets,
      ).save(const IrcageCredentials(account: 'dj', password: 'pw'));
    }
    final transports = <(String, _Transport)>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          secretStoreProvider.overrideWithValue(secrets),
          chatHistoryStoreProvider.overrideWithValue(history),
          alwaysOnAccessServiceProvider.overrideWithValue(_Access()),
          outsideNetworksServiceProvider.overrideWithValue(_Networks()),
          transportFactoryProvider.overrideWithValue((
            host,
            port, {
            required useTls,
            trustedFingerprints = const {},
          }) {
            final t = _Transport();
            transports.add((host, t));
            return t;
          }),
        ],
        child: const IrcApp(),
      ),
    );
    await tester.pumpAndSettle();
    return (transports, store, secrets, history);
  }

  _Transport on(List<(String, _Transport)> all, String host) =>
      all.lastWhere((t) => t.$1 == host).$2;

  Future<void> openRegister(WidgetTester tester, _Transport t) async {
    t.incoming.add(':l.chat 001 dj :Welcome');
    await tester.pumpAndSettle();
    await showYou(tester);
    await networkMenu(tester, 'Libera.Chat', 'Register a nickname');
  }

  testWidgets('register, confirm with the email, then stay online', (
    tester,
  ) async {
    final (transports, store, secrets, history) = await launch(tester);
    final libera = on(transports, 'irc.libera.chat');
    await openRegister(tester, libera);
    expect(find.text('Register dj on Libera.Chat'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'New password for Libera.Chat'),
      'secret99',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Register'));
    await tester.pumpAndSettle();
    expect(find.text('Type a valid email address.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'a@b.co');
    await tester.tap(find.widgetWithText(FilledButton, 'Register'));
    await tester.pumpAndSettle();
    expect(libera.written.last, 'PRIVMSG NickServ :REGISTER secret99 a@b.co');
    expect(find.text('Waiting for NickServ…'), findsOneWidget);

    // Someone else's message changes nothing.
    libera.incoming.add(
      ':bob!b@h PRIVMSG dj :An email has been sent to a@b.co',
    );
    await tester.pumpAndSettle();
    expect(find.text('Command or code from the email'), findsNothing);
    libera.incoming.add(
      ':NickServ!n@services. NOTICE dj :An email containing nickname '
      'activation instructions has been sent to \x02a@b.co\x02.',
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Command or code from the email'),
      '/msg NickServ VERIFY REGISTER dj k3y',
    );
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(libera.written.last, 'PRIVMSG NickServ :VERIFY REGISTER dj k3y');
    libera.incoming.add(
      ':NickServ!n@services. NOTICE dj :\x02dj\x02 has now been verified.',
    );
    await tester.pumpAndSettle();
    expect(find.text('dj is registered'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    // Remembered in the keychain only, and offered to stay online.
    expect(secrets.values.values, contains('secret99'));
    expect(store.values.values.join(), isNot(contains('secret99')));
    expect(
      history.conversations.values.expand((l) => l).map((l) => l.text).join(),
      isNot(contains('secret99')),
    );
    expect(find.text('Stay online on Libera.Chat?'), findsOneWidget);
    await tester.tap(find.text('Stay online'));
    await tester.pump(const Duration(milliseconds: 500));
    // No asking for the password again: the bouncer is opened.
    expect(find.text('Log in on Libera.Chat'), findsNothing);
    expect(transports.map((t) => t.$1), contains(ircageBouncerHost));
    await tester.pump(const Duration(seconds: 25));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('taken, and logging in instead', (tester) async {
    final (transports, _, secrets, _) = await launch(tester, signedIn: false);
    final libera = on(transports, 'irc.libera.chat');
    await openRegister(tester, libera);
    await tester.enterText(
      find.widgetWithText(TextField, 'New password for Libera.Chat'),
      'secret99',
    );
    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'a@b.co');
    await tester.tap(find.widgetWithText(FilledButton, 'Register'));
    await tester.pumpAndSettle();
    libera.incoming.add(
      ':NickServ!n@services. NOTICE dj :\x02dj\x02 is already registered.',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Registered already'), findsOneWidget);
    await tester.tap(find.text('I already registered this nickname'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
    await tester.pumpAndSettle();
    expect(libera.written.last, 'PRIVMSG NickServ :IDENTIFY secret99');
    libera.incoming.add(
      ':NickServ!n@services. NOTICE dj :You are now identified for dj.',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('You are now identified'), findsWidgets);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(secrets.values.values, isNot(contains('secret99')));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('from the Add sheet: Direct, then register', (tester) async {
    final (transports, store, _, _) = await launch(tester, added: false);
    unawaited(
      ProviderScope.containerOf(tester.element(find.byType(IrcApp)))
          .read(routerProvider)
          .push('/add-network'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Add'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Nickname'), 'dj');
    await tester.tap(find.text("I don't have one: register it"));
    await tester.pump(const Duration(milliseconds: 500));
    on(transports, 'irc.libera.chat').incoming.add(':l.chat 001 dj :Welcome');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Register dj on Libera.Chat'), findsOneWidget);
    expect(store.getString('customNetworks'), contains('irc.libera.chat'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
