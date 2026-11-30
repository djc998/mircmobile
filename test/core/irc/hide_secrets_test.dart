import 'package:flutter_test/flutter_test.dart';
import 'package:irc_client/core/irc/hide_secrets.dart';

void main() {
  test('passwords sent to services are hidden', () {
    const cases = {
      ('NickServ', 'IDENTIFY secret'): 'IDENTIFY ••••',
      ('nickserv', 'identify dj secret'): 'identify ••••',
      ('NickServ@services.dal.net', 'IDENTIFY secret'): 'IDENTIFY ••••',
      ('NickServ', 'REGISTER secret me@example.com'): 'REGISTER ••••',
      ('NickServ', 'GHOST dj secret'): 'GHOST dj ••••',
      ('NickServ', 'REGAIN dj secret'): 'REGAIN dj ••••',
      ('NickServ', 'SET PASSWORD secret'): 'SET PASSWORD ••••',
      ('NickServ', 'SETPASS dj key secret'): 'SETPASS dj ••••',
      ('ChanServ', 'REGISTER #room secret my room'): 'REGISTER #room ••••',
      ('ChanServ', 'SET #room PASSWD secret'): 'SET #room PASSWD ••••',
      ('AuthServ', 'AUTH dj secret'): 'AUTH ••••',
      ('X@channels.undernet.org', 'LOGIN dj secret'): 'LOGIN ••••',
      ('Q', 'AUTH dj secret'): 'AUTH ••••',
      ('*controlpanel', 'Set Password dj secret'): 'Set Password ••••',
      ('BouncerServ', 'sasl set-plain -network "R" "dj" "a secret"'):
          'sasl set-plain ••••',
      (
        'BouncerServ',
        'network update "D" -connect-command "PRIVMSG N :IDENTIFY secret"',
      ): 'network update "D" -connect-command ••••',
      ('BouncerServ', 'network create -addr x -pass secret -nick dj'):
          'network create -addr x -pass ••••',
    };
    for (final MapEntry(key: (target, text), value: shown) in cases.entries) {
      expect(hideSecrets(target, text), shown);
      expect(hideSecrets(target, text), isNot(contains('secret')));
    }
  });

  test('everything else is left alone', () {
    for (final (target, text) in [
      ('NickServ', 'CERT ADD'),
      ('NickServ', 'INFO dj'),
      ('NickServ', 'GHOST dj'),
      ('NickServ', 'HELP IDENTIFY'),
      ('ChanServ', 'OP #room dj'),
      ('BouncerServ', 'network update "Libera.Chat"'),
      ('BouncerServ', 'certfp generate -network "Libera.Chat"'),
      ('#room', 'IDENTIFY secret'),
      ('bob', 'register for the password reset'),
    ]) {
      expect(hideSecrets(target, text), text);
    }
  });
}
