#!/usr/bin/env python3
"""Load test of the bouncer: patched soju on PostgreSQL against ircd.mjs.

    run.py --soju DIR --pg SOURCE [--users 1000] [--range fd00:ca9e::/80]

DIR has soju and sojuctl built with server/soju/patches. SOURCE is an empty
PostgreSQL database, such as "host=/tmp port=5544 dbname=soju". With --range
(Linux, the range routed to lo, and --host an IPv6 address on lo) every user
has an address of their own, as on the server. Fails when history is lost, an ident is wrong, or the
restart doesn't pace its connections. docs/bouncer-server.md.
"""
import argparse, hashlib, json, os, shutil, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
a = argparse.ArgumentParser()
a.add_argument("--soju", required=True)
a.add_argument("--pg", required=True)
a.add_argument("--users", type=int, default=1000)
a.add_argument("--range")
a.add_argument("--host", default="127.0.0.1", help="where the stand-in network listens")
a.add_argument("--bursts", type=int, default=5)
a.add_argument("--pace", type=int, default=20, help="ms between connections after the restart")
a = a.parse_args()
T = tempfile.mkdtemp(prefix="bl", dir="/tmp")
PORT, IDENT = 16699, 16113
V6 = bool(a.range)
HOST = a.host
TARGET = f"[{HOST}]" if V6 else HOST
subprocess.run(["openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
                "-keyout", f"{T}/k.pem", "-out", f"{T}/c.pem", "-days", "2", "-subj", "/CN=localhost"],
               check=True, capture_output=True)
der = subprocess.check_output(["openssl", "x509", "-in", f"{T}/c.pem", "-outform", "der"])
FP = "sha-256:" + hashlib.sha256(der).hexdigest()


def config(pace):
    with open(f"{T}/config", "w") as f:
        f.write(f"listen unix+admin://{T}/admin\nlisten ident://{'[::]' if V6 else '127.0.0.1'}:{IDENT}\nhostname load.test\n"
                f'db postgres "{a.pg}"\nmessage-store db\nmax-user-networks 5\n'
                f"upstream-connect-delay {pace}ms\n" + (f"upstream-user-ip {a.range}\n" if V6 else ""))


procs = []


def start_soju():
    p = subprocess.Popen([f"{a.soju}/soju", "-config", f"{T}/config"], stdout=open(f"{T}/soju.log", "a"), stderr=subprocess.STDOUT)
    procs.append(p)
    for _ in range(100):
        if os.path.exists(f"{T}/admin"):
            return p
        time.sleep(0.1)
    sys.exit(open(f"{T}/soju.log").read())


def ctl(*args):
    r = subprocess.run([f"{a.soju}/sojuctl", "-config", f"{T}/config", *args], capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"sojuctl {args}: {r.stdout}{r.stderr}")
    return r.stdout


def sql(q):
    return subprocess.check_output(["psql", a.pg, "-XAtqc", q], text=True).strip()


config(2)  # not all in the same instant: macOS drops those
irc = subprocess.Popen(["node", f"{HERE}/ircd.mjs", T, str(PORT), str(IDENT), HOST], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
procs.append(irc)
assert irc.stdout.readline().strip() == "up"


def ask(line="stats"):
    irc.stdin.write(line + "\n")
    irc.stdin.flush()
    r = json.loads(irc.stdout.readline())
    r["missed"] = r["missed"][:3]
    return r


def wait_connected(n, seconds):
    end = time.time() + seconds
    while time.time() < end:
        s = ask()
        if s["connected"] >= n:
            return s
        time.sleep(1)
    sys.exit(f"only {ask()} of {n} connected; {open(f'{T}/soju.log').read()[-2000:]}")


def rss(p):
    return int(subprocess.check_output(["ps", "-o", "rss=", "-p", str(p.pid)])) / 1024


def settled():
    """Messages stored, once that stops growing."""
    last = -1
    while True:
        n = int(sql('SELECT count(*) FROM "Message"'))
        if n == last:
            return n
        last = n
        time.sleep(3)


bad = []
try:
    soju = start_soju()
    base = rss(soju)
    # Straight into the database: a command per user takes minutes.
    sql(f"""INSERT INTO "User" (username, created_at) SELECT 'load'||g, now() FROM generate_series(1,{a.users}) g;
        INSERT INTO "Network" (name, "user", addr, nick, certfp) SELECT 'n'||k, u.id, 'ircs://{TARGET}:{PORT}', 'u'||u.id||'n'||k, '{FP}'
          FROM "User" u, generate_series(1,2) k WHERE u.username LIKE 'load%';
        INSERT INTO "Channel" (network, name) SELECT n.id, '#room'||c FROM "Network" n, generate_series(0,2) c;""")
    soju.kill(); soju.wait(); os.path.exists(f"{T}/admin") and os.remove(f"{T}/admin")
    n = a.users * 2

    soju = start_soju()
    t = time.time()
    s = wait_connected(n, 240)
    print(f"{a.users} users, {n} connections in {time.time()-t:.0f} s: {s}")
    if s["identOk"] < n or s["identWrong"] or s["identMissing"]:
        bad.append(f"ident: {s}")
    time.sleep(10)
    before = settled()
    idle = rss(soju)
    print(f"memory idle {idle:.0f} MB ({(idle-base)*1024/a.users:.0f} KB a user)")

    # Bursts: everyone's busiest room at once.
    t = time.time()
    for _ in range(a.bursts):
        ask("chat 20")
        time.sleep(2)
    stored = settled() - before
    want = n * 20 * a.bursts
    print(f"stored {stored} of {want} lines in {time.time()-t:.0f} s; memory {rss(soju):.0f} MB; "
          f"database {int(sql('SELECT pg_database_size(current_database())'))/1e6:.0f} MB, "
          f"{int(sql('''SELECT pg_total_relation_size('"Message"')'''))/max(1,settled()):.0f} bytes a message")
    if stored != want:
        bad.append(f"lost {want-stored} of {want} lines")

    # A restart, paced.
    soju.terminate()
    try:
        soju.wait(60)
    except subprocess.TimeoutExpired:
        soju.kill(); soju.wait(); bad.append("soju didn't stop within 60 s")
    time.sleep(2)
    os.path.exists(f"{T}/admin") and os.remove(f"{T}/admin")
    config(a.pace)
    ask("reset")
    t = time.time()
    soju = start_soju()
    s = wait_connected(n, 60 + 3 * n * a.pace / 1000)
    took = time.time() - t
    print(f"restart: everyone back in {took:.0f} s at {a.pace} ms each: {s}")
    if s["identOk"] < n or s["identWrong"] or s["identMissing"]:
        bad.append(f"ident after the restart: {s}")
    if took < n * a.pace / 1000 * 0.9:
        bad.append(f"not paced: {took:.0f} s")
    if V6:
        # Nobody got another user's ident though ports were shared.
        print(f"connections that shared a port number with another user's: {s['sharedPorts']}")
        if not s["sharedPorts"]:
            bad.append("no shared port numbers: narrow ip_local_port_range, or the test shows nothing")
    log = open(f"{T}/soju.log").read()
    for pattern in ("failed to append", "panic"):
        if c := log.count(pattern):
            bad.append(f"soju log: {c} x {pattern}: " + next(l for l in log.split("\n") if pattern in l))
finally:
    for p in procs:
        if p.poll() is None:
            p.kill()
    print(T) if os.environ.get("KEEP") else shutil.rmtree(T, ignore_errors=True)
print("FAILED:\n" + "\n".join(bad) if bad else "All good.")
sys.exit(bool(bad))
