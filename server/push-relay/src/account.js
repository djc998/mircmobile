// Account help for the app, before it has signed in (see nickserv.js):
//
//   POST /v1/account/reset          {"account"}
//        -> {"result": "sent" | "unknown" | "unconfirmed" | "no-email" | "later" | "failed"}
//        Ergo emails a reset code (at most one an hour per account).
//   POST /v1/account/reset/confirm  {"account", "code", "password"}
//        -> {"result": "done" | "wrong-code" | "bad-password" | "unknown" | "failed"}
//   GET  /v1/account/available?name=<name>
//        -> {"available": true | false}
//
// Answers are 200 unless the request itself is wrong (400), too frequent
// (429), or the IRC server can't be reached (502). Passwords and codes are
// passed to the IRC server and never stored or logged.

// What Ergo accepts as an account name (nicknames), and what the app
// checks before sending: no spaces or line breaks can get through.
const NAME = /^[A-Za-z[\]\\`_^{|}][A-Za-z0-9[\]\\`_^{|}-]{0,31}$/;
const CODE = /^[A-Za-z0-9_-]{4,128}$/;

// Per address per hour.
const LIMITS = { reset: 10, confirm: 20, available: 600 };

export function createAccountHelp({ ask, now = () => Date.now() }) {
  const seen = new Map(); // `${kind}:${address}` -> [times]

  function limited(kind, address) {
    const key = `${kind}:${address}`;
    const t = now();
    const recent = (seen.get(key) ?? []).filter((x) => t - x < 3600_000);
    recent.push(t);
    seen.set(key, recent);
    if (seen.size > 50_000) seen.clear();
    return recent.length > LIMITS[kind];
  }

  async function nickserv(command) {
    try {
      return await ask(command);
    } catch {
      return null;
    }
  }

  async function reset(request, address) {
    if (limited('reset', address)) return json({ error: 'Too many requests' }, 429);
    const body = await jsonBody(request);
    const account = typeof body?.account === 'string' ? body.account.trim() : '';
    if (!NAME.test(account)) return json({ error: 'Invalid account name' }, 400);
    const reply = await nickserv(`SENDPASS ${account}`);
    if (reply == null) return json({ result: 'failed' }, 502);
    return json({
      result: match(reply, {
        'Successfully sent': 'sent',
        'does not exist': 'unknown',
        'not yet verified': 'unconfirmed',
        'not associated with an email': 'no-email',
        'Try again later': 'later',
      }),
    });
  }

  async function confirm(request, address) {
    if (limited('confirm', address)) return json({ error: 'Too many requests' }, 429);
    const body = await jsonBody(request);
    const account = typeof body?.account === 'string' ? body.account.trim() : '';
    const code = typeof body?.code === 'string' ? body.code.trim() : '';
    const password = typeof body?.password === 'string' ? body.password : '';
    if (!NAME.test(account) || !CODE.test(code)) {
      return json({ error: 'Invalid account or code' }, 400);
    }
    // NickServ splits its command at spaces, so a password can't have one
    // (sign-up has the same rule).
    if (password.length < 8 || password.length > 300 || /[\s\x00-\x1f]/.test(password)) {
      return json({ result: 'bad-password' });
    }
    const reply = await nickserv(`RESETPASS ${account} ${code} ${password}`);
    if (reply == null) return json({ result: 'failed' }, 502);
    return json({
      result: match(reply, {
        'Successfully reset': 'done',
        'did not match': 'wrong-code',
        'Passphrase contains': 'bad-password',
        'does not exist': 'unknown',
      }),
    });
  }

  async function available(url, address) {
    if (limited('available', address)) return json({ error: 'Too many requests' }, 429);
    const name = (url.searchParams.get('name') ?? '').trim();
    if (!NAME.test(name)) return json({ error: 'Invalid name' }, 400);
    const reply = await nickserv(`INFO ${name}`);
    if (reply == null) return json({ error: 'Unavailable' }, 502);
    // Any other answer describes an account (or a name kept from one).
    return json({ available: reply.includes('is not registered') });
  }

  /// Handles the request when it's one of these routes; null otherwise.
  return function handle(request, url, address) {
    if (request.method === 'POST' && url.pathname === '/v1/account/reset') {
      return reset(request, address);
    }
    if (request.method === 'POST' && url.pathname === '/v1/account/reset/confirm') {
      return confirm(request, address);
    }
    if (request.method === 'GET' && url.pathname === '/v1/account/available') {
      return available(url, address);
    }
    return null;
  };
}

function match(reply, table) {
  for (const [text, result] of Object.entries(table)) {
    if (reply.includes(text)) return result;
  }
  return 'failed';
}

async function jsonBody(request) {
  try {
    const text = await request.text();
    return text.length > 8 * 1024 ? null : JSON.parse(text);
  } catch {
    return null;
  }
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json' },
  });
}
