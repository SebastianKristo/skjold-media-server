// «Logg inn med Skjold» – a generic server-side OIDC client (authorization code + PKCE S256 + state + nonce).
// The issuer (Skjold-ID / Skjold-hjem, or any standards-compliant OIDC provider) is configured by the admin.
import crypto from 'node:crypto';
import type { FastifyRequest } from 'fastify';
import * as oidc from 'openid-client';
import { get, run } from '../db.js';
import { createUser } from '../auth.js';
import { getSettings } from '../settings.js';
import { HttpError, now } from '../util/misc.js';
import { createExchangeCode, publicBase, requestOrigin, validateRedirect, withParams, originOf } from './core.js';

const STATE_TTL_MS = 10 * 60_000;
export const CALLBACK_PATH = '/api/auth/skjold/callback';
export const NOT_LINKED_MESSAGE = 'Kontoen er ikke koblet til en bruker – logg inn og koble den under Konto';

export function skjoldIdEnabled() {
  const s = getSettings();
  return !!(s.skjoldIdIssuer?.trim() && s.skjoldIdClientId?.trim());
}

export function skjoldIdFlags() {
  return { enabled: skjoldIdEnabled(), label: getSettings().skjoldIdLabel?.trim() || 'Logg inn med Skjold' };
}

export const callbackUrl = (req: FastifyRequest) => `${publicBase(req)}${CALLBACK_PATH}`;

let cached: { key: string; at: number; config: oidc.Configuration } | null = null;

/** Discover the issuer (cached 1 h). Throws a Norwegian HttpError when it can't be reached or isn't OIDC. */
export async function oidcConfig(force = false): Promise<oidc.Configuration> {
  const s = getSettings();
  if (!skjoldIdEnabled()) throw new HttpError(400, 'Logg inn med Skjold er ikke satt opp på denne serveren');
  const issuer = s.skjoldIdIssuer.trim().replace(/\/+$/, '');
  const key = [issuer, s.skjoldIdClientId, s.skjoldIdClientSecret].join('\n');
  if (!force && cached && cached.key === key && Date.now() - cached.at < 3600_000) return cached.config;
  let url: URL;
  try {
    url = new URL(issuer);
  } catch {
    throw new HttpError(400, 'Skjold-ID-utstederen er ikke en gyldig adresse');
  }
  const secret = s.skjoldIdClientSecret?.trim();
  try {
    const config = await oidc.discovery(
      url,
      s.skjoldIdClientId.trim(),
      secret || undefined,
      secret ? oidc.ClientSecretPost(secret) : oidc.None(),
      { execute: url.protocol === 'http:' ? [oidc.allowInsecureRequests] : [], timeout: 10 },
    );
    if (!config.serverMetadata().supportsPKCE()) throw new Error('utstederen støtter ikke PKCE (S256)');
    cached = { key, at: Date.now(), config };
    return config;
  } catch (e) {
    const err = e as Error & { code?: string };
    if (err instanceof HttpError) throw err;
    throw new HttpError(
      502,
      `Fikk ikke kontakt med Skjold-ID (${issuer}). Sjekk at utstederen har OIDC-oppdagelse på /.well-known/openid-configuration. (${err.message})`,
    );
  }
}

/** For the admin «Test tilkobling» button. */
export async function testSkjoldId() {
  const config = await oidcConfig(true);
  const m = config.serverMetadata();
  return { ok: true, issuer: m.issuer, authorizationEndpoint: m.authorization_endpoint ?? null, tokenEndpoint: m.token_endpoint ?? null };
}

function allowedOrigins(req: FastifyRequest) {
  return [requestOrigin(req), originOf(getSettings().remoteUrl || '')].filter((o): o is string => !!o);
}

/** Build the authorize URL; stores state/nonce/PKCE verifier server-side. */
export async function startSkjoldId(req: FastifyRequest, opts: { redirect?: unknown; linkUserId?: string | null }) {
  const fallback = opts.linkUserId ? '/settings?tab=account' : '/';
  const target = opts.redirect === undefined || opts.redirect === '' ? fallback : validateRedirect(opts.redirect, allowedOrigins(req));
  if (!target) throw new HttpError(400, 'Ugyldig redirect – bare skjold:// og samme opprinnelse er tillatt');
  const config = await oidcConfig();
  const state = oidc.randomState();
  const nonce = oidc.randomNonce();
  const verifier = oidc.randomPKCECodeVerifier();
  const redirectUri = callbackUrl(req);
  run(
    'INSERT INTO oidc_states (state, code_verifier, nonce, redirect_uri, target, return_origin, link_user_id, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    state,
    verifier,
    nonce,
    redirectUri,
    target,
    requestOrigin(req),
    opts.linkUserId ?? null,
    Date.now() + STATE_TTL_MS,
  );
  return oidc
    .buildAuthorizationUrl(config, {
      redirect_uri: redirectUri,
      scope: getSettings().skjoldIdScopes?.trim() || 'openid profile email',
      response_type: 'code',
      state,
      nonce,
      code_challenge: await oidc.calculatePKCECodeChallenge(verifier),
      code_challenge_method: 'S256',
    })
    .toString();
}

interface StateRow {
  state: string;
  code_verifier: string;
  nonce: string;
  redirect_uri: string;
  target: string;
  return_origin: string;
  link_user_id: string | null;
  expires_at: number;
}

/** Same-origin path targets go back to the origin the flow started on (the callback may live on remoteUrl). */
function absolute(target: string, origin: string) {
  return target.startsWith('/') ? `${origin}${target}` : target;
}

function uniqueUsername(claims: Record<string, unknown>) {
  const pick = [claims.preferred_username, typeof claims.email === 'string' ? claims.email.split('@')[0] : null, claims.name, claims.given_name]
    .find((v) => typeof v === 'string' && v.trim()) as string | undefined;
  const base = (pick ?? 'skjold').normalize('NFC').replace(/[^\p{L}\p{N}._-]+/gu, '').slice(0, 28) || 'skjold';
  let name = base;
  for (let i = 2; get('SELECT id FROM users WHERE username = ?', name); i++) name = `${base}${i}`;
  return name;
}

/** Handle the OIDC callback. Always resolves to a redirect location (errors are passed as `?error=`). */
export async function handleCallback(req: FastifyRequest): Promise<string> {
  const q = req.query as Record<string, string | undefined>;
  const row = q.state ? get<StateRow>('SELECT * FROM oidc_states WHERE state = ?', q.state) : undefined;
  if (row) run('DELETE FROM oidc_states WHERE state = ?', row.state);
  if (!row || row.expires_at < Date.now()) {
    return `${requestOrigin(req)}/auth/callback?${new URLSearchParams({ error: 'Innloggingen er utløpt – prøv igjen' })}`;
  }
  const back = (params: Record<string, string>) => withParams(absolute(row.target, row.return_origin), params);
  if (q.error) {
    return back({ error: q.error === 'access_denied' ? 'Innloggingen ble avbrutt' : `Skjold-ID: ${q.error_description || q.error}` });
  }
  try {
    const config = await oidcConfig();
    const current = new URL(row.redirect_uri);
    current.search = new URL(req.url, 'http://x').search;
    const tokens = await oidc.authorizationCodeGrant(config, current, {
      pkceCodeVerifier: row.code_verifier,
      expectedState: row.state,
      expectedNonce: row.nonce,
      idTokenExpected: true,
    });
    const claims = tokens.claims() as Record<string, unknown> | undefined;
    if (!claims?.sub) throw new HttpError(400, 'Skjold-ID returnerte ingen bruker-ID (sub)');
    const issuer = String(claims.iss ?? config.serverMetadata().issuer);
    const sub = String(claims.sub);
    const email = typeof claims.email === 'string' ? claims.email : null;
    const name = typeof claims.name === 'string' ? claims.name : null;
    const link = get<{ user_id: string }>('SELECT user_id FROM skjold_id_links WHERE issuer = ? AND sub = ?', issuer, sub);

    if (row.link_user_id) {
      if (link && link.user_id !== row.link_user_id) throw new HttpError(409, 'Denne Skjold-kontoen er allerede koblet til en annen bruker');
      run('DELETE FROM skjold_id_links WHERE user_id = ? AND issuer = ?', row.link_user_id, issuer);
      run('INSERT INTO skjold_id_links (issuer, sub, user_id, email, name, created_at) VALUES (?, ?, ?, ?, ?, ?)', issuer, sub, row.link_user_id, email, name, now());
      return back({ linked: '1' });
    }

    let userId = link?.user_id;
    if (!userId) {
      if (!getSettings().skjoldIdAutoCreateUsers) throw new HttpError(403, NOT_LINKED_MESSAGE);
      userId = createUser(uniqueUsername(claims), crypto.randomBytes(32).toString('base64url'), false);
      run('INSERT INTO skjold_id_links (issuer, sub, user_id, email, name, created_at) VALUES (?, ?, ?, ?, ?, ?)', issuer, sub, userId, email, name, now());
    }
    run('UPDATE skjold_id_links SET last_login_at = ?, email = COALESCE(?, email), name = COALESCE(?, name) WHERE issuer = ? AND sub = ?', now(), email, name, issuer, sub);
    return back({ code: createExchangeCode(userId).code });
  } catch (e) {
    req.log.warn({ err: e }, 'Skjold-ID callback failed');
    return back({ error: e instanceof HttpError ? e.message : `Innlogging med Skjold feilet: ${(e as Error).message}` });
  }
}

export function linkStatus(userId: string) {
  const row = get<{ issuer: string; sub: string; email: string | null; name: string | null; created_at: string; last_login_at: string | null }>(
    'SELECT * FROM skjold_id_links WHERE user_id = ? ORDER BY created_at DESC LIMIT 1',
    userId,
  );
  return row ? { linked: true, issuer: row.issuer, sub: row.sub, email: row.email, name: row.name, createdAt: row.created_at, lastLoginAt: row.last_login_at } : { linked: false };
}

export function unlink(userId: string) {
  run('DELETE FROM skjold_id_links WHERE user_id = ?', userId);
  return { ok: true };
}
