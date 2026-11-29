// Asks the IRC server's NickServ one question over a short connection of
// its own. The relay runs on the IRC server, and connections from there
// need no account (accounts.require-sasl.exempted: localhost in
// server/irc/ircd.yaml), so it can do what the app can't before it has
// signed in: send a password reset email, set the new password, and look
// up whether a name is taken.
import net from 'node:net';
import crypto from 'node:crypto';

/// Sends `command` to NickServ and resolves with its first reply (the text
/// of the NOTICE). Rejects when the server can't be reached or
/// doesn't answer within `timeout` milliseconds.
export function askNickServ(command, { host = '127.0.0.1', port = 6667, timeout = 10_000 } = {}) {
  return new Promise((resolve, reject) => {
    const nick = `relay${crypto.randomBytes(4).toString('hex')}`;
    const socket = net.connect({ host, port });
    let buffer = '';
    let asked = false;
    let done = false;
    const finish = (error, reply) => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      try {
        socket.end('QUIT\r\n');
      } catch {
        // already closed
      }
      socket.destroy();
      if (error) reject(error);
      else resolve(reply);
    };
    const timer = setTimeout(() => finish(new Error('NickServ did not answer')), timeout);
    const send = (line) => socket.write(`${line}\r\n`);

    socket.setEncoding('utf8');
    socket.on('connect', () => {
      send(`NICK ${nick}`);
      send(`USER ${nick} 0 * :IRCage account helper`);
    });
    socket.on('data', (chunk) => {
      buffer += chunk;
      let end;
      while ((end = buffer.indexOf('\n')) >= 0) {
        const line = buffer.slice(0, end).replace(/\r$/, '');
        buffer = buffer.slice(end + 1);
        const m = parse(line);
        if (!m) continue;
        if (m.command === 'PING') send(`PONG :${m.params.at(-1) ?? ''}`);
        else if (m.command === '001') {
          asked = true;
          send(`PRIVMSG NickServ :${command}`);
        } else if (m.command === 'ERROR') {
          finish(new Error(m.params.at(-1) ?? 'closed'));
        } else if (asked && m.command === 'NOTICE' && m.params[0] === nick && fromServices(m.source)) {
          finish(null, m.params.at(-1) ?? '');
        }
      }
    });
    socket.on('error', (e) => finish(e));
    socket.on('close', () => finish(new Error('Connection closed')));
  });
}

/// NickServ itself, or the server: Ergo sends some of NickServ's answers
/// (SENDPASS, RESETPASS) as notices from the server's name.
function fromServices(source) {
  if (!source) return false;
  return source.toLowerCase().startsWith('nickserv!') || !source.includes('!');
}

/// A minimal IRC line parser: tags are skipped, the rest is split into
/// source, command and parameters.
export function parse(line) {
  let rest = line;
  if (rest.startsWith('@')) {
    const space = rest.indexOf(' ');
    if (space < 0) return null;
    rest = rest.slice(space + 1);
  }
  let source = null;
  if (rest.startsWith(':')) {
    const space = rest.indexOf(' ');
    if (space < 0) return null;
    source = rest.slice(1, space);
    rest = rest.slice(space + 1);
  }
  const params = [];
  while (rest.length) {
    if (rest.startsWith(':')) {
      params.push(rest.slice(1));
      break;
    }
    const space = rest.indexOf(' ');
    if (space < 0) {
      params.push(rest);
      break;
    }
    params.push(rest.slice(0, space));
    rest = rest.slice(space + 1).replace(/^ +/, '');
  }
  const command = params.shift();
  return command ? { source, command: command.toUpperCase(), params } : null;
}
