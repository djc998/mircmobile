# Bouncer trial: staying online on DALnet and EFnet

The trial run of M6 in the [Always-On spec](features/IRCage%20Always-On%20Service%20Spec.md):
a few testers stay online on outside networks through a soju bouncer on
IRCage's server, so we can learn whether DALnet and EFnet accept it, how
much memory it takes, and how reliably connections stay up. That decides
whether this becomes IRCage Plus's main feature.

```
app ──TLS 6698──▶ soju (bouncer.ircage.com) ──each user from their own IPv6──▶ DALnet, EFnet
                    │ login check
                    ▼
                  push relay, 127.0.0.1:8090 ──SASL──▶ Ergo (is the IRCage password right?)
```

## What's on the server

`server/irc/install.sh` sets it all up (section "Bouncer trial"):

- **soju 0.11.1**, built from source with a pinned Go (checksum checked) and
  soju's tag checked against its commit. It runs as the service `soju`,
  listening on port **6698** with TLS as **bouncer.ircage.com** (same
  server, its own name and Let's Encrypt certificate: the app keys networks
  by name and treats irc.ircage.com as IRCage's own server). Data is in
  `/var/lib/soju/main.db`, backed up nightly with the rest.
- **Logins are IRCage accounts.** soju asks the push relay (`auth http`),
  on the loopback address only, and the relay checks the name and password
  with Ergo over SASL (`server/push-relay/src/bouncer.js`). Testers get in,
  and as many others as there are places ([below](#places)). After five wrong passwords a
  name is refused for ten minutes. soju creates the user on its first
  login.
- **Each user gets their own IPv6 address** (soju's `upstream-user-ip`)
  from the VM's /96 range, so a network's per-host connection limit
  applies to each user, not to the whole server. `ircage-ipv6-range`
  tells the kernel the whole range is local and lets soju send from any
  address in it (`net.ipv6.ip_nonlocal_bind`).
- **1 network per person, 3 for testers**; everyone but testers only on
  encrypted networks with IPv6 (45 in the list). Messages kept 90 days, users unused for
  30 days switched off (and back on at their next login).
- **soju can't connect just anywhere.** Its users type addresses, so
  `ircage-soju-firewall` (run before soju starts) refuses new connections
  from soju to this machine (except the login checks), private and
  Google Cloud addresses, and ports below 1024.
- Alerts email when soju stops.

- **The networks it offers** are in `server/soju/networks.json`: about 80,
  the app's whole list to add from (docs/features/networks.md), including
  DALnet, EFnet with its pinned certificate, and Undernet marked not
  encrypted. The
  push relay serves them at `https://push.ircage.com/v1/bouncer/networks`
  for the app. Every morning (06:20) `ircage-alerts bouncer-networks`
  connects to each and emails if one stops answering or a pinned
  certificate changes.

Settings: `server/soju/config.in` (written to `/etc/soju/config`),
`server/soju/soju.service`, `server/soju/ircage-ipv6-range.service`.

## Setting it up (once)

1. **IPv6 for the VM.** In Google Cloud's **Cloud Shell** (the `>_` button
   at the top of the console; the VM's own SSH window isn't allowed to
   change the network). IRCage's VM is in zone `us-east1-c`
   (`gcloud compute instances list` shows it):

   ```sh
   gcloud compute networks update default --switch-to-custom-subnet-mode
   gcloud compute networks subnets update default --region=us-east1 \
     --stack-type=IPV4_IPV6 --ipv6-access-type=EXTERNAL
   gcloud compute instances network-interfaces update ircage-irc \
     --zone=us-east1-c --stack-type=IPV4_IPV6
   gcloud compute firewall-rules update ircage-irc \
     --allow=tcp:80,tcp:443,tcp:6697,tcp:6698
   gcloud compute firewall-rules create ircage-irc-v6 --target-tags=irc \
     --source-ranges=::/0 --allow=tcp:80,tcp:443,tcp:6697,tcp:6698
   ```

   The first can't be undone, but changes nothing on the server. If the
   third says the VM must be stopped, stop it, run it again, and start it.
   Then, on the VM, `ip -6 addr show scope global` shows its address
   (IRCage's: `2600:1900:4020:d20::`, in the range
   `2600:1900:4020:d20::/96`).

2. **DNS:** in Cloudflare, an A record `bouncer` → `34.26.207.106`,
   **DNS only** (grey cloud), like `irc`.

3. **Install or update:** `cd ~/mircmobile && git pull && cd server/irc &&
   sudo ./install.sh`. The first time, building soju takes several
   minutes. The last line says `Bouncer trial: bouncer.ircage.com:6698
   (active), 2600:…/96`. If it says irc.ircage.com, the DNS record
   wasn't there yet: add it and run it again.

4. **Check the extra addresses work.** Take an address from the range
   other than the VM's own (for IRCage's range, `2600:1900:4020:d20::42`):

   ```sh
   curl -6 -s --max-time 10 --interface 2600:1900:4020:d20::42 https://icanhazip.com
   ```

   It should print that address back. If it times out, Google Cloud isn't
   delivering the range to the VM and every user would share one address;
   stop there and tell the developer.

5. **Add testers:** one IRCage name per line, in lowercase:

   ```sh
   sudo nano /etc/ircage-push/bouncer-testers
   ```

   Changes count at the next login; nothing needs restarting.

## Places

Since Dec 2026 any confirmed IRCage account can use Always on, up to a cap
(25 at first). A place is taken at the first login and kept. On the VM,
nothing needs restarting:

```sh
sudo ircage-bouncer-networks members                          # who, and how many are left
echo 50 | sudo tee /etc/ircage-push/bouncer-cap               # more places
echo 0 | sudo tee /etc/ircage-push/bouncer-cap                # nobody new; those in stay
echo "name" | sudo tee -a /etc/ircage-push/bouncer-blocked    # not this account
sudo sojuctl user update name -enabled false                  # and off their networks now
```

A place is freed by taking the name out of
`/var/lib/ircage-push/bouncer-members.json`. `ircage-bouncer-networks limits`
(cron, every 5 minutes) gives testers their three networks and switches off
others' networks that aren't allowed, so IRC apps other than IRCage are held
to it too. A network switched back on by hand is off again within 5 minutes.

The app asks `POST /v1/bouncer/access` before offering Always on, and says
when it's full.

## Using it (testers)

In the app, on the welcome screen:

1. **Advanced options → Username:** your IRCage name, in lowercase (and at
   most 10 characters: the app cuts usernames there). Left empty, the app
   logs in as `mobile` and soju says the login is wrong.
2. **Add your own network:** `bouncer.ircage.com`, port **6698**, TLS on,
   **Server password:** your IRCage password. Connect.
3. The bouncer opens as **bouncer.ircage.com (bouncer)**. In its server
   messages type `/query BouncerServ`, then in that chat (no `/msg`
   needed; at most 3 networks):

   ```
   network create -addr ircs://ipv6.dal.net:6697 -name DALnet -nick YOURNICK -username mobile -realname IRCageUser
   ```

   **Nickname, username and real name must differ:** soju uses your
   IRCage name for all three otherwise, and DALnet bans that as a "drone"
   ("compromised host"). One word for the real name: the iPhone keyboard
   turns quotes into curly ones, which BouncerServ doesn't read (or turn
   off Settings → General → Keyboard → Smart Punctuation).

   EFnet needs more (see Results): on the VM, as soju's admin,

   ```sh
   FP=$(timeout 10 openssl s_client -connect '[2001:700:3100:1::babe]:9999' </dev/null 2>/dev/null | openssl x509 -fingerprint -sha512 -noout | cut -d= -f2)
   sudo sojuctl user run NAME network create -addr ircs://irc.underworld.no:9999 -name EFnet -nick YOURNICK -username mobile -realname IRCageUser -certfp "$FP"
   ```

   Each network opens as its own entry. Join rooms as usual; soju keeps
   them joined while the app is closed, and what was said comes back
   through history when it reopens.
4. On DALnet, identify to NickServ once; soju remembers it and uses SASL
   from then on.

Not in the trial: push notifications for outside networks (soju has its
own push key, which the relay doesn't accept yet: M6), and adding networks
without typing commands (planned below).

## Results (Nov 29, 2026)

- **IPv6 per user works.** Google Cloud delivers the whole /96; with
  `net.ipv6.ip_nonlocal_bind` soju sends from each user's own address
  (the first tester got `2600:1900:4020:d20::2`).
- **DALnet: connected**, once nickname, username and real name differed.
  With all three the same it closed the link with an autokill
  ("compromised host", [DALnet KB #71](https://www.dal.net/kb/view.php?kb=71)).
  Not yet asked: whether DALnet minds a cloud range with one address per
  user.
- **EFnet: connected, but not by its pool name.** `irc.ipv6.efnet.org`
  doesn't answer on 6697; EFnet's TLS port is **9999**. Its servers' TLS
  certificates don't pass a normal check (Nov 29, from the VM):

  | Server | IPv6 | TLS on 9999 |
  | --- | --- | --- |
  | irc.mzima.net (in the pool) | yes | name only in CN, which Go rejects |
  | irc.underworld.no | yes | self-signed: **used, pinned** |
  | irc.swepipe.se, irc.choopa.net | yes | self-signed |
  | efnet.deic.eu | yes | expired |
  | irc.efnet.nl | yes | unreachable |
  | efnet.port80.se | no | |

  soju's `-certfp` pins one server's certificate (SHA-512), which is as
  safe as a normal check for that server; when the server changes its
  certificate the connection stops until it's pinned again.
- **Undernet: connected, not encrypted.** No Undernet server takes TLS
  (Nov 29: every server behind irc.undernet.org, eu. and us. refuses or
  doesn't answer 6697 and speaks plain text on 7000), and none has IPv6.
  It works as `irc+insecure://irc.undernet.org:6667`, over the VM's one
  IPv4 address, shared by every user. The app's connection to the bouncer
  stays encrypted; between the VM and Undernet, messages and a NickServ
  password can be read. **Decision:** offered, but marked as not encrypted.
- **Logins:** the bouncer's own name had to be `bouncer.ircage.com`, not
  irc.ircage.com: the app keys networks by host and treats irc.ircage.com
  as IRCage itself.
- Still to measure over a few days: memory, and how often connections
  drop (below).

## Making it one tap (plan for M6)

Testers typed commands and fingerprints; Plus users shouldn't. What each
problem above becomes:

1. **Signing in to the bouncer happens by itself** (done:
   [stay-online.md](features/stay-online.md)). The IRCage sign-in
   already has the name and password: the app opens `bouncer.ircage.com`
   with them (SASL), with no Advanced options and no server password to
   type. The bouncer stays out of the network list; its networks show
   under their own names.
2. **A list of networks we've checked, kept on the server** (done:
   `server/soju/networks.json`, `/v1/bouncer/networks`).
   `server/soju/networks.json`, one entry per network: name, server, port,
   TLS, pinned SHA-512 fingerprint when the certificate is self-signed,
   whether it has IPv6, and notes. A network without TLS (Undernet) is
   listed with `"tls": false`, and the app marks it **Not encrypted
   beyond IRCage**, both in the list and on the network itself, so nobody
   adds it thinking it's private. The relay serves it (`GET push.ircage.com/v1/bouncer/networks`),
   so a server or fingerprint can change without an app release.
3. **"Stay online on…" in the app** (done) lists them. Tapping one sends the
   BouncerServ `network create` itself, with the right server, port and
   `-certfp`, and a nickname, username and real name that never all match
   (the same rule the app already follows when it connects directly). No
   typing, so no keyboard quotes or dashes.
4. **Fingerprints are watched** (done: `ircage-bouncer-networks`). A daily job on the VM
   (`ircage-bouncer-check`, with the other alerts) connects to each listed
   server and compares its certificate with the pinned one. A change or an
   unreachable server emails an alert. Re-pinning is one script
   (`ircage-bouncer-repin NETWORK`): it checks the new certificate,
   updates the list, and updates every user's network with `sojuctl`.
5. **Problems in plain words** (done, for the errors seen so far). soju's network errors (autokill,
   certificate, timeout) show in the app as a short reason with what to do,
   not the raw server line.
6. **Who may use it:** the testers file becomes the Plus check (the relay
   already decides who may log in to soju).

Before more testers, and before this is built: a few days of the
measurements below, and the staff questions under "Before more testers".

## When a pinned certificate changes

The alert says which network and gives the command. After making sure the
change was expected (the server renewed its certificate; ask in the
network's help room if unsure), on the VM:

```sh
sudo ircage-bouncer-networks repin efnet
```

It shows the old and new fingerprints and asks before pinning. Then it
saves the new one in `/etc/ircage-push/bouncer-pins.json` (kept across
installs; the app gets it within 10 minutes) and updates every user's
EFnet in soju. Also put the new fingerprint in `server/soju/networks.json`
so the repository matches. `ircage-bouncer-networks list` and `check` show
the list and test it by hand.

## What to measure

- **Memory:** `systemctl status soju` (the Memory line). On a Mac, soju used
  17 MB with three networks connected; the e2-micro has 1 GB for
  everything.
- **Connections staying up:** `sudo sojuctl user status` lists users and
  their networks; `journalctl -u soju --since today | grep -i disconnect`
  shows drops.
- **What the networks say:** a kill or ban message in a network's server
  messages, or in `journalctl -u soju`.

## Before more testers

- Ask DALnet staff about a session-limit exception (or confirm that one
  connection per IPv6 address is fine), and check which EFnet servers
  accept bouncer connections.
- Libera.Chat and OFTC come with M6 in full, after asking their staff.

## Tested

- `server/push-relay/test/bouncer.test.js`: testers, places and the cap,
  blocked names, limits, lowercase names, wrong passwords, the lockout, the server down, the testers file.
- By hand on a Mac against Ergo 2.19.1 and soju 0.11.1 built from the same
  commit: a tester's IRCage password logs in to soju, a wrong one and a
  non-tester don't; three networks connect and a fourth is refused.
- By hand on a Mac against Ergo and soju (Nov 30, 2026): a tester's third
  network and the limit, a place taken, full, more places, closed, blocked,
  and a network that isn't allowed switched off, twice.
- `tool/soju_firewall_test.sh` (CI): what soju can and can't reach.
- On the VM (Nov 29, 2026): the build, and sending from another address in
  the /96 (`curl --interface 2600:1900:4020:d20::42` printed it back).
- DALnet and EFnet themselves: see Results.
