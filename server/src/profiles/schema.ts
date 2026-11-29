// Household profiles (docs/PROFILES.md): columns on users + tokens. Added at import (auth.ts imports this module),
// guarded like avatars.ts so existing databases are migrated in place.
import { db } from '../db.js';

const add = (table: string, defs: [string, string][]) => {
  const cols = (db.prepare(`PRAGMA table_info(${table})`).all() as { name: string }[]).map((c) => c.name);
  for (const [name, def] of defs) if (!cols.includes(name)) db.exec(`ALTER TABLE ${table} ADD COLUMN ${name} ${def}`);
};

add('users', [
  ['profile_avatar', 'TEXT'], // {"kind":"emoji","value":"😎","bg":"#F0C46A"} when there is no picture
  ['is_kid', 'INTEGER NOT NULL DEFAULT 0'],
  ['max_rating', 'TEXT'], // "9", "12", "A" … (ageRating.ts maps TV/MPAA ratings too)
  ['pin_hash', 'TEXT'], // optional 4-digit PIN (scrypt)
  ['in_household', 'INTEGER NOT NULL DEFAULT 1'],
]);
// NULL = default (on for TV devices signed in by an administrator), 0/1 = set with «Del enheten med husstanden»
add('tokens', [['household_device', 'INTEGER']]);

export interface ProfileColumns {
  profile_avatar?: string | null;
  is_kid?: number | null;
  max_rating?: string | null;
  pin_hash?: string | null;
  in_household?: number | null;
}

export interface ProfileAvatar {
  kind: 'emoji';
  value: string;
  bg: string;
}

export function parseAvatar(s: string | null | undefined): ProfileAvatar | null {
  if (!s) return null;
  try {
    const a = JSON.parse(s);
    return a && a.kind === 'emoji' && typeof a.value === 'string' ? { kind: 'emoji', value: a.value, bg: typeof a.bg === 'string' ? a.bg : '#F0C46A' } : null;
  } catch {
    return null;
  }
}

/** Profile fields of `User` (publicUser in auth.ts) */
export function profileFields(row: ProfileColumns) {
  return {
    avatar: parseAvatar(row.profile_avatar),
    isKid: !!row.is_kid,
    maxRating: row.is_kid ? row.max_rating || '7' : row.max_rating || null,
    hasPin: !!row.pin_hash,
    inHousehold: row.in_household !== 0,
  };
}
