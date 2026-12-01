// Who may use IRCage's bouncer, Always on (docs/bouncer-trial.md).
//
//   POST /v1/soju-auth   Authorization: Basic <name:password>
//        -> 200 (let in), 403 (wrong password, blocked, or no place left)
//
// soju checks each login there (`auth http` in its config), so people sign
// in with their IRCage name and password. Served on the loopback address
// only (server.js): a public route without limits would let anyone try
// passwords.
//
//   POST /v1/bouncer/access   [Authorization: Basic <name:password>]
//        -> 200 {"access", "networks", "any"}, 401 (wrong password), 429
//
// The app asks that one before offering Always on. access is "tester",
// "member" (has a place), "open" (there's a place), "full" or "blocked";
// networks how many they may keep; any whether on every network, or only
// on encrypted ones where each person has their own address (IPv6).
// Asking takes no place, and without a login it answers for a new account.
//
// Testers (a file) always get in. Everyone else takes one of `cap` places
// at their first login, and keeps it (members, saved in a file). The files
// are read again each time, so they change without a restart.

import fs from 'node:fs';

const NAME = /^[a-z[\]\\`_^{|}][a-z0-9[\]\\`_^{|}-]{0,31}$/;
// Wrong passwords per name before it's refused for 10 minutes.
const MAX_FAILURES = 5;
// Per hour, on the public route.
const ACCESS_LIMITS = { address: 120, wrong: 10 };

export const TESTER_NETWORKS = 3;
export const MEMBER_NETWORKS = 1;

/** Decides, from [testers], [blocked], [members] and [cap], who gets in. */
export function createPlaces({ testers, blocked = () => new Set(), members, cap }) {
  function access(name) {
    if (name && blocked().has(name)) return 'blocked';
    if (name && testers().has(name)) return 'tester';
    const taken = members.load();
    if (name && taken.has(name)) return 'member';
    return taken.size < cap() ? 'open' : 'full';
  }
  return {
    access,
    /** Whether [name] gets in, taking a place when it needs one. */
    take(name) {
      const a = access(name);
      if (a === 'open') members.add(name);
      return a === 'tester' || a === 'member' || a === 'open';
    },
  };
}

/** The people with a place, kept in [file] as {"name": when}. */
export class MembersFile {
  constructor(file, { now = () => Date.now() } = {}) {
    this.file = file;
    this.now = now;
  }

  /** Throws when the file is there but can't be read: better nobody new
   *  than forgetting who has a place. */
  #read() {
    let text;
    try {
      text = fs.readFileSync(this.file, 'utf8');
    } catch (e) {
      if (e.code === 'ENOENT') return {};
      throw e;
    }
    return JSON.parse(text);
  }

  load() {
    return new Set(Object.keys(this.#read()));
  }

  add(name) {
    const all = { ...this.#read(), [name]: new Date(this.now()).toISOString() };
    fs.writeFileSync(`${this.file}.new`, `${JSON.stringify(all, null, 2)}\n`, { mode: 0o640 });
    fs.renameSync(`${this.file}.new`, this.file);
  }
}

export function createBouncerAuth({ checkLogin, places, now = () => Date.now() }) {
  const failures = new Map(); // name -> [times]

  return async function handle(request) {
    const url = new URL(request.url);
    if (request.method !== 'POST' || url.pathname !== '/v1/soju-auth') {
      return new Response('Not found', { status: 404 });
    }
    const login = basicAuth(request.headers.get('authorization'));
    // soju creates a user per name as typed, so names must be the
    // account's lowercase form (IRCage names are case-insensitive).
    if (!login || !NAME.test(login.name)) return new Response(null, { status: 403 });
    try {
      if (['full', 'blocked'].includes(places.access(login.name))) {
        return new Response(null, { status: 403 });
      }
      const t = now();
      const recent = (failures.get(login.name) ?? []).filter((x) => t - x < 600_000);
      if (recent.length >= MAX_FAILURES) return new Response(null, { status: 403 });
      if (await checkLogin(login.name, login.password)) {
        failures.delete(login.name);
        // Again: someone else may have taken the last place meanwhile.
        return new Response(null, { status: places.take(login.name) ? 200 : 403 });
      }
      // Anyone can sign in to soju as anyone: don't let made-up names pile up.
      if (failures.size > 50_000) failures.clear();
      failures.set(login.name, [...recent, t]);
      return new Response(null, { status: 403 });
    } catch (e) {
      console.error(`Bouncer login: ${e.message}`);
      return new Response(null, { status: 502 });
    }
  };
}

/** The public route; null for any other request. */
export function createBouncerAccess({ checkLogin, places, now = () => Date.now() }) {
  const seen = new Map(); // key -> [times]

  function count(key, add = true) {
    const t = now();
    const recent = (seen.get(key) ?? []).filter((x) => t - x < 3600_000);
    if (add) {
      recent.push(t);
      if (seen.size > 50_000) seen.clear();
      seen.set(key, recent);
    }
    return recent.length;
  }

  async function answer(request, address) {
    if (count(`all:${address}`) > ACCESS_LIMITS.address) {
      return json({ error: 'Too many requests' }, 429);
    }
    const header = request.headers.get('authorization');
    let name = null;
    try {
      if (header !== null) {
        const login = basicAuth(header);
        name = login?.name.toLowerCase();
        if (!login || !NAME.test(name)) return json({ error: 'Wrong login' }, 401);
        // Wrong passwords, by address and by name.
        const keys = [`wrong:${address}`, `name:${name}`];
        if (keys.some((k) => count(k, false) >= ACCESS_LIMITS.wrong)) {
          return json({ error: 'Too many requests' }, 429);
        }
        if (!(await checkLogin(name, login.password))) {
          for (const k of keys) count(k);
          return json({ error: 'Wrong login' }, 401);
        }
      }
      const access = places.access(name);
      const tester = access === 'tester';
      return json({
        access,
        networks: tester ? TESTER_NETWORKS : MEMBER_NETWORKS,
        any: tester,
      });
    } catch (e) {
      console.error(`Bouncer access: ${e.message}`);
      return json({ error: 'Unavailable' }, 502);
    }
  }

  return function handle(request, url, address) {
    if (url.pathname !== '/v1/bouncer/access' || request.method !== 'POST') return null;
    return answer(request, address);
  };
}

function basicAuth(header) {
  const m = /^Basic ([A-Za-z0-9+/=]+)$/.exec(header ?? '');
  if (!m) return null;
  const text = Buffer.from(m[1], 'base64').toString('utf8');
  const colon = text.indexOf(':');
  if (colon < 1) return null;
  const password = text.slice(colon + 1);
  if (!password || password.length > 300) return null;
  return { name: text.slice(0, colon), password };
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json', 'cache-control': 'no-store' },
  });
}

/** Reads the testers or blocked file: one name per line; # starts a comment. */
export function readTesters(text) {
  return new Set(
    text
      .split('\n')
      .map((line) => line.replace(/#.*/, '').trim().toLowerCase())
      .filter(Boolean),
  );
}

/** Reads the cap file: a whole number; anything else is 0 (nobody new). */
export function readCap(text) {
  const t = text.replace(/#.*/g, '').trim();
  return /^\d{1,6}$/.test(t) ? Number(t) : 0;
}

/**
 * What to put right in soju, from its users' [rows] ({user, maxNetworks,
 * network, addr, enabled}; network null for a user without any): sojuctl
 * arguments. Testers may keep TESTER_NETWORKS, and anything; everyone else
 * soju's own limit (max-user-networks), and only the [allowed] addresses.
 * The app keeps to that by itself; this holds other IRC apps to it.
 */
export function corrections(rows, { testers, allowed }) {
  const commands = [];
  const users = new Set();
  for (const r of rows) {
    const tester = testers.has(r.user);
    if (!users.has(r.user)) {
      users.add(r.user);
      const want = tester ? TESTER_NETWORKS : -1;
      if (r.maxNetworks !== want) {
        commands.push(['user', 'update', r.user, '-max-networks', String(want)]);
      }
    }
    if (r.network && r.enabled && !tester && !allowed.has(normalAddr(r.addr))) {
      commands.push(['user', 'run', r.user, 'network', 'update', r.network, '-enabled', 'false']);
    }
  }
  return commands;
}

/** An address as soju stores it, or types of it, in one form. */
export function normalAddr(addr) {
  const a = addr.toLowerCase();
  const full = a.includes('://') ? a : `ircs://${a}`;
  return /:\d+$/.test(full) ? full : `${full}:6697`;
}
