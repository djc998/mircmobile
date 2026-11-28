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
   `_-[]{}|^`, starting with a letter, at most 32 characters.
2. **Email**: the code to confirm the account goes there. Never shown to
   anyone.
3. **Choose a password**: at least 8 characters. Password managers can fill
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
**Forgot password?** says to email support@ircage.com for now; resetting by
email in the app is still to do (the server refuses connections without an
account, so it needs a different route).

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
- `lib/features/ircage/application/ircage_account.dart`: the saved account,
  the connection settings, and `openIrcage` (save, add to "Continue",
  connect).
- `lib/features/ircage/presentation/ircage_account_screen.dart`: the screen
  (`/ircage`, `/ircage?mode=signin`).

## Tests

- `test/features/ircage/ircage_account_service_test.dart`: the service
  against a pretend server that answers like Ergo.
- `test/features/ircage/ircage_sign_up_test.dart`: the screens: create,
  wrong and right code, taken name, sign in, one-tap Continue, unconfirmed
  account.
- `test/integration/ergo_server_test.dart`: the same service against the
  real Ergo config (`tool/ergo_test_server.sh`), in CI.
