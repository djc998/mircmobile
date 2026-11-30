// Checks that the listed networks still answer the way the list says: a
// TLS certificate that passes a normal check, or for a pinned one the same
// fingerprint; a plain-text network, or a direct-only one with self-signed
// certificates (alwaysOn false), just has to answer. Also counts a
// network's users, the way it reports them on sign-in.
import net from 'node:net';
import tls from 'node:tls';

/**
 * Connects to [network] ({host, port, tls, certfp}) and resolves with
 * {ok: true} or {ok: false, problem}; [fingerprint] is the certificate's
 * SHA-512 fingerprint when there was one.
 */
export function probe(network, { timeout = 10_000, connect = defaultConnect } = {}) {
  return new Promise((resolve) => {
    let done = false;
    const finish = (result, socket) => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      socket?.destroy();
      resolve(result);
    };
    const socket = connect(network);
    const timer = setTimeout(() => finish({ ok: false, problem: 'no answer' }, socket), timeout);
    socket.on('error', (e) => finish({ ok: false, problem: describe(e) }, socket));
    if (!network.tls) {
      socket.on('connect', () => finish({ ok: true }, socket));
      return;
    }
    socket.on('secureConnect', () => {
      const fingerprint = socket.getPeerCertificate()?.fingerprint512 ?? null;
      if (network.certfp && fingerprint !== network.certfp) {
        finish({ ok: false, problem: 'certificate changed', fingerprint }, socket);
      } else {
        finish({ ok: true, fingerprint }, socket);
      }
    });
  });
}

function defaultConnect(network) {
  if (!network.tls) return net.connect({ host: network.host, port: network.port });
  return tls.connect({
    host: network.host,
    port: network.port,
    servername: network.host,
    // A pinned certificate is self-signed: its fingerprint is the check. A
    // direct-only network's are self-signed too, and the app asks about
    // them itself.
    rejectUnauthorized: !network.certfp && network.alwaysOn !== false,
  });
}

/**
 * Signs in to [network] as a visitor and resolves with its user count
 * (RPL_GLOBALUSERS, or RPL_LUSERCLIENT's users plus invisible), or null.
 */
export function countUsers(network, { timeout = 30_000, connect = countConnect, nick } = {}) {
  return new Promise((resolve) => {
    let done = false;
    let buffer = '';
    let fromLusers = null;
    const finish = (count, socket) => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      try {
        socket.end('QUIT\r\n');
      } catch {}
      socket.destroy();
      resolve(count);
    };
    const socket = connect(network);
    const timer = setTimeout(() => finish(fromLusers, socket), timeout);
    socket.on('error', () => finish(fromLusers, socket));
    socket.on(network.tls ? 'secureConnect' : 'connect', () => {
      const name = nick ?? `ircg${Math.floor(Math.random() * 1e5)}`;
      socket.write(`NICK ${name}\r\nUSER count 0 * :IRCage network directory\r\n`);
    });
    socket.on('data', (data) => {
      buffer += data.toString('latin1');
      let end;
      while ((end = buffer.indexOf('\n')) >= 0) {
        const line = buffer.slice(0, end).replace(/\r$/, '');
        buffer = buffer.slice(end + 1);
        const words = line.split(' ');
        if (words[0] === 'PING') socket.write(`PONG ${words.slice(1).join(' ')}\r\n`);
        if (words[1] === '251') {
          const m = line.match(/(\d+) users and (\d+) invisible/i);
          if (m) fromLusers = Number(m[1]) + Number(m[2]);
        }
        if (words[1] === '266') {
          const n = /^\d+$/.test(words[3] ?? '') ? words[3] : line.match(/users:?\s*(\d+)/i)?.[1];
          if (n) return finish(Number(n), socket);
        }
        // End of the welcome without a global count.
        if (words[1] === '376' || words[1] === '422') return finish(fromLusers, socket);
      }
    });
  });
}

function countConnect(network) {
  if (!network.tls) return net.connect({ host: network.host, port: network.port });
  return tls.connect({
    host: network.host,
    port: network.port,
    servername: network.host,
    rejectUnauthorized: false,
  });
}

function describe(e) {
  if (e.code === 'ECONNREFUSED') return 'connection refused';
  if (e.code === 'ENOTFOUND') return 'name not found';
  if (e.code === 'CERT_HAS_EXPIRED') return 'certificate expired';
  if (/self.signed|SELF_SIGNED/i.test(`${e.code} ${e.message}`)) return 'certificate is self-signed';
  if (e.code === 'ERR_TLS_CERT_ALTNAME_INVALID') return 'certificate is for another name';
  if (/wrong version number|EPROTO/i.test(`${e.code} ${e.message}`)) return 'no TLS on that port';
  return e.code ?? e.message;
}
