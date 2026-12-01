/// The IRC networks the app lists to add (about 80, largest first), and
/// that IRCage's bouncer can keep you on, as the IRCage service lists them
/// (`push.ircage.com/v1/bouncer/networks`, from `server/soju/networks.json`;
/// docs/features/networks.md). Kept on the server so a server or
/// certificate can change without an app update.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:irc_client/core/irc/networks.dart';

/// How IRCage's bouncer can log in to a registered nickname on a network.
enum OutsideLogin {
  /// SASL EXTERNAL: a certificate, linked to the nickname once with its
  /// password, which isn't kept.
  certificate,

  /// SASL PLAIN: the bouncer keeps the password.
  password,

  /// No SASL: the bouncer keeps the password and sends NickServ IDENTIFY
  /// after connecting.
  nickserv,

  /// No services it can log in to, or not encrypted.
  none,
}

/// One network the bouncer offers.
class OutsideNetwork {
  const OutsideNetwork({
    required this.id,
    required this.name,
    required this.addr,
    required this.tls,
    this.description = '',
    this.ipv6 = false,
    this.certfp,
    this.alwaysOn = true,
    this.adult = false,
    this.users,
    this.login = OutsideLogin.none,
    this.needsLogin = false,
  });

  /// A built-in network, for when the list can't be fetched: Direct only,
  /// since the bouncer's servers for it aren't known.
  factory OutsideNetwork.builtIn(IrcNetwork n) => OutsideNetwork(
    id: n.host.toLowerCase().replaceAll(RegExp('[^a-z0-9-]'), '-'),
    name: n.name,
    addr: '${n.useTls ? 'ircs' : 'irc+insecure'}://${n.host}:${n.port}',
    tls: n.useTls,
    description: n.description,
    alwaysOn: false,
  );

  /// Null when [json] isn't a valid entry.
  static OutsideNetwork? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    final addr = json['addr'];
    final tls = json['tls'];
    final certfp = json['certfp'];
    if (id is! String || !RegExp(r'^[a-z0-9-]{1,32}$').hasMatch(id)) {
      return null;
    }
    if (name is! String || name.isEmpty || tls is! bool) return null;
    // Only what soju's -addr takes, with nothing that could break the
    // BouncerServ command.
    if (addr is! String ||
        !RegExp(r'^(ircs|irc\+insecure)://[A-Za-z0-9.-]+:\d{1,5}$')
            .hasMatch(addr)) {
      return null;
    }
    if (certfp != null &&
        (certfp is! String ||
            !RegExp(r'^([0-9A-F]{2}:){63}[0-9A-F]{2}$').hasMatch(certfp))) {
      return null;
    }
    return OutsideNetwork(
      id: id,
      name: name,
      addr: addr,
      tls: tls,
      description: json['description'] is String
          ? json['description'] as String
          : '',
      ipv6: json['ipv6'] == true,
      certfp: certfp as String?,
      alwaysOn: json['alwaysOn'] != false,
      adult: json['adult'] == true,
      users: switch (json['users']) {
        final int n when n >= 0 => n,
        _ => null,
      },
      // Never a password in the clear: no login without TLS.
      login: tls
          ? OutsideLogin.values
                    .where((l) => l.name == json['login'])
                    .firstOrNull ??
                OutsideLogin.none
          : OutsideLogin.none,
      needsLogin:
          tls && json['needsLogin'] == true && json['login'] == 'certificate',
    );
  }

  final String id;
  final String name;
  final String description;

  /// What soju connects to: `ircs://host:port`, or `irc+insecure://` for a
  /// network without encryption.
  final String addr;

  /// Whether the connection between IRCage and the network is encrypted.
  final bool tls;

  /// Whether each user gets their own address on it.
  final bool ipv6;

  /// The pinned certificate (SHA-512) of a self-signed server.
  final String? certfp;

  /// Whether the bouncer can keep you on it (false for networks whose
  /// servers each have their own self-signed certificate).
  final bool alwaysOn;

  /// Whether most of its people are in adult rooms (hidden with Hide adult
  /// rooms).
  final bool adult;

  /// How many people were on it at the last count, or null.
  final int? users;

  /// How the bouncer can log in to a registered nickname there.
  final OutsideLogin login;

  /// Whether it only lets IRCage's server in with a login to a registered
  /// nickname while connecting (Libera.Chat, for cloud servers).
  final bool needsLogin;

  /// The server's host name.
  String get host => Uri.parse(addr.replaceFirst('+insecure', '')).host;

  /// The server's port.
  int get port => Uri.parse(addr.replaceFirst('+insecure', '')).port;

  /// What the app connects to directly: the built-in network of the same
  /// name when there is one (its server suits every device, and favorites
  /// and services are kept by it), or this network's own server.
  IrcNetwork get direct {
    for (final n in builtInNetworks) {
      if (n.name.toLowerCase() == name.toLowerCase()) return n;
    }
    return IrcNetwork(
      name: name,
      host: host,
      port: port,
      useTls: tls,
      description: description,
    );
  }
}

/// [users] as people read it: "31k people", "940 people".
String describeUsers(int? users) => switch (users) {
  null => '',
  1 => '1 person',
  final n when n >= 10000 => '${(n / 1000).round()}k people',
  final n when n >= 1000 => '${(n / 1000).toStringAsFixed(1)}k people',
  final n => '$n people',
};

class OutsideNetworksService {
  OutsideNetworksService({http.Client? client, Uri? service})
    : _client = client ?? http.Client(),
      service = service ?? defaultService;

  static final Uri defaultService = Uri.parse('https://push.ircage.com');

  final Uri service;
  final http.Client _client;

  /// The list; throws when it can't be fetched.
  Future<List<OutsideNetwork>> fetch() async {
    final response = await _client
        .get(service.resolve('/v1/bouncer/networks'))
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw Exception('Network list: HTTP ${response.statusCode}');
    }
    final body = jsonDecode(response.body);
    final list = body is Map ? body['networks'] : null;
    if (list is! List) throw const FormatException('No network list');
    return [for (final n in list) ?OutsideNetwork.fromJson(n)];
  }

  void dispose() => _client.close();
}

final outsideNetworksServiceProvider = Provider<OutsideNetworksService>((ref) {
  final service = OutsideNetworksService();
  ref.onDispose(service.dispose);
  return service;
});

/// The list, fetched once per screen visit (the screen refreshes it). When
/// it can't be fetched, the built-in networks, Direct only.
final FutureProvider<List<OutsideNetwork>> outsideNetworksProvider =
    FutureProvider.autoDispose<List<OutsideNetwork>>((ref) async {
      try {
        final list = await ref.watch(outsideNetworksServiceProvider).fetch();
        if (list.isNotEmpty) return list;
      } on Object {
        // Offline, or the service is down: the built-in list below.
      }
      return [for (final n in builtInNetworks) OutsideNetwork.builtIn(n)];
    });
