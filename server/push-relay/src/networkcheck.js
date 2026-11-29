// Checks that the bouncer's outside networks still answer the way the list
// says: a TLS certificate that passes a normal check, or for a pinned one
// the same fingerprint; a plain-text network just has to answer.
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
    // A pinned certificate is self-signed: its fingerprint is the check.
    rejectUnauthorized: !network.certfp,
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
