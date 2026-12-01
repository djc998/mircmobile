/// IRCage's bouncer: keeps you on outside networks (DALnet, EFnet...) while
/// the app is closed. It's soju on `bouncer.ircage.com:6698`, and you sign
/// in with your IRCage account, so the app connects to it by itself
/// (docs/features/stay-online.md).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irc_client/core/irc/cap_negotiator.dart';
import 'package:irc_client/core/irc/formatting.dart';
import 'package:irc_client/core/irc/irc_client.dart';
import 'package:irc_client/core/irc/irc_events.dart';
import 'package:irc_client/core/irc/networks.dart';
import 'package:irc_client/core/irc/services.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/ircage/data/outside_networks.dart';

const String ircageBouncerHost = 'bouncer.ircage.com';
const int ircageBouncerPort = 6698;

/// The session id of the bouncer's own connection.
final String ircageBouncerId = ircageBouncerHost.toLowerCase();

bool isIrcageBouncer(String host) =>
    host.toLowerCase() == ircageBouncerHost.toLowerCase();

/// Set once the bouncer has been used on this device, so it reopens with
/// IRCage.
const String _usedKey = 'ircageBouncerUsed';

/// The nickname, username and real name sent to outside networks never all
/// match: DALnet bans that as a "drone".
const String outsideUsername = IrcClient.defaultUsername;
const String outsideRealname = 'IRCage user';

/// The bouncer connection for [c]: SASL with the IRCage account (soju asks
/// IRCage whether the password is right). Names are lowercase there.
IrcConnectionConfig bouncerConfig(IrcageCredentials c) {
  final account = c.account.toLowerCase();
  return IrcConnectionConfig(
    host: ircageBouncerHost,
    port: ircageBouncerPort,
    nick: account,
    username: outsideUsername,
    realname: outsideRealname,
    sasl: SaslCredentials(account: account, password: c.password),
  );
}

/// The BouncerServ command that adds [network] for [nick].
String createCommand(OutsideNetwork network, {required String nick}) => [
  'network create',
  '-addr ${network.addr}',
  '-name ${quote(network.name)}',
  '-nick ${quote(nick)}',
  '-username $outsideUsername',
  '-realname ${quote(outsideRealname)}',
  if (network.certfp case final fp?) '-certfp $fp',
  // Connects once it has its login.
  if (network.needsLogin) '-enabled false',
].join(' ');

/// soju splits BouncerServ commands into words, with "..." for spaces.
String quote(String value) =>
    '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

/// Whether the bouncer reopens with IRCage on this device.
bool bouncerUsed(KeyValueStore store) => store.getString(_usedKey) == '1';

/// Forgets that the bouncer was used (signing out).
Future<void> forgetBouncerUsed(KeyValueStore store) => store.remove(_usedKey);

enum BouncerOpen { opened, notSignedIn }

/// Connects to the bouncer with the saved IRCage account (or leaves it as
/// it is when it's already open).
///
/// This and the ones below wait, so they take the app's container: a screen
/// can close meanwhile.
Future<BouncerOpen> openIrcageBouncer(ProviderContainer container) async {
  final creds = await container.read(ircageAccountRepositoryProvider).load();
  if (creds == null) return BouncerOpen.notSignedIn;
  await connectBouncer(
    container.read(chatControllerProvider),
    container.read(chatControllerProvider.notifier),
    creds,
  );
  return BouncerOpen.opened;
}

/// Connects [controller] to the bouncer with [creds], unless it's open.
Future<void> connectBouncer(
  ChatState state,
  ChatController controller,
  IrcageCredentials creds,
) async {
  final existing = state.networks[ircageBouncerId];
  if (existing != null && existing.status != IrcConnectionStatus.disconnected) {
    return;
  }
  await controller.connect(bouncerConfig(creds));
}

/// The bouncer's networks, once its connection has listed them.
Map<String, BouncerNetwork> bouncerNetworksOf(ChatState state) =>
    state.networks[ircageBouncerId]?.client.bouncerNetworks ?? const {};

/// The bouncer's network for [network], matched by name or server.
BouncerNetwork? findOnBouncer(ChatState state, OutsideNetwork network) {
  for (final n in bouncerNetworksOf(state).values) {
    if (n.name.toLowerCase() == network.name.toLowerCase() ||
        (n.host?.toLowerCase() == network.host.toLowerCase())) {
      return n;
    }
  }
  return null;
}

enum AddResult { sent, notSignedIn, notReachable }

/// Adds [network] to the bouncer for [nick]: opens the bouncer when needed,
/// waits for it to log in, and sends the BouncerServ command. The network
/// shows up through the bouncer's network list (and opens as its own
/// entry); BouncerServ's reply lands in its chat.
Future<AddResult> addOutsideNetwork(
  ProviderContainer container,
  OutsideNetwork network, {
  required String nick,
  Duration wait = const Duration(seconds: 20),
}) async {
  if (await openIrcageBouncer(container) == BouncerOpen.notSignedIn) {
    return AddResult.notSignedIn;
  }
  final session = await _connected(container, wait);
  if (session == null) return AddResult.notReachable;
  await container.read(keyValueStoreProvider).setString(_usedKey, '1');
  session.client.sendRaw(
    'PRIVMSG BouncerServ :${createCommand(network, nick: nick)}',
  );
  return AddResult.sent;
}

/// Stops the bouncer keeping you on [network] (soju leaves it).
Future<bool> removeOutsideNetwork(
  ProviderContainer container,
  BouncerNetwork network,
) async {
  final session = container
      .read(chatControllerProvider)
      .networks[ircageBouncerId];
  if (session == null || session.status != IrcConnectionStatus.connected) {
    return false;
  }
  session.client.sendRaw(
    'PRIVMSG BouncerServ :network delete ${quote(network.name)}',
  );
  return true;
}

/// BouncerServ commands that set up the login to [account] on the bouncer's
/// network [name] (docs/features/stay-online.md):
///
/// - certificate: a certificate for this network, then a reconnect so it's
///   used; [linkCertificate] then links it to the nickname.
/// - password: SASL PLAIN, kept by the bouncer.
/// - nickserv: NickServ IDENTIFY after connecting, kept by the bouncer.
List<String> loginCommands(
  OutsideNetwork network, {
  required String name,
  required String account,
  required String password,
  required String nick,
}) {
  final target = quote(name);
  return switch (network.login) {
    OutsideLogin.certificate => [
      'certfp generate -network $target',
      'network update $target',
    ],
    OutsideLogin.password => [
      [
        'sasl set-plain -network $target',
        quote(account),
        quote(password),
      ].join(' '),
      'network update $target',
    ],
    OutsideLogin.nickserv => [
      [
        'network update $target -connect-command',
        quote(_identifyLine(network, account, password, nick)),
      ].join(' '),
    ],
    OutsideLogin.none => const [],
  };
}

String _identifyLine(
  OutsideNetwork network,
  String account,
  String password,
  String nick,
) {
  final m = NetworkServices(servicesFor(network.host))
      .identifyAs(account, password, nick: nick);
  return 'PRIVMSG ${m.target} :${m.text}';
}

/// What logging in on an Always on network came to.
enum AlwaysOnLogin {
  /// The bouncer has the login (password, nickserv), or the certificate
  /// was sent to NickServ to link (certificate): its reply is in the
  /// network's NickServ chat.
  done,

  /// The bouncer couldn't be reached.
  notReachable,

  /// The network isn't on the bouncer, or didn't connect in time.
  notConnected,

  /// The network didn't let us in: a wrong password, or an email that isn't
  /// confirmed.
  refused,

  /// Logged in, but the certificate couldn't be linked.
  notLinked,
}

/// Sets up the login to [account] on [network], once it's on the bouncer.
/// For a certificate network it waits for the reconnect and then logs in
/// once with [password], through the network's own connection, to link the
/// certificate (soju doesn't keep messages to NickServ); the password isn't
/// kept anywhere.
Future<AlwaysOnLogin> logInAlwaysOn(
  ProviderContainer container,
  OutsideNetwork network, {
  required String account,
  required String password,
  required String nick,
  Duration wait = const Duration(seconds: 60),
}) async {
  final bouncer = await _connected(container, const Duration(seconds: 20));
  if (bouncer == null) return AlwaysOnLogin.notReachable;
  final on = await _until(
    () => findOnBouncer(container.read(chatControllerProvider), network),
    wait,
  );
  if (on == null) return AlwaysOnLogin.notConnected;
  if (network.needsLogin ||
      (network.login == OutsideLogin.certificate && wantsLogin(on))) {
    return await _logInWhileConnecting(
      container,
      bouncer,
      on,
      account: account,
      password: password,
      services: NetworkServices(servicesFor(network.host)),
      wait: wait,
    );
  }
  for (final command in loginCommands(
    network,
    name: on.name,
    account: account,
    password: password,
    nick: nick,
  )) {
    bouncer.client.sendRaw('PRIVMSG BouncerServ :$command');
  }
  if (network.login != OutsideLogin.certificate) return AlwaysOnLogin.done;
  return await linkCertificate(
    container,
    on.id,
    account: account,
    password: password,
    nick: nick,
    services: NetworkServices(servicesFor(network.host)),
    wait: wait,
  );
}

/// After the reconnect with the new certificate: logs in once and asks
/// NickServ to add the certificate in use (`CERT ADD`), so the bouncer
/// logs in with it from then on.
Future<AlwaysOnLogin> linkCertificate(
  ProviderContainer container,
  String bouncerNetworkId, {
  required String account,
  required String password,
  required String nick,
  required NetworkServices services,
  Duration wait = const Duration(seconds: 60),
}) async {
  final session = await _reconnected(container, bouncerNetworkId, wait)
      ? await _sessionOf(container, bouncerNetworkId)
      : null;
  if (session == null) return AlwaysOnLogin.notConnected;
  final identify = services.identifyAs(account, password, nick: nick);
  session.client
    ..sendRaw('PRIVMSG ${identify.target} :${identify.text}')
    ..sendRaw('PRIVMSG ${services.nickServ} :CERT ADD');
  return AlwaysOnLogin.done;
}

/// Whether [n] was refused because it connected without a login.
bool wantsLogin(BouncerNetwork n) =>
    n.state != 'connected' &&
    (n.attributes['error'] ?? '').toLowerCase().contains('sasl');

/// For a network that lets our server in only with a login while
/// connecting: logs in with the password (SASL PLAIN), links a new
/// certificate by its fingerprint, and reconnects with that. The bouncer
/// has the password only meanwhile: it's replaced by the certificate, or
/// forgotten when anything goes wrong, and the network is then switched off
/// so it isn't tried over and over.
Future<AlwaysOnLogin> _logInWhileConnecting(
  ProviderContainer container,
  NetworkSession bouncer,
  BouncerNetwork on, {
  required String account,
  required String password,
  required NetworkServices services,
  required Duration wait,
}) async {
  final target = quote(on.name);
  void tell(String command) =>
      bouncer.client.sendRaw('PRIVMSG BouncerServ :$command');
  AlwaysOnLogin giveUp(AlwaysOnLogin why) {
    tell('sasl reset -network $target');
    tell('network update $target -enabled false');
    return why;
  }

  final heard = <MessageEvent>[];
  final listening = <StreamSubscription<IrcEvent>>[];
  void listen(IrcClient client) => listening.add(
    client.events.listen((e) {
      if (e is MessageEvent && !e.isOwn && !e.history) heard.add(e);
    }),
  );
  try {
    tell(
      'sasl set-plain -network $target ${quote(account)} ${quote(password)}',
    );
    tell('network update $target -enabled true');
    if (!await _reconnected(container, on.id, wait)) {
      return giveUp(AlwaysOnLogin.refused);
    }
    final session = await _sessionOf(container, on.id);
    if (session == null) return giveUp(AlwaysOnLogin.notConnected);
    listen(bouncer.client);
    if (!identical(session.client, bouncer.client)) listen(session.client);

    // The bouncer forgets the password here.
    tell('certfp generate -network $target');
    final fingerprint = await _until(() {
      for (final e in heard) {
        if (e.sender.toLowerCase() != 'bouncerserv') continue;
        final m = RegExp('SHA-512 fingerprint: ([0-9a-f]{128})')
            .firstMatch(e.text);
        if (m != null) return m[1];
      }
      return null;
    }, const Duration(seconds: 20));
    if (fingerprint == null) return giveUp(AlwaysOnLogin.notLinked);
    session.client.sendRaw(
      'PRIVMSG ${services.nickServ} :CERT ADD $fingerprint',
    );
    final added = await _until(() {
      for (final e in heard) {
        final text = stripFormatting(e.text).toLowerCase();
        if (e.sender.toLowerCase() == 'nickserv' &&
            text.contains(fingerprint) &&
            text.contains('added')) {
          return true;
        }
      }
      return null;
    }, const Duration(seconds: 20));
    if (added == null) return giveUp(AlwaysOnLogin.notLinked);
    tell('network update $target');
    return await _reconnected(container, on.id, wait)
        ? AlwaysOnLogin.done
        : giveUp(AlwaysOnLogin.notLinked);
  } finally {
    for (final l in listening) {
      unawaited(l.cancel());
    }
  }
}

/// Waits for the bouncer's network [id] to go away from connected (briefly)
/// and come back.
Future<bool> _reconnected(
  ProviderContainer container,
  String id,
  Duration wait,
) async {
  String? state() =>
      bouncerNetworksOf(container.read(chatControllerProvider))[id]?.state;
  await _until(
    () => state() != 'connected' ? true : null,
    const Duration(seconds: 10),
  );
  return await _until(() => state() == 'connected' ? true : null, wait) ??
      false;
}

/// The app's own connection to the bouncer's network [id].
Future<NetworkSession?> _sessionOf(ProviderContainer container, String id) =>
    _until(() {
      for (final n in container.read(chatControllerProvider).networks.values) {
        if (n.config.bouncerNetwork == id &&
            n.status == IrcConnectionStatus.connected) {
          return n;
        }
      }
      return null;
    }, const Duration(seconds: 20));

/// Polls [find] until it returns something, or [wait] runs out.
Future<T?> _until<T>(T? Function() find, Duration wait) async {
  const step = Duration(milliseconds: 200);
  for (var waited = Duration.zero; ; waited += step) {
    final found = find();
    if (found != null || waited >= wait) return found;
    await Future<void>.delayed(step);
  }
}

Future<NetworkSession?> _connected(
  ProviderContainer container,
  Duration wait,
) => _until(() {
  final s = container.read(chatControllerProvider).networks[ircageBouncerId];
  return s != null && s.status == IrcConnectionStatus.connected ? s : null;
}, wait);

/// A network's state on the bouncer in plain words, with what to do when
/// it isn't connected.
String describeOutsideState(BouncerNetwork n) {
  final error = (n.attributes['error'] ?? '').toLowerCase();
  if (n.state == 'connected') {
    return 'Connected. Stays online when the app is closed.';
  }
  if (n.state == 'connecting') return 'Connecting…';
  if (error.contains('certificate') || error.contains('x509')) {
    return "Can't connect: the network's certificate changed. IRCage has "
        'been told and will fix it.';
  }
  if (wantsLogin(n)) {
    return 'Needs your registered nickname there: Log in to a registered '
        'nickname, in its menu.';
  }
  if (error.contains('banned') ||
      error.contains('k-line') ||
      error.contains('kline') ||
      error.contains('g-line') ||
      error.contains('akill') ||
      error.contains('compromised')) {
    return 'The network refused the connection. Try again later, or '
        'contact IRCage support.';
  }
  if (error.contains('timeout') || error.contains('refused')) {
    return "Can't reach the network right now. The bouncer keeps trying.";
  }
  return 'Not connected. The bouncer keeps trying.';
}
