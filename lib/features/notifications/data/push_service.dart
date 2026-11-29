/// Push notifications for IRCage (docs/push.md): the phone's Firebase
/// token, the push relay at push.ircage.com that turns the IRC server's
/// Web Push into a notification, and taps on those notifications.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

/// What the app needs from the phone's push service. Tests use a fake;
/// `main.dart` overrides [pushServiceProvider] with [FirebasePushService].
abstract class PushService {
  /// `ios` or `android`, as the relay wants it.
  String get platform;

  /// This device's Firebase token, or null when there isn't one (no
  /// permission yet, no network, or the system didn't give one).
  Future<String?> token();

  /// A new token, after Firebase replaced the old one.
  Stream<String> get tokenChanges;

  /// Called with the conversation's key (see `ChatState.bufferKey`) when
  /// a push notification is tapped, including the one that opened the app.
  void setOnTap(void Function(String key)? callback);
}

/// No push (tests, macOS, Windows, Linux, or a build without Firebase
/// settings).
class NoPushService implements PushService {
  @override
  String get platform => 'other';
  @override
  Future<String?> token() async => null;
  @override
  Stream<String> get tokenChanges => const Stream.empty();
  @override
  void setOnTap(void Function(String key)? callback) {}
}

final pushServiceProvider = Provider<PushService>((ref) => NoPushService());

/// The conversation key a push notification's data names: the relay sends
/// the network's host and the chat (a channel, or the sender of a private
/// message). Null when either is missing.
String? pushTapKey(Map<String, Object?> data) {
  final network = data['network'];
  final conversation = data['conversation'];
  if (network is! String || conversation is! String) return null;
  if (network.isEmpty || conversation.isEmpty) return null;
  return '${network.toLowerCase()}/${conversation.toLowerCase()}';
}

/// Push through Firebase Cloud Messaging on iOS and Android.
class FirebasePushService implements PushService {
  FirebasePushService._(this._messaging);

  /// Where the settings live (made by `tool/firebase_config.py`).
  static const settingsAsset = 'assets/firebase/firebase.json';

  /// Starts Firebase; returns [NoPushService] on other platforms, or when
  /// this build has no Firebase settings.
  static Future<PushService> create() async {
    if (kIsWeb || !(Platform.isIOS || Platform.isAndroid)) {
      return NoPushService();
    }
    try {
      final String raw;
      try {
        raw = await rootBundle.loadString(settingsAsset);
      } on Object {
        debugPrint('Push off: no $settingsAsset in this build');
        return NoPushService();
      }
      final all = jsonDecode(raw) as Map<String, Object?>;
      final mine = all[Platform.isIOS ? 'ios' : 'android'];
      if (mine is! Map<String, Object?>) return NoPushService();
      await Firebase.initializeApp(
        options: FirebaseOptions(
          apiKey: mine['apiKey']! as String,
          appId: mine['appId']! as String,
          messagingSenderId: mine['messagingSenderId']! as String,
          projectId: mine['projectId']! as String,
          iosBundleId: mine['iosBundleId'] as String?,
        ),
      );
      final messaging = FirebaseMessaging.instance;
      // Notifications are shown by the system while the app is in the
      // background. In front, the app is (or is about to be) connected
      // and shows the message itself, so none are shown then.
      await messaging.setForegroundNotificationPresentationOptions();
      final service = FirebasePushService._(messaging);
      FirebaseMessaging.onMessageOpenedApp.listen(service._tapped);
      final initial = await messaging.getInitialMessage();
      if (initial != null) service._tapped(initial);
      return service;
    } on Object catch (e) {
      debugPrint('Push unavailable: $e');
      return NoPushService();
    }
  }

  final FirebaseMessaging _messaging;
  void Function(String key)? _onTap;
  String? _pending;

  void _tapped(RemoteMessage message) {
    final key = pushTapKey(message.data);
    if (key == null) return;
    final callback = _onTap;
    if (callback == null) {
      _pending = key;
    } else {
      callback(key);
    }
  }

  @override
  String get platform => Platform.isIOS ? 'ios' : 'android';

  @override
  Future<String?> token() async {
    try {
      if (Platform.isIOS) {
        // Firebase's token needs Apple's first, which can take a moment
        // after permission is given.
        for (var i = 0; i < 10; i++) {
          if (await _messaging.getAPNSToken() != null) break;
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
      // The relay sends to registration tokens (FCM HTTP v1 `token`), which
      // getToken gives. Its replacement, register(), gives an installation
      // id for a newer way of sending that the relay doesn't use.
      // ignore: deprecated_member_use
      return await _messaging.getToken();
    } on Object catch (e) {
      debugPrint('No push token: $e');
      return null;
    }
  }

  @override
  // New registration tokens; see token() for why not onRegistered.
  // ignore: deprecated_member_use
  Stream<String> get tokenChanges => _messaging.onTokenRefresh;

  @override
  void setOnTap(void Function(String key)? callback) {
    _onTap = callback;
    final pending = _pending;
    if (callback != null && pending != null) {
      _pending = null;
      callback(pending);
    }
  }
}

/// What the IRC server needs to push to this device:
/// `WEBPUSH REGISTER endpoint keys`.
@immutable
class WebPushSubscription {
  const WebPushSubscription({required this.endpoint, required this.keys});

  final String endpoint;

  /// `p256dh=…;auth=…`
  final String keys;
}

/// Gets this device's subscription from the push relay, once per token
/// (the relay gives the same one for the same token, and remembers it is
/// still in use).
class PushRegistrar {
  PushRegistrar({required this._push, http.Client? client, Uri? relay})
    : _client = client ?? http.Client(),
      relay = relay ?? defaultRelay {
    _tokenChanges = _push.tokenChanges.listen((_) {
      _subscription = null;
      _sentPreferences = null;
      _changes.add(null);
    });
  }

  static final Uri defaultRelay = Uri.parse('https://push.ircage.com');

  final Uri relay;
  final PushService _push;
  final http.Client _client;
  late final StreamSubscription<String> _tokenChanges;
  final _changes = StreamController<void>.broadcast();
  Future<WebPushSubscription?>? _subscription;

  /// Fires when the token changed, so open connections register again.
  Stream<void> get changes => _changes.stream;

  /// This device's subscription, or null when push isn't available (no
  /// token, or the relay can't be reached; tried again next time).
  Future<WebPushSubscription?> subscription() {
    final pending = _subscription ??= _fetch();
    unawaited(
      pending.then((s) {
        if (s == null && identical(_subscription, pending)) {
          _subscription = null;
        }
      }),
    );
    return pending;
  }

  Future<WebPushSubscription?> _fetch() async {
    final token = await _push.token();
    if (token == null || token.isEmpty) return null;
    try {
      final response = await _client
          .post(
            relay.resolve('/v1/register'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({'token': token, 'platform': _push.platform}),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        debugPrint('Push relay said ${response.statusCode}');
        return null;
      }
      final body = jsonDecode(response.body) as Map<String, Object?>;
      final endpoint = body['endpoint'];
      final keys = body['keys'];
      if (endpoint is! String || keys is! String) return null;
      if (!endpoint.startsWith('https://') || keys.contains(' ')) return null;
      return WebPushSubscription(endpoint: endpoint, keys: keys);
    } on Object catch (e) {
      debugPrint('Push relay unreachable: $e');
      return null;
    }
  }

  String? _sentPreferences;

  /// Tells the relay what not to push to this device: [muted] rooms and
  /// private chats, and quiet hours ([quiet], minutes after local
  /// midnight) with this device's current offset from UTC. Sent only when
  /// something changed (the offset too, after a daylight-saving change).
  Future<void> setPreferences({
    required List<String> muted,
    ({int start, int end})? quiet,
    Duration? utcOffset,
  }) async {
    final sub = await subscription();
    if (sub == null) return;
    final token = await _push.token();
    if (token == null || token.isEmpty) return;
    final offset = (utcOffset ?? DateTime.now().timeZoneOffset).inMinutes;
    final body = jsonEncode({
      'token': token,
      'muted': [for (final m in muted) m.toLowerCase()]..sort(),
      'quiet': quiet == null
          ? null
          : {'start': quiet.start, 'end': quiet.end, 'utcOffset': offset},
    });
    if (body == _sentPreferences) return;
    _sentPreferences = body;
    try {
      final response = await _client
          .post(
            relay.resolve('/v1/preferences'),
            headers: {'content-type': 'application/json'},
            body: body,
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        debugPrint('Push relay said ${response.statusCode} to preferences');
        _sentPreferences = null;
      }
    } on Object catch (e) {
      debugPrint('Push relay unreachable: $e');
      _sentPreferences = null;
    }
  }

  /// Signing out: the relay forgets this device, so pushes for the
  /// account stop here (the IRC server's next one gets 404 and it drops
  /// the subscription). Signing in again registers a new one.
  Future<void> forget() async {
    _subscription = null;
    _sentPreferences = null;
    final token = await _push.token();
    if (token == null || token.isEmpty) return;
    try {
      await _client
          .post(
            relay.resolve('/v1/unregister'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({'token': token}),
          )
          .timeout(const Duration(seconds: 20));
    } on Object catch (e) {
      debugPrint('Push relay unreachable: $e');
    }
  }

  void dispose() {
    unawaited(_tokenChanges.cancel());
    unawaited(_changes.close());
    _client.close();
  }
}

final pushRegistrarProvider = Provider<PushRegistrar>((ref) {
  final registrar = PushRegistrar(push: ref.watch(pushServiceProvider));
  ref.onDispose(registrar.dispose);
  return registrar;
});
