# Push notifications (IRCage network)

How a private message or a mention reaches a phone whose app is closed.
Milestone M3 of the [Always-On Service spec](features/IRCage%20Always-On%20Service%20Spec.md).

```
someone writes ──▶ Ergo (irc.ircage.com) ──Web Push──▶ relay (push.ircage.com) ──▶ Firebase ──▶ Apple / Android ──▶ phone
                   you're away (always-on)   encrypted, VAPID-signed   decrypts, builds the notification
```

1. The app gets a Firebase token and registers it with the relay
   (`POST https://push.ircage.com/v1/register`). The relay answers with an
   endpoint and keys made for that device.
2. On every connect the app sends `WEBPUSH REGISTER <endpoint> <keys>` to
   Ergo (renewing it before Ergo's 14-day expiry).
3. When a private message or a mention arrives and none of the person's
   devices is connected, Ergo encrypts the IRC line for that device (RFC
   8291) and POSTs it to the endpoint, signed with its VAPID key (RFC 8292).
4. The relay checks the signature (only Ergo's key is accepted), decrypts
   the line, and sends Firebase a notification: "sam: hey, around?", or
   "ann in #ircage: djc998: you there?" for a mention. mIRC colours are
   removed, `/me` reads "* ann waves", long messages are cut at 240
   characters, and notifications from one chat are grouped. The data part
   names the network and chat, so a tap can open it.
5. If Firebase says the app is gone (uninstalled, or a new token), the relay
   forgets the device and tells Ergo (404), which drops the subscription.

## The relay

`server/push-relay/`: Node (20 or newer), no packages, installed by
`server/irc/install.sh` as the service `ircage-push` on port 443 of the same
server, with its own Let's Encrypt certificate for push.ircage.com.

| File | What it does |
|---|---|
| `src/webpush.js` | Subscription keys, RFC 8291 decryption, VAPID check |
| `src/notification.js` | IRC line → title, body, grouping, tap data |
| `src/fcm.js` | Firebase Cloud Messaging (HTTP v1), signing in with the service account |
| `src/relay.js` | `POST /v1/register`, `POST /v1/unregister` (sign out), `POST /v1/push/<id>` |
| `src/account.js`, `src/nickserv.js` | Password reset and the name check for the app, through NickServ ([ircage-account.md](features/ircage-account.md)) |
| `src/store.js` | Subscriptions in `/var/lib/ircage-push/subscriptions.json` |
| `server.js` | HTTPS; settings from `/etc/ircage/push.env` |

What it keeps per device: the Firebase token, the subscription's keys, the
platform, when it was created and last used, and the device's muted
IRCage chats and quiet hours. Devices unused for 60 days
are forgotten. Messages are never stored or logged. Registration is limited
to 30 an hour per address.

Tested (`npm test` in `server/push-relay`, and the `push-relay` CI job):
decryption against RFC 8291's own example, round trips, VAPID (wrong key,
wrong audience, expired, forged), notifications (private message, mention,
`/me`, colours, CTCP, long text), the routes, and the Firebase sign-in and
message format. It was also checked against pushes made by Ergo's own Web
Push library (`ergochat/webpush-go/v2` v2.0.0, the version Ergo 2.19.1
uses), with the same options Ergo sends.

### Privacy

The notification text passes through the relay (which decrypts it to build
the notification), Google's Firebase and Apple's push service, like any
chat app's notifications. The privacy policy must say so before the app
ships push (with the app change).

## Setting it up (once)

### 1. Firebase project

1. https://console.firebase.google.com → **Create a project** → name it
   `IRCage`. When it offers **Google Analytics**, turn it **off** (the app
   promises no analytics for now; it can be added later).
2. **Add app → Android**: package name `com.ircage.app`. Download
   `google-services.json` (the app change needs it; keep it for now).
3. **Add app → iOS**: bundle ID `com.djc998.ircClient`. Download
   `GoogleService-Info.plist` (same).

### 2. Apple push key (APNs)

1. https://developer.apple.com/account → **Certificates, IDs & Profiles →
   Keys → +**. Name it `IRCage push`, tick **Apple Push Notifications
   service (APNs)**, continue, register, and **download the .p8 file**
   (it can only be downloaded once; keep it in your password manager).
   Note the **Key ID**. The Team ID is W4QQ2637KN.
2. In Firebase: **Project settings → Cloud Messaging → Apple app
   configuration → APNs Authentication Key → Upload**: the .p8 file, the Key
   ID and the Team ID.

### 3. Install or update the relay

`push.ircage.com` must point at the server (Cloudflare, **DNS only**,
grey cloud). Then on the server:

```sh
cd ~/mircmobile && git pull && cd server/irc && sudo ./install.sh
```

It creates the `ircage-push` user and `/etc/ircage-push`, gets the
certificate, reads Ergo's VAPID key, and starts `ircage-push` (it runs
without the Firebase key, but sends nothing until step 4). `https://push.ircage.com/` answers "Push relay is running."

Check that the server can reach its own push address (Ergo sends from the
same machine): `curl -s https://push.ircage.com/` on the server should
answer the same.

### 4. Firebase key for the relay

After step 3, which creates the folder and group used here.

1. Firebase: **Project settings → Service accounts → Generate new private
   key**. It downloads a JSON file. It is a secret: it can send
   notifications to every IRCage user.
2. Copy it to the server: in the VM's SSH window, **⚙ → Upload file**, then

   ```sh
   sudo mv ~/*firebase-adminsdk* /etc/ircage-push/firebase-service-account.json
   sudo chown root:ircage-push /etc/ircage-push/firebase-service-account.json
   sudo chmod 640 /etc/ircage-push/firebase-service-account.json
   sudo systemctl restart ircage-push
   ```

   (the uploaded file may have no `.json` at the end; `ls ~` shows its
   name). Check: `systemctl is-active ircage-push` says `active`. Then
   delete the downloaded copy from your computer (keep one in your
   password manager if you like).

### 5. Firebase settings for the app

The two files from step 1 go in `android/app/google-services.json` and
`ios/Runner/GoogleService-Info.plist`. Then, in the repository's top
folder:

```sh
python3 tool/firebase_config.py
```

It writes `assets/firebase/firebase.json`, which the app reads at start.
None of the three files is committed (this repository is public); keep
them on the computer you build releases on. Without `firebase.json` the
app builds and works, just without push notifications.

## The app

`lib/features/notifications/data/push_service.dart`:

- **Start:** `FirebasePushService.create()` (in `main`) starts Firebase
  with `firebase.json`, on iPhone, iPad and Android. Notifications aren't
  shown while the app is in front: it's connected then (or about to be)
  and shows the message itself.
- **Register:** when IRCage connects and offers `draft/webpush` (or
  `soju.im/webpush`), the app gets the device's Firebase token, registers
  it with the relay (`PushRegistrar`, once per token) and sends
  `WEBPUSH REGISTER <endpoint> <keys>` on every connect. Ergo sends a test
  push (`PING webpush`) to the relay before it accepts. With Settings →
  Notifications → Messages off it sends `WEBPUSH UNREGISTER` instead, at
  once and on every connect. A new token registers again.
- **Muted chats and quiet hours:** both are kept in the app, and the IRC
  server knows nothing of them, so the app sends them to the relay
  (`POST /v1/preferences`: the muted IRCage rooms and private chats, and
  quiet hours as minutes after local midnight with the device's UTC
  offset) on every connect and whenever they change. The relay accepts
  those pushes from Ergo (201) and shows nothing (`src/preferences.js`).
  The offset is sent again on every connect, so a daylight-saving change
  counts from the next time the app connects. While the app is open in
  the background its own notifications follow the same settings.
- **Highlight words:** not possible through push: Ergo pushes only
  private messages and mentions of the nickname.
- **Only IRCage:** the relay accepts pushes signed by IRCage's server key
  alone, so other networks and soju bouncers aren't registered (later:
  the relay could accept a bouncer's key too).
- **Permission:** the same prompt as the app's own notifications, after
  the first login (iOS needs it before it gives a token).
- **Tap:** opens the chat (`network/conversation` from the notification's
  data). If the app was closed, IRCage is connected with the saved
  account and the chat opens once it's there: a private chat at once, a
  room once it's joined (within a minute).
- **Android:** the system shows the notification in the "Messages"
  channel with the app's notification icon (`AndroidManifest.xml`); the
  channel is made at start. Notifications from one chat replace each
  other (the relay's `tag`).
- **iOS:** `Runner.entitlements` turns on push (`aps-environment`);
  notifications from one chat are grouped (`thread-id`).
- **macOS:** not yet (it needs its own app in Firebase and its own push
  setup); the Mac app keeps the connection open anyway.

Tested: `test/features/notifications/push_test.dart` (registration with
the relay, `WEBPUSH REGISTER` only on IRCage, `UNREGISTER` when turned
off, opening the tapped chat), and `test/integration/` against a real
Ergo (it takes the keys and sends its test push). Not tested
automatically: a real notification on a phone. To check by hand: sign in
to IRCage on the phone, close the app (swipe it away), and send the
account a private message from another device or a desktop IRC client.
