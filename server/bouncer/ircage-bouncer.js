#!/usr/bin/env node
// Looks after the bouncer's people (installed as /usr/local/bin/ircage-bouncer;
// docs/bouncer-server.md). Run as root:
//
//   ircage-bouncer who WHAT   the account behind uid42, nick!uid42@host, an
//                             IPv6 address or a name
//   ircage-bouncer off WHAT   off every network now, and can't log in
//   ircage-bouncer on WHAT    back again
//   ircage-bouncer limits     holds soju's users to their networks (every 5
//                             minutes from cron; server/push-relay/src/bouncer.js)
//   ircage-bouncer count      how many people and networks
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import { corrections } from './bouncer.js';
import { readNames } from './login.js';
import { addressOf, userNumber } from './people.js';

const env = process.env;
const RELAY = env.RELAY ?? 'https://push.ircage.com';
const RANGE = env.BOUNCER_IPV6_RANGE ?? '';
const blockedFile = env.BLOCKED ?? '/etc/ircage-bouncer/blocked';
const secretFile = env.SECRET ?? '/etc/ircage-bouncer/secret';
// As the user soju, whom PostgreSQL knows by its login on this machine.
const [psql, ...psqlOptions] = (env.PSQL ?? 'runuser -u soju -- psql -d soju').split(' ');
const [sojuctl, ...sojuctlOptions] = (env.SOJUCTL ?? 'sojuctl').split(' ');

/** [query]'s rows; :'name' in it is variables.name, quoted by psql. */
function rows(query, variables = {}) {
  const set = Object.entries(variables).flatMap(([k, v]) => ['-v', `${k}=${v}`]);
  const out = execFileSync(psql, [...psqlOptions, '-XAtq', '-v', 'ON_ERROR_STOP=1', ...set, '-f', '-'], {
    input: `SELECT coalesce(json_agg(q), '[]') FROM (${query}) q;`,
  });
  return JSON.parse(out.toString());
}
const ctl = (...args) => execFileSync(sojuctl, [...sojuctlOptions, ...args], { stdio: ['ignore', 'ignore', 'inherit'] });

function find(what) {
  if (!what) fail('Who? uid42, nick!uid42@host, an IPv6 address or an IRCage name.');
  const id = userNumber(what, RANGE);
  const found = rows(
    `SELECT id, username, enabled, created_at, downstream_interacted_at AS seen FROM "User"
     WHERE ${id === null ? `username = :'name'` : `id = :'id'::int`}`,
    id === null ? { name: what.toLowerCase() } : { id: String(id) },
  );
  if (!found.length) fail(`Nobody here is ${what}.`);
  return found[0];
}

function saveBlocked(names) {
  const text = `# Accounts switched off with ircage-bouncer off, one per line.\n${[...names].sort().map((n) => `${n}\n`).join('')}`;
  // In place: the login check's group and permissions stay.
  fs.writeFileSync(blockedFile, text);
}

const [command, what] = process.argv.slice(2);
if (command === 'who') {
  const u = find(what);
  const off = readNames(fs.readFileSync(blockedFile, 'utf8')).has(u.username);
  console.log(
    [
      `${u.username}: uid${u.id}${RANGE ? `, ${addressOf(u.id, RANGE)}` : ''}${off ? ', switched off' : u.enabled ? '' : ', offline'}`,
      `since ${u.created_at}, last in the app ${u.seen ?? 'never'}`,
      ...rows(
        `SELECT coalesce(name, addr) AS name, addr, coalesce(nick, '') AS nick, enabled FROM "Network" WHERE "user" = :'id'::int ORDER BY id`,
        { id: String(u.id) },
      ).map((n) => `  ${n.name} (${n.addr})${n.nick ? ` as ${n.nick}` : ''}${n.enabled ? '' : ', off'}`),
    ].join('\n'),
  );
} else if (command === 'off' || command === 'on') {
  const u = find(what);
  const names = readNames(fs.readFileSync(blockedFile, 'utf8'));
  if (command === 'off') names.add(u.username);
  else names.delete(u.username);
  // Blocked first: logging in would switch the user back on.
  saveBlocked(names);
  ctl('user', 'update', u.username, '-enabled', String(command === 'on'));
  console.log(`${u.username} (uid${u.id}) is ${command === 'on' ? 'on again' : 'off every network, and can’t log in'}.`);
} else if (command === 'limits') {
  const all = rows(
    `SELECT u.username AS "user", u.max_networks AS "maxNetworks", n.addr AS addr, n.enabled AS enabled,
            CASE WHEN n.name IS NULL OR n.name = '' THEN n.addr ELSE n.name END AS network
     FROM "User" u LEFT JOIN "Network" n ON n."user" = u.id`,
  );
  const ask = async (path, options = {}) => {
    const r = await fetch(`${RELAY}${path}`, { redirect: 'error', signal: AbortSignal.timeout(20_000), ...options });
    // Without an answer everyone would be held to the new limits: stop.
    if (!r.ok) fail(`${path}: the relay answered ${r.status}`);
    return r.json();
  };
  const { networks } = await ask('/v1/bouncer/networks');
  const { testers } = await ask('/v1/bouncer/testers', {
    method: 'POST',
    headers: { 'x-ircage-bouncer': fs.readFileSync(secretFile, 'utf8').trim() },
    body: JSON.stringify({ names: [...new Set(all.map((r) => r.user))] }),
  });
  const allowed = new Set(networks.filter((n) => n.alwaysOn && n.tls && n.ipv6).map((n) => n.addr.toLowerCase()));
  if (!allowed.size) fail('The relay lists no networks.');
  let failed = false;
  for (const args of corrections(all, { testers: new Set(testers), allowed })) {
    console.log(args.join(' '));
    try {
      ctl(...args);
    } catch {
      failed = true;
    }
  }
  if (failed) process.exit(1);
} else if (command === 'count') {
  const [c] = rows(
    `SELECT (SELECT count(*) FROM "User" WHERE enabled) AS people, (SELECT count(*) FROM "Network" n JOIN "User" u ON u.id = n."user" WHERE n.enabled AND u.enabled) AS networks`,
  );
  console.log(`${c.people} people on, ${c.networks} networks.`);
} else {
  fail('Usage: ircage-bouncer who WHAT | off WHAT | on WHAT | limits | count');
}

function fail(message) {
  console.error(message);
  process.exit(1);
}
