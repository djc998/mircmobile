/// Tells the chat when the app goes to the background and comes back.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irc_client/app/app.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/ircage/data/ircage_account_service.dart';
import 'package:irc_client/features/notifications/application/keep_alive.dart';
import 'package:irc_client/features/notifications/data/message_notifier.dart';
import 'package:irc_client/features/notifications/data/push_service.dart';
import 'package:material_ui/material_ui.dart';

/// Watches the app's lifecycle for [ChatController]: when the app is hidden
/// it notes what was seen, and when it's shown again it checks every
/// connection (see [ChatController.appResumed]).
///
/// It also opens the chat a tapped notification is about, and keeps
/// Android's foreground service ([keepAliveProvider]) in step.
///
/// Only a real trip to the background counts: pulling down Control Center
/// or the notification shade makes the app inactive but not hidden, and
/// doesn't trigger a check.
class AppLifecycleWatcher extends ConsumerStatefulWidget {
  const AppLifecycleWatcher({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<AppLifecycleWatcher> createState() =>
      _AppLifecycleWatcherState();
}

class _AppLifecycleWatcherState extends ConsumerState<AppLifecycleWatcher> {
  late final AppLifecycleListener _listener;
  late final MessageNotifier _notifier;
  late final PushService _push;
  bool _wasHidden = false;

  /// A tapped notification's conversation, waiting for its network to
  /// connect (and, for a room, to be joined).
  ProviderSubscription<ChatState>? _waiting;
  Timer? _waitTimeout;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(
      onHide: () {
        if (_wasHidden) return;
        _wasHidden = true;
        ref.read(chatControllerProvider.notifier).appPaused();
      },
      onShow: () {
        if (!_wasHidden) return;
        _wasHidden = false;
        ref.read(chatControllerProvider.notifier).appResumed();
      },
    );
    _notifier = ref.read(messageNotifierProvider)
      ..setOnTap(_openFromNotification);
    _push = ref.read(pushServiceProvider)..setOnTap(_openFromNotification);
  }

  /// A notification was tapped: show its conversation. A push notification
  /// can arrive while the app is closed, so the network may not be open
  /// yet: IRCage is connected with the saved account, and the conversation
  /// opens once it's there (within a minute).
  void _openFromNotification(String key) {
    if (!mounted) return;
    _stopWaiting();
    final slash = key.lastIndexOf('/');
    if (slash <= 0) return;
    final networkId = key.substring(0, slash);
    final name = key.substring(slash + 1);
    final controller = ref.read(chatControllerProvider.notifier);
    if (controller.openConversation(networkId, name)) {
      ref.read(routerProvider).go('/chat');
      return;
    }
    final open = ref
        .read(chatControllerProvider)
        .networks
        .containsKey(networkId);
    if (!open && !isIrcage(networkId)) return;
    _waiting = ref.listenManual(chatControllerProvider, (_, _) {
      if (controller.openConversation(networkId, name)) {
        _stopWaiting();
        ref.read(routerProvider).go('/chat');
      }
    });
    _waitTimeout = Timer(const Duration(minutes: 1), _stopWaiting);
    if (!open) unawaited(_connectIrcage());
  }

  Future<void> _connectIrcage() async {
    final credentials = await ref.read(ircageAccountRepositoryProvider).load();
    if (!mounted || credentials == null) return _stopWaiting();
    await openIrcage(ProviderScope.containerOf(context), credentials);
    if (mounted) ref.read(routerProvider).go('/chat');
  }

  void _stopWaiting() {
    _waiting?.close();
    _waiting = null;
    _waitTimeout?.cancel();
    _waitTimeout = null;
  }

  @override
  void dispose() {
    _stopWaiting();
    _notifier.setOnTap(null);
    _push.setOnTap(null);
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(keepAliveProvider);
    return widget.child;
  }
}
