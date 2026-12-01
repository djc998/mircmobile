# The bouncer's own server

Always on moves from the Google server to a server of its own (the
[plan](features/ircage_dual_stack_bouncer_specification.md)). **Not in use
yet**: `bouncer.ircage.com` still points to Google
([bouncer-trial.md](bouncer-trial.md)).

```
app ──6698──▶ soju ──each person's own IPv6 address, uid<number>──▶ IRC networks
               │  ▲ port 113: "who is this?" "uid42"
               │  └────────────────────────────────── IRC networks
               │ login check (127.0.0.1:8090)
               ▼
        ircage-bouncer-login ──HTTPS + secret──▶ push relay on Google ──▶ Ergo
```

## What's on it

`server/bouncer/install.sh`, on Ubuntu 24.04 (ARM or x86):

- **soju 0.11.1 with four patches** (`server/soju/patches`), built from
  source like the trial. soju is under the AGPL; the patches here are its
  source offer. No SQLite: PostgreSQL only.
  1. Ident tells people apart by their address. Without it, two people with
     the same local port to the same server got one answer.
  2. Ident and username are `uid<number>`.
  3. `upstream-connect-delay`: 2 seconds between connections to the same
     network, so a restart doesn't look like an attack.
  4. Ident waits half a second for a connection it doesn't know yet.
- **PostgreSQL**, a quarter of the memory as cache. `synchronous_commit` is
  off: if the machine itself crashes, the last moment of history can be lost.
- **`ircage-bouncer-login`** asks the push relay whether a login is right
  (`server/push-relay/src/servers.js`). soju may not open web connections
  (its firewall), so this separate user does.
- **Firewall** without `ufw`, which Oracle warns about: rules in front of
  Oracle's own for 80, 113 and 6698, and `ircage-soju-firewall` for what
  soju may connect to. Oracle's security list has to allow them too.
- Nightly database backup, and alerts by email: something stopped, disk 70%,
  memory, lost history, and **networks refusing someone**.

soju uses IPv6 whenever a network has it and doesn't fall back to IPv4, so a
ban on one person's address doesn't reach the shared one.

## Install

1. **Google server first** (makes the secret):
   `cd ~/mircmobile && git pull && cd server/irc && sudo ./install.sh`
2. **DNS** in Cloudflare: A record `p1` → the Oracle server, **DNS only**
   (grey cloud). Leave `bouncer` alone.
3. **Oracle server:**
   ```sh
   git clone https://github.com/djc998/mircmobile.git ~/mircmobile
   cd ~/mircmobile/server/bouncer && sudo ./install.sh
   ```
   It asks for the public IPv4, the users' range, email settings, and the
   secret, which `sudo cat /etc/ircage-push/bouncer-secret` shows on Google.
   Paste it into the prompt only.
4. The last lines should include `Login check: the relay answers.`

Update: `cd ~/mircmobile && git pull && cd server/bouncer && sudo ./install.sh`.
It restarts soju: everyone reconnects, 2 seconds apart per network.

**Changing the secret:** delete `/etc/ircage-push/bouncer-secret` on Google
and `/etc/ircage-bouncer/secret` here, then run both install scripts.

## Looking after people

```sh
sudo ircage-bouncer who uid42               # also nick!uid42@host, an address, a name
sudo ircage-bouncer off uid42               # off every network now, can't log in
sudo ircage-bouncer on uid42
sudo ircage-bouncer count
```

A name network staff see could be anyone's if it isn't from our addresses:
check the host is ours before acting. **`off` doesn't yet tell the app**:
also add the name to `/etc/ircage-push/bouncer-blocked` on Google, or the
app keeps offering Always on.

## Backups

`/var/backups/ircage-bouncer`, 7 days, root only: it holds people's saved
network logins. **There is no copy elsewhere yet.** Until there is, use
Oracle's boot volume backups (up to 5 are free). To restore:

```sh
sudo systemctl stop soju
sudo runuser -u soju -- pg_restore --clean --if-exists -d soju < soju-DATE.dump
sudo systemctl start soju
```

## Tests

- `tool/bouncer_install_test.sh` (CI): installs on a fresh Ubuntu with a
  stand-in relay; logins, ident, `who`, `off`, limits, backup, installing
  again; then 300 people with an IPv6 address each.
- `tool/bouncer_load/run.py`: people on two networks of three rooms with 150
  members; bursts of chat; a restart. Fails on lost history, a wrong ident,
  or a restart that isn't paced.

On a Mac with PostgreSQL 14, Dec 1, 2026 (1,000 people, 2,000 connections):

| | |
|---|---|
| History lost | 0 of 200,000 messages |
| Ident | 2,000 of 2,000 right, also after the restart |
| Memory, soju | 340 MB idle, 515 MB after the chat |
| Stored | about 440 bytes a message |

In CI (Ubuntu 24.04 on x86, 300 people with an IPv6 address each): every
ident right while over 400 connections shared a port number with someone
else's, 0 of 60,000 messages lost, 168 MB.

Not yet run on ARM or the Oracle server, with people's apps connected, or over days.

## Not there yet

- Moving the 25 places' networks, logins and history from Google (step 5).
- Limits per network, plans, history by plan.
- The app asking which bouncer to use.
- Off-site backup.
