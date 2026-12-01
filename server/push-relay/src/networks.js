// The outside networks the bouncer offers, as the app shows them: each
// one's server, whether it's encrypted, and for a self-signed certificate
// its pinned fingerprint. The list is in the repository
// (server/soju/networks.json); fingerprints re-pinned on the server since
// (`ircage-bouncer-networks repin`) are kept apart, in a pins file that
// install.sh never overwrites, and win over the list's.
//
//   GET /v1/bouncer/networks -> 200 {"networks": [{"id", "name",
//       "description", "addr", "tls", "ipv6", "certfp", "alwaysOn",
//       "adult", "users", "login",
//       "needsLogin"}]}
//
// It's also the app's list of networks to add (docs/features/networks.md):
// `alwaysOn` false is a network the bouncer can't keep you on (servers with
// a self-signed certificate each), `adult` one the app hides with Hide
// adult rooms, and `users` the last count (null when unknown), largest
// first. `login` is how the bouncer can log in to a registered nickname
// there: certificate, password, nickserv or none. `needsLogin` is a network
// that only lets our server in with a login while connecting. Counts refreshed on the server (`ircage-bouncer-networks count`)
// are kept apart too, and win over the list's snapshot.
//
// `addr` is what soju's `network create -addr` takes: ircs://host:port, or
// irc+insecure://host:port for a network without TLS.

const ID = /^[a-z0-9-]{1,32}$/;
const HOST = /^[A-Za-z0-9.-]{1,253}$/;
// SHA-512, as soju's -certfp and Node's fingerprint512 write it.
const CERTFP = /^([0-9A-F]{2}:){63}[0-9A-F]{2}$/;
const LOGINS = new Set(['certificate', 'password', 'nickserv', 'none']);

/**
 * The networks in [listText] (networks.json) with [pinsText]'s fingerprints
 * ({"efnet": "AB:CD:..."}) and [countsText]'s user counts ({"efnet": 8371})
 * applied, largest first. Throws when the list isn't valid; a broken pins
 * or counts file is ignored (the list's own values still apply).
 */
export function readNetworks(listText, pinsText = '', countsText = '') {
  const list = JSON.parse(listText);
  const pins = parseOr(pinsText);
  const counts = parseOr(countsText);
  if (!Array.isArray(list?.networks)) throw new Error('networks.json: no "networks" list');
  const seen = new Set();
  return list.networks.map((n, i) => {
    const where = `networks.json, network ${i + 1}`;
    if (!ID.test(n.id ?? '') || seen.has(n.id)) throw new Error(`${where}: bad or repeated id`);
    seen.add(n.id);
    if (typeof n.name !== 'string' || !n.name) throw new Error(`${where}: no name`);
    if (!HOST.test(n.host ?? '')) throw new Error(`${where}: bad host`);
    if (!Number.isInteger(n.port) || n.port < 1 || n.port > 65535) {
      throw new Error(`${where}: bad port`);
    }
    if (typeof n.tls !== 'boolean') throw new Error(`${where}: tls must be true or false`);
    const pinned = typeof pins[n.id] === 'string' ? pins[n.id] : null;
    const certfp = (pinned ?? n.certfp ?? null)?.toUpperCase() ?? null;
    if (certfp !== null && (!n.tls || !CERTFP.test(certfp))) {
      throw new Error(`${where}: certfp must be a SHA-512 fingerprint, and only with TLS`);
    }
    if (n.alwaysOn !== undefined && typeof n.alwaysOn !== 'boolean') {
      throw new Error(`${where}: alwaysOn must be true or false`);
    }
    const alwaysOn = n.alwaysOn !== false;
    if (!alwaysOn && certfp !== null) {
      throw new Error(`${where}: a pinned network is always-on`);
    }
    const login = n.login ?? 'none';
    if (!LOGINS.has(login) || (login !== 'none' && !n.tls)) {
      throw new Error(`${where}: login must be certificate, password, nickserv or none (none without TLS)`);
    }
    if (n.needsLogin !== undefined && typeof n.needsLogin !== 'boolean') {
      throw new Error(`${where}: needsLogin must be true or false`);
    }
    if (n.needsLogin && login !== 'certificate') {
      throw new Error(`${where}: needsLogin is only for certificate logins`);
    }
    const users = [counts[n.id], n.users].find((u) => Number.isInteger(u) && u >= 0) ?? null;
    return {
      id: n.id,
      name: n.name,
      description: typeof n.description === 'string' ? n.description : '',
      host: n.host,
      port: n.port,
      addr: `${n.tls ? 'ircs' : 'irc+insecure'}://${n.host}:${n.port}`,
      tls: n.tls,
      ipv6: n.ipv6 === true,
      certfp,
      alwaysOn,
      adult: n.adult === true,
      users,
      login,
      needsLogin: n.needsLogin === true,
    };
  }).sort((a, b) => (b.users ?? -1) - (a.users ?? -1));
}

function parseOr(text) {
  try {
    const value = text ? JSON.parse(text) : {};
    return value && typeof value === 'object' ? value : {};
  } catch {
    return {};
  }
}

/**
 * The route. [load] returns the current list (read from disk each time, so
 * a re-pin shows at once); a list that can't be read answers 503.
 */
export function createNetworkList(load) {
  return function handle(request, url) {
    if (url.pathname !== '/v1/bouncer/networks') return null;
    if (request.method !== 'GET') return json({ error: 'Not found' }, 404);
    let networks;
    try {
      networks = load();
    } catch (e) {
      console.error(`Bouncer networks: ${e.message}`);
      return json({ error: 'Network list unavailable' }, 503);
    }
    return json(
      {
        networks: networks.map(
          ({ id, name, description, addr, tls, ipv6, certfp, alwaysOn, adult, users, login, needsLogin }) => ({
            id,
            name,
            description,
            addr,
            tls,
            ipv6,
            certfp,
            alwaysOn,
            adult,
            users,
            login,
            needsLogin,
          }),
        ),
      },
      200,
      { 'cache-control': 'max-age=600' },
    );
  };
}

function json(body, status = 200, headers = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json', ...headers },
  });
}
