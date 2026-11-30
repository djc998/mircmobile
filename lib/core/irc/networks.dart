/// Built-in IRC networks so users don't need to know server addresses.
library;

class IrcNetwork {
  const IrcNetwork({
    required this.name,
    required this.host,
    required this.description,
    this.port = 6697,
    this.useTls = true,
    this.services = ServicesKind.standard,
  });

  final String name;
  final String host;
  final int port;
  final bool useTls;
  final String description;

  /// Which nickname/room registration service the network runs.
  final ServicesKind services;
}

/// The kind of registration services (NickServ/ChanServ) a network has.
enum ServicesKind {
  /// NickServ and ChanServ that accept `REGISTER` by message (Atheme,
  /// Anope, OFTC services): Libera.Chat, OFTC, Rizon and most networks.
  standard,

  /// DALnet: services are addressed as `NickServ@services.dal.net` and a
  /// room needs its own password to register.
  dalnet,

  /// Undernet: rooms are registered on the X website, not by message.
  undernet,

  /// No services at all (EFnet): rooms can't be kept.
  none,
}

/// Services for [host]; networks not in the list are assumed standard.
/// Other servers of a built-in network count too (`ipv6.dal.net`, and
/// `irc.underworld.no`, the EFnet server IRCage's bouncer uses).
ServicesKind servicesFor(String host) {
  final h = host.toLowerCase();
  for (final n in builtInNetworks) {
    if (n.host.toLowerCase() == h) return n.services;
  }
  if (h == 'dal.net' || h.endsWith('.dal.net')) return ServicesKind.dalnet;
  if (h.endsWith('.undernet.org')) return ServicesKind.undernet;
  if (h.endsWith('.efnet.org') || h == 'irc.underworld.no') {
    return ServicesKind.none;
  }
  return ServicesKind.standard;
}

const List<IrcNetwork> builtInNetworks = [
  IrcNetwork(
    name: 'Libera.Chat',
    host: 'irc.libera.chat',
    description: 'Free and open source projects, tech and communities.',
  ),
  IrcNetwork(
    name: 'OFTC',
    host: 'irc.oftc.net',
    description: 'Open source projects such as Debian and Tor.',
  ),
  IrcNetwork(
    name: 'EFnet',
    host: 'irc.efnet.org',
    description: 'One of the original IRC networks, since 1990.',
    services: ServicesKind.none,
  ),
  IrcNetwork(
    name: 'Undernet',
    host: 'irc.undernet.org',
    // Undernet has no TLS port on any of its servers (checked November
    // 2026): 6697 is closed or refuses, and 6667/7000 are plain text.
    port: 6667,
    useTls: false,
    description:
        'Classic general chat network with many social rooms. '
        "Not encrypted: Undernet doesn't offer it.",
    services: ServicesKind.undernet,
  ),
  IrcNetwork(
    name: 'DALnet',
    host: 'irc.dal.net',
    description: 'Friendly social chat, a favourite of the mIRC era.',
    services: ServicesKind.dalnet,
  ),
  IrcNetwork(
    name: 'Rizon',
    host: 'irc.rizon.net',
    description: 'Large general-purpose network: gaming, anime and more.',
  ),
];
