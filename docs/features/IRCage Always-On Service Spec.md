# IRCage Always-On Service Spec

Nov 28, 2026 · @Dennis Cafiero

> **Changed Dec 1, 2026:** prices, free limits, outside networks and the ad
> provider are now in [plans](../plans.md) and the
> [bouncer spec](ircage_dual_stack_bouncer_specification.md); where this
> document differs (such as $1.99, AdMob, 24 hours), those win.

## Overview and goals

IRCage will run its own IRC network at irc.ircage.com where users stay online even when the app is closed: for a limited window on the free plan (7 days at launch, adjustable at any time), and all the time with IRCage Plus. The bouncer is built into the server (Ergo), so users never configure anything: they pick a nickname and password, and the app handles the rest on iOS, Android and macOS.

**Who it's for:** people who want IRC that feels like a modern chat app, with history, DMs and push notifications, without running their own bouncer.

**Goals**

- Zero-setup always-on presence: no bouncer, server or port settings shown to users.
- Catch-up in under 2 seconds when the app opens, with no gaps in channel or DM history.
- Push notifications for DMs and mentions while the app is closed.
- Server costs covered by ads and subscriptions from launch, starting on a free Google Cloud server.
- Feature parity on iOS and Android at every release.

**Also in v1, last (M6):** keeping Plus users online on outside networks such as Libera.Chat and OFTC, through soju.

## Decisions (Nov 28, 2026)

| Question | Decision | What it means |
| --- | --- | --- |
| Ads | **From launch** (AdMob, ATT, Firebase Analytics) | Before the ads build ships, every "no ads, no analytics, no tracking" promise changes: App Privacy labels, Play Data safety, `PrivacyInfo.xcprivacy` (`NSPrivacyTracking` true), the privacy policy, store descriptions and ircage.com. Listed in M5. |
| History limit | **Soft, in the app only** | The server keeps 365 days for everyone. Anyone using another IRC client can read it all; accepted, since few will. |
| Free users after the window | **Go offline** (as written) | DMs to them fail until they open the app. The app shows "is offline" to people messaging them, and the 4-hour warning push matters. |
| Server | **Free e2-micro, move later** | Plan on a few hundred always-on users, not 1,000. Outbound data past ~1 GB/month is billed. The install script sets up memory, disk and traffic alerts. |
| Email at sign-up | **Required and verified** | Ergo sends a code by email through an outside sender (Resend or Amazon SES; free at this size). Sign-up gains a "check your email" step, typed in the app. Password reset by email for everyone. |
| Starter channels | **#ircage and #help** | Joined automatically; you moderate both at launch. |
| Outside networks | **Free: 1 network for 24 hours; Plus: 5, always** (changed Nov 30, 2026, was Plus-only; [plans](../plans.md)). In v1, as M6, with a trial right after push | soju on the same server. Risks: Libera and OFTC limit connections per IP (ask their staff for a bouncer exemption before launch), Libera wants SASL from cloud IP ranges, and soju adds memory. The testers' cap is 3. |
| 1:1 messages | **Plain IRC DMs** | As the app does now; photos, files and calls stay on share.ircage.com. |

## Architecture

One free Google Cloud VM runs the IRC server, its history database and the push relay. The app connects to it directly and also uses three outside services.

&#91;embedded content: IRCage architecture · 1 server, 4 outside services\]

When the app is closed, Ergo keeps the user in their channels and sends DMs and mentions to the relay, which forwards them through Firebase to the phone.

## Server and hosting

One Google Cloud e2-micro VM (free tier) runs Ergo, the push relay and a small database. It needs about 1 GB of memory, which should hold a few hundred to roughly 1,000 always-on users.

**Hosting**

| Item | Choice | Notes |
| --- | --- | --- |
| VM | Google Cloud e2-micro, Debian 12 | Free-tier US region (us-east1). Static external IP. |
| Disk | 30 GB standard persistent disk | Free-tier limit. Holds history database and logs. |
| DNS | Cloudflare: `irc.ircage.com` A record | **DNS only (grey cloud).** Cloudflare's proxy will not carry IRC on 6697. |
| DNS | Cloudflare: `push.ircage.com` A record | Can be proxied (orange cloud); it is plain HTTPS. |
| TLS | Let's Encrypt via certbot | Auto-renew; Ergo reloads certs on `REHASH`. |
| Firewall | Allow 22 (SSH, your IP only), 443, 6697 | Block plaintext 6667 entirely. |
| Backups | Nightly disk snapshot + database dump | Keep 7 days. |

**Ergo configuration (key settings)**

- `network.name: IRCage`, `server.name: irc.ircage.com`, TLS listener on 6697 only.
- `accounts.registration.enabled: true` with email verification on (`email-verification.enabled: true`), sending through Resend or Amazon SES over SMTP. One account per email address.
- `accounts.require-sasl.enabled: true` so every connection is a logged-in account.
- `accounts.multiclient.enabled: true` so a user's phone, tablet and Mac share one identity.
- `accounts.multiclient.always-on: opt-out` so every account starts out always-on.
- `accounts.multiclient.always-on-expiration: 90d` as a backstop for Plus accounts that stop using the app. The free-plan time limit is enforced by the tier-sync service below, because Ergo's expiration setting applies to everyone.
- `history.enabled: true` with `history.persistent` in SQLite (not MySQL/MariaDB: it saves a few hundred MB on a 1 GB server), retention 365 days for everyone (the app limits what free users see).
- `webpush.enabled: true`, subscription expiration 14 days (renewed whenever the app reconnects).
- Flood limits on, IP cloaking on, and a connection limit per IP to slow down abuse.

**Tier-sync service (enforces the free-plan time limit)**

- Small service on the same VM, in the same codebase as the push relay.
- Receives RevenueCat webhooks (purchase, renewal, cancellation, expiration) and stores each account's plan. The RevenueCat user id is the IRC account name.
- Connects to Ergo as an operator bot (on 127.0.0.1), and uses Ergo's HTTP API (also local only).
- Every 15 minutes: for each free account with no connected device for longer than the free window, it turns always-on off and takes the account offline. Checked in M1 (see [docs/server.md](../server.md)): `NickServ SASET <account> always-on false` (or API `/v1/ns/saset`) only changes the setting; `NickServ CLIENTS LOGOUT <account> all` then actually takes the away account out of its rooms. The second step has no API equivalent, hence the operator connection.
- 4 hours before the window ends, it asks the relay to send one warning push: "You'll go offline in 4 hours. Stay online with Plus." At most once a week per user.
- When a free user opens the app, the app calls the service, which turns always-on back on and restarts the clock.
- Plus accounts keep always-on with no daily limit. If Plus lapses, the account drops to the free rules at the next check.
- Ergo can't report when an account was last connected, so the service records it itself from the app's calls when it opens.

**Adjustable free window**

- One setting in the tier-sync service, `free_always_on_hours`, controls how long free users stay online after they last open the app. Launch value: 168 (7 days).
- A change takes effect at the next 15-minute check, with no app update and no Ergo restart. It lives on the server (not in Firebase Remote Config) because the server enforces it.
- Optional A/B test settings: `experiment.enabled`, `experiment.variant_hours` (for example 24) and `experiment.percent` (for example 50). New free accounts are put in a group at sign-up and stay in it.
- The app reads its own plan, window and group from the service (`GET /v1/me`), so every screen, warning and paywall shows the right number. It also records the group in Firebase Analytics so results can be compared.
- Before shortening the window for existing users, show an in-app notice 2 weeks ahead.

**Setup deliverable:** one install script (`server/irc/install.sh`, see [docs/server.md](../server.md)) that installs Ergo, certbot, the firewall, swap, backups and alerts, writes the config, and starts everything as systemd services. The push relay and tier-sync service join it in M3 and M5.

## Accounts and onboarding

A new user is chatting in under a minute with two fields: nickname and password. The words "bouncer", "server" and "port" never appear.

**First-launch flow**

1. Welcome screen: "Chat on IRCage" (default) or "Connect to another network" (existing client flow).
2. Pick a nickname: the app checks availability live and suggests alternatives if taken.
3. Set a password and enter an email address (required).
4. Accept the terms and community rules (required for the App Store).
5. The app registers the account with IRCv3 `draft/account-registration` before connecting (`REGISTER`; `NickServ REGISTER` can't be a fallback, since the server refuses connections without an account), then asks for the code from the verification email and sends it (`VERIFY`).
6. The app saves credentials in `flutter_secure_storage` and logs in with SASL PLAIN on every connection after that.
7. Auto-join a starter channel (for example `#ircage` and `#help`) and show the room finder.

**Returning users**

- "Sign in" with nickname and password on a new device; history and joined channels appear instantly because the server kept them.
- Password reset by email (every account has a verified one).

**Account lifecycle**

- **Free:** always-on for the free window (7 days at launch, adjustable) after the app was last open. After that the user goes offline: they leave channel member lists and can't receive DMs or push notifications until they open the app, which turns always-on back on.
- **IRCage Plus:** always-on with no daily limit; a 90-day backstop if the app isn't opened at all.
- A warning push 4 hours before the window ends ("You'll go offline in 4 hours") links to the Plus paywall, at most once a week.
- A Settings toggle, "Stay online when the app is closed", lets anyone turn always-on off.
- "Delete my account" in Settings removes the account and its history (required by Apple and Google).

## App connection lifecycle

The phone is never expected to hold a connection in the background: the server keeps the user present, and the app catches up when it opens. iOS does not allow a long-running IRC socket in the background, and workarounds (VoIP push, silent audio) get apps rejected.

**Foreground**

- Connect over TLS to irc.ircage.com:6697, negotiate `CAP LS 302`, log in with SASL.
- Request caps: `server-time`, `message-tags`, `echo-message`, `batch`, `draft/chathistory`, `draft/event-playback`, `draft/read-marker`, `draft/webpush`, `away-notify`, `account-notify`.
- Fetch missed messages per channel and DM with `CHATHISTORY AFTER <last msgid>`, falling back to `LATEST` for new buffers. Store them in the drift (SQLite) cache.
- Sync read position with `MARKREAD` so the unread count matches on every device.

**Going to background**

- iOS: request a short background task, flush any queued outgoing message, then let the socket close. Do not send `QUIT` (that would log the user out of channels).
- Android: same behavior by default. An optional foreground-service setting keeps a live connection for users who want it.

**Coming back**

- Reconnect immediately, show cached messages first, then merge in the `CHATHISTORY` results (deduplicated by `msgid`).
- Reconnect with exponential backoff (1, 2, 4 … 60 s) on network changes.
- Target: under 2 seconds from tap to caught-up on a normal connection.

**Push tap**

- Tapping a notification opens straight to that channel or DM and scrolls to the message.

## Push notifications

Ergo sends standard Web Push; a small relay at push.ircage.com turns it into Firebase Cloud Messaging (FCM), which delivers to both APNs (iPhone) and Android. Firebase messaging is free.

**Flow**

1. The app gets an FCM token with `firebase_messaging` (same code on iOS and Android).
2. The app registers with the relay: `POST https://push.ircage.com/v1/register` with the FCM token and IRC account. The relay returns a push endpoint URL (`https://push.ircage.com/v1/push/<id>`) and its public key.
3. The app sends `WEBPUSH REGISTER <endpoint> <keys>` to Ergo.
4. When a DM or mention arrives and the user has no connected client, Ergo encrypts the message and POSTs it to the endpoint.
5. The relay decrypts it (RFC 8291), builds a notification ("Sam in #ircage: hey are you around?") and sends it through the FCM HTTP v1 API.
6. The app re-registers on every connect so the subscription never hits Ergo's 14-day expiry.

**Relay design**

- Small Go or Node service on the same VM, behind Caddy or nginx on 443.
- Stores only: endpoint id, FCM token, IRC account, private key, created/last-used dates.
- Drops endpoints when FCM reports the token is invalid.
- Only accepts POSTs from Ergo (localhost) to stop outsiders sending fake pushes.
- Privacy trade-off: the relay can read notification text because it decrypts it. That is acceptable since IRCage runs both the server and the relay; it is stated in the privacy policy.

**What triggers a push**

- DMs: always.
- Channel messages that mention the user's nickname or a custom highlight word.
- Per-channel mute and a "quiet hours" setting in the app.
- iOS: group notifications by channel with `thread-id`; Android: one notification channel per type (DMs, mentions).

Free users get pushes only during their free online window; once they go offline, DMs to them fail until they open the app. IRCage Plus users get pushes at all times.

## Plans and pricing

IRCage Plus costs $1.99/month or $19.99/year ("2 months free") with a 7-day free trial, roughly two-thirds cheaper than IRCCloud's $6/month or $60/year. Free users stay online for 7 days after closing the app at launch, shortened later (possibly to 24 hours) once the network has grown, and both are more than IRCCloud's 2-hour free limit; Plus keeps them online all the time, which is the main reason to upgrade.

| Feature | Free | IRCage Plus |
| --- | --- | --- |
| Always-on presence | 7 days after last open at launch (adjustable) | Always |
| Push notifications | While online | Always |
| Channel history visible | 7 days | 1 year |
| DM history visible | 30 days | 1 year |
| Ads | Banner + native | None |
| Price | $0 | $1.99/mo or $19.99/yr |

**Free-window rollout plan**

1. **Launch: 7 days for everyone.** The goal is growth: free users stay reachable for DMs and pushes long enough to build the habit.
2. **Test once the network is established** (for example, about 3 months after launch or 1,000 weekly active users): put 50% of new free sign-ups on 24 hours and 50% on 7 days for 30 days.
3. **Measure each group:** 7- and 30-day retention, Plus conversion rate, total revenue per sign-up (subscriptions + ads), and failed DMs to offline users.
4. **Decide:** if the shorter window brings in more revenue per sign-up without a large drop in retention (starting point: under 10%), switch everyone to it. Otherwise keep 7 days or try a middle value such as 3 days.
5. **Roll out** by changing `free_always_on_hours`, with the 2-week in-app notice to existing free users.

**How the history limit works**

- The server keeps 365 days for everyone (Ergo has one retention setting for all users).
- The app stops scrolling back at 7 or 30 days for free users and shows a "See older messages with Plus" row.
- When someone upgrades, older history appears instantly because it was never deleted.
- Storage cost is small: a year of text for 1,000 users is a few GB.

**Subscriptions**

- RevenueCat handles purchases on the App Store and Google Play, with one entitlement: `plus`.
- Products: `ircage_plus_monthly` ($1.99) and `ircage_plus_yearly` ($19.99), both with a 7-day trial.
- Enroll in the App Store Small Business Program and Google Play's 15% tier, so you keep about $1.70/month or $17/year per subscriber.
- The paywall appears from: the "older messages" row, the remove-ads button, and Settings.
- Restore purchases button in Settings (required by Apple).

**Buy once, use everywhere**

Plus belongs to the IRCage account, not the device or store, so a subscription bought anywhere unlocks every device signed in to that account.

- **One identity:** after sign-in the app calls RevenueCat `Purchases.logIn(<IRCage account name>)`, and `logOut()` on sign-out. RevenueCat ties every purchase to that account.
- **Where people can buy:**
  - App Store: one universal purchase covers iPhone, iPad and Mac.
  - Google Play: Android.
  - ircage.com: web checkout through RevenueCat Web Billing (Stripe), after signing in with the IRCage account. Fees are much lower than the stores' 15%. Check Apple's and Google's current rules before linking to web checkout from inside the apps.
- **Server knows too:** RevenueCat webhooks tell the tier-sync service about every purchase, renewal and cancellation from any store, so always-on and history limits update on the server without the app open.
- **The app checks two places:** the RevenueCat `plus` entitlement (instant on the buying device) and `GET /v1/me` from the server (the plan every device sees).
- **Sign-in before buying:** the paywall only appears after an account exists, so no purchase is left attached to an anonymous device. RevenueCat's restore setting stays on "transfer to new App User ID" as a safety net.
- **Restore purchases** (Settings) re-links store purchases to the signed-in account, for example after reinstalling.
- **One subscription, one account:** restoring on a different IRCage account moves Plus to that account.
- **Manage or cancel:** Settings links to the store the user bought from, using RevenueCat's management URL.
- **Same price everywhere:** $1.99/month or $19.99/year in every store and on the web.

## Ads

Ads are for free users only and are expected to cover server costs, not to be the main income. At 1,000 daily users, banners should bring in very roughly $100–300/month (US iPhone banners earn about $0.50–2 per 1,000 views); real numbers are often lower.

**Placements**

| Placement | Format | Rule |
| --- | --- | --- |
| Channel list | Banner at bottom | Always shown for free users |
| Room finder | "Sponsored" native row | One per screen |
| Channel catch-up | Native ad at the "new messages" divider | At most one per channel visit, none within 2 minutes of the last |
| History unlock | Rewarded video | "Watch a video to see 30 days of history for 24 hours" |
| DMs | None | Never show ads in private messages |
| Chat input area | None | No ads next to the typing box (accidental taps can ban the ad account) |

**Rules**

- Every ad is clearly labelled "Ad" or "Sponsored" and never styled like a chat message.
- Turn off ads in channels flagged as adult (ad networks ban them there).
- Use Google's consent flow (UMP) for privacy choices and Apple's tracking prompt (ATT) on iOS.
- AdMob is the ad network, through the `google_mobile_ads` Flutter package on iOS and Android.

**Which apps show ads**

| App | Ads | Why |
| --- | --- | --- |
| iPhone / iPad | AdMob (banner, native, rewarded) | Supported by `google_mobile_ads` |
| Android | AdMob (banner, native, rewarded) | Supported by `google_mobile_ads` |
| macOS | House ads only: "Upgrade to Plus" cards in the same slots | AdMob has no macOS support in Flutter; Mac users are few and worth more as subscribers |
| Web (ircage.com) | None | Checkout and account pages only |

Mac free users still have the free-window and history limits, so the upgrade reasons stay the same on every platform. House ads use the same placement rules and Remote Config switches, so a real ad network can be added to macOS later without changing layouts.

**Testing**

- Firebase Remote Config switches each ad placement on or off without an app update.
- A/B test the catch-up native ad on 20% of free users for 4 weeks.
- Judge by total revenue per user (ads + subscriptions) against 30-day retention. If the ad costs more in lost users than it earns, turn it off.

## Moderation and store compliance

Running your own network makes IRCage responsible for what users post, so moderation tools must ship in v1. Apple, Google and AdMob all require them for chat apps.

**In the app**

- Block a user: hides their messages and DMs on all your devices (synced through Ergo's server-side ignore/`SILENCE` where available, plus a local list).
- Report a message or user: sends the message, nickname, channel and time to the moderation inbox.
- Profanity filter toggle, on by default for new accounts.
- Terms and community rules accepted at sign-up, with a link in Settings.
- "Delete my account" in Settings.

**On the server**

- Operator accounts for you (and later trusted moderators) with Ergo's `KLINE`, `DLINE` and `UBAN` for bans.
- `#help` channel staffed by operators; ChanServ lets channel owners run their own rooms.
- Report handling: reports go to a private operator channel and to an email address, with a target of acting within 24 hours (Apple expects timely action).
- Rate limits on registration per IP to slow down spam accounts.

**Store paperwork**

- iOS `PrivacyInfo.xcprivacy` manifest, App Privacy labels (messages, identifiers, ads data), ATT prompt.
- Google Play Data safety form and content rating (user-generated chat).
- Privacy policy and terms pages on ircage.com (hosted on Netlify), covering push relay, history retention and ads.

## Costs and scaling plan

The service starts at $0/month and about 6 Plus subscribers pay for the first paid server. All prices below are approximate and should be checked when you upgrade.

| Stage | Users (always-on) | Server | Approx. cost/month | Plus subscribers to cover it |
| --- | --- | --- | --- | --- |
| Launch | Up to \~500–1,000 | Google Cloud e2-micro (free tier) | $0 (plus a few cents of outbound data) | 0 |
| Growth | \~1,000–5,000 | Hetzner 4 GB VPS, or Google e2-small/e2-medium | \~$5 (Hetzner) to \~$12–25 (Google) | \~3–15 |
| Scale | 5,000+ | Larger VPS; split the database onto its own server | \~$25–60 | \~15–35 |

**Fixed costs:** Apple Developer Program ($99/year, already paid), Google Play ($25 one time), domain (already owned). Firebase messaging, Let's Encrypt, Ergo and RevenueCat (free until $2,500/month in revenue) cost nothing.

**When to move up:** memory above 80% for a week, or reconnects taking more than 2 seconds. Moving is a disk snapshot plus a DNS change, so users see no difference.

**What keeps costs down**

- The free-plan always-on window (7 days at launch, shorter later), plus the 90-day backstop for Plus (the biggest saving; a shorter window later shifts most always-on load to paying users).
- Pictures and files stay on your existing file service, not this server.
- Outbound data on Google's free tier is small (about 1 GB/month); text chat for 100 users is a few GB, well under $1.

## Implementation milestones, testing, and documentation

Build in six milestones; each ships on iOS, Android and macOS together and ends with tests passing and docs updated.

**Order (changed Nov 28, 2026):** M1 → M2 → **M3 push** → **M6 trial** (a few users on DALnet and EFnet) → M4 → M5 → M6 in full. A new network starts empty, so staying online on the big networks people already use is likely the stronger reason to pay for Plus; it gets tested before ads and paywalls are built.

**M1 — Server live**

- [x] Create Google Cloud account and e2-micro VM; reserve static IP
- [x] Cloudflare DNS for irc.ircage.com (DNS only) and push.ircage.com
- [x] Install script and Ergo config: Ergo, SQLite history, certbot, firewall, swap, backups, memory/disk/traffic alerts (`server/irc/`)
- [x] Local Ergo with the same config, and integration tests in CI (sign-up, SASL, always-on, history, several devices, taking an account offline)
- [x] Run the install script on the VM
- [x] Email sender (Resend or Amazon SES) with ircage.com verified; Ergo's verification emails arrive
- [ ] Verify always-on, history and multiclient with a desktop IRC client

**M2 — IRCage network in the app**

- [x] "Chat on IRCage" onboarding: name, email, password, terms, account registration and the emailed code ([ircage-account.md](ircage-account.md))
- [x] SASL login with credentials in secure storage; sign-in checked first; unconfirmed accounts go to the code step
- [x] Background/foreground lifecycle (no `QUIT`), reconnect with backoff (already in the app, PRs #54 and #56)
- [x] `CHATHISTORY` catch-up, `MARKREAD` sync (already in the app)
- [x] Live name availability while typing (through the IRCage service on push.ircage.com, which asks NickServ from the server; [ircage-account.md](ircage-account.md))
- [x] Password reset by email in the app (same service: NickServ `SENDPASS`, then `RESETPASS` with the emailed code)
- [x] Sign out of IRCage in Settings (stops push on the device, closes the connection, forgets the password)

**M3 — Push notifications**

- [x] Push relay service (register, receive, decrypt, send via FCM): `server/push-relay`, [docs/push.md](../push.md); checked against Ergo's own Web Push library
- [x] Firebase setup for iOS (APNs key) and Android; the relay live on push.ircage.com
- [x] `WEBPUSH REGISTER` on every connect; notification tap opens the right chat (the app, [docs/push.md](../push.md))
- [ ] Push checked on a real iPhone (done, Nov 28) and Android phone
- [x] Mute and quiet hours, also while the app is closed (the app sends them to the relay, which drops those pushes; [docs/push.md](../push.md))
- Highlight words: not through push (Ergo pushes only private messages and nickname mentions); they would need the server to push every message

**M4 — Moderation and compliance**

- [~] Block, report, profanity filter (done), delete account (to do: required by the stores)
- [ ] Operator channel and report inbox
- [ ] Privacy manifest, Data safety form, privacy policy and terms on ircage.com

**M5 — Monetization**

- [ ] RevenueCat products, `plus` entitlement, paywall, restore purchases
- [ ] History limit for free users (7 days channels, 30 days DMs)
- [ ] AdMob banners, native and rewarded ads; consent and ATT prompts
- [ ] Remote Config switches and the catch-up ad A/B test
- [ ] Before the ads build ships: App Privacy labels, Play Data safety, privacy manifest (`NSPrivacyTracking`), privacy policy, store descriptions and ircage.com no longer say "no ads, no analytics, no tracking"

* [ ] Tier-sync service: RevenueCat webhooks, adjustable free always-on window (7 days at launch), A/B group support, warning push 4 hours before it ends, re-enable on app open

- [ ] Cross-device purchases: RevenueCat `logIn` with the IRCage account, universal purchase on App Store, web checkout on ircage.com, `/v1/me` plan check, restore and manage-subscription links

**M6 trial — outside networks, a handful of users (right after M3)** ([bouncer-trial.md](../bouncer-trial.md))

- [x] soju on the VM for a few test accounts, connected to DALnet and EFnet (soju 0.11.1 on bouncer.ircage.com:6698, logins are IRCage accounts limited to a testers list, 3 networks per user; both connected Nov 29, 2026: [results](../bouncer-trial.md#results-nov-29-2026))
- [x] Per-user IPv6 addresses from the VM's range (`upstream-user-ip` with the VM's /96, which Google Cloud delivers whole)
- [ ] Ask DALnet about a session-limit exception and cloud ranges (it autokills a login whose nick, username and real name match); EFnet works on irc.underworld.no:9999 with a pinned certificate (most EFnet servers' certificates are self-signed)
- [ ] Measure memory per user and how reliably connections stay up

**M6 — Outside networks for Plus (soju)**

- [ ] Ask Libera.Chat and OFTC staff about a bouncer exemption for the server's IP
- [~] soju on the VM, accounts tied to IRCage accounts, a cap of 3 outside networks per user (done); Plus-only no longer: Free 1, Plus 5 ([plans](../plans.md)); testers list until that's built
- [x] The app adds outside networks through soju, in one tap: automatic bouncer sign-in, a server-kept list of checked networks with pinned certificates, a daily fingerprint check with alerts, and plain-words errors ([plan](../bouncer-trial.md#making-it-one-tap-plan-for-m6))
- [ ] Push for outside networks through the same relay (soju supports the same Web Push)

**Testing**

- Unit tests: registration, SASL, `CHATHISTORY` merge and dedupe, history-limit logic, push payload parsing.
- Integration tests against a local Ergo server in Docker, run in CI on every pull request.
- Manual checks on real devices: background for 1 hour, receive a DM push, tap it, confirm no missing messages.

**Documentation (after each milestone)**

- `CHANGELOG.md` entry for every change.
- `docs/server.md`: VM setup, Ergo config, how to upgrade and restore.
- `docs/push-relay.md`: API, keys, how to rotate the FCM credentials.
- `docs/plans-and-ads.md`: tiers, products, ad placements and Remote Config keys.
- Feature notes with screenshots for every new screen.

## Open questions and risks

**Open questions**

- [ ] Confirm current RevenueCat, AdMob and Google Cloud pricing before launch.

**Risks**

| Risk | Impact | Mitigation |
| --- | --- | --- |
| Free users go offline when their window ends | DMs to them fail, so friends can't reach them; fewer people come back | Start at 7 days; A/B test before shortening; warning push before the window ends; show "offline" on profiles; consider letting DMs from Plus users wait for offline free users later |
| Ergo push support is marked experimental | Missed or delayed notifications | Pin the Ergo version; monitor relay errors; fall back to "open the app to catch up" |
| Tier-sync service fails | Free users stay online too long, or Plus users get cut off | Default to leaving always-on as is when unsure; alert on webhook or bot errors |
| Spam or abusive users on an open network | App Store removal, ad account problems | Moderation tools in v1, registration rate limits, fast report handling |
| Outside networks refuse or ban the server's IP (M6) | Plus users can't reach Libera or OFTC | Ask for a bouncer exemption before launch; cap networks per user; SASL on every outside connection |
| e2-micro runs out of memory | Slow or dropped connections | Alerts at 80% memory; scripted move to a bigger VPS |
| Single server, no redundancy | Whole network down during an outage | Nightly snapshots, documented restore, status note on ircage.com |
| In-chat ads hurt retention | Fewer users and subscribers | Remote Config switch; A/B test before rolling out |
| Relay can read notification text | Privacy concerns | State it in the privacy policy; store nothing beyond what's needed |
