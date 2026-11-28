#!/bin/bash
# Runs IRCage's own Ergo config (server/irc/ircd.yaml) on this computer, for
# the integration tests in test/integration/ and for trying the app against
# it. It listens on 127.0.0.1:${ERGO_TEST_PORT:-16667} without TLS, sends no
# email, and keeps its data in a throwaway folder.
#
#   tool/ergo_test_server.sh             run in the foreground (Ctrl-C stops)
#   ERGO_TEST_PORT=16668 tool/ergo_test_server.sh
#
# Then, in another terminal:
#   IRCAGE_ERGO_PORT=16667 flutter test test/integration
#
# The Ergo release is downloaded once (checksum checked) into
# ${ERGO_CACHE:-~/.cache/ircage-ergo}. The operator login is admin / testoper.
set -euo pipefail

ERGO_VERSION=2.19.1
PORT="${ERGO_TEST_PORT:-16667}"
CACHE="${ERGO_CACHE:-$HOME/.cache/ircage-ergo}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${ERGO_TEST_DIR:-$(mktemp -d -t ircage-ergo.XXXXXX)}"

case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) PLATFORM=macos-arm64 ;;
  Darwin-x86_64) PLATFORM=macos-x86_64 ;;
  Linux-x86_64) PLATFORM=linux-x86_64 ;;
  Linux-aarch64) PLATFORM=linux-arm64 ;;
  *) echo "No Ergo build for $(uname -s) $(uname -m)" >&2; exit 1 ;;
esac

NAME="ergo-$ERGO_VERSION-$PLATFORM"
ERGO="$CACHE/$NAME/ergo"
if [ ! -x "$ERGO" ]; then
  mkdir -p "$CACHE"
  BASE="https://github.com/ergochat/ergo/releases/download/v$ERGO_VERSION"
  curl -fsSL -o "$CACHE/$NAME.tar.gz" "$BASE/$NAME.tar.gz"
  curl -fsSL -o "$CACHE/checksums.txt" "$BASE/ergo-$ERGO_VERSION-checksums.txt"
  (cd "$CACHE" && grep " $NAME.tar.gz\$" checksums.txt | shasum -a 256 -c -)
  tar -xzf "$CACHE/$NAME.tar.gz" -C "$CACHE"
fi

# The production config, with its listener block (between the BEGIN/END
# markers) swapped for one plaintext port on loopback, and /var/lib/ergo/
# (the data folder) moved into $WORK/data.
mkdir -p "$WORK/conf" "$WORK/data"
awk -v port="$PORT" '
  /# BEGIN IRCage listeners/ { print "        \"127.0.0.1:" port "\":"; skip = 1; next }
  /# END IRCage listeners/ { skip = 0; next }
  !skip { print }
' "$ROOT/server/irc/ircd.yaml" | sed "s|/var/lib/ergo/|$WORK/data/|g" > "$WORK/conf/ircd.yaml"
cp "$ROOT/server/irc/ircd.motd" "$WORK/conf/"
# Like the server's systemd service, Ergo may only write to its data
# folder: a relative path that writes next to the config fails here too.
chmod 555 "$WORK/conf"

# Test-only settings, applied over the config by Ergo itself.
export ERGO__ACCOUNTS__REGISTRATION__EMAIL_VERIFICATION__ENABLED=false
export ERGO__LANGUAGES__PATH="$CACHE/$NAME/languages"
# Tests connect from localhost, which production exempts from logging in
# (for local services); here everyone must log in.
export ERGO__ACCOUNTS__REQUIRE_SASL__EXEMPTED='[]'
# Tests sign up many accounts within minutes, often on the same server.
export ERGO__ACCOUNTS__REGISTRATION__THROTTLING='{"enabled": false}'
# bcrypt hash of "testoper".
export ERGO__OPERS__ADMIN__PASSWORD='$2a$04$kP9Lrhiho2UTyzruHnI5T.zNxOI1aGJmWVOmAC3WqP3BU8MXECVua'

cd "$WORK/conf"
"$ERGO" initdb --conf ircd.yaml --quiet
echo "Ergo $ERGO_VERSION on 127.0.0.1:$PORT (data in $WORK)"
exec "$ERGO" run --conf ircd.yaml --quiet
