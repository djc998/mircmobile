# Stay online on other networks

IRCage's bouncer keeps you connected to outside networks (DALnet, EFnet,
Undernet and most of the networks in the list) while the app is closed: you stay in your rooms, and what was
said comes back when you open the app. It's the one-tap version of the
[bouncer trial](../bouncer-trial.md) (M6 in the
[Always-On spec](IRCage%20Always-On%20Service%20Spec.md)). During the trial
only accounts on the testers list get in.

## Using it

It's the **Always on** choice when adding a network on the Networks screen
([networks.md](networks.md)): **Add**, then **Stay online with IRCage**.
You need to be signed in to IRCage. A Direct network can move to Always on
from its menu in Your networks, and back.

1. The app signs in to the bouncer (`bouncer.ircage.com:6698`) with the
   IRCage account, over SASL: nothing to type.
2. Add sends the bouncer its command; the network shows in Your networks,
   **Always on**, once the bouncer lists it, and opens as its own entry
   once connected.
3. Each one shows its state in plain words (connected, connecting, the
   certificate changed, the network refused the connection, can't reach
   it). **Remove** is in its menu.

At most 3 networks. The bouncer reopens with IRCage on this device once
it has been used; signing out of IRCage closes it too.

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
- The screen is the Networks screen ([networks.md](networks.md)).

## Tests

`test/features/connection/networks_screen_test.dart`: list validation, the
exact BouncerServ command, the lowercase SASL login, the screen end to end,
and the plain-words states.
