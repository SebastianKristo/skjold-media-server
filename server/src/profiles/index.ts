/**
 * Household profiles – «Hvem ser på?» (docs/PROFILES.md). A household device (TV, tablet, browser that an admin shared
 * with the household) can switch between the household's users without passwords; a profile may have a 4-digit PIN.
 */
import crypto from 'node:crypto';
import type { FastifyRequest } from 'fastify';
import { all, get, run } from '../db.js';
import { NO_PASSWORD, publicUser, type UserRow } from '../auth.js';
import { avatarUrlFor } from '../avatars.js';
import { engineActive, engineState } from '../engine/state.js';
import { badRequest, forbidden, HttpError, newId, notFound, now } from '../util/misc.js';
import { ratingAge } from './ageRating.js';
import { parseAvatar, type ProfileAvatar } from './schema.js';

const TV_TYPES = new Set(['tvos', 'appletv', 'androidtv', 'tv', 'googletv', 'firetv']);

interface TokenRow {
  token: string;
  user_id: string;
  device_name: string | null;
  device_type: string | null;
  household_device: number | null;
  is_admin: number;
}

const tokenRow = (token: string) =>
  get<TokenRow>('SELECT t.token, t.user_id, t.device_name, t.device_type, t.household_device, u.is_admin FROM tokens t JOIN users u ON u.id = t.user_id WHERE t.token = ?', token);

/** Shared with the household: set explicitly («Del enheten med husstanden»), or by default a TV signed in by an admin. */
export function isHouseholdDevice(token: string | undefined): boolean {
  if (!token) return false;
  const t = tokenRow(token);
  if (!t) return false;
  if (t.household_device != null) return t.household_device === 1;
  return !!t.is_admin && TV_TYPES.has(String(t.device_type ?? '').toLowerCase());
}

export function deviceInfo(req: FastifyRequest) {
  const t = tokenRow(req.user.token);
  return {
    householdDevice: isHouseholdDevice(req.user.token),
    /** only an administrator can share / stop sharing a device */
    canChange: req.user.isAdmin,
    explicit: t?.household_device != null,
    deviceName: t?.device_name ?? null,
    deviceType: t?.device_type ?? null,
  };
}

export function setHouseholdDevice(req: FastifyRequest, on: unknown) {
  if (!req.user.isAdmin) throw forbidden('Bare en administrator kan dele enheten med husstanden');
  if (typeof on !== 'boolean') throw badRequest('householdDevice må være true eller false');
  run('UPDATE tokens SET household_device = ? WHERE token = ?', on ? 1 : 0, req.user.token);
  return deviceInfo(req);
}

function requireHousehold(req: FastifyRequest) {
  if (!isHouseholdDevice(req.user?.token)) throw forbidden('Denne enheten deles ikke med husstanden');
}

const nameOf = (u: UserRow) => u.display_name || u.username;

function profileView(u: UserRow, activeId: string) {
  return {
    id: u.id,
    name: nameOf(u),
    avatarUrl: avatarUrlFor(u),
    avatar: parseAvatar(u.profile_avatar),
    isKid: !!u.is_kid,
    hasPin: !!u.pin_hash,
    isAdmin: !!u.is_admin,
    active: u.id === activeId,
  };
}

export function listProfiles(req: FastifyRequest) {
  requireHousehold(req);
  return all<UserRow & { created_at: string }>('SELECT * FROM users WHERE active != 0 AND in_household != 0 ORDER BY is_kid, created_at').map((u) =>
    profileView(u, req.user.id),
  );
}

// ---------- PIN ----------

const SCRYPT = { N: 16384, r: 8, p: 1 };
export function hashPin(pin: string) {
  const salt = crypto.randomBytes(16);
  return ['scrypt', salt.toString('base64'), crypto.scryptSync(pin, salt, 32, SCRYPT).toString('base64')].join(':');
}
function verifyPin(pin: string, stored: string) {
  const [alg, salt, hash] = stored.split(':');
  if (alg !== 'scrypt' || !salt || !hash) return false;
  const expected = Buffer.from(hash, 'base64');
  const actual = crypto.scryptSync(pin, Buffer.from(salt, 'base64'), expected.length, SCRYPT);
  return crypto.timingSafeEqual(expected, actual);
}
const validPin = (v: unknown): v is string => typeof v === 'string' && /^\d{4}$/.test(v);

export const pinLimits = { maxFails: 5, lockMs: 60_000 };
const fails = new Map<string, { n: number; until: number }>();

function pinError(status: number, body: Record<string, unknown>) {
  const e = new HttpError(status, String(body.message ?? body.error));
  (e as any).body = body;
  return e;
}

/** POST /api/profiles/:id/switch – new token for the same device (same name/type), the old one stops working. */
export function switchProfile(req: FastifyRequest, id: string, pin: unknown) {
  requireHousehold(req);
  const target = get<UserRow>('SELECT * FROM users WHERE id = ? AND active != 0 AND in_household != 0', id);
  if (!target) throw notFound('Profilen finnes ikke');
  const key = `${id}:${crypto.createHash('sha256').update(req.user.token).digest('hex').slice(0, 16)}`;
  if (target.pin_hash && target.id !== req.user.id) {
    let f = fails.get(key);
    if (f?.until && f.until > Date.now()) {
      throw pinError(429, { error: 'locked', message: 'For mange feil PIN-forsøk – vent litt', retryAfter: Math.ceil((f.until - Date.now()) / 1000) });
    }
    if (f?.until) f = undefined; // the lock has run out
    if (!validPin(pin) || !verifyPin(pin, target.pin_hash)) {
      const n = (f?.n ?? 0) + 1;
      const locked = n >= pinLimits.maxFails;
      fails.set(key, { n, until: locked ? Date.now() + pinLimits.lockMs : 0 });
      throw pinError(401, {
        error: 'pin',
        message: locked ? 'Feil PIN-kode – prøv igjen om ett minutt' : 'Feil PIN-kode',
        attemptsLeft: Math.max(0, pinLimits.maxFails - n),
        ...(locked ? { retryAfter: Math.ceil(pinLimits.lockMs / 1000) } : {}),
      });
    }
    fails.delete(key);
  }
  const old = tokenRow(req.user.token)!;
  const token = crypto.randomBytes(32).toString('base64url');
  run(
    'INSERT INTO tokens (token, user_id, device_name, device_type, created_at, last_seen_at, household_device) VALUES (?, ?, ?, ?, ?, ?, 1)',
    token, target.id, old.device_name, old.device_type, now(), now(),
  );
  run('DELETE FROM tokens WHERE token = ?', req.user.token);
  void syncParental(target.id);
  return { token, user: publicUser(target) };
}

// ---------- CRUD ----------

function parseAvatarInput(v: unknown): string | null {
  if (v === null) return null;
  const a = v as Partial<ProfileAvatar>;
  if (!a || typeof a !== 'object' || a.kind !== 'emoji' || typeof a.value !== 'string' || !a.value.trim() || [...a.value].length > 8) throw badRequest('Ugyldig avatar');
  const bg = typeof a.bg === 'string' && /^#[0-9a-f]{3,8}$/i.test(a.bg) ? a.bg : '#F0C46A';
  return JSON.stringify({ kind: 'emoji', value: a.value.trim(), bg });
}

function parseMaxRating(v: unknown): string | null {
  if (v === null || v === '') return null;
  if (typeof v !== 'string' || ratingAge(v) == null) throw badRequest('Ugyldig aldersgrense (bruk f.eks. A, 7, 9, 12, 15 eller 18)');
  return v.trim().toUpperCase();
}

function uniqueUsername(name: string) {
  const base = name.trim().toLowerCase().normalize('NFKD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9æøå._-]+/g, '') || 'profil';
  let u = base;
  for (let i = 2; get('SELECT 1 AS x FROM users WHERE username = ?', u); i++) u = `${base}${i}`;
  return u;
}

export interface ProfileBody {
  name?: string;
  avatar?: unknown;
  isKid?: boolean;
  maxRating?: string | null;
  pin?: string | null;
  inHousehold?: boolean;
}

export function createProfile(req: FastifyRequest, b: ProfileBody) {
  if (!req.user.isAdmin) throw forbidden();
  const name = String(b?.name ?? '').trim();
  if (!name || name.length > 40) throw badRequest('Navn mangler (maks 40 tegn)');
  if (b.pin != null && b.pin !== '' && !validPin(b.pin)) throw badRequest('PIN må være fire sifre');
  const id = newId();
  const isKid = !!b.isKid;
  run(
    `INSERT INTO users (id, username, password_hash, is_admin, preferences, created_at, display_name, profile_avatar, is_kid, max_rating, pin_hash, in_household)
     VALUES (?, ?, ?, 0, '{}', ?, ?, ?, ?, ?, ?, 1)`,
    id, uniqueUsername(name), NO_PASSWORD, now(), name,
    b.avatar !== undefined ? parseAvatarInput(b.avatar) : JSON.stringify({ kind: 'emoji', value: isKid ? '🐻' : '🙂', bg: isKid ? '#7DD3A8' : '#F0C46A' }),
    isKid ? 1 : 0, isKid ? parseMaxRating(b.maxRating ?? '7') : parseMaxRating(b.maxRating ?? null), validPin(b.pin) ? hashPin(b.pin) : null,
  );
  void syncParental(id);
  return publicUser(get<UserRow>('SELECT * FROM users WHERE id = ?', id)!);
}

export function updateProfile(req: FastifyRequest, id: string, b: ProfileBody) {
  const u = get<UserRow>('SELECT * FROM users WHERE id = ?', id);
  if (!u) throw notFound('Profilen finnes ikke');
  const self = u.id === req.user.id;
  if (!req.user.isAdmin && !self) throw forbidden();
  const adminOnly = ['name', 'isKid', 'maxRating', 'inHousehold'] as const;
  if (!req.user.isAdmin && adminOnly.some((k) => b?.[k] !== undefined)) throw forbidden('Bare en administrator kan endre dette');
  if (b.name !== undefined) {
    const name = String(b.name).trim();
    if (!name || name.length > 40) throw badRequest('Navn mangler (maks 40 tegn)');
    run('UPDATE users SET display_name = ? WHERE id = ?', name, id);
  }
  if (b.avatar !== undefined) run('UPDATE users SET profile_avatar = ? WHERE id = ?', parseAvatarInput(b.avatar), id);
  if (b.isKid !== undefined) {
    if (b.isKid && u.is_admin) throw badRequest('En administrator kan ikke være barneprofil');
    run('UPDATE users SET is_kid = ? WHERE id = ?', b.isKid ? 1 : 0, id);
    if (b.isKid && b.maxRating === undefined && !u.max_rating) run("UPDATE users SET max_rating = '7' WHERE id = ?", id);
  }
  if (b.maxRating !== undefined) run('UPDATE users SET max_rating = ? WHERE id = ?', parseMaxRating(b.maxRating), id);
  if (b.pin !== undefined) {
    if (b.pin === null || b.pin === '') run('UPDATE users SET pin_hash = NULL WHERE id = ?', id);
    else if (validPin(b.pin)) run('UPDATE users SET pin_hash = ? WHERE id = ?', hashPin(b.pin), id);
    else throw badRequest('PIN må være fire sifre');
  }
  if (b.inHousehold !== undefined) run('UPDATE users SET in_household = ? WHERE id = ?', b.inHousehold ? 1 : 0, id);
  void syncParental(id);
  return publicUser(get<UserRow>('SELECT * FROM users WHERE id = ?', id)!);
}

export function deleteProfile(req: FastifyRequest, id: string) {
  if (!req.user.isAdmin) throw forbidden();
  if (id === req.user.id) throw badRequest('Du kan ikke slette din egen profil');
  const u = get<UserRow>('SELECT * FROM users WHERE id = ?', id);
  if (!u) throw notFound('Profilen finnes ikke');
  run('DELETE FROM users WHERE id = ?', id);
  return { ok: true };
}

// ---------- Jellyfin parental control ----------

const synced = new Map<string, string>();

/**
 * Engine mode: MaxParentalRating (+ BlockUnratedItems) on the profile's hidden Jellyfin user, so Jellyfin itself
 * filters too. Jellyfin 10.9+ rates by age (e.g. "12" = 12, "PG-13" = 13), so the age of max_rating is used.
 */
export async function syncParental(userId: string, force = false) {
  if (!engineActive() || !engineState.ready) return;
  const u = get<UserRow>('SELECT * FROM users WHERE id = ?', userId);
  if (!u) return;
  const kid = !!u.is_kid;
  const age = kid ? ratingAge(u.max_rating || '7') ?? 0 : null;
  const key = `${engineState.serverId}:${kid}:${age}`;
  if (!force && synced.get(userId) === key) return;
  try {
    const { jfUser } = await import('../engine/jellyfin/users.js');
    const { jf } = await import('../engine/jellyfin/client.js');
    const jid = await jfUser(userId);
    const full = await jf<any>('GET', `/Users/${jid}`);
    const policy = {
      ...full.Policy,
      MaxParentalRating: age,
      BlockUnratedItems: kid ? ['Movie', 'Trailer', 'Series', 'Other', 'ChannelContent', 'LiveTvProgram'] : [],
    };
    await jf('POST', `/Users/${jid}/Policy`, { body: policy });
    synced.set(userId, key);
  } catch {
    /* best effort – Skjold's own filter (profiles/hooks.ts) still applies */
  }
}
