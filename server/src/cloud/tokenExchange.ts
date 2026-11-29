// B3 (docs/SKJOLD-CLOUD.md): the Skjold Media apps sign in with Skjold-hjem once (public client `skjold-media-app`) and
// hand the id_token to the server they picked. We verify it against the issuer's JWKS (ES256) and issue a normal token.
import crypto from 'node:crypto';
import { get, run } from '../db.js';
import { createUser } from '../auth.js';
import { getSettings } from '../settings.js';
import { HttpError, now } from '../util/misc.js';
import { afterSkjoldLogin, assertJson, issuerSetting } from '../passwordless/skjoldId.js';

export const APP_CLIENT_ID = 'skjold-media-app';
const MAX_AGE_MS = 10 * 60_000;
const SKEW_MS = 60_000;

type Jwk = crypto.JsonWebKey & { kid?: string; alg?: string; use?: string };

let discovered: { key: string; at: number; issuer: string; jwksUri: string } | null = null;
let jwks: { uri: string; at: number; keys: Jwk[] } | null = null;

async function getJson(url: string) {
  let res: Response;
  try {
    res = await fetch(url, { headers: { accept: 'application/json' }, signal: AbortSignal.timeout(10_000) });
  } catch (e) {
    throw new HttpError(502, `Fikk ikke kontakt med Skjold-ID (${new URL(url).origin}): ${(e as Error)?.message ?? 'ukjent feil'}`);
  }
  assertJson(res, url);
  if (!res.ok) throw new HttpError(502, `Skjold-ID svarte HTTP ${res.status} på ${new URL(url).pathname}`);
  return (await res.json()) as Record<string, unknown>;
}

async function metadata() {
  const base = issuerSetting();
  if (discovered && discovered.key === base && Date.now() - discovered.at < 3600_000) return discovered;
  const m = await getJson(`${base}/.well-known/openid-configuration`);
  if (typeof m.issuer !== 'string' || typeof m.jwks_uri !== 'string') throw new HttpError(502, 'Skjold-ID-oppdagelsen mangler issuer eller jwks_uri');
  discovered = { key: base, at: Date.now(), issuer: m.issuer, jwksUri: m.jwks_uri };
  return discovered;
}

async function keysFor(uri: string, force: boolean) {
  // Refetch at most once a minute when a kid is unknown (key rotation), otherwise cache for an hour.
  const fresh = jwks && jwks.uri === uri && Date.now() - jwks.at < (force ? 60_000 : 3600_000);
  if (!fresh) {
    const j = await getJson(uri);
    jwks = { uri, at: Date.now(), keys: Array.isArray(j.keys) ? (j.keys as Jwk[]) : [] };
  }
  return jwks!.keys;
}

const b64json = (s: string) => {
  try {
    return JSON.parse(Buffer.from(s, 'base64url').toString('utf8')) as Record<string, unknown>;
  } catch {
    return null;
  }
};
const invalid = (why: string) => new HttpError(401, `Ugyldig id_token: ${why}`);

/** Verify an ES256 id_token from the configured issuer. Returns its claims. */
export async function verifyIdToken(idToken: unknown, nowMs = Date.now()) {
  if (typeof idToken !== 'string' || idToken.length > 16_384) throw invalid('mangler');
  const parts = idToken.split('.');
  if (parts.length !== 3) throw invalid('feil format');
  const [h, p, sig] = parts as [string, string, string];
  const header = b64json(h);
  const claims = b64json(p);
  if (!header || !claims) throw invalid('feil format');
  if (header.alg !== 'ES256') throw invalid('bare ES256 er tillatt');

  const meta = await metadata();
  const pick = (keys: Jwk[]) =>
    keys.filter((k) => k.kty === 'EC' && k.crv === 'P-256' && (!k.use || k.use === 'sig') && (header.kid === undefined || k.kid === header.kid));
  let candidates = pick(await keysFor(meta.jwksUri, false));
  if (!candidates.length) candidates = pick(await keysFor(meta.jwksUri, true));
  if (!candidates.length) throw invalid('ukjent nøkkel (kid)');
  const data = Buffer.from(`${h}.${p}`);
  const signature = Buffer.from(sig, 'base64url');
  const ok = candidates.some((jwk) => {
    try {
      const key = crypto.createPublicKey({ key: jwk, format: 'jwk' });
      return crypto.verify('sha256', data, { key, dsaEncoding: 'ieee-p1363' }, signature);
    } catch {
      return false;
    }
  });
  if (!ok) throw invalid('signaturen stemmer ikke');

  if (claims.iss !== meta.issuer) throw invalid('utstederen (iss) stemmer ikke');
  const allowed = [APP_CLIENT_ID, getSettings().skjoldIdClientId?.trim()].filter(Boolean);
  const aud = Array.isArray(claims.aud) ? claims.aud : [claims.aud];
  if (!aud.some((a) => typeof a === 'string' && allowed.includes(a))) throw invalid('ikke utstedt til Skjold Media (aud)');
  if (typeof claims.exp !== 'number' || claims.exp * 1000 + SKEW_MS < nowMs) throw invalid('utløpt');
  if (typeof claims.iat !== 'number' || claims.iat * 1000 > nowMs + SKEW_MS) throw invalid('mangler eller ugyldig iat');
  if (nowMs - claims.iat * 1000 > MAX_AGE_MS + SKEW_MS) throw invalid('eldre enn 10 minutter – logg inn på nytt');
  if (typeof claims.sub !== 'string' || !claims.sub) throw invalid('mangler sub');
  return claims as Record<string, unknown> & { iss: string; sub: string };
}

const str = (v: unknown) => (typeof v === 'string' && v.trim() ? v.trim() : null);

/** Find (or, with skjoldIdAutoCreateUsers, create) the user linked to the token's sub. null = not linked. */
export function userForClaims(claims: Record<string, unknown> & { iss: string; sub: string }, uniqueUsername: (c: Record<string, unknown>) => string): string | null {
  const email = str(claims.email);
  const name = str(claims.name);
  let picture = str(claims.picture);
  if (picture && !/^https:\/\//i.test(picture)) picture = null;
  const link = get<{ user_id: string }>('SELECT user_id FROM skjold_id_links WHERE issuer = ? AND sub = ?', claims.iss, claims.sub);
  let userId = link?.user_id ?? null;
  if (!userId) {
    if (!getSettings().skjoldIdAutoCreateUsers) return null;
    userId = createUser(uniqueUsername(claims), crypto.randomBytes(32).toString('base64url'), false);
    run("UPDATE users SET source = 'skjold' WHERE id = ?", userId);
    run('INSERT INTO skjold_id_links (issuer, sub, user_id, email, name, picture, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)', claims.iss, claims.sub, userId, email, name, picture, now());
  }
  run(
    'UPDATE skjold_id_links SET last_login_at = ?, email = COALESCE(?, email), name = COALESCE(?, name), picture = COALESCE(?, picture) WHERE issuer = ? AND sub = ?',
    now(),
    email,
    name,
    picture,
    claims.iss,
    claims.sub,
  );
  afterSkjoldLogin(userId, { ...claims, picture });
  return userId;
}

/** Test helper. */
export function _resetTokenExchangeCache() {
  discovered = null;
  jwks = null;
}
