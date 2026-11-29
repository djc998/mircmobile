// The bouncer trial (docs/bouncer-trial.md): soju checks each login here
// (`auth http` in soju's config), so testers sign in to the bouncer with
// their IRCage name and password.
//
//   POST /v1/soju-auth   Authorization: Basic <name:password>
//        -> 200 (valid), 403 (not valid, or not a tester)
//
// Served on the loopback address only (server.js): a public route would
// let anyone try passwords.
//
// During the trial only names listed in the testers file can sign in; the
// list is read again on every login, so it can change without a restart.

const NAME = /^[a-z[\]\\`_^{|}][a-z0-9[\]\\`_^{|}-]{0,31}$/;
// Wrong passwords per name before it's refused for 10 minutes.
const MAX_FAILURES = 5;

export function createBouncerAuth({ checkLogin, testers, now = () => Date.now() }) {
  const failures = new Map(); // name -> [times]

  return async function handle(request) {
    const url = new URL(request.url);
    if (request.method !== 'POST' || url.pathname !== '/v1/soju-auth') {
      return new Response('Not found', { status: 404 });
    }
    const login = basicAuth(request.headers.get('authorization'));
    // soju creates a user per name as typed, so names must be the
    // account's lowercase form (IRCage names are case-insensitive).
    if (!login || !NAME.test(login.name) || !testers().has(login.name)) {
      return new Response(null, { status: 403 });
    }
    const t = now();
    const recent = (failures.get(login.name) ?? []).filter((x) => t - x < 600_000);
    if (recent.length >= MAX_FAILURES) return new Response(null, { status: 403 });
    let ok;
    try {
      ok = await checkLogin(login.name, login.password);
    } catch {
      return new Response(null, { status: 502 });
    }
    if (ok) {
      failures.delete(login.name);
      return new Response(null, { status: 200 });
    }
    failures.set(login.name, [...recent, t]);
    return new Response(null, { status: 403 });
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

/** Reads the testers file: one name per line; # starts a comment. */
export function readTesters(text) {
  return new Set(
    text
      .split('\n')
      .map((line) => line.replace(/#.*/, '').trim().toLowerCase())
      .filter(Boolean),
  );
}
