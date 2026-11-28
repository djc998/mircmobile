// Push subscriptions, kept in one JSON file (small: a few hundred bytes per
// device). Each holds what's needed and nothing more: the device's Firebase
// token, the subscription's keys, the platform and two dates.
import fs from 'node:fs';
import path from 'node:path';

export class FileStore {
  constructor(file) {
    this.file = file;
    try {
      this.subs = JSON.parse(fs.readFileSync(file, 'utf8'));
    } catch {
      this.subs = {};
    }
  }

  get(id) {
    return this.subs[id] ?? null;
  }

  findByToken(token) {
    return Object.values(this.subs).find((s) => s.fcmToken === token) ?? null;
  }

  put(sub) {
    this.subs[sub.id] = sub;
    this.#save();
  }

  delete(id) {
    delete this.subs[id];
    this.#save();
  }

  /** Removes subscriptions unused for [maxAgeMs]. Returns how many. */
  sweep(now, maxAgeMs) {
    let removed = 0;
    for (const [id, s] of Object.entries(this.subs)) {
      if (now - (s.lastUsedAt ?? s.createdAt) > maxAgeMs) {
        delete this.subs[id];
        removed++;
      }
    }
    if (removed) this.#save();
    return removed;
  }

  #save() {
    if (!this.file) return;
    fs.mkdirSync(path.dirname(this.file), { recursive: true });
    const tmp = `${this.file}.tmp`;
    fs.writeFileSync(tmp, JSON.stringify(this.subs), { mode: 0o600 });
    fs.renameSync(tmp, this.file);
  }
}

/** The same, in memory only (tests). */
export class MemoryStore extends FileStore {
  constructor() {
    super(null);
  }
}
