#!/bin/bash
# Sets up IRCage's IRC network (Ergo) on a fresh Debian 12 server, such as
# the Google Cloud e2-micro in docs/server.md. Run it as root from this
# folder, after copying the folder to the server:
#
#   sudo ./install.sh
#
# It asks for anything it needs (or reads it from the environment, see
# below), and can be run again: it updates Ergo and the config, keeping the
# data, the operator password and the API token.
#
# What it does:
#   - adds 1 GB of swap (the e2-micro has 1 GB of memory)
#   - installs Ergo $ERGO_VERSION (checksum checked) in /opt/ergo, data in
#     /var/lib/ergo, as the systemd service `ergo`
#   - gets a Let's Encrypt certificate for $DOMAIN (renewed automatically;
#     Ergo reloads it)
#   - firewall: SSH, 80 (certificate renewals), 443 (push relay, later), 6697
#   - nightly backups (7 days kept) and email alerts for memory, disk,
#     traffic and Ergo stopping
#   - the push relay (server/push-relay) on https://$PUSH_DOMAIN, as the
#     systemd service `ircage-push`; it sends pushes once the Firebase key
#     is at /etc/ircage-push/firebase-service-account.json (docs/push.md)
#   - the bouncer trial: soju $SOJU_VERSION on port 6698 as the service
#     `soju`, logins checked against IRCage accounts, each user on their own
#     IPv6 address (docs/bouncer-trial.md)
#
# Settings (environment variables; asked for when missing):
#   DOMAIN            irc.ircage.com
#   LE_EMAIL          address for Let's Encrypt expiry notices
#   SMTP_HOST         smtp.resend.com, or email-smtp.<region>.amazonaws.com
#   SMTP_USERNAME     resend (Resend), or the SES SMTP user name
#   SMTP_PASSWORD     the API key (Resend) or SES SMTP password
#   ALERT_TO          where alerts go (your own address)
#   OPER_PASSWORD     password for /OPER admin (only asked the first time)
#   SSH_FROM          optional: only allow SSH from this address or range
#   BOUNCER_DOMAIN    optional: the bouncer's name (bouncer.<domain>)
#   BOUNCER_IPV6_RANGE optional: the IPv6 range for bouncer users (found
#                     from Google Cloud's metadata otherwise)
set -euo pipefail

ERGO_VERSION=2.19.1
# The bouncer trial: soju, built with this Go (checksum from go.dev/dl).
SOJU_VERSION=0.11.1
SOJU_COMMIT=7690ac91c9da6874796b822a47160dba3fc39dcb
GO_VERSION=1.26.11
GO_SHA256=9849f4e04ee35303714e34fbc3ac8ab44ea3e448a95aa182f91e3b9b79c710ec
HERE="$(cd "$(dirname "$0")" && pwd)"

if [ "$(id -u)" -ne 0 ]; then
  echo "Run this as root: sudo $0" >&2
  exit 1
fi
. /etc/os-release
if [ "${ID:-}" != debian ]; then
  echo "This script is for Debian (found ${PRETTY_NAME:-unknown})." >&2
  exit 1
fi

ask() { # variable, prompt, [secret]
  local name=$1 prompt=$2 value="${!1:-}"
  while [ -z "$value" ]; do
    if [ "${3:-}" = secret ]; then
      read -r -s -p "$prompt: " value
      echo
    else
      read -r -p "$prompt: " value
    fi
  done
  printf -v "$name" '%s' "$value"
}

DOMAIN="${DOMAIN:-irc.ircage.com}"
PUSH_DOMAIN="${PUSH_DOMAIN:-push.${DOMAIN#*.}}"
# The bouncer has a name of its own: the app keys networks by host name and
# treats irc.ircage.com as IRCage's own server.
BOUNCER_DOMAIN="${BOUNCER_DOMAIN:-bouncer.${DOMAIN#*.}}"
# Running again: reuse the answers from last time (the environment wins).
if [ -f /etc/ircage/alerts.env ]; then
  saved() { (. /etc/ircage/alerts.env && printf '%s' "${!1:-}"); }
  SMTP_HOST="${SMTP_HOST:-$(saved SMTP_HOST)}"
  SMTP_USERNAME="${SMTP_USERNAME:-$(saved SMTP_USERNAME)}"
  SMTP_PASSWORD="${SMTP_PASSWORD:-$(saved SMTP_PASSWORD)}"
  ALERT_TO="${ALERT_TO:-$(saved ALERT_TO)}"
fi
# Only needed for the first certificate.
[ -d "/etc/letsencrypt/live/$DOMAIN" ] && [ -d "/etc/letsencrypt/live/$PUSH_DOMAIN" ] ||
  ask LE_EMAIL "Email for Let's Encrypt notices"
ask SMTP_HOST "SMTP server (smtp.resend.com or your SES endpoint)"
ask SMTP_USERNAME "SMTP user name (resend, for Resend)"
ask SMTP_PASSWORD "SMTP password or API key" secret
ask ALERT_TO "Send server alerts to"
# The operator password hash and API token are made once and kept here.
SECRETS=/etc/ircage/ergo-secrets.env
FIRST_INSTALL=false
[ -f "$SECRETS" ] || FIRST_INSTALL=true
if $FIRST_INSTALL; then
  ask OPER_PASSWORD "Choose the IRC operator password (for /OPER admin)" secret
fi

echo "== Packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q curl ca-certificates certbot sqlite3 ufw vnstat \
  unattended-upgrades cron python3 nodejs

echo "== Swap (1 GB)"
if ! swapon --show | grep -q /swapfile; then
  fallocate -l 1G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile >/dev/null
  swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >>/etc/fstab
fi

echo "== Ergo $ERGO_VERSION"
id ergo >/dev/null 2>&1 || useradd --system --home /var/lib/ergo --shell /usr/sbin/nologin ergo
install -d -o ergo -g ergo -m 750 /var/lib/ergo
install -d -m 755 /opt/ergo /opt/ergo/tls
case "$(uname -m)" in
  x86_64) ARCH=linux-x86_64 ;;
  aarch64) ARCH=linux-arm64 ;;
  *) echo "No Ergo build for $(uname -m)" >&2; exit 1 ;;
esac
NAME="ergo-$ERGO_VERSION-$ARCH"
TMP=$(mktemp -d)
BASE="https://github.com/ergochat/ergo/releases/download/v$ERGO_VERSION"
curl -fsSL -o "$TMP/$NAME.tar.gz" "$BASE/$NAME.tar.gz"
curl -fsSL -o "$TMP/checksums.txt" "$BASE/ergo-$ERGO_VERSION-checksums.txt"
(cd "$TMP" && grep " $NAME.tar.gz\$" checksums.txt | sha256sum -c -)
tar -xzf "$TMP/$NAME.tar.gz" -C "$TMP"
install -m 755 "$TMP/$NAME/ergo" /opt/ergo/ergo
rm -rf /opt/ergo/languages
cp -r "$TMP/$NAME/languages" /opt/ergo/languages
rm -rf "$TMP"

echo "== Config"
install -d -m 700 /etc/ircage
if $FIRST_INSTALL; then
  OPER_HASH=$(printf '%s\n%s\n' "$OPER_PASSWORD" "$OPER_PASSWORD" |
    /opt/ergo/ergo genpasswd --quiet 2>/dev/null | tail -1)
  API_TOKEN=$(/opt/ergo/ergo gentoken)
  printf 'OPER_HASH=%q\nAPI_TOKEN=%q\n' "$OPER_HASH" "$API_TOKEN" >"$SECRETS"
  chmod 600 "$SECRETS"
fi
. "$SECRETS"
# Fill in the @...@ values (passed through the environment, so any
# characters are safe) and the domain.
OPER_HASH="$OPER_HASH" API_TOKEN="$API_TOKEN" SMTP_HOST="$SMTP_HOST" \
  SMTP_USERNAME="$SMTP_USERNAME" SMTP_PASSWORD="$SMTP_PASSWORD" DOMAIN="$DOMAIN" \
  python3 - "$HERE/ircd.yaml" /opt/ergo/ircd.yaml <<'PY'
import os, sys
s = open(sys.argv[1]).read()
names = {"@OPER_PASSWORD_HASH@": "OPER_HASH", "@API_TOKEN@": "API_TOKEN",
         "@SMTP_HOST@": "SMTP_HOST", "@SMTP_USERNAME@": "SMTP_USERNAME",
         "@SMTP_PASSWORD@": "SMTP_PASSWORD"}
for placeholder, name in names.items():
    value = os.environ.get(name, "")
    if not value:
        sys.exit(f"Missing a value for {placeholder}")
    # Every placeholder sits inside "double quotes" in the YAML.
    s = s.replace(placeholder, value.replace("\\", "\\\\").replace('"', '\\"'))
s = s.replace("irc.ircage.com", os.environ["DOMAIN"])
open(sys.argv[2], "w").write(s)
PY
cp "$HERE/ircd.motd" /opt/ergo/ircd.motd
chown root:ergo /opt/ergo/ircd.yaml
chmod 640 /opt/ergo/ircd.yaml

echo "== Firewall"
ufw --force reset >/dev/null
ufw default deny incoming >/dev/null
ufw default allow outgoing >/dev/null
if [ -n "${SSH_FROM:-}" ]; then
  ufw allow from "$SSH_FROM" to any port 22 proto tcp >/dev/null
else
  ufw allow 22/tcp >/dev/null
fi
ufw allow 80/tcp >/dev/null
ufw allow 443/tcp >/dev/null
ufw allow 6697/tcp >/dev/null
ufw allow 6698/tcp >/dev/null
ufw --force enable >/dev/null

echo "== Certificate for $DOMAIN"
HOOK=/etc/letsencrypt/renewal-hooks/deploy/ergo.sh
mkdir -p "$(dirname "$HOOK")"
cat >"$HOOK" <<HOOKEOF
#!/bin/sh
# Copies the renewed certificate where Ergo reads it, then reloads Ergo.
install -m 640 -o root -g ergo /etc/letsencrypt/live/$DOMAIN/fullchain.pem /opt/ergo/tls/fullchain.pem
install -m 640 -o root -g ergo /etc/letsencrypt/live/$DOMAIN/privkey.pem /opt/ergo/tls/privkey.pem
systemctl reload ergo 2>/dev/null || true
HOOKEOF
chmod 755 "$HOOK"
if [ ! -d "/etc/letsencrypt/live/$DOMAIN" ]; then
  certbot certonly --standalone --non-interactive --agree-tos \
    -m "$LE_EMAIL" -d "$DOMAIN"
fi
RENEWED_DOMAINS="$DOMAIN" "$HOOK"

echo "== Service"
cp "$HERE/ergo.service" /etc/systemd/system/ergo.service
systemctl daemon-reload
if [ ! -f /var/lib/ergo/ircd.db ]; then
  (cd /opt/ergo && runuser -u ergo -- /opt/ergo/ergo initdb --conf /opt/ergo/ircd.yaml --quiet)
fi
systemctl enable ergo >/dev/null
systemctl restart ergo

echo "== Push relay on $PUSH_DOMAIN"
id ircage-push >/dev/null 2>&1 ||
  useradd --system --home /var/lib/ircage-push --shell /usr/sbin/nologin ircage-push
install -d -o ircage-push -g ircage-push -m 750 /var/lib/ircage-push
# The Firebase key lives here, readable by the relay only.
install -d -o root -g ircage-push -m 750 /etc/ircage-push
FIREBASE_KEY=/etc/ircage-push/firebase-service-account.json
if [ -f "$FIREBASE_KEY" ]; then
  chown root:ircage-push "$FIREBASE_KEY"
  chmod 640 "$FIREBASE_KEY"
fi
rm -rf /opt/ircage-push
install -d -m 755 /opt/ircage-push /opt/ircage-push/tls
cp -r "$HERE/../push-relay/server.js" "$HERE/../push-relay/src" "$HERE/../push-relay/package.json" \
  "$HERE/../push-relay/bouncer-networks.js" /opt/ircage-push/
# The networks the app lists and the bouncer offers; re-pinned
# fingerprints and refreshed user counts stay in /etc/ircage-push
# (bouncer-pins.json, network-users.json), which this never touches.
cp "$HERE/../soju/networks.json" /opt/ircage-push/bouncer-networks.json
chmod 755 /opt/ircage-push/bouncer-networks.js
ln -sf /opt/ircage-push/bouncer-networks.js /usr/local/bin/ircage-bouncer-networks
PUSH_HOOK=/etc/letsencrypt/renewal-hooks/deploy/ircage-push.sh
cat >"$PUSH_HOOK" <<HOOKEOF
#!/bin/sh
# Copies the push relay's renewed certificate, then restarts it.
install -m 640 -o root -g ircage-push /etc/letsencrypt/live/$PUSH_DOMAIN/fullchain.pem /opt/ircage-push/tls/fullchain.pem
install -m 640 -o root -g ircage-push /etc/letsencrypt/live/$PUSH_DOMAIN/privkey.pem /opt/ircage-push/tls/privkey.pem
systemctl restart ircage-push 2>/dev/null || true
HOOKEOF
chmod 755 "$PUSH_HOOK"
if [ ! -d "/etc/letsencrypt/live/$PUSH_DOMAIN" ]; then
  certbot certonly --standalone --non-interactive --agree-tos \
    -m "$LE_EMAIL" -d "$PUSH_DOMAIN"
fi
"$PUSH_HOOK"
# The IRC server's VAPID public key, from its ISUPPORT (VAPID=...), over
# the loopback port (local connections need no account). Only pushes
# signed with it are accepted.
VAPID_KEY=""
for _ in 1 2 3 4 5; do
  VAPID_KEY=$(python3 - <<'PY' || true
import socket, re
s = socket.create_connection(("127.0.0.1", 6667), timeout=5)
s.sendall(b"NICK vapidcheck\r\nUSER v 0 * :v\r\n")
data = b""
while b" 376 " not in data and b" 422 " not in data:
    chunk = s.recv(4096)
    if not chunk:
        break
    data += chunk
s.sendall(b"QUIT\r\n")
m = re.search(rb" VAPID=([A-Za-z0-9_-]+)", data)
print(m.group(1).decode() if m else "")
PY
)
  [ -n "$VAPID_KEY" ] && break
  sleep 2
done
if [ -z "$VAPID_KEY" ]; then
  echo "Couldn't read the IRC server's VAPID key; is Ergo running?" >&2
  exit 1
fi
printf 'PUBLIC_URL=%q\nNETWORK=%q\nVAPID_KEYS=%q\nTLS_CERT=%q\nTLS_KEY=%q\nPORT=443\nSTORE=%q\nFIREBASE_KEY=%q\n' \
  "https://$PUSH_DOMAIN" "$DOMAIN" "$VAPID_KEY" /opt/ircage-push/tls/fullchain.pem \
  /opt/ircage-push/tls/privkey.pem /var/lib/ircage-push/subscriptions.json \
  "$FIREBASE_KEY" >/etc/ircage/push.env
chmod 644 /etc/ircage/push.env
cp "$HERE/../push-relay/ircage-push.service" /etc/systemd/system/ircage-push.service
systemctl daemon-reload
systemctl enable ircage-push >/dev/null
systemctl restart ircage-push
[ -f "$FIREBASE_KEY" ] ||
  echo "Note: no Firebase key yet; the push relay runs, but pushes wait for $FIREBASE_KEY (docs/push.md)."

echo "== Always on: the bouncer (soju $SOJU_VERSION)"
# Built from source (soju has no binary releases), with a pinned Go and
# soju's tag checked against its commit. Rebuilt only when the version
# changes.
apt-get install -y -q gcc libc6-dev libsqlite3-dev git make
id soju >/dev/null 2>&1 || useradd --system --home /var/lib/soju --shell /usr/sbin/nologin soju
install -d -o soju -g soju -m 750 /var/lib/soju
install -d -m 755 /etc/soju /etc/soju/tls
if [ "$(cat /usr/local/lib/soju-version 2>/dev/null)" != "$SOJU_VERSION" ]; then
  [ "$(uname -m)" = x86_64 ] || { echo "The soju build here is for x86_64 only" >&2; exit 1; }
  # On disk, not in /tmp: Debian 13 keeps /tmp in memory (half of the
  # e2-micro's 1 GB), and Go plus the build need about 1 GB.
  rm -rf /var/tmp/ircage-soju.*
  TMP=$(mktemp -d -p /var/tmp ircage-soju.XXXXXX)
  curl -fsSL -o "$TMP/go.tar.gz" "https://go.dev/dl/go$GO_VERSION.linux-amd64.tar.gz"
  echo "$GO_SHA256  $TMP/go.tar.gz" | sha256sum -c -
  tar -xzf "$TMP/go.tar.gz" -C "$TMP"
  git -c advice.detachedHead=false clone -q --depth 1 --branch "v$SOJU_VERSION" https://codeberg.org/emersion/soju.git "$TMP/soju"
  [ "$(git -C "$TMP/soju" rev-parse HEAD)" = "$SOJU_COMMIT" ] ||
    { echo "soju v$SOJU_VERSION isn't commit $SOJU_COMMIT" >&2; exit 1; }
  # One package at a time: the e2-micro has 1 GB of memory (and the swap).
  mkdir -p "$TMP/tmp"
  (cd "$TMP/soju" && PATH="$TMP/go/bin:$PATH" GOPATH="$TMP/gopath" GOCACHE="$TMP/gocache" \
    TMPDIR="$TMP/tmp" GOFLAGS="-tags=libsqlite3 -p=1" make soju >/dev/null)
  install -m 755 "$TMP/soju/soju" "$TMP/soju/sojuctl" "$TMP/soju/sojudb" /usr/local/bin/
  echo "$SOJU_VERSION" >/usr/local/lib/soju-version
  rm -rf "$TMP"
fi
# Its own certificate, once $BOUNCER_DOMAIN's DNS record points here (with
# the Let's Encrypt account made for the others). Until then, irc's.
if [ ! -d "/etc/letsencrypt/live/$BOUNCER_DOMAIN" ]; then
  certbot certonly --standalone --non-interactive --agree-tos -d "$BOUNCER_DOMAIN" >/dev/null 2>&1 ||
    echo "Note: no certificate for $BOUNCER_DOMAIN yet; add its DNS record and run this again (docs/bouncer-trial.md)."
fi
SOJU_CERT=$DOMAIN
[ -d "/etc/letsencrypt/live/$BOUNCER_DOMAIN" ] && SOJU_CERT=$BOUNCER_DOMAIN
SOJU_HOOK=/etc/letsencrypt/renewal-hooks/deploy/soju.sh
cat >"$SOJU_HOOK" <<HOOKEOF
#!/bin/sh
# Copies the renewed certificate for $SOJU_CERT where soju reads it, then reloads soju.
install -m 640 -o root -g soju /etc/letsencrypt/live/$SOJU_CERT/fullchain.pem /etc/soju/tls/fullchain.pem
install -m 640 -o root -g soju /etc/letsencrypt/live/$SOJU_CERT/privkey.pem /etc/soju/tls/privkey.pem
systemctl reload soju 2>/dev/null || true
HOOKEOF
chmod 755 "$SOJU_HOOK"
"$SOJU_HOOK"
# Per-user IPv6 addresses: the VM's external range (Google Cloud gives a
# /96), unless BOUNCER_IPV6_RANGE says otherwise.
if [ -z "${BOUNCER_IPV6_RANGE:-}" ]; then
  META=http://metadata.google.internal/computeMetadata/v1/instance/network-interfaces/0
  V6=$(curl -fs -H 'Metadata-Flavor: Google' "$META/external-ipv6" 2>/dev/null || true)
  V6_LEN=$(curl -fs -H 'Metadata-Flavor: Google' "$META/external-ipv6-prefix-length" 2>/dev/null || true)
  # The metadata doesn't always have them: then the VM's own global
  # address, which Google Cloud gives out as the start of a /96.
  [ -n "$V6" ] || V6=$(ip -6 -o addr show scope global 2>/dev/null | awk '{sub("/.*", "", $4); print $4; exit}')
  [ -n "$V6_LEN" ] || V6_LEN=96
  if [ -n "$V6" ]; then
    BOUNCER_IPV6_RANGE=$(python3 -c "import ipaddress,sys; print(ipaddress.ip_network(sys.argv[1], strict=False))" "$V6/$V6_LEN")
  fi
fi
if [ -n "${BOUNCER_IPV6_RANGE:-}" ]; then
  sed "s|@IPV6_RANGE@|$BOUNCER_IPV6_RANGE|g" "$HERE/../soju/ircage-ipv6-range.service" \
    >/etc/systemd/system/ircage-ipv6-range.service
  systemctl daemon-reload
  systemctl enable ircage-ipv6-range >/dev/null
  systemctl restart ircage-ipv6-range
  UPSTREAM_USER_IP="upstream-user-ip $BOUNCER_IPV6_RANGE"
else
  echo "Note: no IPv6 range found; bouncer users all share the server's address (docs/bouncer-trial.md)."
  UPSTREAM_USER_IP="# upstream-user-ip: no IPv6 range on this server"
fi
DOMAIN="$SOJU_CERT" UPSTREAM_USER_IP="$UPSTREAM_USER_IP" python3 - "$HERE/../soju/config.in" /etc/soju/config <<'PY'
import os, sys
s = open(sys.argv[1]).read()
s = s.replace("@DOMAIN@", os.environ["DOMAIN"]).replace("@UPSTREAM_USER_IP@", os.environ["UPSTREAM_USER_IP"])
open(sys.argv[2], "w").write(s)
PY
chown root:soju /etc/soju/config
chmod 640 /etc/soju/config
# How many people besides the testers may use it (docs/bouncer-trial.md);
# kept when it's there already, 0 lets in nobody new. The blocked file is
# optional, with names like the testers'.
[ -f /etc/ircage-push/bouncer-cap ] || echo 25 >/etc/ircage-push/bouncer-cap
chmod 644 /etc/ircage-push/bouncer-cap
[ -f /etc/ircage-push/bouncer-blocked ] ||
  printf '# IRCage names that may not use Always on, one per line.\n' >/etc/ircage-push/bouncer-blocked
chown root:ircage-push /etc/ircage-push/bouncer-blocked
chmod 640 /etc/ircage-push/bouncer-blocked
# Testers: one IRCage name per line (docs/bouncer-trial.md). Read by the
# push relay on every login, so editing it needs no restart.
[ -f /etc/ircage-push/bouncer-testers ] ||
  printf '# IRCage names that may use the bouncer trial, one per line.\n' >/etc/ircage-push/bouncer-testers
chown root:ircage-push /etc/ircage-push/bouncer-testers
chmod 640 /etc/ircage-push/bouncer-testers
# What the bouncer's own server proves itself with (docs/bouncer-server.md).
[ -s /etc/ircage-push/bouncer-secret ] ||
  (umask 077 && head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n' >/etc/ircage-push/bouncer-secret)
chown root:ircage-push /etc/ircage-push/bouncer-secret
chmod 640 /etc/ircage-push/bouncer-secret
apt-get install -y -q iptables
install -m 755 "$HERE/../soju/ircage-soju-firewall" /usr/local/sbin/ircage-soju-firewall
cp "$HERE/../soju/soju.service" /etc/systemd/system/soju.service
systemctl daemon-reload
systemctl enable soju >/dev/null
systemctl restart soju
# Deleted passwords are wiped, not just marked as free space.
[ "$(sqlite3 :memory: 'PRAGMA secure_delete')" != 0 ] ||
  echo "Note: this SQLite doesn't wipe what's deleted; tell the developer."
# Testers keep their three networks (soju's own limit is for everyone else).
sleep 2
/usr/local/bin/ircage-bouncer-networks limits ||
  echo "Note: couldn't set the bouncer's limits; it's tried again every 5 minutes."

echo "== Backups and alerts"
install -m 755 "$HERE/ircage-backup" /usr/local/bin/ircage-backup
install -m 755 "$HERE/ircage-alerts" /usr/local/bin/ircage-alerts
printf 'SMTP_HOST=%q\nSMTP_USERNAME=%q\nSMTP_PASSWORD=%q\nALERT_FROM=%q\nALERT_TO=%q\n' \
  "$SMTP_HOST" "$SMTP_USERNAME" "$SMTP_PASSWORD" "noreply@${DOMAIN#*.}" "$ALERT_TO" \
  >/etc/ircage/alerts.env
chmod 600 /etc/ircage/alerts.env
cat >/etc/cron.d/ircage <<'CRONEOF'
# IRCage server: nightly backup, alerts every 15 minutes.
30 3 * * * root /usr/local/bin/ircage-backup
*/15 * * * * root /usr/local/bin/ircage-alerts
# The networks the app lists: still answering, pinned certificates unchanged
# (daily), and their user counts (weekly, Sundays).
*/5 * * * * root /usr/local/bin/ircage-bouncer-networks limits 2>&1 | logger -t ircage-bouncer
20 6 * * * root /usr/local/bin/ircage-alerts bouncer-networks
40 6 * * 0 root /usr/local/bin/ircage-bouncer-networks count >/dev/null 2>&1
CRONEOF
systemctl enable --now vnstat >/dev/null

sleep 2
if systemctl is-active --quiet ergo; then
  echo
  echo "Done. $DOMAIN is running Ergo $ERGO_VERSION on port 6697."
  $FIRST_INSTALL && echo "Operator login: /OPER admin <the password you chose>"
  echo "Push relay: https://$PUSH_DOMAIN ($(systemctl is-active ircage-push))"
  echo "Always on: $SOJU_CERT:6698 ($(systemctl is-active soju)), ${BOUNCER_IPV6_RANGE:-no IPv6 range}"
  echo "Logs: journalctl -u ergo -f (and -u ircage-push)"
else
  echo "Ergo didn't start; see: journalctl -u ergo -n 50" >&2
  exit 1
fi
