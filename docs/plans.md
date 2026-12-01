# Free and Plus: the bouncer as a subscription

**Changed Dec 1, 2026; not built** (the [bouncer spec](features/ircage_dual_stack_bouncer_specification.md) has the server and the roadmap), except that Always on opened to 25
accounts with 1 network each, kept on indefinitely for now
([Places](bouncer-trial.md#places)). It extends the plans
in the [Always-On spec](features/IRCage%20Always-On%20Service%20Spec.md)
(price, RevenueCat and the IRCage network's 7-day free window are decided
there). The spec made outside networks Plus-only; that changed: free users
get two.

| Decision | What it means |
|---|---|
| Free | 2 Always on networks, 2 hours after leaving (always for the first 7 days) |
| Plus | Unlimited Always on networks, fair use (10, or 25 on request), always on |
| Price | $2.99 / month or $24.99 / year; $19.99 / year for the first 250 subscribers |
| Ads | Shown to free users from launch; **Plus removes them all** |

The numbers live on the server and are revisited after measuring.

## How IRCCloud does it

Read from irccloud.com/pricing and /faq on Nov 30, 2026. Their page loads
prices by script and showed none to us; the spec's $6/month and $60/year
are **unconfirmed**.

| | IRCCloud Free | IRCCloud paid | IRCage now | Our Free | Our Plus |
|---|---|---|---|---|---|
| Outside networks kept online | 2 | Unlimited | 1, 25 places (testers 3) | 2 | 10, 25 on request |
| Stays online after you leave | 2 hours (permanent for the first 7 days) | Always | Always | 2 hours (always for the first 7 days) | Always |
| IRCage's own network | n/a | n/a | Always | 7 days (decided) | Always |
| History | Unlimited | Unlimited | 90 days (outside), 1 year (IRCage) | 14 days outside; 7 days visible on IRCage, DMs 30 | 1 year |
| Networks while the app is open | Counted above | Counted above | Unlimited | Unlimited | Unlimited |
| Server passwords | No | Yes | Yes (Direct) | Yes (Direct) | Yes |
| File sharing | 100 MB | Unlimited | 25 MB a file, temporary | Same as now | Same as now |
| Other IRC apps through the bouncer | No | Yes | Works, untested | No | Yes, after testing |
| Log export | Listed | Yes | No | No | Later |
| Ads | Not checked | Not checked | None | Yes (phones and tablets; house ads on the Mac) | None |
| Price | $0 | Unconfirmed | n/a | $0 | $2.99 / month, $24.99 / year ($19.99 for the first 250) |

**Where IRCage is ahead:** unlimited Direct networks free, end-to-end
encrypted photos and files, calls, a certificate login that keeps no
password, its own network, price (if the figure above holds).
**Where it's behind:** unlimited history, no web app, log export, Slack,
teams, uploads, years of reliability, and IRCv3 coverage
([ircv3.md](ircv3.md)).

## Two limits to settle first

1. **Free users must not get the server banned.** Every Always on user is a
   connection from our address range. With IPv6, each user has an address
   of their own. Networks without IPv6 (Undernet, QuakeNet and others) all
   see one shared IPv4 address. Many networks also count our whole IPv6
   block as one person, so there is a limit per network until it agrees to
   more (bouncer spec). So: **free Always on only on networks with
   IPv6 and TLS** (45 of the 63 the bouncer can use), only for confirmed IRCage accounts, and only after
   Libera.Chat, OFTC and DALnet have answered about bouncers.
2. **We don't know what a user costs.** The VM has about 1 GB of memory.
   Measure memory per Always on network and drops for a week before
   letting anyone in beyond the testers. 2 and 10 are starting values and
   live on the server, so they change without an app update.

## How it's enforced

soju already has the pieces (checked in its manual, Nov 30, 2026):

| Need | soju |
|---|---|
| Networks per user | `sojuctl user update NAME -max-networks N` (enabled networks; overrides the global `max-user-networks`) |
| Offline after the window | `sojuctl user update NAME -enabled false`: leaves every network |
| Back when the app opens | `enable-user-on-auth true` (already set): logging in re-enables |
| Who may log in at all | `auth http`: our relay answers 200 or 403 |

A **tier service** in the push relay does the rest:

- Keeps each account's plan and window; `GET /v1/me` tells the app.
- `/v1/soju-auth` asks the plan instead of the testers file.
- Every 15 minutes: a free user with no device connected for longer than
  the window goes offline. The last connection time should come from
  soju's database (what `disable-inactive-user` uses; **check the column on
  the VM first**). When unsure, leave the user online.
- A warning push before the first time ("DALnet goes offline in 1 hour"),
  at most weekly.
- Plan changes set `-max-networks`. Lowering it isn't known to disable
  networks already on, so a downgrade also turns the extra ones off
  (`network update NAME -enabled false`), never deletes them: upgrading
  brings back the rooms. The person picks which to keep, else the most
  recently used; 7 days' grace for a failed payment.
- The same service enforces the IRCage network's 7-day window (Ergo), as in
  the spec.

Change on the server, not in the app: `free_networks`, `free_hours`,
`free_first_days`, `plus_networks`.

## In the app

- Add sheet: "2 of 2 used", and when full, **Get Plus** beside **Only while
  the app is open**. Today's text says 1; it must come from `/v1/me`.
- Your networks: "Goes offline in 1 hour" on a free network.
- Paywall (RevenueCat), Restore, Manage subscription; only when signed in
  to IRCage. Plus belongs to the account, so it works on every device.
- Nothing that works today without paying stops working: Direct networks,
  calls, photos and files stay free.

## Build order

| Step | What | Needs |
|---|---|---|
| 1 | Delete my account (store rule); measure memory and drops | Nothing |
| 2 | Ask Libera.Chat, OFTC and DALnet about a bouncer | You send the emails |
| 3 | Tier service: plans, `/v1/me`, auth by plan, limits, sweep, warning push; testers become Plus | Step 1's numbers |
| 4 | Push notifications for Always on networks (soju Web Push through the same relay) | Nothing; people paying expect it |
| 5 | RevenueCat: products, paywall, webhooks, restore | Your App Store Connect and Play agreements, bank and tax details, RevenueCat account |
| 6 | Free tier for new accounts, a few at a time | Steps 2 to 5 |
| 7 | Ads for free users, off for Plus (below) | Step 5, so Plus can remove them on day one; a provider's written permission; your account there |
| 8 | Web checkout, history limits | Later |

## Ads

**Not AdMob** (decided Dec 1, 2026), and last. Provider and permission are in
the [bouncer spec](features/ircage_dual_stack_bouncer_specification.md#ads-last).
Placements: the room finder and the network lists only; none in rooms,
private messages or by the typing box. On the Mac, "Get Plus" cards.

- **Plus removes every ad**, on every device signed in to the account. The
  app checks the plan (`/v1/me` and RevenueCat) before it loads the ad
  library, so Plus users load no ads and send nothing to an ad company. After a
  purchase the ads go at once; offline, the last known plan counts.
- **Who sees them:** everyone without Plus, signed in to IRCage or not.
- Off in adult rooms, and wherever Hide adult rooms would hide one.
- Remote Config switches each placement off without an app update.

**Ship in the same release as the ads, not after:**

- The app and store texts promise "no ads, no analytics, no tracking"; all
  of these change: App Privacy labels, Play Data safety,
  `PrivacyInfo.xcprivacy` (`NSPrivacyTracking`), the privacy policy, store
  descriptions, ircage.com and the app's own text.
- Consent (Google UMP) and Apple's tracking prompt (ATT). The app works the
  same when people refuse.
- **Written permission from the ad provider first**: we can't see or
  remove messages on other networks.

## Questions still open

1. Which ad provider accepts chat on networks we don't run (above).
2. Memory per network, before opening the free tier.
