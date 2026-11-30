import { DatabaseSync, type SQLInputValue } from 'node:sqlite';
import { paths } from './config.js';

export const db = new DatabaseSync(paths.db);
db.exec('PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000;');
/** Unicode-aware search normalisation usable in SQL: norm(title) LIKE ? */
db.function('norm', { deterministic: true }, (s: unknown) =>
  searchNorm(s == null ? '' : String(s)),
);

export function searchNorm(s: string) {
  return s.toLowerCase().normalize('NFKD').replace(/[̀-ͯ]/g, '').replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
}

const migrations: string[] = [
  `
  CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT);
  CREATE TABLE users (
    id TEXT PRIMARY KEY, username TEXT NOT NULL UNIQUE COLLATE NOCASE, password_hash TEXT NOT NULL,
    is_admin INTEGER NOT NULL DEFAULT 0, preferences TEXT NOT NULL DEFAULT '{}', created_at TEXT NOT NULL
  );
  CREATE TABLE tokens (
    token TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    device_name TEXT, device_type TEXT, created_at TEXT NOT NULL, last_seen_at TEXT NOT NULL
  );
  CREATE TABLE libraries (
    id TEXT PRIMARY KEY, name TEXT NOT NULL, type TEXT NOT NULL, paths TEXT NOT NULL,
    last_scan_at TEXT, created_at TEXT NOT NULL
  );
  CREATE TABLE items (
    id TEXT PRIMARY KEY, library_id TEXT NOT NULL REFERENCES libraries(id) ON DELETE CASCADE,
    type TEXT NOT NULL, parent_id TEXT REFERENCES items(id) ON DELETE CASCADE,
    show_id TEXT, season_id TEXT,
    title TEXT NOT NULL, original_title TEXT, sort_title TEXT, year INTEGER, overview TEXT, tagline TEXT,
    premiere_date TEXT, rating REAL, official_rating TEXT, runtime REAL,
    genres TEXT NOT NULL DEFAULT '[]', studios TEXT NOT NULL DEFAULT '[]', status TEXT,
    season_number INTEGER, episode_number INTEGER, episode_end INTEGER,
    tmdb_id INTEGER, imdb_id TEXT, tvdb_id INTEGER,
    poster TEXT, backdrop TEXT, logo TEXT, thumb TEXT, trailer_url TEXT,
    recommendations TEXT NOT NULL DEFAULT '[]',
    locked_fields TEXT NOT NULL DEFAULT '[]',
    path TEXT, match_key TEXT,
    added_at TEXT NOT NULL, updated_at TEXT NOT NULL, metadata_at TEXT
  );
  CREATE INDEX items_parent ON items(parent_id);
  CREATE INDEX items_show ON items(show_id);
  CREATE INDEX items_lib_type ON items(library_id, type);
  CREATE INDEX items_match ON items(library_id, match_key);
  CREATE TABLE media_sources (
    id TEXT PRIMARY KEY, item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
    path TEXT NOT NULL UNIQUE, container TEXT, size INTEGER, mtime INTEGER, duration REAL, bitrate INTEGER,
    video TEXT, audio TEXT NOT NULL DEFAULT '[]', subs TEXT NOT NULL DEFAULT '[]', chapters TEXT NOT NULL DEFAULT '[]',
    probed_at TEXT
  );
  CREATE INDEX ms_item ON media_sources(item_id);
  CREATE TABLE people (
    id TEXT PRIMARY KEY, tmdb_id INTEGER UNIQUE, name TEXT NOT NULL, profile TEXT,
    biography TEXT, birthday TEXT, deathday TEXT, place_of_birth TEXT, known_for TEXT, fetched_at TEXT
  );
  CREATE TABLE credits (
    item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
    person_id TEXT NOT NULL REFERENCES people(id) ON DELETE CASCADE,
    kind TEXT NOT NULL, role TEXT, sort_order INTEGER NOT NULL DEFAULT 0
  );
  CREATE INDEX credits_item ON credits(item_id);
  CREATE INDEX credits_person ON credits(person_id);
  CREATE TABLE user_data (
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
    played INTEGER NOT NULL DEFAULT 0, position REAL NOT NULL DEFAULT 0, play_count INTEGER NOT NULL DEFAULT 0,
    last_played_at TEXT, favorite INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (user_id, item_id)
  );
  CREATE TABLE subtitles (
    id TEXT PRIMARY KEY, item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
    media_source_id TEXT REFERENCES media_sources(id) ON DELETE CASCADE,
    source TEXT NOT NULL, stream_index INTEGER, language TEXT, title TEXT, format TEXT NOT NULL,
    forced INTEGER NOT NULL DEFAULT 0, is_default INTEGER NOT NULL DEFAULT 0, hearing_impaired INTEGER NOT NULL DEFAULT 0,
    path TEXT, edited_path TEXT, offset_ms INTEGER NOT NULL DEFAULT 0,
    provider TEXT, provider_id TEXT, created_at TEXT NOT NULL
  );
  CREATE INDEX subs_item ON subtitles(item_id);
  CREATE TABLE segments (
    id TEXT PRIMARY KEY, item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
    type TEXT NOT NULL, start REAL NOT NULL, "end" REAL NOT NULL, source TEXT NOT NULL, created_at TEXT NOT NULL
  );
  CREATE INDEX segments_item ON segments(item_id);
  CREATE TABLE fingerprints (
    media_source_id TEXT NOT NULL REFERENCES media_sources(id) ON DELETE CASCADE,
    region TEXT NOT NULL, region_start REAL NOT NULL, data BLOB NOT NULL, created_at TEXT NOT NULL,
    PRIMARY KEY (media_source_id, region)
  );
  CREATE TABLE downloads (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE, media_source_id TEXT NOT NULL,
    quality TEXT NOT NULL, audio_index INTEGER, status TEXT NOT NULL, progress REAL NOT NULL DEFAULT 0,
    file_key TEXT, size INTEGER, error TEXT, created_at TEXT NOT NULL
  );
  `,
  // 2: how a token was issued. 'skjold' = «Logg inn med Skjold» or Skjold Cloud (the web shows the Skjold ring).
  `ALTER TABLE tokens ADD COLUMN via TEXT;`,
];

db.exec('CREATE TABLE IF NOT EXISTS schema_version (version INTEGER NOT NULL)');
const row = db.prepare('SELECT version FROM schema_version').get() as { version: number } | undefined;
let version = row?.version ?? 0;
if (!row) db.prepare('INSERT INTO schema_version (version) VALUES (0)').run();
while (version < migrations.length) {
  db.exec('BEGIN');
  try {
    db.exec(migrations[version]!);
    version++;
    db.prepare('UPDATE schema_version SET version = ?').run(version);
    db.exec('COMMIT');
  } catch (e) {
    db.exec('ROLLBACK');
    throw e;
  }
}

type Params = SQLInputValue[];
const stmtCache = new Map<string, ReturnType<DatabaseSync['prepare']>>();
function stmt(sql: string) {
  let s = stmtCache.get(sql);
  if (!s) {
    s = db.prepare(sql);
    stmtCache.set(sql, s);
  }
  return s;
}

export function all<T = any>(sql: string, ...params: Params): T[] {
  return stmt(sql).all(...params) as T[];
}
export function get<T = any>(sql: string, ...params: Params): T | undefined {
  return stmt(sql).get(...params) as T | undefined;
}
export function run(sql: string, ...params: Params) {
  return stmt(sql).run(...params);
}
export function tx<T>(fn: () => T): T {
  db.exec('BEGIN');
  try {
    const r = fn();
    db.exec('COMMIT');
    return r;
  } catch (e) {
    db.exec('ROLLBACK');
    throw e;
  }
}

export function json<T>(s: string | null | undefined, fallback: T): T {
  if (!s) return fallback;
  try {
    return JSON.parse(s) as T;
  } catch {
    return fallback;
  }
}
