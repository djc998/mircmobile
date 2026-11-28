import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irc_client/app/app.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/ircage/data/ircage_account_service.dart';
import 'package:material_ui/material_ui.dart';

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

  testWidgets('sign in; next time it is one tap', (tester) async {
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

    // Next launch: the welcome screen offers to continue as ann.
    await tester.pumpWidget(const SizedBox());
    c = await launch(tester);
    expect(find.text('Continue as ann'), findsOneWidget);
    await tester.tap(find.text('Continue as ann'));
    await settle(tester);
    expectConnectedAs(c, 'ann');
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
