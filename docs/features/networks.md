# Networks: the list to add from

IRCage lists about 80 IRC networks to add, largest first, so people pick
one instead of typing a server. Any of them can be added **Always on** (the
IRCage bouncer keeps you on it while the app is closed) or **Direct** (the
app connects only while it's open). Typing a server in stays possible.

## Where the list lives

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
