/// Hides passwords in what you send to a network's services (NickServ,
/// ChanServ, a bouncer's BouncerServ, ZNC's *modules). Servers echo your
/// messages back, so without this a login would be shown in the chat and
/// saved in its history.
library;

const String hiddenSecret = '••••';

const _services = {
  'nickserv',
  'chanserv',
  'authserv',
  'userserv',
  'operserv',
  'bouncerserv',
  // Undernet's X and QuakeNet's Q.
  'x',
  'q',
};

/// Commands where everything after the command is hidden.
const _login = {'IDENTIFY', 'ID', 'SIDENTIFY', 'LOGIN', 'AUTH', 'REGISTER'};

/// Commands whose first word is a nickname or room; the rest is hidden.
const _named = {
  'GHOST',
  'RECOVER',
  'RELEASE',
  'REGAIN',
  'GROUP',
  'LINK',
  'DROP',
  'SETPASS',
  'RESETPASS',
  'NEWPASS',
};

final RegExp _passwordWord = RegExp(
  r'^-?(?:pass|passwd|password|newpass|connect-command)$',
  caseSensitive: false,
);

/// Whether [target] is a service people send passwords to. DALnet's are
/// addressed as `NickServ@services.dal.net`.
bool isService(String target) {
  final name = target.split('@').first.toLowerCase();
  return _services.contains(name) || name.startsWith('*');
}

/// [text], sent to [target], with any password replaced by dots.
String hideSecrets(String target, String text) {
  if (!isService(target)) return text;
  final words = text.trim().split(RegExp(r'\s+'));
  if (words.length < 2) return text;
  final command = words.first.toUpperCase();
  String keep(int count) => words.length <= count
      ? text
      : '${words.take(count).join(' ')} $hiddenSecret';

  if (command == 'SASL') return keep(2);
  if (_login.contains(command)) {
    return keep(words[1].startsWith('#') ? 2 : 1);
  }
  if (_named.contains(command)) return keep(2);
  final at = words.indexWhere(_passwordWord.hasMatch, 1);
  return at == -1 ? text : keep(at + 1);
}

/// [text] from a service, with a password it repeats replaced by dots
/// (Anope after registering: "Your password is secret - remember this").
String hideToldSecrets(String text) => text.replaceAllMapped(
  RegExp(
    r'(password is [\x02\x0f\x1d\x1f]*)\S+?([\x02\x0f\x1d\x1f]* - remember)',
    caseSensitive: false,
  ),
  (m) => '${m[1]}$hiddenSecret${m[2]}',
);
