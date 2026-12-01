# Stay online on other networks

IRCage's bouncer keeps you connected to outside networks (DALnet, EFnet,
Undernet and most of the networks in the list) while the app is closed: you stay in your rooms, and what was
said comes back when you open the app. It's the one-tap version of the
[bouncer trial](../bouncer-trial.md) (M6 in the
[Always-On spec](IRCage%20Always-On%20Service%20Spec.md)). Any confirmed IRCage
account can use it while there are places ([bouncer-trial.md](../bouncer-trial.md#places)).

## Using it

It's the **Always on** choice on **Add a network**
([networks.md](networks.md)): **Add**, then **Stay online with IRCage**.
You need to be signed in to IRCage. A Direct network can move to Always on
from its menu in Your networks (You), and back.

1. The app signs in to the bouncer (`bouncer.ircage.com:6698`) with the
   IRCage account, over SASL: nothing to type.
2. Add sends the bouncer its command; the network shows in Your networks,
   **Always on**, once the bouncer lists it, and opens as its own entry
   once connected.
3. Each one shows its state in plain words (connected, connecting, the
   certificate changed, the network refused the connection, can't reach
   it). **Remove** is in its menu.

One network each for now (testers 3), and only encrypted ones with IPv6
(testers any): on the others everyone would share one address. The app asks
the server (`POST /v1/bouncer/access`, with the IRCage login when there is
one; asking takes no place) and says in the Add sheet when all places are
taken, the limit is reached or the network isn't offered. If it can't ask,
the server still decides. The bouncer reopens with IRCage on this device once
it has been used; signing out of IRCage closes it too.

## Logging in to a registered nickname

In the Add sheet with **Stay online with IRCage**, **I have a registered
nickname** asks for the account (when it differs) and password; for an
Always on network already added, **Log in to a registered nickname** in its
menu does the same. What IRCage does depends on the network's `login` in
the list (docs/features/networks.md), surveyed from what each network
offers:

| login | Networks (Nov 30, 2026) | What happens | Password kept? |
|---|---|---|---|
| certificate | 40, e.g. Libera.Chat, hackint, freenode | `certfp generate`, reconnect, then once through the network's own connection `IDENTIFY` and `CERT ADD`; from then on soju logs in with SASL EXTERNAL | **No** (soju doesn't keep messages to NickServ) |
| certificate, with `needsLogin` | Libera.Chat | it only lets cloud servers in with SASL and a confirmed email, so: created switched off, `sasl set-plain`, connect, `certfp generate`, `CERT ADD <its SHA-512 fingerprint>`, wait for NickServ's "Added", reconnect with EXTERNAL. Anything going wrong: `sasl reset` and off | **No**: soju has it only meanwhile (until the next login or Remove if the app closes then). The database wipes it (`secure_delete`, checked by install.sh) and its log is cleared every 5 minutes |
| password | 13, e.g. EsperNet, Rizon | `sasl set-plain`, reconnect | Yes, on the server |
| nickserv | 16, e.g. DALnet, OFTC | `-connect-command "PRIVMSG NickServ :IDENTIFY …"` | Yes, on the server |
| none | 8: no services, or not encrypted | not offered | — |

The sheet says which in one line. A password kept by the bouncer is in
soju's database and the nightly backups (7 days); removing the network
deletes it. Never offered without TLS.

To check on the VM that a certificate link left no password behind, after
adding Libera.Chat with a login:

```bash
sudo sqlite3 /var/lib/soju/main.db "SELECT name, sasl_mechanism FROM Network"
```

It should say `EXTERNAL` for Libera.Chat.

Without `needsLogin`, a network that refused for lack of SASL is logged in to
the same way. Its state says **Needs your registered nickname there**.
Moving a Direct Libera.Chat to Always on asks for the login first and stays
Direct until it's in.

## How it works

- The list comes from the IRCage service
  (`push.ircage.com/v1/bouncer/networks`, from `server/soju/networks.json`),
  so servers and pinned certificates change without an app update.
- Add sends soju's `network create` to BouncerServ itself, with the
  server, `-certfp` for a pinned certificate, and a nickname, username
  (`mobile`) and real name (`IRCage user`) that never all match (DALnet
  bans that as a drone). Names are quoted, so keyboard quirks can't break
  the command.
- Remove sends `network delete`.

## Code

- `lib/features/ircage/data/outside_networks.dart`: `OutsideNetwork` (checks
  each entry, so nothing odd reaches a BouncerServ command),
  `OutsideNetworksService`, `outsideNetworksProvider`.
- `lib/features/ircage/application/ircage_bouncer.dart`: `bouncerConfig`,
  `openIrcageBouncer`, `addOutsideNetwork`, `removeOutsideNetwork`,
  `createCommand`, `findOnBouncer`, `describeOutsideState`; reopened by
  `openIrcage` and closed by `signOutIrcage` (`ircage_account.dart`).
- The screens are Add a network and Your networks in You
  ([networks.md](networks.md)).

## Tests

By hand against real soju and a stand-in with Libera's rule (Nov 30, 2026):
right password, refused first, wrong password, CERT ADD failing. Not against
Libera.Chat itself.

`test/features/connection/networks_screen_test.dart`: list validation, the
exact BouncerServ command, the lowercase SASL login, the screen end to end,
and the plain-words states.
