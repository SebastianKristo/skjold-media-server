import crypto from 'node:crypto';
import type { FastifyRequest } from 'fastify';
import { get, run, json } from './db.js';
import { HttpError, newId, now } from './util/misc.js';
import { avatarUrlFor } from './avatars.js'; // also adds the active/source/display_name/avatar_* columns
import { profileFields, type ProfileColumns } from './profiles/schema.js'; // also adds the profile columns (docs/PROFILES.md)

export interface Preferences {
  subtitleLanguage: string | null;
  subtitleMode: 'off' | 'auto' | 'always' | 'forcedOnly';
  audioLanguage: string | null;
  qualityWifi: string;
  qualityCellular: string;
  autoSkipIntro: boolean;
  autoPlayNext: boolean;
  metadataLanguage: string;
}

export const defaultPreferences: Preferences = {
  subtitleLanguage: 'nor',
  subtitleMode: 'auto',
  audioLanguage: null,
  qualityWifi: 'original',
  qualityCellular: '720p-3',
  autoSkipIntro: false,
  autoPlayNext: true,
  metadataLanguage: 'nb-NO',
};

export interface UserRow extends ProfileColumns {
  id: string;
  username: string;
  password_hash: string;
  is_admin: number;
  preferences: string;
  active?: number | null;
  source?: string | null;
  display_name?: string | null;
  avatar_etag?: string | null;
}

export interface AuthUser {
  id: string;
  username: string;
  isAdmin: boolean;
  isKid?: boolean;
  maxRating?: string | null;
  preferences: Preferences;
  token: string;
  /** true when this token came from «Logg inn med Skjold» / Skjold Cloud (tokens.via = 'skjold') */
  skjoldSession: boolean;
}

/** tokens.via / exchange_codes.via for sign-ins with the Skjold account. */
export const VIA_SKJOLD = 'skjold';

const SCRYPT = { N: 16384, r: 8, p: 1 };

export function hashPassword(password: string): string {
  const salt = crypto.randomBytes(16);
  const hash = crypto.scryptSync(password, salt, 64, SCRYPT);
  return ['scrypt', salt.toString('base64'), hash.toString('base64')].join(':');
}

export function verifyPassword(password: string, stored: string): boolean {
  const [alg, saltB64, hashB64] = stored.split(':');
  if (alg !== 'scrypt' || !saltB64 || !hashB64) return false;
  const expected = Buffer.from(hashB64, 'base64');
  const actual = crypto.scryptSync(password, Buffer.from(saltB64, 'base64'), expected.length, SCRYPT);
  return crypto.timingSafeEqual(expected, actual);
}

/** Marker hash for accounts without a password (created from a Skjold account) – verifyPassword() always fails. */
export const NO_PASSWORD = '!nopassword';
export const hasPassword = (stored: string) => !stored.startsWith('!');

export function createUser(username: string, password: string, isAdmin: boolean) {
  if (!username?.trim() || !password || password.length < 4)
    throw new HttpError(400, 'Brukernavn og passord (minst 4 tegn) kreves');
  if (get('SELECT id FROM users WHERE username = ?', username.trim())) throw new HttpError(409, 'Brukernavnet er tatt');
  const id = newId();
  run(
    'INSERT INTO users (id, username, password_hash, is_admin, preferences, created_at) VALUES (?, ?, ?, ?, ?, ?)',
    id,
    username.trim(),
    hashPassword(password),
    isAdmin ? 1 : 0,
    JSON.stringify(defaultPreferences),
    now(),
  );
  return id;
}

/** `via` = how the user signed in ('skjold' for the Skjold account, else null). */
export function issueToken(userId: string, deviceName?: string, deviceType?: string, via?: string | null) {
  const token = crypto.randomBytes(32).toString('base64url');
  run(
    'INSERT INTO tokens (token, user_id, device_name, device_type, via, created_at, last_seen_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
    token,
    userId,
    deviceName ?? null,
    deviceType ?? null,
    via ?? null,
    now(),
    now(),
  );
  return token;
}

export function publicUser(row: UserRow) {
  return {
    id: row.id,
    username: row.username,
    isAdmin: !!row.is_admin,
    /** false for accounts created from a Skjold account (Skjold Cloud setup) until a password is chosen */
    hasPassword: hasPassword(row.password_hash),
    /** name from Skjold (null for local users) – clients show it instead of the username when set */
    displayName: row.display_name ?? null,
    /** `/api/users/:id/avatar?v=…` or null */
    avatarUrl: avatarUrlFor(row),
    /** 'skjold' = created from a Skjold account (Skjold Cloud) */
    source: row.source ?? null,
    active: row.active !== 0,
    // household profiles: avatar, isKid, maxRating, hasPin, inHousehold
    ...profileFields(row),
    preferences: { ...defaultPreferences, ...json<Partial<Preferences>>(row.preferences, {}) },
  };
}

/** publicUser() for the signed-in user, with `skjoldSession` (the web shows the Skjold ring when true). */
export function selfUser(row: UserRow, skjoldSession: boolean) {
  return { ...publicUser(row), skjoldSession };
}

const touchCache = new Map<string, number>();

export function userFromToken(token: string | undefined): AuthUser | null {
  if (!token) return null;
  const row = get<UserRow & { token: string; via: string | null }>(
    'SELECT u.*, t.token, t.via FROM tokens t JOIN users u ON u.id = t.user_id WHERE t.token = ? AND u.active != 0',
    token,
  );
  if (!row) return null;
  const last = touchCache.get(token) ?? 0;
  if (Date.now() - last > 60_000) {
    touchCache.set(token, Date.now());
    run('UPDATE tokens SET last_seen_at = ? WHERE token = ?', now(), token);
  }
  return { ...publicUser(row), token, skjoldSession: row.via === VIA_SKJOLD };
}

export function tokenFromRequest(req: FastifyRequest): string | undefined {
  const h = req.headers.authorization;
  if (h?.startsWith('Bearer ')) return h.slice(7).trim();
  const q = (req.query as Record<string, string> | undefined)?.token;
  if (q) return q;
  const xt = req.headers['x-skjold-token'];
  if (typeof xt === 'string') return xt;
  return undefined;
}

declare module 'fastify' {
  interface FastifyRequest {
    user: AuthUser;
  }
}

export function requireAdmin(req: FastifyRequest) {
  if (!req.user?.isAdmin) throw new HttpError(403, 'Krever administrator');
}
