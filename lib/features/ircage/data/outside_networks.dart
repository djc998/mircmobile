/// The outside networks IRCage's bouncer can keep you on (DALnet, EFnet,
/// Undernet...), as the IRCage service lists them
/// (`push.ircage.com/v1/bouncer/networks`, from `server/soju/networks.json`).
/// Kept on the server so a server or certificate can change without an app
/// update.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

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
  });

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

  /// The server's host name.
  String get host => Uri.parse(addr.replaceFirst('+insecure', '')).host;
}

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

/// The list, fetched once per screen visit (the screen refreshes it).
final FutureProvider<List<OutsideNetwork>> outsideNetworksProvider =
    FutureProvider.autoDispose<List<OutsideNetwork>>(
      (ref) => ref.watch(outsideNetworksServiceProvider).fetch(),
    );
