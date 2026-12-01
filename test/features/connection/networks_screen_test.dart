import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:irc_client/app/app.dart';
import 'package:irc_client/core/irc/irc_events.dart';
import 'package:irc_client/core/irc/irc_transport.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/connection/presentation/add_network_sheet.dart';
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

class _Networks extends OutsideNetworksService {
  _Networks([this.list]);

  final List<OutsideNetwork>? list;

  @override
  Future<List<OutsideNetwork>> fetch() async => list ?? _list;
}

class _Access extends AlwaysOnAccessService {
  _Access(this.answers);

  /// One per question; the last is repeated.
  final List<AlwaysOnAccess> answers;
  final List<String?> asked = [];

  @override
  Future<AlwaysOnAccess> fetch(IrcageCredentials? creds) async {
    asked.add(creds?.account);
    return answers.length > 1 ? answers.removeAt(0) : answers.single;
  }
}

const _tester = AlwaysOnAccess(state: AlwaysOnState.open, networks: 3);
const _member = AlwaysOnAccess(
  state: AlwaysOnState.open,
  networks: 1,
  anyNetwork: false,
);
const _full = AlwaysOnAccess(
  state: AlwaysOnState.full,
  networks: 1,
  anyNetwork: false,
);

final String _fp = List.filled(64, 'AB').join(':');
final List<OutsideNetwork> _list = [
  const OutsideNetwork(
    id: 'libera',
    name: 'Libera.Chat',
    addr: 'ircs://irc.libera.chat:6697',
    tls: true,
    users: 31359,
    description: 'Free and open-source software.',
    login: OutsideLogin.certificate,
  ),
  const OutsideNetwork(
    id: 'europnet',
    name: 'EuropNet',
    addr: 'ircs://irc.europnet.org:6697',
    tls: true,
    adult: true,
  ),
  const OutsideNetwork(
    id: 'gimpnet',
    name: 'GIMPnet',
    addr: 'ircs://irc.gimp.org:6697',
    tls: true,
    alwaysOn: false,
  ),
  const OutsideNetwork(
    id: 'dalnet',
    name: 'DALnet',
    addr: 'ircs://ipv6.dal.net:6697',
    tls: true,
  ),
  OutsideNetwork(
    id: 'efnet',
    name: 'EFnet',
    addr: 'ircs://irc.underworld.no:9999',
    tls: true,
    certfp: _fp,
  ),
  const OutsideNetwork(
    id: 'undernet',
    name: 'Undernet',
    addr: 'irc+insecure://irc.undernet.org:6667',
    tls: false,
  ),
];

const _caps = 'batch message-tags sasl server-time soju.im/bouncer-networks';

void main() {
  group('Always on logins', () {
    const rizon = OutsideNetwork(
      id: 'rizon',
      name: 'Rizon',
      addr: 'ircs://irc.rizon.net:6697',
      tls: true,
      login: OutsideLogin.password,
    );
    const dalnet = OutsideNetwork(
      id: 'dalnet',
      name: 'DALnet',
      addr: 'ircs://ipv6.dal.net:6697',
      tls: true,
      login: OutsideLogin.nickserv,
    );
    const pw = r'pa ss"w\d';

    test('the bouncer commands for each kind of login', () {
      expect(
        loginCommands(
          _list.first,
          name: 'Libera.Chat',
          account: 'dj',
          password: pw,
          nick: 'dj',
        ),
        [
          'certfp generate -network "Libera.Chat"',
          'network update "Libera.Chat"',
        ],
      );
      expect(
        loginCommands(
          rizon,
          name: 'Rizon',
          account: 'acct',
          password: pw,
          nick: 'dj',
        ),
        [
          r'sasl set-plain -network "Rizon" "acct" "pa ss\"w\\d"',
          'network update "Rizon"',
        ],
      );
      // DALnet's NickServ, and only the current nickname's password.
      expect(
        loginCommands(
          dalnet,
          name: 'DALnet',
          account: 'dj',
          password: 'pw',
          nick: 'dj',
        ),
        [
          [
            'network update "DALnet" -connect-command',
            '"PRIVMSG NickServ@services.dal.net :IDENTIFY pw"',
          ].join(' '),
        ],
      );
      expect(
        loginCommands(
          _list.firstWhere((n) => n.id == 'undernet'),
          name: 'Undernet',
          account: 'dj',
          password: 'pw',
          nick: 'dj',
        ),
        isEmpty,
      );
    });

    test('no login without encryption, whatever the list says', () {
      final n = OutsideNetwork.fromJson({
        'id': 'x',
        'name': 'X',
        'addr': 'irc+insecure://irc.x.org:6667',
        'tls': false,
        'login': 'password',
      })!;
      expect(n.login, OutsideLogin.none);
      expect(
        OutsideNetwork.fromJson({
          'id': 'x',
          'name': 'X',
          'addr': 'ircs://irc.x.org:6697',
          'tls': true,
          'login': 'certificate',
        })!.login,
        OutsideLogin.certificate,
      );
    });

    test('what the sheet says happens to the password', () {
      expect(alwaysOnLoginNote(_list.first), contains("isn't kept"));
      expect(alwaysOnLoginNote(rizon), contains('keeps this password'));
      expect(alwaysOnLoginNote(dalnet), contains('deleted when you remove'));
      expect(
        alwaysOnLoginNote(_list.firstWhere((n) => n.id == 'efnet')),
        isNull,
      );
    });
  });

  testWidgets('Always on with a login: a certificate, the password used once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = MemoryKeyValueStore({'ircageBouncerUsed': '1'});
    final secrets = MemorySecretStore();
    await IrcageAccountRepository(
      store,
      secrets,
    ).save(const IrcageCredentials(account: 'DJC998', password: 'pw'));
    final transports = <_Transport>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          secretStoreProvider.overrideWithValue(secrets),
          outsideNetworksServiceProvider.overrideWithValue(_Networks()),
          transportFactoryProvider.overrideWithValue((
            host,
            port, {
            required useTls,
            trustedFingerprints = const {},
          }) {
            final t = _Transport();
            transports.add(t);
            return t;
          }),
        ],
        child: const IrcApp(),
      ),
    );
    await tester.pumpAndSettle();
    final bouncer = transports.single;
    bouncer.incoming
      ..add(':bnc CAP * LS :$_caps')
      ..add(':bnc CAP * ACK :$_caps')
      ..add('AUTHENTICATE +')
      ..add(':bnc 903 djc998 :SASL authentication successful')
      ..add(':bnc 001 djc998 :Welcome to soju');
    await tester.pumpAndSettle();
    unawaited(
      ProviderScope.containerOf(tester.element(find.byType(IrcApp)))
          .read(routerProvider)
          .push('/add-network'),
    );
    await tester.pumpAndSettle();

    final add = find.descendant(
      of: find.ancestor(
        of: find.text('Libera.Chat'),
        matching: find.byType(InkWell),
      ),
      matching: find.byType(OutlinedButton),
    );
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Nickname'), 'dj');
    await tester.tap(find.text('I have a registered nickname'));
    await tester.pumpAndSettle();
    expect(find.textContaining("The password isn't kept"), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'secret',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Add Libera.Chat'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      bouncer.written,
      contains(
        startsWith(
          'PRIVMSG BouncerServ :network create -addr ircs://irc.libera.chat:6697',
        ),
      ),
    );

    // Leaving the page doesn't stop the login.
    await tester.tap(find.byTooltip('Back'));
    await tester.pump(const Duration(milliseconds: 500));
    // The bouncer lists it; the app opens its own connection to it.
    bouncer.incoming.add(
      'BOUNCER NETWORK 9 name=Libera.Chat;host=irc.libera.chat;state=connected',
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      bouncer.written,
      containsAllInOrder([
        'PRIVMSG BouncerServ :certfp generate -network "Libera.Chat"',
        'PRIVMSG BouncerServ :network update "Libera.Chat"',
      ]),
    );
    final libera = transports.last;
    libera.incoming.add(':bnc 001 dj :Welcome');
    // The reconnect with the certificate.
    bouncer.incoming.add('BOUNCER NETWORK 9 state=connecting');
    await tester.pump(const Duration(milliseconds: 500));
    bouncer.incoming.add('BOUNCER NETWORK 9 state=connected');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(
      libera.written,
      containsAllInOrder([
        'PRIVMSG NickServ :IDENTIFY secret',
        'PRIVMSG NickServ :CERT ADD',
      ]),
    );
    // Nothing was told to keep the password.
    expect(bouncer.written.where((l) => l.contains('secret')), isEmpty);
    expect(store.values.values.join(), isNot(contains('secret')));
    expect(secrets.values.values, isNot(contains('secret')));
    // Its message follows the "Adding Libera.Chat" one.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('asked NickServ'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  for (final (name, nickServ, done) in [
    ('linked', 'Added fingerprint', true),
    ('not linked', 'Insufficient parameters', false),
  ]) {
    testWidgets('a network that needs the login first: $name', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemoryKeyValueStore({
        'ircageBouncerUsed': '1',
        'customNetworks':
            '[{"host":"irc.libera.chat","name":"Libera.Chat","port":6697,'
            '"useTls":true}]',
        'savedConnection': '{"nick":"dj","networkHost":""}',
      });
      final secrets = MemorySecretStore();
      await IrcageAccountRepository(
        store,
        secrets,
      ).save(const IrcageCredentials(account: 'dj', password: 'pw'));
      final transports = <(String, _Transport)>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(store),
            secretStoreProvider.overrideWithValue(secrets),
            alwaysOnAccessServiceProvider.overrideWithValue(_Access([_member])),
            outsideNetworksServiceProvider.overrideWithValue(
              _Networks([
                const OutsideNetwork(
                  id: 'libera',
                  name: 'Libera.Chat',
                  addr: 'ircs://irc.libera.chat:6697',
                  tls: true,
                  ipv6: true,
                  login: OutsideLogin.certificate,
                  needsLogin: true,
                ),
              ]),
            ),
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
      final bouncer = transports
          .firstWhere((t) => t.$1 == ircageBouncerHost)
          .$2;
      bouncer.incoming
        ..add(':bnc CAP * LS :$_caps')
        ..add(':bnc CAP * ACK :$_caps')
        ..add('AUTHENTICATE +')
        ..add(':bnc 903 dj :SASL authentication successful')
        ..add(':bnc 001 dj :Welcome to soju');
      await tester.pumpAndSettle();
      await showYou(tester);
      await networkMenu(tester, 'Libera.Chat', 'Stay online with IRCage');
      expect(find.textContaining('has a confirmed email'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Password'),
        'secret',
      );
      await tester.tap(find.text('Log in').last);
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        bouncer.written.where((l) => l.contains('network create')).single,
        endsWith('-enabled false'),
      );
      bouncer.incoming.add(
        // One message.
        // ignore: missing_whitespace_between_adjacent_strings
        'BOUNCER NETWORK 9 state=disconnected;name=Libera.Chat;'
        'host=irc.libera.chat',
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        bouncer.written,
        containsAllInOrder([
          // One command.
          // ignore: no_adjacent_strings_in_list
          'PRIVMSG BouncerServ :sasl set-plain -network "Libera.Chat" '
              '"dj" "secret"',
          'PRIVMSG BouncerServ :network update "Libera.Chat" -enabled true',
        ]),
      );
      // Not linked before it's in.
      expect(
        bouncer.written.where((l) => l.contains('certfp generate')),
        isEmpty,
      );
      final libera = transports.last.$2;
      libera.incoming.add(':bnc 001 dj :Welcome');
      bouncer.incoming.add('BOUNCER NETWORK 9 state=connected');
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      final fp = 'ab' * 64;
      bouncer.incoming.add(
        ':BouncerServ!b@bnc PRIVMSG dj :SHA-512 fingerprint: $fp',
      );
      await tester.pump(const Duration(seconds: 1));
      expect(libera.written, contains('PRIVMSG NickServ :CERT ADD $fp'));
      libera.incoming.add(
        ':NickServ!n@services NOTICE dj :$nickServ \x02$fp\x02',
      );
      await tester.pump(const Duration(seconds: 1));
      if (done) {
        expect(
          bouncer.written,
          contains('PRIVMSG BouncerServ :network update "Libera.Chat"'),
        );
        bouncer.incoming.add('BOUNCER NETWORK 9 state=connecting');
        await tester.pump(const Duration(seconds: 1));
        bouncer.incoming.add('BOUNCER NETWORK 9 state=connected');
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump(const Duration(seconds: 25));
      await tester.pumpAndSettle();
      expect(
        bouncer.written.contains(
          'PRIVMSG BouncerServ :sasl reset -network "Libera.Chat"',
        ),
        !done,
      );
      expect(
        bouncer.written.contains(
          'PRIVMSG BouncerServ :network update "Libera.Chat" -enabled false',
        ),
        !done,
      );
      // Stays Direct when it didn't work; the password is nowhere here.
      expect(
        store.getString('customNetworks')?.contains('irc.libera.chat') ?? false,
        !done,
      );
      expect(store.values.values.join(), isNot(contains('secret')));
      expect(secrets.values.values, isNot(contains('secret')));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  group('the network list', () {
    test('counts, adult and always-on', () {
      final n = OutsideNetwork.fromJson({
        'id': 'x',
        'name': 'X',
        'addr': 'ircs://irc.x.org:6697',
        'tls': true,
        'alwaysOn': false,
        'adult': true,
        'users': 1234,
      })!;
      expect((n.alwaysOn, n.adult, n.users), (false, true, 1234));
      expect(n.port, 6697);
      expect(describeUsers(31359), '31k people');
      expect(describeUsers(1234), '1.2k people');
      expect(describeUsers(940), '940 people');
      expect(describeUsers(null), '');
      // A listed network that's also built in connects Direct to the
      // built-in server.
      expect(
        _list.firstWhere((n) => n.id == 'efnet').direct.host,
        'irc.efnet.org',
      );
      expect(
        _list.firstWhere((n) => n.id == 'gimpnet').direct.host,
        'irc.gimp.org',
      );
    });

    test('valid entries only', () {
      final ok = OutsideNetwork.fromJson({
        'id': 'efnet',
        'name': 'EFnet',
        'addr': 'ircs://irc.underworld.no:9999',
        'tls': true,
        'ipv6': true,
        'certfp': _fp,
      })!;
      expect(ok.host, 'irc.underworld.no');
      expect(ok.ipv6, isTrue);
      expect(
        OutsideNetwork.fromJson({
          'id': 'undernet',
          'name': 'Undernet',
          'addr': 'irc+insecure://irc.undernet.org:6667',
          'tls': false,
        })!.host,
        'irc.undernet.org',
      );
      for (final bad in [
        {'id': 'x', 'name': 'X', 'addr': 'ircs://a b:1', 'tls': true},
        {'id': 'x', 'name': 'X', 'addr': 'ircs://a:1 -pass x', 'tls': true},
        {'id': 'X Y', 'name': 'X', 'addr': 'ircs://a:1', 'tls': true},
        {'id': 'x', 'name': 'X', 'addr': 'ircs://a:1', 'tls': 'yes'},
        {
          'id': 'x',
          'name': 'X',
          'addr': 'ircs://a:1',
          'tls': true,
          'certfp': 'z',
        },
        'nope',
      ]) {
        expect(OutsideNetwork.fromJson(bad), isNull, reason: '$bad');
      }
    });

    test('the BouncerServ command', () {
      expect(
        createCommand(_list.firstWhere((n) => n.id == 'efnet'), nick: 'dj'),
        'network create -addr ircs://irc.underworld.no:9999 -name "EFnet" '
        '-nick "dj" -username mobile -realname "IRCage user" -certfp $_fp',
      );
      expect(quote(r'a "b" \c'), r'"a \"b\" \\c"');
    });

    test('the bouncer login is the IRCage account, in lowercase', () {
      final config = bouncerConfig(
        const IrcageCredentials(account: 'DJC998', password: 'pw'),
      );
      expect(config.host, 'bouncer.ircage.com');
      expect(config.port, 6698);
      expect(config.useTls, isTrue);
      expect(config.sasl!.account, 'djc998');
      // Never nick, username and real name all the same.
      expect({config.nick, config.username, config.realname}, hasLength(3));
    });
  });

  testWidgets('add from the list: Always on in one tap, then remove it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = MemoryKeyValueStore({'ircageBouncerUsed': '1'});
    final secrets = MemorySecretStore();
    await IrcageAccountRepository(
      store,
      secrets,
    ).save(const IrcageCredentials(account: 'DJC998', password: 'pw'));
    final transports = <(String, int, _Transport)>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          secretStoreProvider.overrideWithValue(secrets),
          outsideNetworksServiceProvider.overrideWithValue(_Networks()),
          alwaysOnAccessServiceProvider.overrideWithValue(_Access([_tester])),
          transportFactoryProvider.overrideWithValue((
            host,
            port, {
            required useTls,
            trustedFingerprints = const {},
          }) {
            final t = _Transport();
            transports.add((host, port, t));
            return t;
          }),
        ],
        child: const IrcApp(),
      ),
    );
    await tester.pumpAndSettle();

    // The bouncer was used here, so the app signs in to it with the IRCage
    // account.
    expect(transports.single.$1, 'bouncer.ircage.com');
    expect(transports.single.$2, 6698);
    final bouncer = transports.single.$3;
    bouncer.incoming
      ..add(':bnc CAP * LS :$_caps')
      ..add(':bnc CAP * ACK :$_caps')
      ..add('AUTHENTICATE +');
    await tester.pumpAndSettle();
    expect(bouncer.written, contains('AUTHENTICATE PLAIN'));
    bouncer.incoming
      ..add(':bnc 903 djc998 :SASL authentication successful')
      ..add(':bnc 001 djc998 :Welcome to soju');
    await tester.pumpAndSettle();

    unawaited(
      ProviderScope.containerOf(tester.element(find.byType(IrcApp)))
          .read(routerProvider)
          .push('/add-network'),
    );
    await tester.pumpAndSettle();

    // The list, largest first, with what each is about; adult networks
    // are hidden while Hide adult rooms is on.
    expect(find.text('Libera.Chat'), findsOneWidget);
    expect(find.textContaining('31k people'), findsOneWidget);
    expect(find.text('EuropNet'), findsNothing);
    expect(find.textContaining('1 adult network is hidden'), findsOneWidget);
    expect(
      find.textContaining('Not encrypted', findRichText: true),
      findsOneWidget,
    ); // Undernet

    // Search narrows it.
    await tester.enterText(find.byType(TextField).first, 'efn');
    await tester.pumpAndSettle();
    expect(find.text('Libera.Chat'), findsNothing);
    expect(find.text('EFnet'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pumpAndSettle();

    Future<void> openAdd(String name) async {
      final add = find.descendant(
        of: find.ancestor(of: find.text(name), matching: find.byType(InkWell)),
        matching: find.byType(OutlinedButton),
      );
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
    }

    // EFnet: Always on is picked for a signed-in account; Add sends the
    // bouncer command with its pinned certificate.
    await openAdd('EFnet');
    expect(find.text('Add EFnet'), findsWidgets);
    expect(find.textContaining('0 of 3 used'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Nickname'), 'dj');
    await tester.tap(find.widgetWithText(FilledButton, 'Add EFnet'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
    );
    await tester.pumpAndSettle();
    expect(
      bouncer.written,
      contains(
        'PRIVMSG BouncerServ :network create -addr '
        'ircs://irc.underworld.no:9999 -name "EFnet" -nick "dj" '
        '-username mobile -realname "IRCage user" -certfp $_fp',
      ),
    );

    // Once the bouncer lists it, it's in Your networks, Always on.
    bouncer.incoming.add(
      'BOUNCER NETWORK 7 name=EFnet;host=irc.underworld.no;state=connected',
    );
    await tester.pumpAndSettle();
    expect(find.text('Added'), findsOneWidget);

    // Undernet warns that it isn't encrypted.
    await openAdd('Undernet');
    expect(find.textContaining('has no encrypted connections'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // GIMPnet's servers can't be pinned: Direct only.
    await openAdd('GIMPnet');
    expect(find.textContaining('Not available for GIMPnet'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // In You: IRCage and EFnet, both Always on; the bouncer itself isn't a
    // network.
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await showYou(tester);
    expect(find.text('Your networks'), findsOneWidget);
    expect(find.text('IRCage'), findsOneWidget);
    expect(find.text('Always on'), findsNWidgets(2));
    expect(find.byTooltip('Options for bouncer.ircage.com'), findsNothing);
    expect(
      find.text('Connected. Stays online when the app is closed.'),
      findsOneWidget,
    );
    // The menu offers what the list says EFnet can do: no login there.
    await tester.tap(find.byTooltip('Options for EFnet'));
    await tester.pumpAndSettle();
    expect(find.text('Only while the app is open'), findsOneWidget);
    expect(find.text('Log in to a registered nickname'), findsNothing);
    // Remove asks, then tells the bouncer.
    await tester.tap(find.text('Remove EFnet'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove').last);
    await tester.pumpAndSettle();
    expect(
      bouncer.written,
      contains('PRIVMSG BouncerServ :network delete "EFnet"'),
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('add from the list, Direct, with a login, no IRCage account', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = MemoryKeyValueStore();
    final secrets = MemorySecretStore();
    final connected = <(String, int, bool)>[];
    final transport = _Transport();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          secretStoreProvider.overrideWithValue(secrets),
          outsideNetworksServiceProvider.overrideWithValue(_Networks()),
          transportFactoryProvider.overrideWithValue((
            host,
            port, {
            required useTls,
            trustedFingerprints = const {},
          }) {
            connected.add((host, port, useTls));
            return transport;
          }),
        ],
        child: const IrcApp(),
      ),
    );
    await openAddNetwork(tester);
    final add = find.descendant(
      of: find.ancestor(
        of: find.text('DALnet'),
        matching: find.byType(InkWell),
      ),
      matching: find.byType(OutlinedButton),
    );
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    // Without an account, Direct is picked; Always on says it needs one.
    expect(find.textContaining('Needs a free IRCage account'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Nickname'), 'dj');
    // A registered nickname: its password stays on the device.
    await tester.tap(find.text('I have a registered nickname'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('The password stays on this device'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Add DALnet'));
    await tester.pumpAndSettle();
    expect(find.text('Enter the password for dj'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'dalpw');
    await tester.tap(find.widgetWithText(FilledButton, 'Add DALnet'));
    await tester.pumpAndSettle();

    // Direct uses the app's own DALnet server, and keeps it with its login.
    expect(connected.single, ('irc.dal.net', 6697, true));
    expect(store.getString('customNetworks'), contains('irc.dal.net'));
    expect(store.getString('savedConnection'), contains('"irc.dal.net":"dj"'));
    expect(store.values.values.join(), isNot(contains('dalpw')));
    expect(secrets.values.values, contains('dalpw'));

    // DALnet has no SASL: once registered, the app logs in with NickServ.
    transport.incoming.add(':irc.dal.net 001 dj :Welcome to DALnet');
    await tester.pumpAndSettle();
    expect(
      transport.written,
      contains('PRIVMSG NickServ@services.dal.net :IDENTIFY dalpw'),
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a Direct network stays when Always on is out of reach', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = MemoryKeyValueStore({
      'customNetworks':
          '[{"host":"irc.libera.chat","name":"Libera.Chat","port":6697,'
          '"useTls":true}]',
      'savedConnection': '{"nick":"dj","networkHost":""}',
    });
    final secrets = MemorySecretStore();
    await IrcageAccountRepository(
      store,
      secrets,
    ).save(const IrcageCredentials(account: 'dj', password: 'pw'));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          secretStoreProvider.overrideWithValue(secrets),
          outsideNetworksServiceProvider.overrideWithValue(_Networks()),
          transportFactoryProvider.overrideWithValue(
            (host, port, {required useTls, trustedFingerprints = const {}}) =>
                _Transport(),
          ),
        ],
        child: const IrcApp(),
      ),
    );
    await tester.pumpAndSettle();
    await showYou(tester);
    await networkMenu(tester, 'Libera.Chat', 'Stay online with IRCage');
    // The bouncer never logs in.
    await tester.pump(const Duration(seconds: 21));
    await tester.pump();
    expect(
      find.textContaining("Couldn't reach IRCage's Always on service"),
      findsOneWidget,
    );
    expect(store.getString('customNetworks'), contains('irc.libera.chat'));
    expect(find.text('Direct'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  test('who may keep a network Always on', () {
    final libera = _list.first;
    const v6 = OutsideNetwork(
      id: 'oftc',
      name: 'OFTC',
      addr: 'ircs://irc.oftc.net:6697',
      tls: true,
      ipv6: true,
    );
    String? why(OutsideNetwork n, AlwaysOnAccess a, {int used = 0}) =>
        alwaysOnUnavailable(n, access: a, used: used, alreadyOn: false);
    expect(why(v6, _member), isNull);
    expect(why(libera, _member), contains('for now'));
    expect(why(libera, _tester, used: 2), isNull);
    expect(why(v6, _tester, used: 3), contains('3 networks'));
    expect(why(v6, _member, used: 1), contains('1 network always on'));
    expect(why(v6, _full), contains('places are taken'));
    expect(
      why(v6, const AlwaysOnAccess(state: AlwaysOnState.blocked)),
      contains('your IRCage account'),
    );
    // Not known: the server decides.
    expect(why(libera, const AlwaysOnAccess(), used: 9), isNull);
    for (final (json, state, networks, any) in [
      ({'access': 'open', 'networks': 1, 'any': false}, 'open', 1, false),
      ({'access': 'member', 'networks': 2, 'any': false}, 'open', 2, false),
      ({'access': 'tester', 'networks': 3, 'any': true}, 'open', 3, true),
      ({'access': 'full', 'networks': 1, 'any': false}, 'full', 1, false),
      ({'access': 'soon'}, 'unknown', null, true),
      (null, 'unknown', null, true),
    ]) {
      final a = AlwaysOnAccess.fromJson(json);
      expect((a.state.name, a.networks, a.anyNetwork), (state, networks, any));
    }
  });

  test('the question carries the login, or none', () async {
    final seen = <http.Request>[];
    final service = AlwaysOnAccessService(
      client: MockClient((r) async {
        seen.add(r);
        return http.Response('{"access":"open","networks":1,"any":false}', 200);
      }),
    );
    await service.fetch(null);
    await service.fetch(const IrcageCredentials(account: 'Dj', password: 'pé'));
    expect(
      seen.first.url.toString(),
      'https://push.ircage.com/v1/bouncer/access',
    );
    expect(seen.first.headers.containsKey('authorization'), isFalse);
    expect(
      seen.last.headers['authorization'],
      'Basic ${base64Encode(utf8.encode('Dj:pé'))}',
    );
  });

  for (final (name, answers, says) in [
    ('full before', [_full], 'All places are taken right now'),
    ('full meanwhile', [_member, _full], 'Always on is full'),
  ]) {
    testWidgets('Always on $name: it says so', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemoryKeyValueStore({
        'customNetworks':
            '[{"host":"irc.libera.chat","name":"Libera.Chat","port":6697,'
            '"useTls":true}]',
        'savedConnection': '{"nick":"newdj","networkHost":""}',
      });
      final secrets = MemorySecretStore();
      await IrcageAccountRepository(
        store,
        secrets,
      ).save(const IrcageCredentials(account: 'newdj', password: 'pw'));
      final hosts = <String>[];
      final access = _Access([...answers]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(store),
            secretStoreProvider.overrideWithValue(secrets),
            outsideNetworksServiceProvider.overrideWithValue(
              _Networks([
                const OutsideNetwork(
                  id: 'libera',
                  name: 'Libera.Chat',
                  addr: 'ircs://irc.libera.chat:6697',
                  tls: true,
                  ipv6: true,
                ),
              ]),
            ),
            alwaysOnAccessServiceProvider.overrideWithValue(access),
            transportFactoryProvider.overrideWithValue((
              host,
              port, {
              required useTls,
              trustedFingerprints = const {},
            }) {
              hosts.add(host);
              return _Transport();
            }),
          ],
          child: const IrcApp(),
        ),
      );
      await tester.pumpAndSettle();
      await showYou(tester);
      await networkMenu(tester, 'Libera.Chat', 'Stay online with IRCage');
      await tester.pump(const Duration(seconds: 21));
      await tester.pump();
      expect(access.asked, everyElement('newdj'));
      expect(find.textContaining(says), findsOneWidget);
      // Full before: the bouncer isn't tried. Either way it isn't marked
      // used, so it's not opened again with IRCage.
      expect(hosts.contains(ircageBouncerHost), name == 'full meanwhile');
      expect(store.getString('ircageBouncerUsed'), isNull);
      expect(find.text('Direct'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('wide windows: the list as a grid', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          outsideNetworksServiceProvider.overrideWithValue(_Networks()),
        ],
        child: const IrcApp(),
      ),
    );
    await tester.pumpAndSettle();
    await openAddNetwork(tester);
    final libera = tester.getTopLeft(find.text('Libera.Chat'));
    final dalnet = tester.getTopLeft(find.text('DALnet'));
    // More than one column.
    expect(dalnet.dx, isNot(libera.dx));
    expect(tester.takeException(), isNull);
  });

  test('plain-words states', () {
    String says(Map<String, String> a) =>
        describeOutsideState(BouncerNetwork(id: '1', attributes: a));
    expect(says({'state': 'connecting'}), 'Connecting…');
    expect(
      says({
        'state': 'disconnected',
        'error': 'x509: certificate signed by unknown authority',
      }),
      contains('certificate changed'),
    );
    expect(
      says({
        'state': 'disconnected',
        'error': 'Closing Link: compromised host',
      }),
      contains('refused the connection'),
    );
    expect(
      says({
        'state': 'disconnected',
        'error': 'fatal server error: Closing Link: x (SASL access only)',
      }),
      contains('Needs your registered nickname'),
    );
    expect(
      says({'state': 'disconnected', 'error': 'dial tcp: i/o timeout'}),
      contains("Can't reach"),
    );
  });
}
