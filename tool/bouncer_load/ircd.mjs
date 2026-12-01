// A stand-in IRC network for the bouncer's load test (run.py): TLS, rooms
// with many members, chat on demand, and it asks ident about everyone, like
// real networks do. Prints one JSON line of totals per command on stdin:
// "chat N" sends N lines to one room of everyone; "stats"; "reset".
import fs from 'node:fs';
import net from 'node:net';
import readline from 'node:readline';
import tls from 'node:tls';

const [, , dir, port, identPort, host = '127.0.0.1'] = process.argv;
const ROOMS = 3;
const MEMBERS = Number(process.env.MEMBERS ?? 150);
const members = Array.from({ length: MEMBERS }, (_, i) => `someperson${i}`);
const clients = new Set();
const fresh = () => ({ connects: 0, identWrong: 0, identMissing: 0, identOk: 0, sharedPorts: 0, missed: [], times: [] });
let stats = fresh();
let asked = 0;
const ports = new Map(); // a local port -> the addresses that use it now

function askIdent(s) {
  return new Promise((done) => {
    const q = net.connect({
      port: Number(identPort),
      host: s.remoteAddress.replace(/^::ffff:/, ''),
      localAddress: s.localAddress.replace(/^::ffff:/, ''),
      // The test leaves the machine few ports of its own to give out.
      localPort: 21000 + (asked++ % 20000),
    });
    let answer = '';
    q.setTimeout(8000, () => q.destroy());
    q.on('connect', () => q.write(`${s.remotePort}, ${s.localPort}\r\n`));
    q.on('data', (d) => {
      answer += d;
      if (answer.includes('\n')) q.destroy();
    });
    let why = '';
    q.on('error', (e) => (why = e.code));
    q.on('close', () => {
      const id = /USERID : UNKNOWN : (\S+)/.exec(answer)?.[1] ?? null;
      if (id === null) stats.missed.push(`${s.remotePort} ${why || answer.trim() || 'no answer'}`);
      done(id);
    });
  });
}

function onClient(s, ident) {
  let nick = '*', user = '', done = false, cap = false, buf = '';
  const w = (l) => s.write(`${l}\r\n`);
  const register = async () => {
    if (done || !user || nick === '*' || cap) return;
    done = true;
    const id = await ident;
    if (id === null) stats.identMissing++;
    // The harness names nicks u<soju's user number>n<k>, so the ident and
    // the username must both be uid<that number>.
    else if (id !== user || `uid${/^u(\d+)n/.exec(nick)?.[1]}` !== id) stats.identWrong++;
    else stats.identOk++;
    clients.add(s);
    w(`:f 001 ${nick} :Welcome`);
    w(`:f 005 ${nick} NETWORK=Load CHANTYPES=# :are supported`);
    w(`:f 422 ${nick} :No MOTD`);
  };
  s.on('error', () => {});
  s.on('close', () => clients.delete(s));
  s.on('data', (d) => {
    buf += d;
    let i;
    while ((i = buf.indexOf('\n')) >= 0) {
      const line = buf.slice(0, i).trim();
      buf = buf.slice(i + 1);
      const p = line.split(' ');
      if (p[0] === 'CAP' && p[1] === 'LS') { cap = true; w('CAP * LS :'); }
      else if (p[0] === 'CAP' && p[1] === 'END') { cap = false; register(); }
      else if (p[0] === 'NICK') { nick = p[1]; register(); }
      else if (p[0] === 'USER') { user = p[1]; register(); }
      else if (p[0] === 'PING') w(`PONG f ${p[1]}`);
      else if (p[0] === 'JOIN') {
        for (const c of p[1].split(',')) {
          w(`:${nick}!m@h JOIN ${c}`);
          for (let j = 0; j < MEMBERS; j += 12) w(`:f 353 ${nick} = ${c} :${members.slice(j, j + 12).join(' ')}`);
          w(`:f 366 ${nick} ${c} :End of /NAMES list.`);
        }
      }
    }
  });
}

// The ident question goes out as soon as the TCP connection is there, like
// real servers ask, before TLS. The TLS socket is made by hand for that.
const ctx = tls.createSecureContext({ key: fs.readFileSync(`${dir}/k.pem`), cert: fs.readFileSync(`${dir}/c.pem`) });
net.createServer((raw) => {
  stats.connects++;
  stats.times.push(Date.now());
  const key = raw.remotePort;
  const others = ports.get(key) ?? new Set();
  if (others.size && !others.has(raw.remoteAddress)) stats.sharedPorts++;
  ports.set(key, others.add(raw.remoteAddress));
  raw.on('error', () => {});
  const from = raw.remoteAddress;
  raw.on('close', () => others.delete(from));
  onClient(new tls.TLSSocket(raw, { isServer: true, secureContext: ctx }), askIdent(raw));
}).listen({ port: Number(port), host, backlog: 4096 }, () => console.log('up'));

readline.createInterface({ input: process.stdin }).on('line', (line) => {
  const [command, n] = line.split(' ');
  if (command === 'chat') {
    for (const s of clients) {
      let out = '';
      for (let i = 0; i < Number(n); i++) out += `:${members[i % MEMBERS]}!m@h PRIVMSG #room1 :hello, this is an ordinary chat line, number ${i}\r\n`;
      s.write(out);
    }
  }
  if (command === 'drop') for (const s of clients) s.destroy();
  if (command === 'reset') stats = fresh();
  const t = stats.times;
  const gaps = t.slice(1).map((x, i) => x - t[i]);
  console.log(JSON.stringify({ connected: clients.size, ...stats, times: undefined, shortestGapMs: gaps.length ? Math.min(...gaps) : null }));
});
