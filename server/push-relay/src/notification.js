// Turns the IRC line inside an Ergo push into what the phone shows.
//
// Ergo pushes private messages and mentions as one IRC line, e.g.
//   @time=2026-11-28T21:00:00.000Z;msgid=abc :sam!u@h PRIVMSG djc998 :hey

const FORMATTING = /\x03(\d{1,2}(,\d{1,2})?)?|[\x02\x0f\x11\x16\x1d\x1e\x1f]/g;
const MAX_BODY = 240;

/** Parses one IRC line into {tags, source, nick, command, params}. */
export function parseLine(line) {
  let rest = line.trim();
  const tags = {};
  if (rest.startsWith('@')) {
    const space = rest.indexOf(' ');
    for (const t of rest.slice(1, space).split(';')) {
      const i = t.indexOf('=');
      tags[i < 0 ? t : t.slice(0, i)] = i < 0 ? '' : unescapeTag(t.slice(i + 1));
    }
    rest = rest.slice(space + 1).trimStart();
  }
  let source = '';
  if (rest.startsWith(':')) {
    const space = rest.indexOf(' ');
    source = rest.slice(1, space);
    rest = rest.slice(space + 1).trimStart();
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
    rest = rest.slice(space + 1).trimStart();
  }
  const command = (params.shift() ?? '').toUpperCase();
  return { tags, source, nick: source.split('!')[0], command, params };
}

function unescapeTag(v) {
  return v.replace(/\\(.)/g, (_, c) => ({ ':': ';', s: ' ', r: '\r', n: '\n', '\\': '\\' })[c] ?? c);
}

/**
 * The notification for [line] on [network] (a host), or null for lines
 * that shouldn't show anything (not a message, CTCP other than /me).
 */
export function notificationFor(line, { network }) {
  const m = parseLine(line);
  if (m.command !== 'PRIVMSG' && m.command !== 'NOTICE') return null;
  const [target, text = ''] = m.params;
  if (!target || !m.nick) return null;
  let body = text;
  const action = /^\x01ACTION (.*)\x01?$/.exec(text);
  if (action) {
    body = `* ${m.nick} ${action[1].replace(/\x01$/, '')}`;
  } else if (text.startsWith('\x01')) {
    return null;
  }
  body = body.replace(FORMATTING, '').trim();
  if (body.length > MAX_BODY) body = `${body.slice(0, MAX_BODY - 1)}…`;
  const inRoom = /^[#&]/.test(target);
  // The conversation to open: the room, or the sender for a private message.
  const conversation = inRoom ? target : m.nick;
  return {
    title: inRoom ? `${m.nick} in ${target}` : m.nick,
    body,
    // Notifications from one conversation are grouped together.
    thread: `${network}/${conversation.toLowerCase()}`,
    data: {
      network,
      conversation,
      sender: m.nick,
      ...(m.tags.msgid ? { msgid: m.tags.msgid } : {}),
      ...(m.tags.time ? { time: m.tags.time } : {}),
    },
  };
}
