/// Settings: everything that isn't about one chat, in grouped lists.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:irc_client/app/app.dart';
import 'package:irc_client/app/legal.dart';
import 'package:irc_client/core/theme/tokens.dart';
import 'package:irc_client/core/ui/adaptive.dart';
import 'package:irc_client/features/calls/application/call_controller.dart';
import 'package:irc_client/features/calls/presentation/call_widgets.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/favorites/application/room_prefs_controller.dart';
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/notifications/application/notification_settings.dart';
import 'package:irc_client/features/notifications/data/message_notifier.dart';
import 'package:irc_client/features/safety/application/safety_controller.dart';
import 'package:irc_client/features/updates/update_banner.dart';
import 'package:irc_client/features/updates/update_checker.dart';
import 'package:material_ui/material_ui.dart';

/// Route `/settings`.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  Future<void> _deleteHistory() async {
    final ok = await confirmAction(
      context,
      title: 'Delete saved history?',
      message:
          'This deletes the saved messages of every room and private chat '
          'on this device. It cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    await ref.read(chatControllerProvider.notifier).clearAllHistory();
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Saved history deleted.')));
    }
  }

  Future<void> _signOutIrcage(String account) async {
    final ok = await confirmAction(
      context,
      title: 'Sign out of IRCage?',
      message:
          'This device stops getting notifications for $account and closes '
          'its IRCage chats. Your account, rooms and messages stay on '
          'IRCage; sign in again any time.',
      confirmLabel: 'Sign out',
      destructive: true,
    );
    if (!ok) return;
    await signOutIrcage(ref);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Signed out of IRCage.')));
  }

  /// [minutes] after midnight, as this device writes times (22:00, or
  /// 10:00 PM).
  String _time(int minutes) =>
      MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );

  Future<void> _pickQuietTime(int minutes, {required bool start}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
      helpText: start ? 'Quiet from' : 'Quiet until',
    );
    if (picked == null || !mounted) return;
    final value = picked.hour * 60 + picked.minute;
    ref
        .read(notificationSettingsProvider.notifier)
        .setQuietHours(start: start ? value : null, end: start ? null : value);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(chatControllerProvider); // for ignored people
    final ircageAccount = ref
        .watch(ircageAccountRepositoryProvider)
        .accountName;
    final controller = ref.read(chatControllerProvider.notifier);
    final prefs = ref.watch(roomPrefsProvider);
    final call = ref.watch(callControllerProvider);
    final safety = ref.watch(safetyProvider);
    final notify = ref.watch(notificationSettingsProvider);
    final notifier = ref.watch(messageNotifierProvider);
    final notifyCtl = ref.read(notificationSettingsProvider.notifier);
    final tokens = AppTokens.of(context);
    final ignored = controller.blockedNicks.toList()..sort();
    final muted = [
      for (final MapEntry(key: host, value: names) in prefs.muted.entries)
        for (final name in names) (host: host, name: name),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                _Group(
                  title: 'Look',
                  children: [
                    ListTile(
                      leading: const Icon(Icons.palette_outlined),
                      title: const Text('Appearance'),
                      subtitle: const Text(
                        'Theme, accent, density, font and text size',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push('/appearance'),
                    ),
                  ],
                ),
                if (ircageAccount != null)
                  _Group(
                    title: 'IRCage account',
                    children: [
                      ListTile(
                        leading: const Icon(Icons.account_circle_outlined),
                        title: Text(ircageAccount),
                        subtitle: const Text('Signed in on this device'),
                      ),
                      ListTile(
                        leading: const Icon(Icons.cloud_done_outlined),
                        title: const Text('Your networks'),
                        subtitle: const Text(
                          'Add networks, and keep them always on, even with '
                          'the app closed',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.go('/'),
                      ),
                      ListTile(
                        leading: const Icon(Icons.logout),
                        title: const Text('Sign out'),
                        onTap: () => unawaited(_signOutIrcage(ircageAccount)),
                      ),
                    ],
                  ),
                if (notifier.supportsMessages)
                  _Group(
                    title: 'Notifications',
                    children: [
                      SwitchListTile.adaptive(
                        secondary: const Icon(
                          Icons.notifications_active_outlined,
                        ),
                        title: const Text('Private messages and mentions'),
                        subtitle: const Text(
                          'Get a notification when someone writes to you or '
                          'says your nickname while the app is in the '
                          'background, and on IRCage while it is closed. '
                          'Muted rooms and private chats stay quiet.',
                        ),
                        value: notify.messages,
                        onChanged: (v) =>
                            unawaited(notifyCtl.setMessages(enabled: v)),
                      ),
                      if (notify.messages) ...[
                        SwitchListTile.adaptive(
                          secondary: const Icon(Icons.bedtime_outlined),
                          title: const Text('Quiet hours'),
                          subtitle: Text(
                            notify.quiet
                                ? 'No notifications from '
                                      '${_time(notify.quietStart)} to '
                                      '${_time(notify.quietEnd)}. Messages '
                                      'wait in the app.'
                                : 'No notifications at night, for example.',
                          ),
                          value: notify.quiet,
                          onChanged: (v) => notifyCtl.setQuietHours(enabled: v),
                        ),
                        if (notify.quiet) ...[
                          ListTile(
                            leading: const SizedBox(width: 24),
                            title: const Text('From'),
                            trailing: Text(_time(notify.quietStart)),
                            onTap: () => unawaited(
                              _pickQuietTime(notify.quietStart, start: true),
                            ),
                          ),
                          ListTile(
                            leading: const SizedBox(width: 24),
                            title: const Text('To'),
                            trailing: Text(_time(notify.quietEnd)),
                            onTap: () => unawaited(
                              _pickQuietTime(notify.quietEnd, start: false),
                            ),
                          ),
                        ],
                      ],
                      if (notifier.supportsKeepAlive)
                        SwitchListTile.adaptive(
                          secondary: const Icon(Icons.sync_alt),
                          title: const Text('Stay connected in the background'),
                          subtitle: const Text(
                            'Keeps your networks connected after you leave '
                            'the app, with a notification while it does. '
                            'Uses more battery.',
                          ),
                          value: notify.stayConnected,
                          onChanged: (v) =>
                              unawaited(notifyCtl.setStayConnected(enabled: v)),
                        )
                      else if (Theme.of(context).platform == TargetPlatform.iOS)
                        const ListTile(
                          leading: Icon(Icons.info_outline),
                          title: Text('In the background'),
                          subtitle: Text(
                            "iOS pauses the app's connections a few seconds "
                            'after you leave it, and the app reconnects when '
                            'you come back. To stay online all the time, '
                            'connect through a bouncer such as soju.',
                          ),
                        ),
                    ],
                  ),
                _Group(
                  title: 'Safety',
                  children: [
                    SwitchListTile.adaptive(
                      secondary: const Icon(Icons.filter_alt_outlined),
                      title: const Text('Hide offensive words'),
                      subtitle: const Text(
                        'Slurs and strong swearing in messages, topics and '
                        'previews show as s***',
                      ),
                      value: safety.filterWords,
                      onChanged: (v) => ref
                          .read(safetyProvider.notifier)
                          .setFilterWords(enabled: v),
                    ),
                    SwitchListTile.adaptive(
                      secondary: const Icon(Icons.shield_outlined),
                      title: const Text('Hide adult rooms'),
                      subtitle: const Text(
                        'Leave rooms about sex and nudity out of Discover',
                      ),
                      value: safety.hideAdultRooms,
                      onChanged: (v) => ref
                          .read(safetyProvider.notifier)
                          .setHideAdultRooms(enabled: v),
                    ),
                    SwitchListTile.adaptive(
                      secondary: const Icon(Icons.keyboard_outlined),
                      title: const Text("Show when I'm typing"),
                      subtitle: const Text(
                        'Others see "… is typing" while you write, on '
                        'servers that support it',
                      ),
                      value: safety.sendTyping,
                      onChanged: (v) => ref
                          .read(safetyProvider.notifier)
                          .setSendTyping(enabled: v),
                    ),
                  ],
                ),
                _Group(
                  title: 'Chat history',
                  children: [
                    SwitchListTile.adaptive(
                      secondary: const Icon(Icons.history),
                      title: const Text('Save chat history on this device'),
                      subtitle: const Text(
                        'Rooms and private chats keep their messages after '
                        'you disconnect or close the app',
                      ),
                      value: controller.saveHistory,
                      onChanged: (v) async {
                        await controller.setSaveHistory(enabled: v);
                        if (mounted) setState(() {});
                      },
                    ),
                    ListTile(
                      leading: const Icon(Icons.delete_outline),
                      title: const Text('Delete saved history'),
                      onTap: () => unawaited(_deleteHistory()),
                    ),
                  ],
                ),
                _Group(
                  title: 'Calls',
                  children: [
                    SwitchListTile.adaptive(
                      secondary: const Icon(Icons.shield_outlined),
                      title: const Text('Hide my IP address on calls'),
                      subtitle: const Text(
                        'Calls go through a relay, so the other person '
                        'never sees your IP address',
                      ),
                      value: call.relayOnly,
                      onChanged: (v) => unawaited(
                        ref
                            .read(callControllerProvider.notifier)
                            .setRelayOnly(enabled: v),
                      ),
                    ),
                    const ListTile(
                      leading: Icon(Icons.videocam_outlined),
                      title: Text('Camera and microphone'),
                      subtitle: Text('Allow them for voice and video calls'),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: DeviceAccessHelp(),
                    ),
                  ],
                ),
                _Group(
                  title: 'Ignored people',
                  children: [
                    if (ignored.isEmpty)
                      const ListTile(
                        title: Text('Nobody'),
                        subtitle: Text(
                          'Ignore someone from their profile card (tap their '
                          'name) to hide their messages, photos and '
                          'invitations.',
                        ),
                      ),
                    for (final nick in ignored)
                      ListTile(
                        leading: const Icon(Icons.visibility_off_outlined),
                        title: Text(nick),
                        trailing: TextButton(
                          onPressed: () => controller.unblockUser(nick),
                          child: Text(
                            'Stop ignoring',
                            semanticsLabel: 'Stop ignoring $nick',
                          ),
                        ),
                      ),
                  ],
                ),
                _Group(
                  title: 'Muted chats',
                  children: [
                    if (muted.isEmpty)
                      const ListTile(
                        title: Text('None'),
                        subtitle: Text(
                          'Mute a room from Room info, or long-press a chat '
                          'in Rooms.',
                        ),
                      ),
                    for (final m in muted)
                      ListTile(
                        leading: const Icon(Icons.notifications_off_outlined),
                        title: Text(m.name),
                        subtitle: Text(m.host),
                        trailing: TextButton(
                          onPressed: () => ref
                              .read(roomPrefsProvider.notifier)
                              .toggleMute(m.host, m.name),
                          child: Text(
                            'Unmute',
                            semanticsLabel: 'Unmute ${m.name}',
                          ),
                        ),
                      ),
                  ],
                ),
                _Group(
                  title: 'About',
                  children: [
                    ListTile(
                      leading: const Icon(Icons.info_outline),
                      title: const Text(appName),
                      subtitle: switch (ref.watch(appVersionLabelProvider)) {
                        '' => null,
                        final v => Text('Version $v'),
                      },
                    ),
                    if (ref.watch(updatesSupportedProvider))
                      const _UpdatesTile(),
                    ListTile(
                      leading: const Icon(Icons.gavel_outlined),
                      title: const Text('Terms of use'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push('/terms?read=1'),
                    ),
                    const ListTile(
                      leading: Icon(Icons.mail_outline),
                      title: Text('Contact'),
                      subtitle: SelectableText(supportContact),
                    ),
                    ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: const Text('Open-source licenses'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => showLicensePage(
                        context: context,
                        applicationName: appName,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Chat rooms, the way they used to be. Only better.',
                  textAlign: TextAlign.center,
                  style: TypeScale.meta.copyWith(color: tokens.textMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A titled group of rows on a raised card, like the system settings.
class _Group extends StatelessWidget {
  const _Group({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Semantics(
              header: true,
              child: Text(
                title.toUpperCase(),
                style: TypeScale.meta.copyWith(
                  color: tokens.textMuted,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                ),
              ),
            ),
          ),
          Material(
            color: tokens.surfaceRaised,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: tokens.line),
              borderRadius: BorderRadius.circular(tokens.radius(Radii.card)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (i, child) in children.indexed) ...[
                  if (i > 0) Divider(height: 1, color: tokens.line),
                  child,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Settings → About: check for updates (website downloads only), and
/// what the last check found.
class _UpdatesTile extends ConsumerWidget {
  const _UpdatesTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(updateProvider);
    final available = update.available;
    final status = !update.enabled
        ? 'Off'
        : update.checking
        ? 'Checking…'
        : available != null
        ? 'IRCage ${available.version} is available'
        : update.lastChecked != null
        ? "You're up to date"
        : 'Looks for a new version once a day';
    return Column(
      children: [
        SwitchListTile.adaptive(
          secondary: const Icon(Icons.system_update_alt),
          title: const Text('Check for updates'),
          subtitle: Text(status),
          value: update.enabled,
          onChanged: (v) =>
              ref.read(updateProvider.notifier).setEnabled(enabled: v),
        ),
        if (available != null && update.enabled)
          ListTile(
            leading: const SizedBox(width: 24),
            title: Text('Download IRCage ${available.version}'),
            trailing: const Icon(Icons.open_in_new),
            onTap: () =>
                unawaited(ref.read(openUpdatePageProvider)(available.page)),
          ),
      ],
    );
  }
}
