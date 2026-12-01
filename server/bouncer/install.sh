#!/bin/bash
# Installs or updates the bouncer on a server of its own: Ubuntu 24.04, ARM
# or x86 (docs/bouncer-server.md). Safe to run again; it keeps the answers,
# the database and who's switched off.
#
#   sudo ./install.sh
#
#   - soju with IRCage's patches (server/soju/patches), built from source
#   - PostgreSQL, for people, networks and history
#   - a login check that asks the push relay on the other server
#   - an IPv6 address and a uid for each person; ident on port 113
#   - firewall, nightly backup, alerts by email
set -euo pipefail
SOJU_VERSION=0.11.1
SOJU_COMMIT=7690ac91c9da6874796b822a47160dba3fc39dcb
GO_VERSION=1.26.11
GO_SHA256_amd64=9849f4e04ee35303714e34fbc3ac8ab44ea3e448a95aa182f91e3b9b79c710ec
GO_SHA256_arm64=6c2f29b458b5add0835f18b776f69c8881a6d88428f1484a6da55755e620757e

[ "$(id -u)" = 0 ] || { echo "Run as root: sudo ./install.sh" >&2; exit 1; }
. /etc/os-release
[ "$ID" = ubuntu ] || { echo "For Ubuntu; this is $ID." >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"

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

# Answers from last time (the environment wins).
for f in /etc/ircage-bouncer/install.env /etc/ircage-bouncer/alerts.env; do
  [ -f "$f" ] || continue
  while IFS= read -r name; do
    [ -n "${!name:-}" ] || printf -v "$name" '%s' "$(. "$f" && printf '%s' "${!name}")"
  done < <(sed -n 's/^\([A-Z0-9_]*\)=.*/\1/p' "$f")
done
BOUNCER_DOMAIN="${BOUNCER_DOMAIN:-bouncer.ircage.com}"
POOL_DOMAIN="${POOL_DOMAIN:-p1.ircage.com}"
RELAY="${RELAY:-https://push.ircage.com}"
# TEST_INSTALL=1 (CI): a certificate of its own, and no email.
TEST_INSTALL="${TEST_INSTALL:-}"
ask PUBLIC_IPV4 "This server's public IPv4 address"
ask BOUNCER_IPV6_RANGE "The users' IPv6 range (such as 2603:c020:4023:c901:1::/80)"
python3 - "$PUBLIC_IPV4" "$BOUNCER_IPV6_RANGE" <<'PY'
import ipaddress, sys
try:
    ipaddress.IPv4Address(sys.argv[1])
    n = ipaddress.IPv6Network(sys.argv[2])
    assert n.prefixlen <= 112
except (ValueError, AssertionError) as e:
    sys.exit(f"Not an address and a range (such as 203.0.113.5 and 2603:c020:4023:c901:1::/80): {e}")
PY
if [ -z "$TEST_INSTALL" ]; then
  ask LE_EMAIL "Email for Let's Encrypt notices"
  ask SMTP_HOST "SMTP server for alerts (smtp.resend.com)"
  ask SMTP_USERNAME "SMTP user name (resend, for Resend)"
  ask SMTP_PASSWORD "SMTP password or API key" secret
  ask ALERT_TO "Send alerts to"
fi
install -d -m 755 /etc/ircage-bouncer
if [ ! -s /etc/ircage-bouncer/secret ]; then
  ask BOUNCER_SECRET "The bouncer secret (on the Google server: sudo cat /etc/ircage-push/bouncer-secret)" secret
  [ "${#BOUNCER_SECRET}" -ge 32 ] || { echo "That's too short to be the secret." >&2; exit 1; }
  (umask 077 && printf '%s\n' "$BOUNCER_SECRET" >/etc/ircage-bouncer/secret)
fi
printf '%s=%q\n' BOUNCER_DOMAIN "$BOUNCER_DOMAIN" POOL_DOMAIN "$POOL_DOMAIN" RELAY "$RELAY" \
  PUBLIC_IPV4 "$PUBLIC_IPV4" BOUNCER_IPV6_RANGE "$BOUNCER_IPV6_RANGE" LE_EMAIL "${LE_EMAIL:-}" \
  >/etc/ircage-bouncer/install.env

echo "== Packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q curl ca-certificates certbot git make nodejs postgresql iptables \
  unattended-upgrades cron python3 openssl >/dev/null

if ! swapon --show | grep -q . && [ -z "$TEST_INSTALL" ]; then
  echo "== Swap (2 GB)"
  fallocate -l 2G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile >/dev/null
  swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >>/etc/fstab
fi

echo "== PostgreSQL"
PGCONF=$(find /etc/postgresql -mindepth 2 -maxdepth 2 -type d -name main | sort -V | tail -1)
[ -n "$PGCONF" ] || { echo "PostgreSQL has no cluster" >&2; exit 1; }
MEM_MB=$(free -m | awk '/^Mem:/ { print $2 }')
cat >"$PGCONF/conf.d/ircage.conf" <<PGEOF
# The bouncer's (docs/bouncer-server.md). A quarter of the memory as cache.
shared_buffers = $((MEM_MB / 4))MB
effective_cache_size = $((MEM_MB / 2))MB
max_connections = 60
listen_addresses = 'localhost'
# Messages are stored one by one; a crash of the whole machine can lose the
# last moment of history, never damage the database.
synchronous_commit = off
PGEOF
systemctl enable postgresql >/dev/null 2>&1
systemctl restart postgresql
id soju >/dev/null 2>&1 || useradd --system --home /nonexistent --shell /usr/sbin/nologin soju
pg() { (cd / && runuser -u postgres -- psql -XAtq "$@"); }
[ "$(pg -c "SELECT 1 FROM pg_roles WHERE rolname = 'soju'")" = 1 ] || (cd / && runuser -u postgres -- createuser soju)
[ "$(pg -c "SELECT 1 FROM pg_database WHERE datname = 'soju'")" = 1 ] || (cd / && runuser -u postgres -- createdb -O soju soju)

echo "== soju $SOJU_VERSION with IRCage's patches"
WANT="$SOJU_VERSION $(cat "$HERE"/../soju/patches/*.patch | sha256sum | cut -c1-16)"
if [ "$(cat /usr/local/lib/soju-version 2>/dev/null)" != "$WANT" ]; then
  case "$(uname -m)" in
    x86_64) ARCH=amd64 ;;
    aarch64) ARCH=arm64 ;;
    *) echo "No build for $(uname -m)" >&2; exit 1 ;;
  esac
  SUM=GO_SHA256_$ARCH
  rm -rf /var/tmp/ircage-soju.*
  TMP=$(mktemp -d -p /var/tmp ircage-soju.XXXXXX)
  curl -fsSL -o "$TMP/go.tar.gz" "https://go.dev/dl/go$GO_VERSION.linux-$ARCH.tar.gz"
  echo "${!SUM}  $TMP/go.tar.gz" | sha256sum -c - >/dev/null
  tar -xzf "$TMP/go.tar.gz" -C "$TMP"
  git -c advice.detachedHead=false clone -q --depth 1 --branch "v$SOJU_VERSION" https://codeberg.org/emersion/soju.git "$TMP/soju"
  [ "$(git -C "$TMP/soju" rev-parse HEAD)" = "$SOJU_COMMIT" ] ||
    { echo "soju v$SOJU_VERSION isn't commit $SOJU_COMMIT" >&2; exit 1; }
  (
    cd "$TMP/soju"
    git apply "$HERE"/../soju/patches/*.patch
    export PATH="$TMP/go/bin:$PATH" GOPATH="$TMP/gopath" GOCACHE="$TMP/gocache" GOTOOLCHAIN=local CGO_ENABLED=0
    go test ./identd . >/dev/null
    GOFLAGS=-tags=nosqlite make soju >/dev/null
  )
  install -m 755 "$TMP/soju/soju" "$TMP/soju/sojuctl" "$TMP/soju/sojudb" /usr/local/bin/
  echo "$WANT" >/usr/local/lib/soju-version
  rm -rf "$TMP"
fi

echo "== Login check"
id ircage-login >/dev/null 2>&1 || useradd --system --home /nonexistent --shell /usr/sbin/nologin ircage-login
chown root:ircage-login /etc/ircage-bouncer/secret
chmod 640 /etc/ircage-bouncer/secret
[ -f /etc/ircage-bouncer/blocked ] ||
  printf '# Accounts switched off with ircage-bouncer off, one per line.\n' >/etc/ircage-bouncer/blocked
chown root:ircage-login /etc/ircage-bouncer/blocked
chmod 640 /etc/ircage-bouncer/blocked
printf 'RELAY=%s\nBOUNCER_IPV6_RANGE=%s\n' "$RELAY" "$BOUNCER_IPV6_RANGE" >/etc/ircage-bouncer/bouncer.env
install -d -m 755 /opt/ircage-bouncer
install -m 644 "$HERE/package.json" "$HERE/login.js" "$HERE/people.js" "$HERE/../push-relay/src/bouncer.js" /opt/ircage-bouncer/
install -m 755 "$HERE/ircage-bouncer.js" /opt/ircage-bouncer/
cat >/usr/local/bin/ircage-bouncer <<'WEOF'
#!/bin/sh
set -a
. /etc/ircage-bouncer/bouncer.env
cd /
exec /usr/bin/node /opt/ircage-bouncer/ircage-bouncer.js "$@"
WEOF
chmod 755 /usr/local/bin/ircage-bouncer

echo "== Firewall and addresses"
install -m 755 "$HERE/ircage-bouncer-firewall" "$HERE/../soju/ircage-soju-firewall" /usr/local/sbin/
sed "s|@IPV6_RANGE@|$BOUNCER_IPV6_RANGE|g" "$HERE/../soju/ircage-ipv6-range.service" >/etc/systemd/system/ircage-ipv6-range.service
cp "$HERE/ircage-bouncer-firewall.service" "$HERE/ircage-bouncer-login.service" "$HERE/soju.service" /etc/systemd/system/
systemctl daemon-reload
systemctl enable ircage-bouncer-firewall ircage-ipv6-range ircage-bouncer-login soju >/dev/null 2>&1
systemctl restart ircage-bouncer-firewall ircage-ipv6-range ircage-bouncer-login

echo "== Certificate"
install -d -m 755 /etc/soju /etc/soju/tls
if [ -n "$TEST_INSTALL" ]; then
  [ -f /etc/soju/tls/privkey.pem ] ||
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=$BOUNCER_DOMAIN" \
      -keyout /etc/soju/tls/privkey.pem -out /etc/soju/tls/fullchain.pem 2>/dev/null
  chown root:soju /etc/soju/tls/*.pem
  chmod 640 /etc/soju/tls/*.pem
else
  # For the names that point here already: p1 first; bouncer.ircage.com
  # stays on the Google server until Always on moves.
  NAMES=()
  for n in "$POOL_DOMAIN" "$BOUNCER_DOMAIN"; do
    if getent ahostsv4 "$n" | grep -q "^$PUBLIC_IPV4 "; then NAMES+=(-d "$n"); else echo "Note: $n doesn't point to $PUBLIC_IPV4 yet."; fi
  done
  [ "${#NAMES[@]}" -gt 0 ] || { echo "Add the DNS record for $POOL_DOMAIN, then run this again." >&2; exit 1; }
  certbot certonly --standalone --non-interactive --agree-tos -m "$LE_EMAIL" \
    --cert-name ircage-bouncer --expand --keep-until-expiring "${NAMES[@]}" >/dev/null
  HOOK=/etc/letsencrypt/renewal-hooks/deploy/soju.sh
  cat >"$HOOK" <<'HOOKEOF'
#!/bin/sh
# Copies the renewed certificate where soju reads it, then reloads soju.
install -m 640 -o root -g soju /etc/letsencrypt/live/ircage-bouncer/fullchain.pem /etc/soju/tls/fullchain.pem
install -m 640 -o root -g soju /etc/letsencrypt/live/ircage-bouncer/privkey.pem /etc/soju/tls/privkey.pem
systemctl reload soju 2>/dev/null || true
HOOKEOF
  chmod 755 "$HOOK"
  "$HOOK"
fi

echo "== soju"
sed -e "s|@DOMAIN@|$BOUNCER_DOMAIN|g" -e "s|@IPV6_RANGE@|$BOUNCER_IPV6_RANGE|g" "$HERE/config.in" >/etc/soju/config
chown root:soju /etc/soju/config
chmod 640 /etc/soju/config
systemctl restart soju

echo "== Backups and alerts"
install -m 755 "$HERE/ircage-bouncer-backup" "$HERE/ircage-bouncer-alerts" /usr/local/bin/
{
  echo "# IRCage bouncer: limits, backup, alerts (server/bouncer/install.sh)."
  echo "*/5 * * * * root /usr/local/bin/ircage-bouncer limits 2>&1 | logger -t ircage-bouncer"
  echo "30 3 * * * root /usr/local/bin/ircage-bouncer-backup 2>&1 | logger -t ircage-bouncer"
  [ -n "$TEST_INSTALL" ] || echo "*/15 * * * * root /usr/local/bin/ircage-bouncer-alerts 2>&1 | logger -t ircage-bouncer"
} >/etc/cron.d/ircage-bouncer
if [ -z "$TEST_INSTALL" ]; then
  (umask 077 && printf '%s=%q\n' SMTP_HOST "$SMTP_HOST" SMTP_USERNAME "$SMTP_USERNAME" SMTP_PASSWORD "$SMTP_PASSWORD" \
    ALERT_FROM "noreply@${BOUNCER_DOMAIN#*.}" ALERT_TO "$ALERT_TO" >/etc/ircage-bouncer/alerts.env)
  chmod 600 /etc/ircage-bouncer/alerts.env
fi

for _ in $(seq 20); do
  [ -S /run/soju/admin ] && break
  sleep 1
done
systemctl is-active --quiet soju || { echo "soju didn't start; see: journalctl -u soju -n 50" >&2; exit 1; }
echo
echo "Done. soju $SOJU_VERSION on port 6698, ident on 113, people from $BOUNCER_IPV6_RANGE."
# Is the secret right? An empty login is refused (403) by a relay that knows it.
CODE=$(curl -s -o /dev/null -w '%{http_code}' -X POST -u ' : ' http://127.0.0.1:8090/v1/soju-auth || true)
[ "$CODE" = 403 ] && echo "Login check: the relay answers." ||
  echo "Login check: $CODE. Update the Google server first, and check the secret (journalctl -u ircage-bouncer-login)."
echo "Who is uid1: sudo ircage-bouncer who uid1"
