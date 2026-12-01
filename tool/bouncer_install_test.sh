#!/bin/bash
# Installs the bouncer (server/bouncer/install.sh) on a throwaway Ubuntu
# machine (CI) with a stand-in push relay, and checks logins, ident, who,
# off, limits, the backup, and installing again; then the load test with an
# IPv6 address per user. Needs root; changes the machine.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ "$(id -u)" = 0 ] || { echo "Run as root on Ubuntu" >&2; exit 1; }
RANGE=fd00:ca9e:0:1:1::/80
SECRET=$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')
cat >/tmp/relay.mjs <<'JS'
import http from 'node:http';
import { createBouncerServers } from '/tmp/push-relay/src/servers.js';
import { createBouncerAuth } from '/tmp/push-relay/src/bouncer.js';
const login = createBouncerAuth({
  checkLogin: async (name, password) => password === `pass-${name}`,
  places: { access: () => 'member', take: () => true },
});
const handle = createBouncerServers({ secret: () => process.env.SECRET, testers: () => new Set(['tess']), login });
http.createServer(async (req, res) => {
  const chunks = [];
  for await (const c of req) chunks.push(c);
  const url = new URL(req.url, 'http://127.0.0.1:9000');
  if (url.pathname === '/v1/bouncer/networks') {
    res.end(JSON.stringify({ networks: [{ addr: 'ircs://good.test:6697', alwaysOn: true, tls: true, ipv6: true }] }));
    return;
  }
  const body = chunks.length ? Buffer.concat(chunks) : undefined;
  const r = await handle(new Request(url, { method: req.method, headers: req.headers, body }), url);
  res.writeHead(r?.status ?? 404);
  res.end(r ? Buffer.from(await r.arrayBuffer()) : undefined);
}).listen(9000, '127.0.0.1');
JS
rm -rf /tmp/push-relay && cp -r "$ROOT/server/push-relay" /tmp/push-relay
SECRET=$SECRET node /tmp/relay.mjs &
RELAY_PID=$!
PORTS=$(sysctl -n net.ipv4.ip_local_port_range)
# The machine's own work (sending this log, in CI) needs its ports back.
trap 'kill $RELAY_PID 2>/dev/null; sysctl -q -w net.ipv4.ip_local_port_range="$PORTS"' EXIT

install() {
  TEST_INSTALL=1 RELAY=http://127.0.0.1:9000 PUBLIC_IPV4=203.0.113.5 BOUNCER_IPV6_RANGE=$RANGE \
    BOUNCER_SECRET=$SECRET "$ROOT/server/bouncer/install.sh"
}
install | tee /tmp/install.log
grep -q 'the relay answers' /tmp/install.log

# Signs in as an app does, then says each argument to BouncerServ.
cat >/tmp/signin.py <<'PY'
import base64, socket, ssl, sys, time
name, pw, *say = sys.argv[1:]
ctx = ssl.create_default_context(); ctx.check_hostname = False; ctx.verify_mode = ssl.CERT_NONE
s = ctx.wrap_socket(socket.create_connection(("127.0.0.1", 6698), 10)); s.settimeout(15)
send = lambda l: s.sendall((l + "\r\n").encode())
def until(*words):
    out = ""
    while not any(w in out for w in words):
        d = s.recv(4096).decode()
        if not d: break
        out += d
    return out
send("CAP REQ :sasl"); send(f"NICK {name}"); send("USER x 0 * :x")
until(" ACK ")
send("AUTHENTICATE PLAIN"); until("AUTHENTICATE +")
send("AUTHENTICATE " + base64.b64encode(f"\0{name}\0{pw}".encode()).decode())
if " 903 " not in until(" 903 ", " 904 ", "ERROR"): sys.exit("refused")
send("CAP END"); until(" 376 ", " 422 ")
for l in say:
    send("PRIVMSG BouncerServ :" + l); time.sleep(1)
print("in")
PY
signin() { python3 /tmp/signin.py "$@"; }
check() { echo "ok: $1"; }
fails() { if "$@" >/dev/null 2>&1; then echo "expected to fail: $*" >&2; exit 1; fi; }

signin ann pass-ann 'network create -addr ircs://good.test -name Good -nick a' 'network create -addr ircs://more.test -name More -nick a'
signin bob pass-bob 'network create -addr ircs://bad.test -name Bad -nick b'
signin tess pass-tess 'network create -addr ircs://bad.test -name Any -nick t'
fails signin ann wrong
check "logins go through the relay"

ircage-bouncer count
ircage-bouncer who ann | tee /tmp/who
UID_ANN=$(sed -n 's/^ann: \(uid[0-9]*\).*/\1/p' /tmp/who)
ircage-bouncer who "x!$UID_ANN@host" | grep -q '^ann:'
ADDR=$(sed -n 's/^ann: uid[0-9]*, \([0-9a-f:]*\).*/\1/p' /tmp/who)
ircage-bouncer who "$ADDR" | grep -q '^ann:'
grep -q 'Good' /tmp/who; ! grep -q 'More' /tmp/who
check "who, and one network each"

ircage-bouncer limits | tee /tmp/limits
grep -q 'user run bob network update Bad -enabled false' /tmp/limits
grep -q 'user update tess -max-networks 3' /tmp/limits
! grep -q 'ann\|Any' /tmp/limits
[ -z "$(ircage-bouncer limits)" ]
check "limits"

ircage-bouncer off "$UID_ANN"
fails signin ann pass-ann
ircage-bouncer who ann | grep -q 'switched off'
signin bob pass-bob
ircage-bouncer on ann
signin ann pass-ann
# Not SQL.
fails ircage-bouncer who "x'; DROP TABLE \"User\"; --"
ircage-bouncer who ann >/dev/null
check "off and on"

# Ident answers on every user's address, and refuses what it doesn't know.
for host in 127.0.0.1 "$ADDR"; do
  python3 - "$host" <<'PY'
import socket, sys
s = socket.create_connection((sys.argv[1], 113), 5); s.sendall(b"1234, 6697\r\n")
assert b"NO-USER" in s.recv(200)
PY
done
check "ident"

# Numbers aren't used again.
sojuctl user delete bob $(sojuctl user delete bob 2>&1 | grep -oE '[0-9a-f]{6,}' | tail -1) >/dev/null
signin cat pass-cat
[ "$(ircage-bouncer who cat | sed -n 's/^cat: uid\([0-9]*\).*/\1/p')" -gt 3 ]
fails ircage-bouncer who uid2
check "numbers aren't used again"

/usr/local/bin/ircage-bouncer-backup
[ "$(stat -c %a /var/backups/ircage-bouncer/soju-*.dump)" = 600 ]
check "backup"

BEFORE=$(cat /etc/ircage-bouncer/secret)
install >/dev/null
[ "$(cat /etc/ircage-bouncer/secret)" = "$BEFORE" ]
signin ann pass-ann
[ "$(iptables -S INPUT | grep -c IRCAGE-IN)" = 1 ]
[ "$(ip6tables -S INPUT | grep -c IRCAGE-IN)" = 1 ]
check "installing again keeps everything"

# The load test as an ordinary user, with few port numbers, so that people
# share them.
systemctl stop soju
RUNNER=${SUDO_USER:-nobody}
(cd / && runuser -u postgres -- createuser "$RUNNER" && runuser -u postgres -- createdb -O "$RUNNER" load)
sysctl -q -w net.ipv4.ip_local_port_range="20000 20300"
ip -6 addr add fd00:ca9e:9::1/128 dev lo
sysctl -q -w net.ipv6.ip_nonlocal_bind=1
ip -6 route replace local fd00:ca9e:0:2:1::/80 dev lo
runuser -u "$RUNNER" -- python3 "$ROOT/tool/bouncer_load/run.py" --soju /usr/local/bin --users 300 \
  --pg "host=/var/run/postgresql dbname=load user=$RUNNER sslmode=disable" \
  --range fd00:ca9e:0:2:1::/80 --host fd00:ca9e:9::1
