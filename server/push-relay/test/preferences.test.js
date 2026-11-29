import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readPreferences, silenced } from '../src/preferences.js';

// 2026-11-29 at the given UTC time.
const at = (h, m = 0) => Date.UTC(2026, 10, 29, h, m);

test('preferences are checked', () => {
  assert.deepEqual(readPreferences({ muted: ['#Dogs', 'Sam'] }), {
    muted: ['#dogs', 'sam'],
    quiet: null,
  });
  assert.deepEqual(readPreferences({}), { muted: [], quiet: null });
  const quiet = { start: 1320, end: 420, utcOffset: -300 };
  assert.deepEqual(readPreferences({ quiet }).quiet, quiet);
  // The same start and end: no quiet hours.
  assert.equal(readPreferences({ quiet: { start: 60, end: 60, utcOffset: 0 } }).quiet, null);
  for (const bad of [
    { muted: 'x' },
    { muted: [''] },
    { muted: [3] },
    { muted: Array(501).fill('#a') },
    { quiet: { start: 1440, end: 0, utcOffset: 0 } },
    { quiet: { start: 0, end: 60 } },
    { quiet: { start: 0, end: 60, utcOffset: 2000 } },
  ]) {
    assert.equal(readPreferences(bad), null, JSON.stringify(bad));
  }
});

test('muted conversations are silenced, whatever the case', () => {
  const prefs = readPreferences({ muted: ['#Dogs', 'sam'] });
  assert.ok(silenced(prefs, '#dogs', at(12)));
  assert.ok(silenced(prefs, 'Sam', at(12)));
  assert.ok(!silenced(prefs, '#cats', at(12)));
  assert.ok(!silenced(null, '#dogs', at(12)));
});

test('quiet hours past midnight, in the device time zone', () => {
  // 22:00 to 07:00 in New York (UTC-5): 03:00 to 12:00 UTC.
  const prefs = readPreferences({ quiet: { start: 22 * 60, end: 7 * 60, utcOffset: -300 } });
  assert.ok(!silenced(prefs, 'sam', at(2, 59))); // 21:59 there
  assert.ok(silenced(prefs, 'sam', at(3))); // 22:00
  assert.ok(silenced(prefs, 'sam', at(8))); // 03:00
  assert.ok(silenced(prefs, 'sam', at(11, 59))); // 06:59
  assert.ok(!silenced(prefs, 'sam', at(12))); // 07:00
});

test('quiet hours within one day, east of UTC', () => {
  // 13:00 to 14:30 in Tokyo (UTC+9): 04:00 to 05:30 UTC.
  const prefs = readPreferences({ quiet: { start: 13 * 60, end: 14 * 60 + 30, utcOffset: 540 } });
  assert.ok(!silenced(prefs, 'sam', at(3, 59)));
  assert.ok(silenced(prefs, 'sam', at(4)));
  assert.ok(silenced(prefs, 'sam', at(5, 29)));
  assert.ok(!silenced(prefs, 'sam', at(5, 30)));
});
