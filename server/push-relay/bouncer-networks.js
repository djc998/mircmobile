#!/usr/bin/env node
// The bouncer's outside networks, on the server (installed as
// /usr/local/bin/ircage-bouncer-networks; docs/bouncer-trial.md):
//
//   ircage-bouncer-networks list         the networks and their servers
//   ircage-bouncer-networks check        connects to each; exit 1 and one line
//                                        per problem (ircage-alerts emails it)
//   ircage-bouncer-networks repin ID     after a network changed its pinned
//                                        certificate: shows the new one, and
//                                        on yes pins it and updates every
//                                        user's network in soju
//
// Settings: BOUNCER_NETWORKS (/opt/ircage-push/bouncer-networks.json),
// BOUNCER_PINS (/etc/ircage-push/bouncer-pins.json), SOJU_DB
// (/var/lib/soju/main.db).
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import readline from 'node:readline/promises';
import { readNetworks } from './src/networks.js';
import { probe } from './src/networkcheck.js';

const listFile = process.env.BOUNCER_NETWORKS ?? '/opt/ircage-push/bouncer-networks.json';
const pinsFile = process.env.BOUNCER_PINS ?? '/etc/ircage-push/bouncer-pins.json';
const sojuDb = process.env.SOJU_DB ?? '/var/lib/soju/main.db';

const readOr = (file, fallback) => {
  try {
    return fs.readFileSync(file, 'utf8');
  } catch {
    return fallback;
  }
};
const load = () => readNetworks(fs.readFileSync(listFile, 'utf8'), readOr(pinsFile, ''));

const [command, id] = process.argv.slice(2);

if (command === 'list') {
  for (const n of load()) {
    console.log(`${n.id}\t${n.addr}${n.certfp ? ' (pinned)' : ''}${n.tls ? '' : ' (not encrypted)'}`);
  }
} else if (command === 'check') {
  const problems = [];
  for (const n of load()) {
    const r = await probe(n);
    if (!r.ok) {
      problems.push(
        `${n.name} (${n.host}:${n.port}): ${r.problem}` +
          (r.problem === 'certificate changed'
            ? `. If expected: sudo ircage-bouncer-networks repin ${n.id}`
            : ''),
      );
    }
  }
  if (problems.length) {
    console.log(problems.join('\n'));
    process.exit(1);
  }
  console.log('All bouncer networks answer as expected.');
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
} else {
  fail('Usage: ircage-bouncer-networks list | check | repin <id> [--yes]');
}

function fail(message) {
  console.error(message);
  process.exit(1);
}
