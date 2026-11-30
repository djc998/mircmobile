# IRCv3 support

What IRCage (the app) supports of [ircv3.net/irc](https://ircv3.net/irc/),
checked against the code on Nov 30, 2026, what's missing, and how to be
listed.

## "Partner"

IRCv3 has no partner, sponsor or membership programme that we could find
(home, participation, charter, FAQ and working group pages read). What
exists:

- **The client support table**
  ([ircv3.net/software/clients](https://ircv3.net/software/clients)), by a
  pull request to
  [`_data/sw_clients.yml`](https://github.com/ircv3/ircv3.github.io/blob/master/_data/sw_clients.yml).
  No minimum is stated; the page says listing isn't an endorsement. Goguma,
  Palaver and IRCCloud are in the Mobile section, so that's where IRCage
  goes. Entries list stable and partial support and SASL mechanisms.
- **Participating organisations** (home and participation pages): named
  projects, no application process. The charter lists *contributors*, who
  must "demonstrate support of the IRCv3 specifications", have the current
  contributors' approval and follow the code of conduct. Anyone may join
  the working group; talk is in #ircv3 on Libera.Chat.

So the route is: support the specs well, get listed, test with others,
contribute (bug reports, spec feedback), then ask.

**Before the pull request:** some entries carry `ai: true`. Its meaning
isn't documented where we looked. IRCage is built with AI help, so ask in
#ircv3 what it means and set it truthfully.

## What works

| Spec | Status |
|---|---|
| Capability negotiation 3.1, 3.2 (`CAP LS 302`), cap-notify | Yes |
| message-tags, server-time, msgid, batch, echo-message | Yes |
| multi-prefix, userhost-in-names, away-notify, extended-join | Yes |
| SASL 3.1 (PLAIN) | Yes |
| +typing | Yes |
| Read marker, chathistory, account-registration (drafts) | Yes |
| Not IRCv3: soju bouncer-networks, webpush | Yes |
| SASL 3.2 | Partial: reads the mechanism list, doesn't log in again when SASL reappears |
| account-notify | Partial: requested, but the app doesn't act on `ACCOUNT` |
| standard-replies | Partial: `FAIL` for some commands; `WARN` and `NOTE` aren't shown |

## What's missing, in order

| Order | Spec | Why | Size |
|---|---|---|---|
| 1 | account-notify (finish), account-tag | Who is logged in; needed for trust badges | S |
| 1 | invite-notify, chghost, setname | Correct member lists; small handlers | S |
| 1 | standard-replies (finish), labeled-response | Right error on the right message | M |
| 1 | no-implicit-names, WHOX, UTF8ONLY | Faster joins, correct text | S |
| 1 | **STS** | Remembers to use TLS; a security feature users get for free | M |
| 2 | SASL EXTERNAL, SCRAM-SHA-256, SASL 3.2 re-login | Certificate logins for Direct networks, no plain password | M |
| 2 | monitor, extended-monitor | Friends online, without polling | M |
| 2 | +reply (ratified Feb 2026), +channel-context | Real threaded replies instead of "nick:" | M |
| 2 | bot-mode, account-extban | Badge bots; room tools | S |
| 3 | message-redaction, +react, multiline, metadata-2 (drafts) | What people expect from Discord; drafts, so expect changes | L |
| 3 | channel-rename, pre-away, extended-isupport, network-icon, client-batch (drafts) | Later | M |
| - | WebIRC, WebSocket, STARTTLS (deprecated) | Not for a native app | - |

Order 1 gets a credible entry; order 2 puts IRCage near the mobile clients
in the table. Each needs tests, and checking against Ergo, soju and one
public network before it's listed as stable.
