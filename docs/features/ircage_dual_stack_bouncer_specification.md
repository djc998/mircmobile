# IRCage bouncer: a scalable server for Always on

Version 2, Dec 1, 2026. **Decided.** The server software is built
([bouncer-server.md](../bouncer-server.md)), the server isn't there yet. Replaces the first draft.
Prove it on a free server, then put new users on a paid one once people
subscribe. Profit figures are kept outside this public repository.

## Decisions

| Question | Decision |
|---|---|
| Server to start | Oracle Cloud Always Free, $0 |
| Later | Paid VPS with our own IPv6 /48, for **new users** first, when subscriptions justify it ([below](#moving-to-a-paid-server)) |
| Bouncer software | soju (as now) with a few published patches; no new bouncer |
| Google server | **Stays**: IRCage chat, accounts, push relay, login check |
| Free | 2 networks; offline 2 hours after the last device leaves; always on for the first 7 days; 14 days of history; ads |
| Plus | $2.99/month, or $24.99/year (**$19.99/year for the first 250 subscribers**, kept while they renew) |
| Plus networks | Up to 10 by yourself, 25 on request. Sold as "unlimited, fair use" with those numbers in the terms and on the purchase screen |
| Plus history | 1 year |
| Identity | One permanent `uid<number>` per account, the same on Free and Plus |
| Other IRC apps | Plus only, after launch, with a separate password |
| Ads | Last. **Not AdMob** |

Free matches IRCCloud's free plan: 2 networks, 2 hours, 7 days
([comparison](../plans.md)). Unlimited networks *while the app is open*
(Direct) stay free for everyone.

## How it fits together

```
app ──▶ irc.ircage.com, push.ircage.com   Google: Ergo, accounts, push relay, plans
 │                    ▲
 │                    │ is this login right, and which plan? (HTTPS + secret)
 └──▶ bouncer.ircage.com:6698             Oracle: soju (pool 1), PostgreSQL, identd
                      │ each user from their own IPv6 address; shared IPv4 if a
                      ▼ network has no IPv6
             Libera.Chat, OFTC, DALnet, …
```

| Name | Points to | For |
|---|---|---|
| `bouncer.ircage.com` | Pool 1's public addresses | The app signing in |
| `p1.ircage.com` | Pool 1 | What IRC networks see |
| `b2.ircage.com`, `p2.ircage.com` | Pool 2, later | The same, for the paid server |

**A pool is one server. Each account is assigned a pool once and it's
stored.** Never computed from the user number: adding a server would then
move nearly everyone. The app asks the relay which host to use
(`/v1/bouncer/access`). Today `bouncer.ircage.com` is fixed in the app
(`ircage_bouncer.dart`), so **an app release that reads the host from the
relay must be out before pool 2 opens**.

## Addresses and identity

- **IPv6:** user number N gets an address of their own from the server's
  range (soju's `upstream-user-ip`).
- **Never fall back from IPv6 to IPv4 by itself.** A user banned on their
  own address would come back on the address everyone shares, and get that
  banned. A network uses IPv4 only if it has no IPv6.
- **Ident (port 113):** answers `uid<number>`; soju sends the same as the
  username, so networks can ban one person with `*!*uid1042@*`.
- **Numbers are never reused.** soju's user number on PostgreSQL (a
  sequence) is the number; accounts are switched off, or emptied when
  deleted, but the number isn't given out again. Pool 2's numbers start at
  100001 so they can't collide. At most 10 characters, some networks' limit.
- **The limit that remains:** Oracle gives a server one /64, and many
  networks count a /64 as one person. IRCCloud's networks page tells
  UnrealIRCd owners to add a clone limit per address for this reason. So
  **limits per network** (below) apply until a network agrees to more.
- We don't spread users over address blocks to get around a network's
  limit. We ask.

### Limits per network

On the server, counting everyone including testers:

| | People | Kept for Plus |
|---|---|---|
| Network that hasn't answered | 3 | 1 |
| Network that agreed | What it agreed to | A third |
| IPv4-only or unencrypted network | 3, testers and Plus only | all |

The Add sheet says "Full for now" and offers Direct, before anyone is
refused. **Subscriptions don't open until Libera.Chat and at least two other
large networks have agreed**: otherwise the fourth buyer who wants Libera
gets nothing for their money.

## soju: what we add

Built from the pinned release with a short list of patches, kept in
`server/soju/patches/` (soju is AGPL: its source, with our changes, must be
offered to users; this repository is public).

| Patch or tool | Why |
|---|---|
| Ident key includes the local address | soju ignores it. Two users with addresses of their own can share a port number and get each other's ID |
| Ident and username are `uid<number>` | soju's is a hash; the app sends `mobile` for everyone |
| Ident waits a moment for a new connection | The load test found networks can ask before soju has it |
| Paced reconnecting at start | soju connects everyone at once after a restart; networks throttle that |
| History by plan | soju's `message-expiry` is one number for everyone |
| Limits per network and per plan | Extends `ircage-bouncer-networks limits` |
| `ircage-whois uid1042` and `ircage-off uid1042` | Find an account and switch it off in one command |
| Alerts for bans and refusals | Read from soju's log, emailed |

Already in soju, so not written again: ident server, an address per user,
PostgreSQL, switching users off and back on at login, networks per user,
TLS, SASL, client certificates, Web Push, and never falling back to IPv4
when a network has IPv6.

The first draft's Go code isn't used: it had no IRC, TLS or history, and its
dialer wasn't called by anything.

## Server: Oracle Cloud Always Free

| Item | Choice |
|---|---|
| Machine | `VM.Standard.A1.Flex`, **1 OCPU / 6 GB**, Ubuntu 24.04 ARM. The other 1 OCPU / 6 GB is a test server |
| Disk | 100 GB for the bouncer, 50 GB for the test server (200 GB free in all) |
| Database | PostgreSQL on the same machine, `shared_buffers` 1.5 GB |
| Network | VCN with IPv6, a /64 subnet, one /80 on the network card for users. The first and last /80 of a subnet can't be used |
| IPv4 | A reserved public address, so a rebuild keeps it. The machine itself holds a **private** IPv4: bind to that, never to the public one |
| Ports in | 113 and 6698 from everywhere; 80 for certificates; 22 from the admin only. In the VCN security list **and** the machine's own firewall (Oracle's Ubuntu image blocks by default) |
| Out | `ircage-soju-firewall` as now: nothing private, nothing cloud-internal, no ports below 1024 |
| Rights | soju gets `CAP_NET_BIND_SERVICE` only (port 113). Not `CAP_NET_ADMIN` |
| Cost guard | No load balancer; budget alerts at $1 and $5; backups to a second provider |

- **Idle machines:** Oracle may take back a free machine if CPU, network
  *and* memory all stay under 20% for 7 days. The database's cache is real
  use of about 25% of 6 GB; an alert fires if memory falls under 22%.
  Nothing is reserved just to look busy.
- **Not certain:** Oracle halved the free machine in June 2026 with little
  notice and may be out of free machines in a region. Reverse DNS isn't in
  its documentation. Hence: nightly off-site backups, and a tested rebuild
  script (`server/bouncer/install.sh`) that works on any provider.
- The home region can't be assumed changeable; choose it knowingly at
  sign-up (near the Google server: US East).

### Server to server

soju's login check goes to `https://push.ircage.com` with a secret of its
own, limited in rate per name. The secret is made on the
server and never put in the repository. While the relay can't be reached,
connected users stay connected and new logins wait.

## Plans on the server

A tier service in the push relay (see [plans](../plans.md)). Every number
is changed on the server, without an app update:

| Setting | Free | Plus |
|---|---|---|
| `networks` | 2 | 10 (25 on request) |
| `hours` | 2 | always |
| `first_days` | 7, from the **first use of Always on**, once per verified account | n/a |
| `history_days` | 14 | 365 |
| `founder_places` | n/a | 250 subscribers |

- The 2 hours run from the moment the last device disconnects. On iPhone
  that's shortly after leaving the app.
- Going offline never removes rooms or logins. Opening the app reconnects.
- The app shows "Goes offline in 1 hour" and when history will be deleted.
- Moving from Plus to Free: 7 days' grace, then extra networks are off, not
  deleted. History beyond 14 days is hidden at once and deleted after 30
  days, so paying again in that time brings it back.
- Anti-abuse: confirmed email, one free trial each, and a wait between
  sign-up and Always on if abuse appears.

## Buying Plus

RevenueCat, its user id being the IRCage account; products
`ircage_plus_monthly` ($2.99), `ircage_plus_yearly` ($24.99) and
`ircage_plus_founder` ($19.99). One entitlement, `plus`.

- The relay counts founder subscribers (webhooks) and the app stops offering
  that product at 250. The store product stays alive for renewals.
- Restore, Manage subscription, terms and privacy links on the purchase
  screen; and **Delete my account** in the app (a store rule).
- Apple's 15% needs enrolling in the Small Business Program.
- "Unlimited, fair use: 10 networks, more on request" is the wording; a
  plain "unlimited" with a hidden cap risks refunds and store rejection.

## Ads (last)

- **Not AdMob**, and not as a source inside another network's mediation.
- First choice to check: **Unity LevelPlay** (official Flutter plugin,
  iOS and Android). Then Start.io. AppLovin prohibits "significant
  unmoderated user-generated content": IRCage has report and block but can't
  remove messages on other networks, so ask in writing before using it.
- **Written permission from the provider before building**, describing the
  app plainly: an IRC client, rooms we don't run, adult rooms hidden.
- Only in the room finder and network lists. Never in rooms, private
  messages or adult rooms. None on the Mac (no plugin): Plus cards there.
- One small interface in the app, so the provider can be changed.
- Plus never loads the ad library. In the same release: consent, Apple's
  tracking prompt, privacy labels, policy, store and site texts.

## Measured (Dec 1, 2026)

Our soju on a Mac with SQLite; 250 users, 2 networks each, 3 rooms of 150
people, no apps connected:

| | |
|---|---|
| Memory idle | about 0.2 MB a user |
| Memory after 200 messages each | about 0.5 MB a user |
| CPU | about 0.6 ms a message |
| Stored | about 570 bytes a message, a copy per user |
| Lost from history in a burst | 127 of about 51,500 (0.25%), "database is locked" |

Hence PostgreSQL. At 5,000 messages a day someone stores about 40 MB in
14 days and 1 GB in a year, so **disk and network limits come before
memory**. Alert at 70% of the disk.

## Moving to a paid server

**When any one is true:**
1. 20 paying subscribers for two months in a row. At a net of about $2 each
   that covers a $40 server.
2. Networks refuse to raise limits for a shared /64.
3. Oracle changes its terms, or the disk passes 70%.

**What:** a VPS (about $20 to $40/month, prices not confirmed) and a /48 we
keep when we change provider: each user gets a /64 and a name such as
`id-1042.p2.ircage.com`, forward and reverse. Check first that the provider
allows IRC bouncers, announces customers' IPv6 and delegates reverse DNS.

**How:** new users go to pool 2; pool 1 keeps running. Subscribers can be
moved with `ircage-move NAME 2`: copies networks, logins and history,
switches off on the old server, then on. A short reconnect, and a new
number only if needed. Networks are told the new addresses before anyone
moves. Pool 1 can keep free users, at $0.

**If it doesn't work out:** nothing is owed. Close Always on with 30 days'
notice; IRCage chat stays on Google.

## Roadmap

| Step | What | Done when | You do |
|---|---|---|---|
| 1 | Oracle account, machines, IPv6, ports | The user range answers from outside | Sign up, card, region, budget alerts |
| 2 | `server/bouncer/install.sh`, patched soju, PostgreSQL, ident, backups, alerts | Rebuilt from nothing in one command | Run it |
| 3 | Load test on the test server against our own IRC server | 1,000 users, restart, burst; no lost history; no wrong ident | Nothing |
| 4 | App: host from the relay; limits per network shown | Released | Release |
| 5 | Move Always on from Google, 25 places kept | Testers connected, `uid…` without `~` | Change DNS |
| 6 | Public networks and abuse page; emails | Libera.Chat and two others agreed | Send emails |
| 7 | Plans on the server, Delete my account, push for Always on networks | Free goes offline after 2 hours | Nothing |
| 8 | Subscriptions | Bought and restored in test on iPhone and Android | Store agreements, tax, bank, RevenueCat |
| 9 | Open up: 25, 100, 250, 500 | A week at each without bans or lost history | Say when |
| 10 | Ads | Written permission from a provider | Ad account |

Steps 1 to 3 change nothing for users. The Google bouncer stays installed
but off for 30 days after step 5, in case of going back.

## Not confirmed yet

- Reverse DNS and free-machine availability at Oracle, and its rules on
  running IRC. Ask Oracle before step 2.
- Each network's real connection limits.
- VPS and /48 prices and rules; needed only at the move.
- Any ad provider's answer.
- Memory and loss on the ARM server with PostgreSQL (step 3).
