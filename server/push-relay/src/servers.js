// For the bouncer's own server, which isn't this one (docs/bouncer-server.md).
// It proves itself with a secret both servers keep in a file; without the
// file, or with a wrong secret, the routes aren't there (404).
//
//   X-IRCage-Bouncer: <secret>
//   POST /v1/bouncer/login    Authorization: Basic <name:password>
//        -> 200, 403, 502: the same answer soju's own login check gets
//           (bouncer.js)
//   POST /v1/bouncer/testers  {"names": [...]} -> 200 {"testers": [...]}
//        which of these are testers
import crypto from 'node:crypto';

const MAX_BODY = 1024 * 1024;

const digest = (text) => crypto.createHash('sha256').update(text).digest();

/** [secret] and [testers] are read again each time; [login] is createBouncerAuth's. */
export function createBouncerServers({ secret, testers, login }) {
  function known(request) {
    const want = secret().trim();
    const got = request.headers.get('x-ircage-bouncer') ?? '';
    // A short one is a mistake in the file, not a secret.
    return want.length >= 32 && crypto.timingSafeEqual(digest(want), digest(got));
  }

  async function whichTesters(request) {
    let names;
    try {
      const text = await request.text();
      if (text.length > MAX_BODY) throw new Error('Too large');
      names = JSON.parse(text).names;
      if (!Array.isArray(names)) throw new Error('No names');
    } catch {
      return json({ error: 'Expected {"names": [...]}' }, 400);
    }
    const all = testers();
    return json({ testers: names.filter((n) => typeof n === 'string' && all.has(n)) });
  }

  /** The routes; null for any other request. */
  return function handle(request, url) {
    const path = url.pathname;
    if (path !== '/v1/bouncer/login' && path !== '/v1/bouncer/testers') return null;
    if (request.method !== 'POST' || !known(request)) return json({ error: 'Not found' }, 404);
    if (path === '/v1/bouncer/testers') return whichTesters(request);
    return login(
      new Request('http://127.0.0.1/v1/soju-auth', {
        method: 'POST',
        headers: { authorization: request.headers.get('authorization') ?? '' },
      }),
    );
  };
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json', 'cache-control': 'no-store' },
  });
}
