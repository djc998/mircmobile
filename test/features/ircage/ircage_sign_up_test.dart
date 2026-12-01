import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irc_client/app/app.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/connection/data/custom_networks.dart';
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/ircage/data/ircage_account_help.dart';
import 'package:irc_client/features/ircage/data/ircage_account_service.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/networks_screen.dart';
import 'fake_ircage_server.dart';

void main() {
  late FakeIrcageServer server;
  late MemoryKeyValueStore store;
  late MemorySecretStore secrets;

  setUp(() {
    server = FakeIrcageServer();
    store = MemoryKeyValueStore();
    secrets = MemorySecretStore();
  });

  Future<ProviderContainer> launch(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          secretStoreProvider.overrideWithValue(secrets),
          transportFactoryProvider.overrideWithValue(server.transport),
          ircageAccountHelpProvider.overrideWithValue(server.help),
        ],
        child: const IrcApp(),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(IrcApp)));
  }

  /// Lets the pretend server answer (real futures, not fake time).
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String label, String text) =>
      tester.enterText(find.widgetWithText(TextField, label), text);

  void expectConnectedAs(ProviderContainer c, String account) {
    final session = c.read(chatControllerProvider).networks['irc.ircage.com'];
    expect(session, isNotNull);
    expect(session!.config.nick, account);
    expect(session.config.sasl?.account, account);
    expect(session.config.sasl?.password, 'secret-123');
    expect(session.config.autoJoin, containsAll(['#ircage', '#help']));
  }

  testWidgets('create an account, enter the emailed code, and chat', (
    tester,
  ) async {
    final c = await launch(tester);
    expect(find.text('Chat on IRCage'), findsOneWidget);
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    // The form starts at the top, not in the middle of a tall screen.
    final tabs = find.byWidgetPredicate((w) => w is SegmentedButton);
    expect(tester.getTopLeft(tabs).dy, lessThan(250));

    // Checked before anything is sent.
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Names use letters'), findsOneWidget);
    expect(server.connections, isEmpty);

    await type(tester, 'Choose a name', 'ann');
    await type(tester, 'Email', 'ann@example.com');
    await type(tester, 'Choose a password', 'secret-123');
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await settle(tester);
    expect(find.text('Check your email'), findsOneWidget);
    expect(find.textContaining('ann@example.com'), findsOneWidget);
    expect(find.textContaining('spam'), findsWidgets);

    await type(tester, 'Code', 'nope');
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await settle(tester);
    expect(find.textContaining("That code didn't work"), findsOneWidget);

    // Pasting the whole line from the email works.
    await type(tester, 'Code', '/MSG NickServ VERIFY ann c0de42');
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await settle(tester);

    expectConnectedAs(c, 'ann');
    final saved = await c.read(ircageAccountRepositoryProvider).load();
    expect(saved?.account, 'ann');
    expect(saved?.password, 'secret-123');
  });

  testWidgets('a taken name says so', (tester) async {
    server.accounts['ann'] = (password: 'other', verified: true);
    await launch(tester);
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    await type(tester, 'Choose a name', 'ann');
    await type(tester, 'Email', 'ann@example.com');
    await type(tester, 'Choose a password', 'secret-123');
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await settle(tester);
    expect(find.textContaining('Someone already has the name ann'), findsOne);
  });

  testWidgets('sign in; next time it reconnects', (tester) async {
    server.accounts['ann'] = (password: 'secret-123', verified: true);
    var c = await launch(tester);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    await type(tester, 'Name', 'ann');
    await type(tester, 'Password', 'wrong-pass');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await settle(tester);
    expect(find.textContaining("don't match"), findsOneWidget);

    await type(tester, 'Password', 'secret-123');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await settle(tester);
    expectConnectedAs(c, 'ann');

    // Next launch: straight to the app, connected, no welcome.
    await tester.pumpWidget(const SizedBox());
    c = await launch(tester);
    await settle(tester);
    expect(find.text('Welcome to IRCage'), findsNothing);
    expectConnectedAs(c, 'ann');

    // Closed on purpose: it stays closed next time.
    await tester.runAsync(
      () => c
          .read(chatControllerProvider.notifier)
          .removeNetwork('irc.ircage.com'),
    );
    await tester.pumpWidget(const SizedBox());
    c = await launch(tester);
    await settle(tester);
    expect(find.text('Welcome to IRCage'), findsNothing);
    expect(c.read(chatControllerProvider).networks, isEmpty);
  });

  testWidgets('an unconfirmed account goes to the code step', (tester) async {
    server.accounts['ann'] = (password: 'secret-123', verified: false);
    await launch(tester);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    await type(tester, 'Name', 'ann');
    await type(tester, 'Password', 'secret-123');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await settle(tester);
    expect(find.text('Check your email'), findsOneWidget);
    expect(find.textContaining('still needs the code'), findsOneWidget);
  });

  testWidgets('the name is checked while typing', (tester) async {
    server.accounts['ann'] = (password: 'other', verified: true);
    await launch(tester);
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    await type(tester, 'Choose a name', 'ann');
    await tester.pump(const Duration(milliseconds: 700));
    await settle(tester);
    expect(find.text('Someone already has ann. Try another one.'), findsOne);
    await type(tester, 'Choose a name', 'bob');
    await tester.pump(const Duration(milliseconds: 700));
    await settle(tester);
    expect(find.text('bob is free.'), findsOne);
    expect(find.textContaining('Someone already has'), findsNothing);
  });

  testWidgets('forgot the password: a code by email, a new password, in', (
    tester,
  ) async {
    server.accounts['ann'] = (password: 'forgotten', verified: true);
    final c = await launch(tester);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(find.text('Reset your password'), findsOneWidget);

    await type(tester, 'Name', 'nobody');
    await tester.tap(find.widgetWithText(FilledButton, 'Email me a code'));
    await settle(tester);
    expect(find.text('There is no account named nobody.'), findsOne);

    await type(tester, 'Name', 'ann');
    await tester.tap(find.widgetWithText(FilledButton, 'Email me a code'));
    await settle(tester);
    expect(server.resetEmails, ['ann']);
    expect(find.text('Choose a new password'), findsOneWidget);

    await type(tester, 'Code', 'wrong1');
    await type(tester, 'Choose a password', 'secret-123');
    await tester.tap(
      find.widgetWithText(FilledButton, 'Set password and sign in'),
    );
    await settle(tester);
    expect(find.textContaining("That code didn't work"), findsOne);

    // The whole line from the email, as Ergo writes it.
    await type(
      tester,
      'Code',
      '/MSG NickServ RESETPASS ann r3set99 new_password',
    );
    await tester.tap(
      find.widgetWithText(FilledButton, 'Set password and sign in'),
    );
    await settle(tester);
    expect(server.accounts['ann']?.password, 'secret-123');
    expectConnectedAs(c, 'ann');
  });

  testWidgets('sign out in Settings', (tester) async {
    server.accounts['ann'] = (password: 'secret-123', verified: true);
    final c = await launch(tester);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    await type(tester, 'Name', 'ann');
    await type(tester, 'Password', 'secret-123');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await settle(tester);
    expectConnectedAs(c, 'ann');

    unawaited(c.read(routerProvider).push('/settings'));
    await tester.pumpAndSettle();
    expect(find.text('IRCAGE ACCOUNT'), findsOneWidget);
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Sign out of IRCage?'), findsOneWidget);
    await tester.tap(find.text('Sign out').last);
    await settle(tester);

    expect(find.text('Signed out of IRCage.'), findsOneWidget);
    expect(find.text('IRCAGE ACCOUNT'), findsNothing);
    // Nothing left on this device: the welcome again.
    expect(find.text('Welcome to IRCage'), findsOneWidget);
    expect(c.read(chatControllerProvider).networks, isEmpty);
    expect(c.read(ircageAccountRepositoryProvider).accountName, isNull);
    expect(await secrets.read('sasl:irc.ircage.com:ann'), isNull);
  });

  testWidgets('signed out with another network set up: sign in again', (
    tester,
  ) async {
    server.accounts['ann'] = (password: 'secret-123', verified: true);
    final c = await launch(tester);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    await type(tester, 'Name', 'ann');
    await type(tester, 'Password', 'secret-123');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await settle(tester);
    await c
        .read(customNetworksProvider.notifier)
        .save(const CustomNetwork(host: 'irc.example.org', name: 'Example'));

    Future<void> signOut() async {
      unawaited(c.read(routerProvider).push('/settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out').last);
      await settle(tester);
      expect(c.read(ircageAccountRepositoryProvider).accountName, isNull);
    }

    Future<void> signIn() async {
      await tester.pumpAndSettle();
      await type(tester, 'Name', 'ann');
      await type(tester, 'Password', 'secret-123');
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await settle(tester);
      expectConnectedAs(c, 'ann');
    }

    // From Settings, which stays open, and in You.
    await signOut();
    expect(find.text('Create account'), findsOneWidget);
    await tester.tap(find.text('Sign in'));
    await signIn();

    await signOut();
    c.read(routerProvider).pop();
    await tester.pumpAndSettle();
    await showYou(tester);
    expect(find.text('Not signed in'), findsOneWidget);
    expect(find.text('Example'), findsOneWidget);
    await tester.tap(find.text('Not signed in'));
    await signIn();
    await showYou(tester);
    expect(find.text('Not signed in'), findsNothing);
  });

  test('the code is found in what was pasted from the reset email', () {
    expect(IrcageAccountHelp.codeFrom('r3set99'), 'r3set99');
    expect(
      IrcageAccountHelp.codeFrom(
        ' /MSG NickServ RESETPASS ann r3set99 new_password\n',
      ),
      'r3set99',
    );
  });

  test('the IRCage connection joins the starter rooms once', () {
    final config = ircageConfig(
      const IrcageCredentials(account: 'ann', password: 'p'),
      favorites: ['#IRCage', '#dogs'],
    );
    expect(config.host, ircageNetwork.host);
    expect(config.port, 6697);
    expect(config.useTls, isTrue);
    expect(config.autoJoin, ['#ircage', '#help', '#dogs']);
  });
}
