# Networks

Available on iOS, Android and macOS (shared Flutter code).

One screen for every network: IRCage at the top, then **Your networks**,
then a list of about 80 networks to add, largest first, so people pick one
instead of typing a server. Any of them can be added **Always on** (the
IRCage bouncer keeps you on it while the app is closed) or **Direct** (the
app connects only while it's open). Typing a server in stays possible.

## What the user sees

The first screen (route `/`), and **Networks** from You or Settings →
IRCage account → Your networks:

- **Welcome to IRCage** on first launch, then the **IRCage** card: create
  an account, sign in, or continue as the saved account.
- **Continue on …** for returning users: reconnects what was open.
- **Your networks** (once there are any). Each row has a badge, **Always
  on** or **Direct**, how it's doing in plain words ("Connected. Stays
  online when the app is closed.", "While the app is open", "The network's
  certificate changed…"), and a menu:
  - Direct: **Edit** (the server form), **Stay online with IRCage** (moves
    it to the bouncer, when the network allows it), **Remove** (asks
    first, disconnects).
  - Always on: **Only while the app is open** (moves it off the bouncer
    and connects directly; asks first), **Remove** (asks first, tells the
    bouncer).
  - Tapping a row connects it, or opens its chat.
- **Add a network**: a search field ("Search 77 networks") and the list:
  name, people ("31k people"), what it's about, **Not encrypted** for
  networks without TLS, and **Add** (or **Added**). With **Hide adult
  rooms** on (Settings → Safety, on by default), networks with mostly adult
  rooms are left out, with a line saying how many are hidden.
- **Add by server address** opens the form for any other server or
  bouncer ([custom-networks.md](custom-networks.md)).
- **Settings** (the gear at top right, next to Appearance): who you are
  (Settings → You) and everything else.

**Add** opens a sheet (a dialog on a wide window): **Add EFnet**, its
people and whether it's encrypted, a **Nickname** (saved as yours, Settings
→ You), and two choices:

- **Stay online with IRCage**: picked when you're signed in to IRCage and
  the network allows it. Says "1 of 3 used"; without an account it says
  it needs one, and Add then opens sign-in. Not available for networks
  whose servers each have their own certificate, or once 3 are Always on.
- **Only while the app is open**: connects straight from the device.

With **Only while the app is open**, **I have a registered nickname**
opens **Account (optional)**, for when it differs from the nickname, and
**Password**. The login is kept for that network, its password in the
device keychain and nowhere else, and used each time it connects: over
SASL where the network has it, else by NickServ `IDENTIFY` once connected
(DALnet). It can be changed later in the network's **Edit** form. Logins
for Always on networks work too, as each network allows: a certificate
where it can (the password used once, not kept), else a password the
bouncer keeps; the sheet says which ([stay-online.md](stay-online.md)).

A network without encryption says so in the sheet before you add it.
Direct uses the app's own server for networks it already knew (Libera.Chat,
OFTC, EFnet, Undernet, DALnet, Rizon), so favorites and services keep
working; Always on uses the bouncer's.

**On a wide window** (900 points or more, the Mac and iPad) the screen has
two panes: IRCage and Your networks on the left, the list
on the right as a grid of cards.

When the list can't be fetched (offline), the six built-in networks show
instead, Direct only.

## Code

- `lib/features/connection/presentation/network_picker_screen.dart`:
  `NetworkPickerScreen` (route `/`; `/stay-online` redirects here),
  `_YourNetworkRow`, `_ListedNetworkRow`, `_IrcageCard`, `_advanced()`.
- `lib/features/connection/presentation/add_network_sheet.dart`:
  `showAddNetworkSheet`, `alwaysOnUnavailable`, `maxAlwaysOn`,
  `wideLayoutWidth`.
- `lib/features/ircage/data/outside_networks.dart`: `OutsideNetwork`
  (`alwaysOn`, `adult`, `users`, `direct`), `describeUsers`,
  `outsideNetworksProvider` (falls back to the built-in networks).
- `lib/features/ircage/application/ircage_bouncer.dart`: the bouncer side
  ([stay-online.md](stay-online.md)).
- Direct networks are saved as your own networks (`customNetworksProvider`);
  built-in networks that were open before this screen are kept there too.
- Logins: `SavedConnection.logins` (host → account; the one login of older
  saves becomes its network's), `setLogin`, `credentialsFor`; passwords
  under `sasl:<host>:<account>` in the `SecretStore`. The NickServ
  fallback is `_identifyWithoutSasl` in `chat_controller.dart`, with
  `NetworkServices.identifyAs`; a server that ignores CAP now reports SASL
  as unavailable (`cap_negotiator.dart`).

## Tests

- `test/features/connection/networks_screen_test.dart`: the list (counts,
  adult, always-on, the BouncerServ command), the screen end to end (signs
  in to the bouncer, hides adult networks, search, adds EFnet Always on
  with its pinned certificate, shows it in Your networks, warns before
  Undernet, GIMPnet is Direct only, removes), adding DALnet Direct with a
  login and no IRCage account (kept in the keychain, NickServ IDENTIFY
  after connecting), and the two panes.
- `test/features/connection/saved_connection_test.dart`: logins per
  network, carrying over older saves, Settings → You leaving logins alone.
- `test/support/networks_screen.dart`: `enterNick` and `addNetwork`, used by
  the tests that connect.

## Where the list lives (server)

- `server/soju/networks.json`, one entry per network: `id`, `name`,
  `description`, `host`, `port`, `tls`, `ipv6`, and optionally `certfp`,
  `alwaysOn`, `adult`, `users`.
- The push relay serves it at `GET push.ircage.com/v1/bouncer/networks`
  (`server/push-relay/src/networks.js`), largest first, cached 10 minutes.
  Changing a server or certificate needs no app update.

## How the list was made

Started from the networks netsplit.de ranks largest (Nov 30, 2026). We
don't copy netsplit's data (its terms allow private use only): every entry
was surveyed directly from the network itself.

- **Server and port:** the network's main host name. TLS on 6697 (or
  9999/7000) when it answers; plain 6667 only when the network has no TLS
  (Undernet, QuakeNet, 2600net, DesireNet, MagNET), marked not encrypted.
- **Self-signed certificates:** when every server of the network has the
  same certificate, it's pinned (`certfp`) and the bouncer can use it. When
  each server has its own, it can't be pinned, so `alwaysOn` is `false`:
  Direct only, where the app asks the person to trust it.
- **`adult`:** about a third or more of the network's people were in rooms
  whose name or topic is adult (the same words as Hide adult rooms). The
  app hides these networks while Hide adult rooms is on, and shows them
  when it's off. Nothing is left out of the list for being adult.
- **`login`:** how the bouncer can log in to a registered nickname:
  `certificate` where the network offers SASL EXTERNAL, `password` where
  it offers only SASL PLAIN, `nickserv` with no SASL but NickServ, and
  `none` for networks without services (EFnet, IRCnet, GameSurge) or
  without encryption. Surveyed with `CAP LS` on Nov 30, 2026.
- **`users`:** the network's own count when you sign in (the global users
  line). A snapshot in the file, refreshed weekly on the server.
- **Left out:** networks whose host name no longer exists, that refused or
  banned a plain visitor, or whose servers disagree (some with TLS and
  some without, or a certificate for another name).

## On the server

`ircage-bouncer-networks` (`server/push-relay/bouncer-networks.js`):

- `list`: every network, its server, and (direct only), (adult), users.
- `check`: connects to each. Run daily by `ircage-alerts bouncer-networks`;
  it emails only a problem seen on two checks in a row, so a network that
  blips once stays quiet. `check --now` reports everything at once.
- `count`: signs in to each as a visitor and saves its user count in
  `/etc/ircage-push/network-users.json` (Sundays, from cron).
- `repin ID`: a pinned network renewed its certificate (docs/bouncer-trial.md).

To add or fix a network: edit `server/soju/networks.json`, run
`node bouncer-networks.js check --now` with `BOUNCER_NETWORKS` pointing at
it, then `install.sh` on the VM.
