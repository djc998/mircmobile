import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irc_client/app/app.dart';
import 'package:irc_client/core/irc/irc_events.dart';
import 'package:irc_client/core/irc/irc_transport.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/ircage/application/ircage_bouncer.dart';
import 'package:irc_client/features/ircage/data/outside_networks.dart';
import 'package:material_ui/material_ui.dart';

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
  @override
  Future<List<OutsideNetwork>> fetch() async => _list;
}

final String _fp = List.filled(64, 'AB').join(':');
final List<OutsideNetwork> _list = [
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
  group('the network list', () {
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
        createCommand(_list[1], nick: 'dj'),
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

  testWidgets('add a network in one tap, with the bouncer signed in for you', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = MemoryKeyValueStore();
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
    final container = ProviderScope.containerOf(
      tester.element(find.byType(IrcApp)),
    );
    container.read(routerProvider).go('/stay-online');
    await tester.pumpAndSettle();

    // Opening the screen signs in to the bouncer with the IRCage account.
    expect(transports.single.$1, 'bouncer.ircage.com');
    expect(transports.single.$2, 6698);
    final bouncer = transports.single.$3;
    bouncer.incoming
      ..add(':bnc CAP * LS :$_caps')
      ..add(':bnc CAP * ACK :$_caps')
      ..add('AUTHENTICATE +');
    await tester.pumpAndSettle();
    expect(bouncer.written, contains('AUTHENTICATE PLAIN'));
    expect(bouncer.written, isNot(contains(startsWith('PASS'))));
    bouncer.incoming
      ..add(':bnc 903 djc998 :SASL authentication successful')
      ..add(':bnc 001 djc998 :Welcome to soju');
    await tester.pumpAndSettle();

    expect(find.text('DALnet'), findsOneWidget);
    expect(find.text('Not encrypted beyond IRCage'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Your nickname on these networks'),
      'dj',
    );

    // EFnet: one tap sends the command, with its pinned certificate.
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

    // Once the bouncer lists it, it shows as added, with its state.
    bouncer.incoming.add(
      'BOUNCER NETWORK 7 name=EFnet;host=irc.underworld.no;state=connected',
    );
    await tester.pumpAndSettle();
    expect(find.text('Remove EFnet'), findsOneWidget);
    expect(
      find.text('Connected. Stays online when the app is closed.'),
      findsOneWidget,
    );

    // Undernet asks first: it isn't encrypted beyond IRCage.
    await tester.tap(find.widgetWithText(FilledButton, 'Add Undernet'));
    await tester.pumpAndSettle();
    expect(find.text('Undernet is not encrypted'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(
      bouncer.written.where((l) => l.contains('irc.undernet.org')),
      isEmpty,
    );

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
      says({'state': 'disconnected', 'error': 'dial tcp: i/o timeout'}),
      contains("Can't reach"),
    );
  });
}
