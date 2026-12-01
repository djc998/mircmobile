// soju's login check (`auth http`) on the bouncer's own server: passes it on
// to the push relay, which knows the IRCage accounts, with the secret that
// proves this is the bouncer. Names switched off here are refused here.
// Loopback only. Settings: RELAY (https://push.ircage.com), PORT (8090),
// SECRET and BLOCKED (files in /etc/ircage-bouncer).
import fs from 'node:fs';
import http from 'node:http';
import { pathToFileURL } from 'node:url';

export function readNames(text) {
  return new Set(
    text
      .split('\n')
      .map((line) => line.replace(/#.*/, '').trim().toLowerCase())
      .filter(Boolean),
  );
}

const nameOf = (authorization) => {
  const m = /^Basic ([A-Za-z0-9+/=]+)$/.exec(authorization ?? '');
  return m ? Buffer.from(m[1], 'base64').toString('utf8').split(':')[0].toLowerCase() : null;
};

/** The status for soju: 200 in, 403 not, 502 couldn't ask. */
export async function check(authorization, { relay, secret, blocked, fetch: ask = fetch }) {
  const name = nameOf(authorization);
  if (!name) return 403;
  try {
    if (blocked().has(name)) return 403;
    const r = await ask(`${relay}/v1/bouncer/login`, {
      method: 'POST',
      headers: { authorization, 'x-ircage-bouncer': secret() },
      redirect: 'error',
      signal: AbortSignal.timeout(10_000),
    });
    if (r.status === 200 || r.status === 403) return r.status;
    // 404: the secret here isn't the relay's.
    console.error(`Login check: the relay answered ${r.status}`);
  } catch (e) {
    console.error(`Login check: ${e.message}`);
  }
  return 502;
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const env = process.env;
  const secretFile = env.SECRET ?? '/etc/ircage-bouncer/secret';
  const blockedFile = env.BLOCKED ?? '/etc/ircage-bouncer/blocked';
  const options = {
    relay: env.RELAY ?? 'https://push.ircage.com',
    secret: () => fs.readFileSync(secretFile, 'utf8').trim(),
    // Missing means something is wrong: nobody new until it's back.
    blocked: () => readNames(fs.readFileSync(blockedFile, 'utf8')),
  };
  const port = Number(env.PORT ?? 8090);
  http
    .createServer(async (req, res) => {
      req.resume();
      const ours = req.method === 'POST' && req.url === '/v1/soju-auth';
      res.writeHead(ours ? await check(req.headers.authorization, options) : 404).end();
    })
    .listen(port, '127.0.0.1', () => console.log(`Login checks on 127.0.0.1:${port}`));
}
