# Chat on IRCage (accounts on our own network)

The first thing on the welcome screen is **Chat on IRCage**: a free account
on irc.ircage.com, where you stay in your rooms and your messages wait while
the app is closed (see [server.md](../server.md)). No server, port or
"bouncer" settings are shown anywhere.

## On the welcome screen

- **Create account** and **Sign in** when this device has no IRCage account.
- **Continue as <name>** once it has one (one tap; "Go to IRCage" when it's
  already open). "Continue on …" at the top reopens IRCage with the other
  networks that were open.
- Other networks follow under **Or use another network**, as before.

## Create account

1. **Choose a name**: the nickname and the login (the server requires them
   to be the same). Checked before anything is sent: letters, numbers and
   `_-[]{}|^`, starting with a letter, at most 32 characters. A moment after
   typing stops, the app checks whether the name is free ("ann is free." or
   "Someone already has ann") through the IRCage service (below); if that
   can't be reached, a taken name is still reported on Create.
2. **Email**: the code to confirm the account goes there. Never shown to
   anyone.
3. **Choose a password**: at least 8 characters, no spaces (the password is
   the last word of `REGISTER`). Password managers can fill
   and save it (autofill hints for new name, email and new password).
4. "By creating an account you agree to the terms of use" (linked; everyone
   has already agreed to them on first launch).
5. **Check your email**: the app says where the code went and to check spam.
   Paste the code, or the whole `/MSG NickServ VERIFY name code` line from
   the email. Codes work for 32 hours; signing in later brings this step
   back.

Clear messages for a taken name ("Someone already has the name … sign in if
it is yours"), an unusable email or password, a wrong code, and no
connection.

## Sign in

Name and password, checked with the server first (a wrong password is said
plainly). An account that was never confirmed goes to the code step.

## Forgot password?

1. **Reset your password**: the account's name, then **Email me a code**.
   An unknown name says so; an unconfirmed account goes to its sign-up code
   step. Ergo sends at most one reset email an hour per account; asking
   again within the hour goes to the next step with a note to use the code
   already sent.
2. **Choose a new password**: paste the code, or the whole
   `/MSG NickServ RESETPASS name code new_password` line from the email
   (Ergo's email asks you to type that command; the app says there's no
   need), and the new password. **Set password and sign in** sets it and
   connects. Codes work for a day.

## Sign out

**Settings → IRCage account** shows the name signed in on this device and
**Sign out** (confirmed first). It stops push notifications on this device
(the push service forgets the device, and the server is sent
`WEBPUSH UNREGISTER` while connected), closes the IRCage connection and its
chats, and forgets the name and password. The account, its rooms and its
messages stay on IRCage, which keeps it online (always-on); signing in again
picks up where it was.

## The IRCage service (no sign-in needed)

The server lets in signed-in accounts only, and NickServ won't answer before
login ("You need to register before you can use that command"). The push
relay runs on the same server, where connections need no account
(`require-sasl.exempted: localhost`), so it asks NickServ on the app's
behalf (`server/push-relay/src/account.js`, `nickserv.js`):

| Route | NickServ | Limit per address |
|---|---|---|
| `POST /v1/account/reset` `{account}` | `SENDPASS` | 10 an hour |
| `POST /v1/account/reset/confirm` `{account, code, password}` | `RESETPASS` | 20 an hour |
| `GET /v1/account/available?name=` | `INFO` | 600 an hour |

Only names that are valid nicknames, codes of letters and digits, and
passwords without spaces are passed on. Codes and passwords are never stored
or logged. Checked by hand against Ergo 2.19.1 with email on: unknown name,
sent, again within the hour, wrong code, right code (the new password logs
in, the old one doesn't), the code used twice.

## Connecting

The account name is saved in settings and the password in the device's
keychain, apart from the login used on other networks. The connection uses
the account name as nickname, SASL PLAIN over TLS (port 6697), and joins
**#ircage** and **#help** plus any favorite rooms on IRCage. Everything else
(always-on, missed messages through CHATHISTORY, read markers, background
mode) works as on any network.

## How it works

- `lib/features/ircage/data/ircage_account_service.dart`: short connections
  of their own. Sign-up sends `REGISTER <name> <email> <password>` before the
  connection completes (IRCv3 `draft/account-registration`); the code goes
  with `VERIFY <name> <code>`; sign-in is checked with SASL and dropped.
- `lib/features/ircage/data/ircage_account_help.dart`: the reset email, the
  new password and the name check, through the IRCage service.
- `lib/features/ircage/application/ircage_account.dart`: the saved account,
  the connection settings, `openIrcage` (save, add to "Continue",
  connect) and `signOutIrcage`.
- `lib/features/ircage/presentation/ircage_account_screen.dart`: the screen
  (`/ircage`, `/ircage?mode=signin`).

## Tests

- `test/features/ircage/ircage_account_service_test.dart`: the service
  against a pretend server that answers like Ergo.
- `test/features/ircage/ircage_sign_up_test.dart`: the screens: create,
  wrong and right code, taken name, the name check while typing, sign in,
  one-tap Continue, unconfirmed account, forgot password, sign out.
- `server/push-relay/test/account.test.js`: the service's routes (what each
  NickServ answer means, what is refused before it reaches NickServ, limits)
  and its IRC connection.
- `test/integration/ergo_server_test.dart`: the same service against the
  real Ergo config (`tool/ergo_test_server.sh`), in CI.
