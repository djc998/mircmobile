import 'package:flutter_test/flutter_test.dart';
import 'package:irc_client/features/ircage/data/ircage_account_service.dart';

import 'fake_ircage_server.dart';

void main() {
  late FakeIrcageServer server;
  late IrcageAccountService service;

  setUp(() {
    server = FakeIrcageServer();
    service = IrcageAccountService(
      transportFactory: server.transport,
      timeout: const Duration(seconds: 2),
    );
  });

  test('sign up, then confirm with the emailed code', () async {
    final outcome = await service.signUp(
      account: 'ann',
      email: 'ann@example.com',
      password: 'secret-123',
    );
    expect(outcome.result, SignUpResult.needsCode);
    // Registered before connecting: REGISTER, never CAP END.
    final first = server.connections.single;
    expect(first.written, containsAllInOrder(['CAP LS 302', 'NICK ann']));
    expect(first.written, contains('REGISTER ann ann@example.com secret-123'));
    expect(first.written, isNot(contains('CAP END')));
    expect(first.closed, isTrue);

    expect(
      await service.verify(account: 'ann', code: 'wrong'),
      VerifyResult.wrongCode,
    );
    // The whole line from the email works too.
    expect(
      await service.verify(
        account: 'ann',
        code: ' /MSG NickServ VERIFY ann c0de42 ',
      ),
      VerifyResult.done,
    );
  });

  test('taken names and bad emails are told apart', () async {
    server.accounts['bob'] = (password: 'x', verified: true);
    expect(
      (await service.signUp(
        account: 'Bob',
        email: 'b@example.com',
        password: 'secret-123',
      )).result,
      SignUpResult.accountTaken,
    );
    expect(
      (await service.signUp(
        account: 'cat',
        email: 'nope',
        password: 'secret-123',
      )).result,
      SignUpResult.badEmail,
    );
  });

  test('sign-in: right, wrong, and not yet confirmed', () async {
    server.accounts['ann'] = (password: 'secret-123', verified: true);
    server.accounts['new'] = (password: 'secret-123', verified: false);
    expect(
      await service.checkSignIn(account: 'ann', password: 'secret-123'),
      SignInResult.ok,
    );
    expect(
      await service.checkSignIn(account: 'ann', password: 'nope'),
      SignInResult.wrongPassword,
    );
    expect(
      await service.checkSignIn(account: 'new', password: 'secret-123'),
      SignInResult.needsCode,
    );
  });

  test('no connection means failed, not a wrong answer', () async {
    server.offline = true;
    expect(
      (await service.signUp(
        account: 'ann',
        email: 'a@example.com',
        password: 'secret-123',
      )).result,
      SignUpResult.failed,
    );
    expect(
      await service.checkSignIn(account: 'ann', password: 'x'),
      SignInResult.failed,
    );
  });

  test('codeFrom takes the last word', () {
    expect(IrcageAccountService.codeFrom('abc'), 'abc');
    expect(
      IrcageAccountService.codeFrom('/MSG NickServ VERIFY a xyz\n'),
      'xyz',
    );
  });
}
