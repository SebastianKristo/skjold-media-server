// Passwordless sign-in: shared tables, helpers, device codes (code / QR) and one-time exchange codes.
// Tables live here (CREATE TABLE IF NOT EXISTS at import) instead of in db.ts migrations.
import crypto from 'node:crypto';
import type { FastifyRequest } from 'fastify';
import { db, get, run } from '../db.js';
import { getSettings } from '../settings.js';
import { HttpError, now } from '../util/misc.js';

db.exec(`
  CREATE TABLE IF NOT EXISTS device_logins (
    code TEXT PRIMARY KEY,
    poll_hash TEXT NOT NULL UNIQUE,
    device_name TEXT, device_type TEXT, ip TEXT,
    status TEXT NOT NULL DEFAULT 'pending',          -- pending | approved | denied
    user_id TEXT REFERENCES users(id) ON DELETE CASCADE,
    delivered INTEGER NOT NULL DEFAULT 0,             -- token handed out (single use)
    created_at TEXT NOT NULL, expires_at INTEGER NOT NULL
  );
  CREATE TABLE IF NOT EXISTS exchange_codes (
    code_hash TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    created_at TEXT NOT NULL, expires_at INTEGER NOT NULL
  );
  CREATE TABLE IF NOT EXISTS passkeys (
    id TEXT PRIMARY KEY,                              -- credential id (base64url)
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    public_key BLOB NOT NULL, counter INTEGER NOT NULL DEFAULT 0, transports TEXT NOT NULL DEFAULT '[]',
    device_type TEXT, backed_up INTEGER NOT NULL DEFAULT 0, aaguid TEXT,
    name TEXT NOT NULL, created_at TEXT NOT NULL, last_used_at TEXT
  );
  CREATE INDEX IF NOT EXISTS passkeys_user ON passkeys(user_id);
  CREATE TABLE IF NOT EXISTS webauthn_challenges (
    id TEXT PRIMARY KEY, kind TEXT NOT NULL,          -- register | login
    user_id TEXT REFERENCES users(id) ON DELETE CASCADE,
    challenge TEXT NOT NULL, rp_id TEXT NOT NULL, expires_at INTEGER NOT NULL
  );
  CREATE TABLE IF NOT EXISTS oidc_states (
    state TEXT PRIMARY KEY, code_verifier TEXT NOT NULL, nonce TEXT NOT NULL,
    redirect_uri TEXT NOT NULL, target TEXT NOT NULL, return_origin TEXT NOT NULL,
    link_user_id TEXT REFERENCES users(id) ON DELETE CASCADE,
    expires_at INTEGER NOT NULL
  );
  CREATE TABLE IF NOT EXISTS skjold_id_links (
    issuer TEXT NOT NULL, sub TEXT NOT NULL,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    email TEXT, name TEXT, created_at TEXT NOT NULL, last_login_at TEXT,
    PRIMARY KEY (issuer, sub)
  );
  CREATE INDEX IF NOT EXISTS skjold_id_links_user ON skjold_id_links(user_id);
`);
// Columns added after the first version of these tables.
const linkCols = (db.prepare('PRAGMA table_info(skjold_id_links)').all() as { name: string }[]).map((c) => c.name);
if (!linkCols.includes('picture')) db.exec('ALTER TABLE skjold_id_links ADD COLUMN picture TEXT');
// How the code was made ('skjold' = Logg inn med Skjold); handed on to the token from /api/auth/exchange.
const exchangeCols = (db.prepare('PRAGMA table_info(exchange_codes)').all() as { name: string }[]).map((c) => c.name);
if (!exchangeCols.includes('via')) db.exec('ALTER TABLE exchange_codes ADD COLUMN via TEXT');

export const sha256 = (s: string) => crypto.createHash('sha256').update(s).digest('base64url');

/** Remove expired short-lived rows (device codes, exchange codes, challenges, OIDC states). */
export function purgeExpired(nowMs = Date.now()) {
  run('DELETE FROM device_logins WHERE expires_at < ?', nowMs - 60_000);
  run('DELETE FROM exchange_codes WHERE expires_at < ?', nowMs);
  run('DELETE FROM webauthn_challenges WHERE expires_at < ?', nowMs);
  run('DELETE FROM oidc_states WHERE expires_at < ?', nowMs);
}

// ───────────────────────────── Rate limiting (in memory, per key)

const buckets = new Map<string, { count: number; resetAt: number }>();

/** Count one hit for `key`; throws 429 when more than `max` hits happen within `windowMs`. */
export function rateLimit(key: string, max: number, windowMs: number, nowMs = Date.now()) {
  const b = buckets.get(key);
  if (!b || b.resetAt <= nowMs) {
    buckets.set(key, { count: 1, resetAt: nowMs + windowMs });
    if (buckets.size > 10_000) for (const [k, v] of buckets) if (v.resetAt <= nowMs) buckets.delete(k);
    return;
  }
  b.count++;
  if (b.count > max) throw new HttpError(429, 'For mange forsøk – vent litt');
}

/** Throw 429 if `key` already reached `max` (without counting); pair with rateLimit() on failures. */
export function checkLimit(key: string, max: number, nowMs = Date.now()) {
  const b = buckets.get(key);
  if (b && b.resetAt > nowMs && b.count >= max) throw new HttpError(429, 'For mange forsøk – vent litt');
}

export function resetRateLimits() {
  buckets.clear();
}

// ───────────────────────────── Origins and redirects

function firstHeader(v: string | string[] | undefined): string | undefined {
  const s = Array.isArray(v) ? v[0] : v;
  return s?.split(',')[0]?.trim() || undefined;
}

/** `proto://host[:port]` the client used, honouring X-Forwarded-Proto/Host and Cloudflare's CF-Visitor. */
export function requestOrigin(req: Pick<FastifyRequest, 'headers' | 'protocol'>): string {
  let proto = firstHeader(req.headers['x-forwarded-proto']);
  if (!proto) {
    try {
      proto = JSON.parse(String(req.headers['cf-visitor'] ?? '')).scheme;
    } catch {
      /* not behind Cloudflare */
    }
  }
  proto = proto === 'https' || proto === 'http' ? proto : req.protocol === 'https' ? 'https' : 'http';
  let host = firstHeader(req.headers['x-forwarded-host']) ?? firstHeader(req.headers.host) ?? 'localhost';
  if (!/^[a-z0-9.\-]+(:\d+)?$|^\[[0-9a-f:.]+\](:\d+)?$/i.test(host)) host = 'localhost';
  // drop default ports so the origin matches what the browser reports
  host = host.replace(proto === 'https' ? /:443$/ : /:80$/, '');
  return `${proto}://${host.toLowerCase()}`;
}

/** Base URL used in links/QR codes handed to other devices: `remoteUrl` when set, else the request origin. */
export function publicBase(req: Pick<FastifyRequest, 'headers' | 'protocol'>): string {
  const remote = getSettings().remoteUrl?.trim().replace(/\/+$/, '');
  return remote && /^https?:\/\//i.test(remote) ? remote : requestOrigin(req);
}

export function originOf(url: string): string | null {
  try {
    const u = new URL(url);
    return u.protocol === 'http:' || u.protocol === 'https:' ? u.origin : null;
  } catch {
    return null;
  }
}

/**
 * Validate a post-login redirect target. Allowed: `skjold://…` (apps), same-origin paths (`/…`, not `//…`)
 * and absolute http(s) URLs whose origin is in `allowedOrigins`. Returns the target or null.
 */
export function validateRedirect(target: unknown, allowedOrigins: string[] = []): string | null {
  if (typeof target !== 'string' || !target || target.length > 2048) return null;
  // eslint-disable-next-line no-control-regex
  if (/[\u0000- \u007f\\]/.test(target)) return null;
  if (/^skjold:/i.test(target)) {
    try {
      return new URL(target).protocol === 'skjold:' ? target : null;
    } catch {
      return null;
    }
  }
  if (target.startsWith('/')) return target.startsWith('//') ? null : target;
  const origin = originOf(target);
  return origin && allowedOrigins.map((o) => o.toLowerCase()).includes(origin.toLowerCase()) ? target : null;
}

/** Append query parameters to a redirect target (works for paths, http(s) and skjold:// URLs). */
export function withParams(target: string, params: Record<string, string>): string {
  const [beforeHash, hash] = target.split('#', 2) as [string, string | undefined];
  const qs = new URLSearchParams(params).toString();
  return `${beforeHash}${beforeHash.includes('?') ? '&' : '?'}${qs}${hash !== undefined ? `#${hash}` : ''}`;
}

// ───────────────────────────── Device login (code / QR)

export const CODE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
export const DEVICE_CODE_TTL_MS = 10 * 60_000;
export const DEVICE_POLL_INTERVAL = 2;

export function generateDeviceCode(): string {
  let s = '';
  for (let i = 0; i < 6; i++) s += CODE_ALPHABET[crypto.randomInt(CODE_ALPHABET.length)];
  return s;
}

/** "k7q-4mx " → "K7Q4MX"; null when it can't be a valid code. */
export function normalizeDeviceCode(input: unknown): string | null {
  if (typeof input !== 'string') return null;
  const c = input.toUpperCase().replace(/[\s\-–_.]/g, '');
  if (c.length !== 6) return null;
  for (const ch of c) if (!CODE_ALPHABET.includes(ch)) return null;
  return c;
}

export const displayCode = (code: string) => `${code.slice(0, 3)}-${code.slice(3)}`;

interface DeviceRow {
  code: string;
  poll_hash: string;
  device_name: string | null;
  device_type: string | null;
  ip: string | null;
  status: 'pending' | 'approved' | 'denied';
  user_id: string | null;
  delivered: number;
  created_at: string;
  expires_at: number;
}

export function startDeviceLogin(opts: { deviceName?: unknown; deviceType?: unknown; ip?: string; baseUrl: string; nowMs?: number }) {
  const nowMs = opts.nowMs ?? Date.now();
  purgeExpired(nowMs);
  if (opts.ip) {
    const active = get<{ c: number }>("SELECT COUNT(*) AS c FROM device_logins WHERE ip = ? AND status = 'pending' AND expires_at > ?", opts.ip, nowMs)!.c;
    if (active >= 5) throw new HttpError(429, 'For mange aktive koder – vent litt');
  }
  const clip = (v: unknown, fallback: string) => (typeof v === 'string' && v.trim() ? v.trim().slice(0, 80) : fallback);
  const pollToken = crypto.randomBytes(32).toString('base64url');
  let code = generateDeviceCode();
  for (let i = 0; i < 10 && get('SELECT code FROM device_logins WHERE code = ?', code); i++) code = generateDeviceCode();
  if (get('SELECT code FROM device_logins WHERE code = ?', code)) throw new HttpError(503, 'Prøv igjen');
  const expiresAt = nowMs + DEVICE_CODE_TTL_MS;
  run(
    'INSERT INTO device_logins (code, poll_hash, device_name, device_type, ip, created_at, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
    code,
    sha256(pollToken),
    clip(opts.deviceName, 'Ukjent enhet'),
    clip(opts.deviceType, 'unknown'),
    opts.ip ?? null,
    new Date(nowMs).toISOString(),
    expiresAt,
  );
  return {
    code,
    displayCode: displayCode(code),
    qrUrl: `${opts.baseUrl.replace(/\/+$/, '')}/link?code=${code}`,
    pollToken,
    interval: DEVICE_POLL_INTERVAL,
    expiresAt: new Date(expiresAt).toISOString(),
  };
}

export type PollResult =
  | { status: 'pending' | 'denied' | 'expired' }
  | { status: 'approved'; userId: string; deviceName: string | null; deviceType: string | null };

/**
 * Poll state for a pollToken. `approved` (with userId) is returned exactly once – the caller issues the token.
 * Afterwards (or for unknown tokens) the result is `expired`.
 */
export function pollDeviceLogin(pollToken: unknown, nowMs = Date.now()): PollResult {
  if (typeof pollToken !== 'string' || !pollToken) return { status: 'expired' };
  const row = get<DeviceRow>('SELECT * FROM device_logins WHERE poll_hash = ?', sha256(pollToken));
  if (!row || row.delivered) return { status: 'expired' };
  if (row.status === 'denied') return { status: 'denied' };
  if (row.expires_at <= nowMs) return { status: 'expired' };
  if (row.status === 'pending' || !row.user_id) return { status: 'pending' };
  // approved – hand out once (atomic: only the first UPDATE wins)
  const r = run('UPDATE device_logins SET delivered = 1 WHERE code = ? AND delivered = 0', row.code);
  if (Number(r.changes) !== 1) return { status: 'expired' };
  return { status: 'approved', userId: row.user_id, deviceName: row.device_name, deviceType: row.device_type };
}

function activeDevice(code: unknown, nowMs: number): DeviceRow {
  const c = normalizeDeviceCode(code);
  const row = c ? get<DeviceRow>('SELECT * FROM device_logins WHERE code = ?', c) : undefined;
  if (!row || row.expires_at <= nowMs || row.delivered) throw new HttpError(404, 'Koden finnes ikke eller er utløpt');
  return row;
}

export function lookupDeviceLogin(code: unknown, nowMs = Date.now()) {
  const row = activeDevice(code, nowMs);
  return {
    code: row.code,
    displayCode: displayCode(row.code),
    deviceName: row.device_name,
    deviceType: row.device_type,
    createdAt: row.created_at,
    expiresAt: new Date(row.expires_at).toISOString(),
    ip: row.ip,
    status: row.status,
  };
}

export function approveDeviceLogin(code: unknown, userId: string, nowMs = Date.now()) {
  const row = activeDevice(code, nowMs);
  if (row.status !== 'pending') throw new HttpError(409, row.status === 'approved' ? 'Enheten er allerede godkjent' : 'Koden er avvist');
  run("UPDATE device_logins SET status = 'approved', user_id = ? WHERE code = ? AND status = 'pending'", userId, row.code);
  return { ok: true as const };
}

export function denyDeviceLogin(code: unknown, nowMs = Date.now()) {
  const row = activeDevice(code, nowMs);
  if (row.status !== 'pending') throw new HttpError(409, 'Koden er allerede behandlet');
  run("UPDATE device_logins SET status = 'denied' WHERE code = ?", row.code);
  return { ok: true as const };
}

// ───────────────────────────── One-time exchange codes (browser flow → app)

export const EXCHANGE_TTL_MS = 60_000;

/** `via` = how the user signed in ('skjold' or null); the token from the code gets the same value. */
export function createExchangeCode(userId: string, via: string | null = null, nowMs = Date.now()) {
  const code = crypto.randomBytes(24).toString('base64url');
  run(
    'INSERT INTO exchange_codes (code_hash, user_id, via, created_at, expires_at) VALUES (?, ?, ?, ?, ?)',
    sha256(code),
    userId,
    via,
    now(),
    nowMs + EXCHANGE_TTL_MS,
  );
  return { code, expiresAt: new Date(nowMs + EXCHANGE_TTL_MS).toISOString() };
}

/** Consume a code (always deleted on first use). Returns the user id and `via`, or null if unknown/expired. */
export function consumeExchangeCode(code: unknown, nowMs = Date.now()): { userId: string; via: string | null } | null {
  if (typeof code !== 'string' || !code || code.length > 200) return null;
  const row = get<{ user_id: string; via: string | null; expires_at: number }>(
    'DELETE FROM exchange_codes WHERE code_hash = ? RETURNING user_id, via, expires_at',
    sha256(code),
  );
  if (!row || row.expires_at <= nowMs) return null;
  return { userId: row.user_id, via: row.via ?? null };
}
