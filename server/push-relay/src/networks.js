// The outside networks the bouncer offers, as the app shows them: each
// one's server, whether it's encrypted, and for a self-signed certificate
// its pinned fingerprint. The list is in the repository
// (server/soju/networks.json); fingerprints re-pinned on the server since
// (`ircage-bouncer-networks repin`) are kept apart, in a pins file that
// install.sh never overwrites, and win over the list's.
//
//   GET /v1/bouncer/networks -> 200 {"networks": [{"id", "name",
//       "description", "addr", "tls", "ipv6", "certfp"}]}
//
// `addr` is what soju's `network create -addr` takes: ircs://host:port, or
// irc+insecure://host:port for a network without TLS.

const ID = /^[a-z0-9-]{1,32}$/;
const HOST = /^[A-Za-z0-9.-]{1,253}$/;
// SHA-512, as soju's -certfp and Node's fingerprint512 write it.
const CERTFP = /^([0-9A-F]{2}:){63}[0-9A-F]{2}$/;

/**
 * The networks in [listText] (networks.json) with [pinsText]'s fingerprints
 * ({"efnet": "AB:CD:..."}) applied. Throws when the list isn't valid; a
 * broken pins file is ignored (the list's own fingerprints still apply).
 */
export function readNetworks(listText, pinsText = '') {
  const list = JSON.parse(listText);
  let pins = {};
  try {
    pins = pinsText ? JSON.parse(pinsText) : {};
  } catch {
    pins = {};
  }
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
    };
  });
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
        networks: networks.map(({ id, name, description, addr, tls, ipv6, certfp }) => ({
          id,
          name,
          description,
          addr,
          tls,
          ipv6,
          certfp,
        })),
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
