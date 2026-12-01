/// Settings: everything that isn't about one chat, in grouped lists.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:irc_client/app/app.dart';
import 'package:irc_client/app/legal.dart';
import 'package:irc_client/core/irc/formatting.dart';
import 'package:irc_client/core/irc/irc_client.dart';
import 'package:irc_client/core/theme/tokens.dart';
import 'package:irc_client/core/ui/adaptive.dart';
import 'package:irc_client/features/calls/application/call_controller.dart';
import 'package:irc_client/features/calls/presentation/call_widgets.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/connection/application/network_hub.dart';
import 'package:irc_client/features/connection/data/saved_connection.dart';
import 'package:irc_client/features/favorites/application/room_prefs_controller.dart';
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/notifications/application/notification_settings.dart';
import 'package:irc_client/features/notifications/data/message_notifier.dart';
import 'package:irc_client/features/safety/application/safety_controller.dart';
import 'package:irc_client/features/translate/message_translator.dart';
import 'package:irc_client/features/translate/outgoing_panel.dart';
import 'package:irc_client/features/updates/update_banner.dart';
import 'package:irc_client/features/updates/update_checker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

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
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Signed out of IRCage.')));
    if (ref.read(chatControllerProvider).networks.isEmpty &&
        !hasNetworksSetUp(ref)) {
      context.go('/');
      return;
    }
    setState(() {});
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
    final ircageAccount = ref.watch(ircageAccountNameProvider);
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
                const _YouGroup(),
                const _TranslationGroup(),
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
                _Group(
                  title: 'IRCage account',
                  children: [
                    if (ircageAccount == null) ...[
                      ListTile(
                        leading: const Icon(Icons.login),
                        title: const Text('Sign in'),
                        onTap: () => context.push('/ircage?mode=signin'),
                      ),
                      ListTile(
                        leading: const Icon(Icons.person_add_outlined),
                        title: const Text('Create account'),
                        subtitle: const Text('Free, on our own network'),
                        onTap: () => context.push('/ircage'),
                      ),
                    ] else ...[
                      ListTile(
                        leading: const Icon(Icons.account_circle_outlined),
                        title: Text(ircageAccount),
                        subtitle: const Text('Signed in on this device'),
                      ),
                      ListTile(
                        leading: const Icon(Icons.logout),
                        title: const Text('Sign out'),
                        onTap: () => unawaited(_signOutIrcage(ircageAccount)),
                      ),
                    ],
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

/// The language messages are translated into; only where the device can
/// translate (docs/features/translate.md).
class _TranslationGroup extends ConsumerWidget {
  const _TranslationGroup();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final engine = ref.watch(translateEngineProvider).value;
    if (engine == null) return const SizedBox.shrink();
    final mine = ref.watch(translateTargetProvider);
    return _Group(
      title: 'Translation',
      children: [
        ListTile(
          leading: const Icon(Icons.translate),
          title: const Text('My language'),
          subtitle: Text(languageName(mine)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final languages = await ref.read(translateLanguagesProvider.future);
            if (!context.mounted) return;
            final picked = await showLanguageSheet(
              context,
              title: 'My language',
              languages: languages,
              selected: mine,
            );
            if (picked != null) {
              await ref.read(translateTargetProvider.notifier).choose(picked);
            }
          },
        ),
        ListTile(
          title: Text(
            engine == TranslateEngine.google
                ? 'Translation is powered by Google Translate'
                : 'Translated by Apple',
          ),
          subtitle: Text(
            'Long-press a message to translate it. To write in another '
            'language, use ${engine.sendAction} in the + menu of a chat.',
          ),
        ),
        if (engine == TranslateEngine.google)
          ListTile(
            subtitle: Text(
              googleTranslateDisclaimer,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () =>
                unawaited(launchUrl(Uri.parse('https://translate.google.com'))),
          ),
      ],
    );
  }
}

/// Who you are on networks you connect to directly: nickname, username and
/// real name, and whether favorite rooms rejoin. IRCage and Always on
/// networks use your IRCage account instead.
class _YouGroup extends ConsumerStatefulWidget {
  const _YouGroup();

  @override
  ConsumerState<_YouGroup> createState() => _YouGroupState();
}

class _YouGroupState extends ConsumerState<_YouGroup> {
  SavedConnection? get _me =>
      ref.read(savedConnectionRepositoryProvider).load();

  Future<void> _edit({
    required String title,
    required String? value,
    required String help,
    required Future<void> Function(String) save,
    String? hint,
    String? Function(String)? check,
  }) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _TextPrompt(
        title: title,
        value: value ?? '',
        help: help,
        hint: hint,
        check: check,
      ),
    );
    if (result == null) return;
    await save(result);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.read(savedConnectionRepositoryProvider);
    final me = _me;
    String shown(String? v, String fallback) =>
        v == null || v.trim().isEmpty ? fallback : v.trim();
    return _Group(
      title: 'You',
      children: [
        ListTile(
          leading: const Icon(Icons.person_outline),
          title: const Text('Nickname'),
          subtitle: Text(shown(me?.nick, 'Not set')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _edit(
            title: 'Nickname',
            value: me?.nick,
            help:
                'How you appear on networks you connect to directly. '
                'Letters, numbers and _-[]{}|^, starting with a letter.',
            check: (v) =>
                isValidNick(v) ? null : 'Letters, numbers and _-[]{}|^ only',
            save: (v) => repo.saveIdentity(nick: v),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.badge_outlined),
          title: const Text('Username'),
          subtitle: Text(shown(me?.username, IrcClient.defaultUsername)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _edit(
            title: 'Username',
            value: me?.username,
            hint: IrcClient.defaultUsername,
            help:
                'Shown after your nickname, as in nick!username@host. '
                'Leave it empty for the default.',
            save: (v) => repo.saveIdentity(username: v),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.short_text),
          title: const Text('Real name'),
          subtitle: Text(shown(me?.realname, IrcClient.defaultRealname)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _edit(
            title: 'Real name',
            value: me?.realname,
            hint: IrcClient.defaultRealname,
            help:
                "Anyone can see it when they look you up. It needn't be "
                'your real name.',
            save: (v) => repo.saveIdentity(realname: v),
          ),
        ),
        SwitchListTile.adaptive(
          secondary: const Icon(Icons.star_outline),
          title: const Text('Rejoin my favorite rooms'),
          subtitle: const Text('When a network connects'),
          value: me?.rejoinFavorites ?? true,
          onChanged: (v) async {
            await repo.saveIdentity(rejoinFavorites: v);
            if (mounted) setState(() {});
          },
        ),
      ],
    );
  }
}

/// A dialog with one text field; returns the text, trimmed, on Save.
class _TextPrompt extends StatefulWidget {
  const _TextPrompt({
    required this.title,
    required this.value,
    required this.help,
    this.hint,
    this.check,
  });

  final String title;
  final String value;
  final String help;
  final String? hint;
  final String? Function(String)? check;

  @override
  State<_TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<_TextPrompt> {
  late final _field = TextEditingController(text: widget.value);
  String? _error;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _done() {
    final text = _field.text.trim();
    final problem = widget.check?.call(text);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _field,
      autofocus: true,
      autocorrect: false,
      enableSuggestions: false,
      onSubmitted: (_) => _done(),
      decoration: InputDecoration(
        hintText: widget.hint,
        helperText: widget.help,
        helperMaxLines: 3,
        errorText: _error,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(onPressed: _done, child: const Text('Save')),
    ],
  );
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
