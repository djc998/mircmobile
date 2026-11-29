# IRCage's own network: the server

How irc.ircage.com is set up, run, backed up and moved. This is milestone
M1 of the [Always-On Service spec](features/IRCage%20Always-On%20Service%20Spec.md).

Everything is in `server/irc/`:

| File | What it is |
|---|---|
| `ircd.yaml` | Ergo's config: Ergo 2.19.1's `default.yaml` with IRCage's settings (each one marked `IRCage:`). `@...@` values are filled in by `install.sh`. |
| `ircd.motd` | The message of the day. |
| `install.sh` | Sets up a fresh Debian 12 server: Ergo, certificate, firewall, swap, backups, alerts. Safe to run again. |
| `ergo.service` | The systemd service. |
| `ircage-backup` | Nightly backup, 7 days kept. |
| `ircage-alerts` | Email alerts every 15 minutes: Ergo stopped, memory or disk over 80%, traffic past 800 MB this month. |
| `../push-relay/` | The push relay on push.ircage.com, installed by the same script ([push.md](push.md)). |

## The settings that matter

- **Accounts only.** `require-sasl` is on: every connection is logged in.
  New people sign up *before* connecting, with IRCv3
  `draft/account-registration` (`REGISTER * <email> <password>`), which
  the app will use. `NickServ REGISTER` can't be the fallback, because a
  connection without an account is refused. Local services on the server
  itself (127.0.0.1) are exempt.
- **Verified email.** Ergo emails a code through an outside sender over
  SMTP (Resend or Amazon SES); the account works after `VERIFY`. Password
  reset by email is on.
- **Always-on for everyone, to start with** (`always-on: opt-out`), with
  `auto-away`, and a 90-day backstop for accounts that never come back.
- **History for a year**, in SQLite (`/var/lib/ergo/history.db`). SQLite
  instead of MariaDB saves a few hundred MB on a 1 GB server.
  Channels (registered or not) and private messages are kept.
- **Push**: `webpush` is on (both `draft/webpush` and `soju.im/webpush`),
  for the relay in M3.
- **HTTP API** on 127.0.0.1:8089 only, for the tier-sync service (M5).
- Plaintext IRC only on 127.0.0.1:6667; everyone else uses TLS on 6697.
- Sign-ups: at most 100 per 10 minutes across the network (Ergo's default
  is 30, too low for a busy launch day).

## Turning always-on off for a free account (tier-sync)

Checked against Ergo 2.19.1 (`test/integration/ergo_server_test.dart`):

1. `NickServ SASET <account> always-on false` (or the HTTP API:
   `POST /v1/ns/saset {"accountName": "...", "alwaysOn": "off"}`). This
   only changes the setting: an away account **stays** in its rooms.
2. `NickServ CLIENTS LOGOUT <account> all`, as an operator. This takes the
   away account offline: it leaves its rooms and private messages to it
   fail (`401 No such nick`). The HTTP API has no equivalent, so the
   tier-sync service needs an operator IRC connection for this step.
3. When the person opens the app again, `NickServ SET always-on true` (by
   the app, or `SASET ... on` by the service) turns it back on.

Ergo doesn't report when an account was last connected, so the tier-sync
service records it itself: the app calls it each time it opens (as the spec
says).

## Setting up the server (once)

### 1. Google Cloud VM

In the Google Cloud console (or with `gcloud`):

- **Compute Engine → VM instances → Create**: name `ircage-irc`, region
  **us-east1** (or us-west1/us-central1, the free-tier regions; IRCage's
  VM is in zone us-east1-c and runs Debian 13, which works too), machine
  **e2-micro**, boot disk **Debian 12**, **30 GB standard persistent disk**.
- **VPC network → IP addresses**: reserve a static external IP and attach
  it to the VM.
- **VPC network → Firewall**: allow TCP **80, 443, 6697** (and **6698**
  for the bouncer trial, over IPv4 and IPv6: [bouncer-trial.md](bouncer-trial.md)) from anywhere
  (SSH 22 is allowed by default). The VM's own firewall (`ufw`) is set up
  by the script as well.
- **Snapshots → Create snapshot schedule**: daily, keep 7 days, attached
  to the VM's disk. This is the second backup.

```sh
gcloud compute instances create ircage-irc --zone=us-east1-b \
  --machine-type=e2-micro --image-family=debian-12 --image-project=debian-cloud \
  --boot-disk-size=30GB --boot-disk-type=pd-standard --tags=irc
gcloud compute firewall-rules create ircage-irc --target-tags=irc \
  --allow=tcp:80,tcp:443,tcp:6697
```

### 2. DNS (Cloudflare)

- `irc.ircage.com` → A record with the VM's IP, **DNS only (grey cloud)**.
  Cloudflare's proxy can't carry IRC.
- `push.ircage.com` → the same IP (for M3; can be proxied later).
- `bouncer.ircage.com` → the same IP, **DNS only** (the bouncer trial:
  [bouncer-trial.md](bouncer-trial.md)).

### 3. Email sender

Resend (resend.com, free for 3,000 emails a month, 100 a day) or Amazon SES:

1. Add the domain `ircage.com` and add the DNS records it shows (SPF,
   DKIM) in Cloudflare.
2. Create an API key (Resend) or SMTP credentials (SES).
3. For Resend the SMTP server is `smtp.resend.com`, user name `resend`,
   password the API key. Ergo sends from `noreply@ircage.com`.

### 4. Run the install script

```sh
# In the VM's SSH window (Compute Engine → VM instances → SSH):
sudo apt-get update && sudo apt-get install -y git
git clone --depth 1 https://github.com/djc998/mircmobile.git
cd mircmobile/server/irc && sudo ./install.sh
```

It asks for: an email for Let's Encrypt, the SMTP server, user name and
password, where alerts go, and an operator password (first time only).
Values can also be passed as environment variables (see the top of
`install.sh`). Secrets stay on the server: `/opt/ergo/ircd.yaml` (readable
by Ergo only), `/etc/ircage/` (root only).

### 5. Check it

From a desktop IRC client (TLS, port 6697): register an account, join a
room, disconnect, and from a second account see that you're still in the
room and that your messages wait in history. The integration tests do the
same against a local copy (below).

## Running it

| Task | How |
|---|---|
| Logs | `journalctl -u ergo -f` |
| Restart / reload config | `sudo systemctl restart ergo` / `sudo systemctl reload ergo` |
| Operator | `/OPER admin <password>` in any IRC client |
| Update Ergo or the config | on the server: `cd ~/mircmobile && git pull && cd server/irc && sudo ./install.sh` (it reuses your earlier answers) |
| Backups | `/var/backups/ergo/` (nightly, 7 days) and the disk snapshots |

### Restoring

1. `sudo systemctl stop ergo`
2. `gunzip` the wanted `ircd-<date>.db.gz` and `history-<date>.db.gz` from
   `/var/backups/ergo/` and copy them to `/var/lib/ergo/ircd.db` and
   `/var/lib/ergo/history.db` (owner `ergo`).
3. `sudo systemctl start ergo`

Or restore a whole disk snapshot to a new VM and move the static IP to it.

### Moving to a bigger server

When an alert says memory is over 80% for days, or reconnects get slow:
snapshot the disk, make a bigger VM (or a Hetzner server) from it, or run
`install.sh` there and restore the backups, then point `irc.ircage.com` at
the new IP. People's apps reconnect on their own.

## Local test server

`tool/ergo_test_server.sh` runs the same `ircd.yaml` on your computer (or in
CI) on 127.0.0.1:16667, without TLS or email, with data in a temporary
folder and the operator login `admin` / `testoper`. Ergo is downloaded once
(checksum checked).

```sh
tool/ergo_test_server.sh
IRCAGE_ERGO_PORT=16667 flutter test test/integration
```

The app can connect to it too (127.0.0.1, port 16667, TLS off); in the
Android emulator the address is 10.0.2.2.
