#!/bin/bash
# Checks server/soju/ircage-soju-firewall on a throwaway Linux machine (CI):
# what the user soju can and can't connect to. Needs root; changes the
# machine's firewall.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ "$(uname -s)" = Linux ] && [ "$(id -u)" = 0 ] || { echo "Run as root on Linux" >&2; exit 1; }
id soju >/dev/null 2>&1 || useradd --system --shell /usr/sbin/nologin soju
python3 - <<'PY' &
import socket, threading
def serve(family, host, port):
    s = socket.socket(family)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind((host, port)); s.listen()
    while True:
        c, _ = s.accept()
        c.sendall(b"hello\n"); c.close()
for a in [(socket.AF_INET, "0.0.0.0", 6667), (socket.AF_INET, "127.0.0.1", 8090),
          (socket.AF_INET6, "::1", 6668)]:
    threading.Thread(target=serve, args=a).start()
PY
SERVERS=$!
trap 'kill $SERVERS' EXIT
sleep 2
LAN=$(ip -4 route get 1.1.1.1 | sed -n 's/.* src \([0-9.]*\).*/\1/p')
# As soju: "yes" when the connection opens.
try() {
  runuser -u soju -- python3 -c "
import socket,sys
try:
    socket.create_connection((sys.argv[1], int(sys.argv[2])), 5).close(); print('yes')
except OSError: print('no')" "$1" "$2"
}
expect() { # yes|no, host, port
  local got; got=$(try "$2" "$3")
  echo "$2:$3 $got"
  [ "$got" = "$1" ] || { echo "expected $1" >&2; exit 1; }
}
echo "Before:"
expect yes 127.0.0.1 6667
expect yes ::1 6668
# Twice: soju restarts, and the rules mustn't pile up.
"$ROOT/server/soju/ircage-soju-firewall"
"$ROOT/server/soju/ircage-soju-firewall"
[ "$(iptables -S OUTPUT | grep -c IRCAGE-SOJU)" = 1 ]
[ "$(ip6tables -S OUTPUT | grep -c IRCAGE-SOJU)" = 1 ]
echo "After:"
expect no 127.0.0.1 6667
expect no ::1 6668
expect no "$LAN" 6667
expect no 169.254.169.254 80
expect yes 127.0.0.1 8090
# Outside, names and all: not web servers.
expect no github.com 443
# Others aren't affected, and people still reach what soju serves.
python3 -c "import socket; socket.create_connection(('127.0.0.1', 6667), 5)"
runuser -u soju -- python3 -c "
import socket
s = socket.socket(); s.bind(('0.0.0.0', 6698)); s.listen()
c, _ = s.accept(); c.sendall(b'welcome'); c.close()" &
sleep 1
python3 -c "
import socket
assert socket.create_connection(('127.0.0.1', 6698), 5).recv(9) == b'welcome'"
# Names still resolve (soju looks networks up), and IRC ports are open.
runuser -u soju -- python3 -c "import socket; print(socket.gethostbyname('irc.libera.chat'))"
expect yes irc.libera.chat 6697
echo OK
