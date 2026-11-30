/// Add a network: a searchable list of about 80 networks, largest first,
/// and Add by server address for anything else. Its own page with a back
/// button, from the welcome screen, the You tab and the Mac's menu; the
/// list is a grid on a wide window (docs/features/networks.md).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:irc_client/core/theme/tokens.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/connection/application/network_hub.dart';
import 'package:irc_client/features/connection/data/custom_networks.dart';
import 'package:irc_client/features/connection/presentation/add_network_sheet.dart';
import 'package:irc_client/features/ircage/application/ircage_bouncer.dart';
import 'package:irc_client/features/ircage/data/outside_networks.dart';
import 'package:irc_client/features/safety/application/safety_controller.dart';
import 'package:material_ui/material_ui.dart';

/// Route `/add-network`.
class AddNetworkScreen extends ConsumerStatefulWidget {
  const AddNetworkScreen({super.key});

  @override
  ConsumerState<AddNetworkScreen> createState() => _AddNetworkScreenState();
}

class _AddNetworkScreenState extends ConsumerState<AddNetworkScreen> {
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Knows what's Always on already, and how many.
    if (alwaysOnInUse(ref)) {
      unawaited(
        openIrcageBouncer(ProviderScope.containerOf(context, listen: false)),
      );
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _back() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(
        ref.read(chatControllerProvider).networks.isEmpty ? '/' : '/chat',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    // Rebuilds when Your networks change, for Added.
    ref
      ..watch(chatControllerProvider)
      ..watch(customNetworksProvider);
    final hub = NetworkHub(context, ref);
    final hideAdult = ref.watch(safetyProvider.select((s) => s.hideAdultRooms));
    final listed = ref.watch(outsideNetworksProvider);
    final muted = TypeScale.body.copyWith(color: tokens.textMuted);
    final wide = MediaQuery.sizeOf(context).width >= wideLayoutWidth;
    final query = _search.text.trim().toLowerCase();
    final all = listed.value ?? const <OutsideNetwork>[];
    final shown = [
      for (final n in all)
        if (!(hideAdult && n.adult))
          if (query.isEmpty ||
              n.name.toLowerCase().contains(query) ||
              n.description.toLowerCase().contains(query))
            n,
    ];
    final hiddenAdult = hideAdult ? all.where((n) => n.adult).length : 0;

    Widget row(OutsideNetwork n) => _ListedNetworkRow(
      network: n,
      added: hub.isAdded(n),
      onAdd: () => unawaited(hub.addFromList(n)),
    );

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: _back,
        ),
        title: const Text('Add a network'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: wide ? 1100 : 560),
            // Built all at once so nothing below the fold is missing for
            // screen readers or tests.
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _search,
                    autocorrect: false,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: all.isEmpty
                          ? 'Search networks'
                          : 'Search ${all.length} networks',
                      prefixIcon: const Icon(Icons.search),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (listed.isLoading && all.isEmpty)
                    const Center(child: CircularProgressIndicator())
                  else if (shown.isEmpty)
                    Text(
                      'No network matches "${_search.text.trim()}".',
                      style: muted,
                    )
                  else if (wide)
                    LayoutBuilder(
                      builder: (context, c) {
                        final columns = (c.maxWidth / 260).floor().clamp(1, 4);
                        final width =
                            (c.maxWidth - 8 * (columns - 1)) / columns;
                        return Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final n in shown)
                              SizedBox(width: width, child: row(n)),
                          ],
                        );
                      },
                    )
                  else
                    for (final n in shown)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: row(n),
                      ),
                  if (hiddenAdult > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      hiddenAdult == 1
                          ? '1 adult network is hidden. Hide adult rooms is '
                                'on in Settings → Safety.'
                          : '$hiddenAdult adult networks are hidden. Hide '
                                'adult rooms is on in Settings → Safety.',
                      style: muted,
                    ),
                  ],
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      icon: const Icon(Icons.add),
                      label: const Text('Add by server address'),
                      onPressed: () => unawaited(hub.addOrEdit()),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A network in the list to add: name, people, what it's about, whether
/// it's encrypted, and Add (or Added).
class _ListedNetworkRow extends StatelessWidget {
  const _ListedNetworkRow({
    required this.network,
    required this.added,
    required this.onAdd,
  });

  final OutsideNetwork network;
  final bool added;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final n = network;
    final people = describeUsers(n.users);
    return Material(
      color: tokens.surfaceRaised,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: tokens.line),
        borderRadius: BorderRadius.circular(tokens.radius(Radii.card)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: added ? null : onAdd,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      n.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      [
                        if (people.isNotEmpty) people,
                        if (n.description.isNotEmpty) n.description,
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TypeScale.body.copyWith(color: tokens.textMuted),
                    ),
                    if (!n.tls)
                      Text.rich(
                        TextSpan(
                          children: [
                            WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: Icon(
                                  Icons.lock_open,
                                  size: 14,
                                  color: tokens.mention,
                                ),
                              ),
                            ),
                            const TextSpan(text: 'Not encrypted'),
                          ],
                        ),
                        style: TypeScale.body.copyWith(color: tokens.mention),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (added)
                Text(
                  'Added',
                  style: TypeScale.body.copyWith(color: tokens.textMuted),
                )
              else
                OutlinedButton(
                  onPressed: onAdd,
                  child: Text('Add', semanticsLabel: 'Add ${n.name}'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
