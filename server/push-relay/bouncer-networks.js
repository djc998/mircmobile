#!/usr/bin/env node
// The networks the app lists and the bouncer offers, on the server
// (installed as /usr/local/bin/ircage-bouncer-networks;
// docs/features/networks.md, docs/bouncer-trial.md):
//
//   ircage-bouncer-networks list         the networks and their servers
//   ircage-bouncer-networks check        connects to each; exit 1 and one line
//                                        per problem that was there on the
//                                        last check too (ircage-alerts emails
//                                        it), so a one-off blip stays quiet;
//                                        --now reports every problem at once
//   ircage-bouncer-networks count        signs in to each and saves its user
//                                        count for the app's list (weekly)
//   ircage-bouncer-networks repin ID     after a network changed its pinned
//                                        certificate: shows the new one, and
//                                        on yes pins it and updates every
//                                        user's network in soju
//   ircage-bouncer-networks limits       holds soju's users to their limits
//                                        (every 5 minutes from cron): one
//                                        network, and only the encrypted ones
//                                        with IPv6; testers 3, any
//   ircage-bouncer-networks members      who has a place, and how many are left
//
// Settings: BOUNCER_NETWORKS (/opt/ircage-push/bouncer-networks.json),
// BOUNCER_PINS (/etc/ircage-push/bouncer-pins.json), NETWORK_USERS
// (/etc/ircage-push/network-users.json), BOUNCER_CHECK_STATE
// (/etc/ircage-push/bouncer-check.json), SOJU_DB (/var/lib/soju/main.db),
// SOJUCTL (sojuctl, with any options), and the files in server.js.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import readline from 'node:readline/promises';
import { corrections, MembersFile, readCap, readTesters } from './src/bouncer.js';
import { readNetworks } from './src/networks.js';
import { countUsers, probe } from './src/networkcheck.js';

const listFile = process.env.BOUNCER_NETWORKS ?? '/opt/ircage-push/bouncer-networks.json';
const pinsFile = process.env.BOUNCER_PINS ?? '/etc/ircage-push/bouncer-pins.json';
const countsFile = process.env.NETWORK_USERS ?? '/etc/ircage-push/network-users.json';
const stateFile = process.env.BOUNCER_CHECK_STATE ?? '/etc/ircage-push/bouncer-check.json';
const sojuDb = process.env.SOJU_DB ?? '/var/lib/soju/main.db';

const testersFile = process.env.BOUNCER_TESTERS ?? '/etc/ircage-push/bouncer-testers';
const capFile = process.env.BOUNCER_CAP ?? '/etc/ircage-push/bouncer-cap';
const membersFile = process.env.BOUNCER_MEMBERS ?? '/var/lib/ircage-push/bouncer-members.json';
const [sojuctl, ...sojuctlOptions] = (process.env.SOJUCTL ?? 'sojuctl').split(' ');

const readOr = (file, fallback) => {
  try {
    return fs.readFileSync(file, 'utf8');
  } catch {
    return fallback;
  }
};
const load = () =>
  readNetworks(fs.readFileSync(listFile, 'utf8'), readOr(pinsFile, ''), readOr(countsFile, ''));

const [command, id] = process.argv.slice(2);

if (command === 'list') {
  for (const n of load()) {
    console.log(
      `${n.id}\t${n.addr}${n.certfp ? ' (pinned)' : ''}${n.tls ? '' : ' (not encrypted)'}` +
        `${n.alwaysOn ? '' : ' (direct only)'}${n.adult ? ' (adult)' : ''}` +
        `${n.users === null ? '' : `\t${n.users} users`}`,
    );
  }
} else if (command === 'check') {
  const failing = {};
  const now = process.argv.includes('--now');
  const before = JSON.parse(readOr(stateFile, '{}') || '{}');
  for (const n of load()) {
    const r = await probe(n);
    if (!r.ok) {
      failing[n.id] =
        `${n.name} (${n.host}:${n.port}): ${r.problem}` +
        (r.problem === 'certificate changed'
          ? `. If expected: sudo ircage-bouncer-networks repin ${n.id}`
          : '');
    }
  }
  if (!now) {
    try {
      fs.writeFileSync(stateFile, `${JSON.stringify(failing, null, 2)}\n`);
    } catch {}
  }
  const problems = Object.entries(failing)
    .filter(([id]) => now || id in before)
    .map(([, line]) => line);
  if (problems.length) {
    console.log(problems.join('\n'));
    process.exit(1);
  }
  const waiting = Object.keys(failing).length;
  console.log(
    waiting
      ? `${waiting} network(s) didn't answer; reported if they still don't on the next check (or run check --now).`
      : 'All networks answer as expected.',
  );
} else if (command === 'count') {
  const counts = JSON.parse(readOr(countsFile, '{}') || '{}');
  let counted = 0;
  for (const n of load()) {
    const users = await countUsers(n);
    if (users !== null) {
      counts[n.id] = users;
      counted++;
    }
  }
  fs.writeFileSync(countsFile, `${JSON.stringify(counts, null, 2)}\n`);
  fs.chmodSync(countsFile, 0o644);
  console.log(`Counted ${counted} of ${load().length} networks.`);
} else if (command === 'repin' && id) {
  const n = load().find((x) => x.id === id);
  if (!n) fail(`No network "${id}". These are: ${load().map((x) => x.id).join(', ')}`);
  if (!n.certfp) fail(`${n.name} isn't pinned; it uses a normal certificate check.`);
  const r = await probe({ ...n, certfp: 'unknown' });
  if (!r.fingerprint) fail(`Couldn't read ${n.host}:${n.port}'s certificate: ${r.problem}`);
  if (r.fingerprint === n.certfp) {
    console.log(`${n.name}'s certificate hasn't changed.`);
    process.exit(0);
  }
  console.log(`${n.name} (${n.host}:${n.port})\n  pinned: ${n.certfp}\n  now:    ${r.fingerprint}`);
  console.log('Only pin it if you expected the change (the server renewed its certificate).');
  if (!process.argv.includes('--yes')) {
    const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
    const answer = await rl.question('Pin the new certificate? [y/N] ');
    rl.close();
    if (!/^y/i.test(answer.trim())) fail('Not changed.');
  }
  const pins = JSON.parse(readOr(pinsFile, '{}') || '{}');
  pins[n.id] = r.fingerprint;
  fs.writeFileSync(pinsFile, `${JSON.stringify(pins, null, 2)}\n`);
  // Every soju user with this network (matched by server and port).
  const rows = execFileSync('sqlite3', [
    '-separator',
    '\t',
    sojuDb,
    `SELECT u.username, n.name FROM Network n JOIN User u ON n.user = u.id ` +
      `WHERE n.addr IN ('${n.addr}', 'ircs://${n.host}:${n.port}', '${n.host}:${n.port}')`,
  ])
    .toString()
    .split('\n')
    .filter(Boolean)
    .map((line) => line.split('\t'));
  for (const [user, name] of rows) {
    execFileSync('sojuctl', ['user', 'run', user, 'network', 'update', name, '-certfp', r.fingerprint]);
  }
  console.log(`Pinned. Updated ${rows.length} user network${rows.length === 1 ? '' : 's'}.`);
} else if (command === 'limits') {
  const rows = JSON.parse(
    execFileSync('sqlite3', [
      '-json',
      sojuDb,
      `SELECT u.username AS user, u.max_networks AS maxNetworks, n.addr AS addr,
              CASE WHEN n.name IS NULL OR n.name = '' THEN n.addr ELSE n.name END AS network,
              n.enabled AS enabled
       FROM User u LEFT JOIN Network n ON n.user = u.id`,
    ]).toString() || '[]',
  );
  // Without the testers file everyone would be held to the new limits.
  const testers = readTesters(fs.readFileSync(testersFile, 'utf8'));
  const allowed = new Set(
    load().filter((n) => n.alwaysOn && n.tls && n.ipv6).map((n) => n.addr.toLowerCase()),
  );
  let failed = false;
  for (const args of corrections(rows, { testers, allowed })) {
    console.log(args.join(' '));
    try {
      execFileSync(sojuctl, [...sojuctlOptions, ...args], { stdio: ['ignore', 'ignore', 'inherit'] });
    } catch {
      failed = true;
    }
  }
  // Passwords soju replaced by a certificate are wiped from the database
  // (Debian's SQLite does that); this clears the write-ahead log's copies.
  try {
    execFileSync('sqlite3', [sojuDb, 'PRAGMA busy_timeout=2000; PRAGMA wal_checkpoint(TRUNCATE);'], {
      stdio: 'ignore',
    });
  } catch {}
  if (failed) process.exit(1);
} else if (command === 'members') {
  const members = [...new MembersFile(membersFile).load()].sort();
  const cap = readCap(readOr(capFile, '0'));
  if (members.length) console.log(members.join('\n'));
  console.log(`${members.length} of ${cap} places taken (testers not counted).`);
} else {
  fail(
    'Usage: ircage-bouncer-networks list | check [--now] | count | repin <id> [--yes] | limits | members',
  );
}

function fail(message) {
  console.error(message);
  process.exit(1);
}
