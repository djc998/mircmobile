/// Registering a nickname with a network's NickServ: reading its replies
/// (Atheme, Anope and Ergo say different things) and the command that uses
/// the emailed code. What isn't recognized is left to the person to read.
library;

import 'package:irc_client/core/irc/formatting.dart';

enum RegisterReply {
  /// Registered; the network emails a code to confirm, if it asks for one.
  registered,

  /// The nickname is someone's (maybe yours) already.
  taken,

  /// Anything else: not registered, or not recognized.
  other,
}

final RegExp _registered = RegExp(
  'has been sent to|now registered|successfully registered|'
  r'^nickname \S+ registered|registered under|account created',
  caseSensitive: false,
);

/// What NickServ's [text] after REGISTER means.
RegisterReply readRegisterReply(String text) {
  final t = stripFormatting(text).trim();
  if (RegExp('already registered', caseSensitive: false).hasMatch(t)) {
    return RegisterReply.taken;
  }
  return _registered.hasMatch(t)
      ? RegisterReply.registered
      : RegisterReply.other;
}

/// Whether NickServ's [text] says the code was right.
bool saysVerified(String text) {
  final t = stripFormatting(text).toLowerCase();
  return RegExp(r'\b(?:verified|confirmed|activated)\b').hasMatch(t) &&
      !RegExp(
        r"\b(?:not|un\w+|pending|invalid|failed|wrong|incorrect|must)\b|n't",
      ).hasMatch(t);
}

/// The message to NickServ for [typed]: the command in the network's email,
/// pasted whole, or just its code. Null when it's neither. Only commands
/// that confirm are taken, whatever was pasted.
String? verifyCommand(
  String typed, {
  required String nick,
  Iterable<String> replies = const [],
}) {
  final text = typed.replaceAll(RegExp(r'[\x00-\x1f\x7f]+'), ' ').trim();
  final pasted = RegExp(
    r'\b(VERIFY|CONFIRM|AUTH)\s+(\S(?:.*\S)?)$',
    caseSensitive: false,
  ).firstMatch(text);
  if (pasted != null) {
    return '${pasted[1]!.toUpperCase()} '
        '${pasted[2]!.replaceAll(RegExp(r'\s+'), ' ')}';
  }
  if (!RegExp(r'^\S{4,200}$').hasMatch(text) || text.startsWith('/')) {
    return null;
  }
  final said = replies.map((r) => stripFormatting(r).toLowerCase()).join(' ');
  if (said.contains('pending verification')) return 'VERIFY $nick $text';
  if (said.contains('confirm')) return 'CONFIRM $text';
  return 'VERIFY REGISTER $nick $text';
}
