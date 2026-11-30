import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irc_client/app/app.dart';
import 'package:irc_client/core/irc/irc_client.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/features/chat/data/chat_history_store.dart';
import 'package:irc_client/features/notifications/data/message_notifier.dart';
import 'package:irc_client/features/notifications/data/push_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  // App-private folder (not backed up to iCloud Documents, not user-visible).
  final support = await getApplicationSupportDirectory();
  final history = FileChatHistoryStore(Directory('${support.path}/history'));
  await _hideSavedSecrets(prefs, history);
  final notifier = await LocalMessageNotifier.create();
  final push = await FirebasePushService.create();
  final info = await PackageInfo.fromPlatform();
  IrcClient.clientVersion = '$appName ${info.version}';
  final versionLabel = info.buildNumber.isEmpty
      ? info.version
      : '${info.version} (${info.buildNumber})';
  runApp(
    ProviderScope(
      overrides: [
        keyValueStoreProvider.overrideWithValue(PrefsKeyValueStore(prefs)),
        secretStoreProvider.overrideWithValue(
          FallbackSecretStore(SecureSecretStore()),
        ),
        messageNotifierProvider.overrideWithValue(notifier),
        pushServiceProvider.overrideWithValue(push),
        appVersionLabelProvider.overrideWithValue(versionLabel),
        chatHistoryStoreProvider.overrideWithValue(history),
      ],
      child: const IrcApp(),
    ),
  );
}

/// Once per device: hides passwords that versions up to 1.1.0 saved in the
/// history of NickServ and other service chats. Before the app opens, so
/// none is shown again; tried again next launch if a file couldn't be
/// cleaned.
Future<void> _hideSavedSecrets(
  SharedPreferences prefs,
  FileChatHistoryStore history,
) async {
  const key = 'savedSecretsHidden';
  if (prefs.getBool(key) ?? false) return;
  try {
    if (await history.hideSavedSecrets()) await prefs.setBool(key, true);
  } on Object {
    // The app must still open.
  }
}
