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
  with Ergo over SASL (`server/push-relay/src/bouncer.js`). Only names in
  `/etc/ircage-push/bouncer-testers` get in. After five wrong passwords a
  name is refused for ten minutes. soju creates the user on its first
  login.
- **Each user gets their own IPv6 address** (soju's `upstream-user-ip`)
  from the VM's /96 range, so a network's per-host connection limit
  applies to each user, not to the whole server. `ircage-ipv6-range`
  tells the kernel the whole range is local and lets soju send from any
  address in it (`net.ipv6.ip_nonlocal_bind`).
- **At most 3 networks per user**, messages kept 90 days, users unused for
  30 days switched off (and back on at their next login).
- Alerts email when soju stops.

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

## Using it (testers)

In the app, on the welcome screen:

1. **Advanced options → Username:** your IRCage name, in lowercase.
2. **Add your own network:** `bouncer.ircage.com`, port **6698**, TLS on,
   **Server password:** your IRCage password. Connect.
3. The bouncer opens as **bouncer.ircage.com (bouncer)**. In its server
   messages, add networks (at most 3):

   ```
   /msg BouncerServ network create -addr ircs://ipv6.dal.net:6697 -name DALnet
   /msg BouncerServ network create -addr ircs://irc.ipv6.efnet.org:6697 -name EFnet
   ```

   Each opens as its own entry. Join rooms as usual; soju keeps them
   joined while the app is closed, and what was said comes back through
   history when it reopens. The IPv6 names (`ipv6.dal.net`,
   `irc.ipv6.efnet.org`) make soju use the tester's own address. If EFnet
   doesn't connect, try another server from
   [EFnet's list](https://www.irchelp.org/networks/efnet/servers.html):
   each EFnet server decides whom it lets in.
4. On DALnet, identify to NickServ once; soju remembers it and uses SASL
   from then on.

Not in the trial: push notifications for outside networks (soju has its
own push key, which the relay doesn't accept yet: M6), and adding networks
from a menu instead of BouncerServ.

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

- `server/push-relay/test/bouncer.test.js`: testers only, lowercase
  names, wrong passwords, the lockout, the server down, the testers file.
- By hand on a Mac against Ergo 2.19.1 and soju 0.11.1 built from the same
  commit: a tester's IRCage password logs in to soju, a wrong one and a
  non-tester don't; three networks connect and a fourth is refused.
- On the VM (Nov 29, 2026): the build, and sending from another address in
  the /96 (`curl --interface 2600:1900:4020:d20::42` printed it back).
- Not yet: DALnet and EFnet themselves.
