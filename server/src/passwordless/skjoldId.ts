// «Logg inn med Skjold» – server-side OIDC client (authorization code + PKCE S256 + state + nonce) against Skjold-hjem
// (https://hjem.skjold-lab.com) or any standards-compliant issuer configured by the admin.
// Contract (Skjold-hjem): discovery, ES256-signed id_token (JWKS /.well-known/jwks.json), iss in the authorization response,
// client_secret_basic|post, single-use 2-min codes, no refresh token, no end_session_endpoint.
import crypto from 'node:crypto';
import type { FastifyRequest } from 'fastify';
import * as oidc from 'openid-client';
import { get, run } from '../db.js';
import { VIA_SKJOLD, createUser } from '../auth.js';
import { getSettings } from '../settings.js';
import { HttpError, now } from '../util/misc.js';
import { createExchangeCode, publicBase, requestOrigin, validateRedirect, withParams, originOf } from './core.js';

const STATE_TTL_MS = 10 * 60_000;
export const DEFAULT_ISSUER = 'https://hjem.skjold-lab.com';
export const CALLBACK_PATH = '/api/auth/skjold/callback';
export const NOT_LINKED_MESSAGE = 'Kontoen er ikke koblet til en bruker – logg inn og koble den under Konto';

/** Called after every successful Skjold sign-in (web callback, link, app token exchange) – profile + member sync. */
export const skjoldLoginHooks: ((userId: string, claims: Record<string, unknown>) => void)[] = [];
export function afterSkjoldLogin(userId: string, claims: Record<string, unknown>) {
  for (const fn of skjoldLoginHooks) {
    try {
      fn(userId, claims);
    } catch {
      /* never break a login */
    }
  }
}

export const issuerSetting = () => (getSettings().skjoldIdIssuer?.trim() || DEFAULT_ISSUER).replace(/\/+$/, '');

/** Enabled only when client ID and secret are set (the issuer defaults to Skjold-hjem). */
export function skjoldIdEnabled() {
  const s = getSettings();
  return !!(issuerSetting() && s.skjoldIdClientId?.trim() && s.skjoldIdClientSecret?.trim());
}

export function skjoldIdFlags() {
  return { enabled: skjoldIdEnabled(), label: getSettings().skjoldIdLabel?.trim() || 'Logg inn med Skjold' };
}

export const callbackUrl = (req: FastifyRequest) => `${publicBase(req)}${CALLBACK_PATH}`;

/** Skjold-hjem accepts https redirect URIs, or http to a local address (private IP, *.local, *.lan, localhost, dot-less host). */
export function redirectUriAllowed(uri: string): boolean {
  let u: URL;
  try {
    u = new URL(uri);
  } catch {
    return false;
  }
  if (u.hash) return false;
  if (u.protocol === 'https:') return true;
  if (u.protocol !== 'http:') return false;
  const h = u.hostname.replace(/^\[|\]$/g, '').toLowerCase();
  return (
    h === 'localhost' ||
    h.endsWith('.localhost') ||
    h.endsWith('.local') ||
    h.endsWith('.lan') ||
    (!h.includes('.') && !h.includes(':')) ||
    /^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|169\.254\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.)/.test(h) ||
    h === '::1' ||
    /^f[cd]/.test(h) ||
    /^fe80/.test(h)
  );
}

/**
 * fetch used for every server-to-server call (discovery, JWKS, token, userinfo). Cloudflare Access in front of the issuer
 * may answer with an HTML login page instead of JSON – detect that and fail with a clear Norwegian message.
 */
export const jsonOnlyFetch: oidc.CustomFetch = async (url, options) => assertJson(await fetch(url, options as RequestInit), url);

/** Throw the Norwegian «not JSON» error (Cloudflare Access login page etc.) unless `res` is JSON. */
export function assertJson(res: Response, url: string, bypass = '/oauth/token og /.well-known/') {
  const type = res.headers.get('content-type') ?? '';
  if (!/json|jwt/i.test(type)) {
    const path = new URL(url).pathname;
    throw new HttpError(
      502,
      `Skjold-hjem svarte ikke med JSON på ${path} (HTTP ${res.status}${type ? `, ${type.split(';')[0]}` : ''}) – Cloudflare Access må slippe gjennom ${bypass}`,
    );
  }
  return res;
}

let cached: { key: string; at: number; config: oidc.Configuration } | null = null;

/** Discover the issuer (cached 1 h). Throws a Norwegian HttpError when it can't be reached or isn't usable. */
export async function oidcConfig(force = false): Promise<oidc.Configuration> {
  const s = getSettings();
  if (!skjoldIdEnabled()) throw new HttpError(400, 'Logg inn med Skjold er ikke satt opp på denne serveren (mangler klient-ID eller hemmelighet)');
  const issuer = issuerSetting();
  const clientId = s.skjoldIdClientId.trim();
  const secret = s.skjoldIdClientSecret.trim();
  const key = [issuer, clientId, secret].join('\n');
  if (!force && cached && cached.key === key && Date.now() - cached.at < 3600_000) return cached.config;
  let url: URL;
  try {
    url = new URL(issuer);
  } catch {
    throw new HttpError(400, 'Skjold-ID-utstederen er ikke en gyldig adresse');
  }
  const insecure = url.protocol === 'http:';
  try {
    const discovered = await oidc.discovery(url, clientId, secret, oidc.ClientSecretPost(secret), {
      [oidc.customFetch]: jsonOnlyFetch,
      execute: insecure ? [oidc.allowInsecureRequests] : [],
      timeout: 10,
    });
    const meta = discovered.serverMetadata();
    if (!meta.supportsPKCE()) throw new HttpError(502, 'Skjold-ID-utstederen oppgir ikke støtte for PKCE (S256)');
    if (!meta.jwks_uri) throw new HttpError(502, 'Skjold-ID-utstederen mangler jwks_uri – kan ikke verifisere id_token');
    // Verify the id_token signature against the issuer's JWKS (ES256 for Skjold-hjem; else the first advertised algorithm).
    const algs = meta.id_token_signing_alg_values_supported ?? [];
    const alg = algs.includes('ES256') ? 'ES256' : (algs[0] ?? 'RS256');
    const config = new oidc.Configuration(meta, clientId, { client_secret: secret, id_token_signed_response_alg: alg }, oidc.ClientSecretPost(secret));
    config[oidc.customFetch] = jsonOnlyFetch;
    if (insecure) oidc.allowInsecureRequests(config);
    oidc.enableNonRepudiationChecks(config);
    cached = { key, at: Date.now(), config };
    return config;
  } catch (e) {
    const own = ownError(e);
    if (own) throw own;
    throw new HttpError(502, `Fikk ikke kontakt med Skjold-ID (${issuer}): ${describe(e)}. Sjekk at ${issuer}/.well-known/openid-configuration svarer.`);
  }
}

/** For the admin «Test tilkobling» button: discovery + JWKS. */
export async function testSkjoldId() {
  const config = await oidcConfig(true);
  const m = config.serverMetadata();
  const jwksRes = await jsonOnlyFetch(m.jwks_uri!, { method: 'GET', headers: { accept: 'application/json' } } as any);
  const jwks = (await jwksRes.json()) as { keys?: { kid?: string; alg?: string }[] };
  if (!jwks.keys?.length) throw new HttpError(502, 'JWKS fra Skjold-ID inneholder ingen nøkler');
  return {
    ok: true,
    issuer: m.issuer,
    authorizationEndpoint: m.authorization_endpoint ?? null,
    tokenEndpoint: m.token_endpoint ?? null,
    keys: jwks.keys.map((k) => `${k.kid ?? '?'} (${k.alg ?? '?'})`),
  };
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

export function uniqueUsername(claims: Record<string, unknown>) {
  const pick = [claims.preferred_username, typeof claims.email === 'string' ? claims.email.split('@')[0] : null, claims.name, claims.given_name]
    .find((v) => typeof v === 'string' && v.trim()) as string | undefined;
  const base = (pick ?? 'skjold').normalize('NFC').replace(/[^\p{L}\p{N}._-]+/gu, '').slice(0, 28) || 'skjold';
  let name = base;
  for (let i = 2; get('SELECT id FROM users WHERE username = ?', name); i++) name = `${base}${i}`;
  return name;
}

const str = (v: unknown) => (typeof v === 'string' && v.trim() ? v.trim() : null);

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
    const issuer = config.serverMetadata().issuer;
    // RFC 9207: the authorization response names its issuer – it must be ours (mix-up protection).
    if (q.iss !== undefined && q.iss !== issuer) throw new HttpError(400, 'Svaret kom fra en annen utsteder enn Skjold-ID (iss stemmer ikke)');
    const current = new URL(row.redirect_uri);
    current.search = new URL(req.url, 'http://x').search;
    // Validates state, PKCE, iss/aud/exp/iat/nonce and (non-repudiation) the id_token signature against the JWKS.
    const tokens = await oidc.authorizationCodeGrant(config, current, {
      pkceCodeVerifier: row.code_verifier,
      expectedState: row.state,
      expectedNonce: row.nonce,
      idTokenExpected: true,
    });
    const claims = tokens.claims() as Record<string, unknown> | undefined;
    if (!claims?.sub) throw new HttpError(400, 'Skjold-ID returnerte ingen bruker-ID (sub)');
    if (claims.iss !== issuer) throw new HttpError(400, 'id_token er utstedt av en annen utsteder');
    const sub = String(claims.sub);
    let email = str(claims.email);
    let name = str(claims.name);
    let picture = str(claims.picture);
    if ((!email || !name) && tokens.access_token) {
      try {
        const info = (await oidc.fetchUserInfo(config, tokens.access_token, sub)) as Record<string, unknown>;
        email ??= str(info.email);
        name ??= str(info.name);
        picture ??= str(info.picture);
        claims.email ??= info.email;
        claims.name ??= info.name;
      } catch (e) {
        req.log.warn({ err: e }, 'Skjold-ID userinfo failed');
      }
    }
    if (picture && !/^https:\/\//i.test(picture)) picture = null;
    const link = get<{ user_id: string }>('SELECT user_id FROM skjold_id_links WHERE issuer = ? AND sub = ?', issuer, sub);

    if (row.link_user_id) {
      if (link && link.user_id !== row.link_user_id) throw new HttpError(409, 'Denne Skjold-kontoen er allerede koblet til en annen bruker');
      run('DELETE FROM skjold_id_links WHERE user_id = ? AND issuer = ?', row.link_user_id, issuer);
      run(
        'INSERT INTO skjold_id_links (issuer, sub, user_id, email, name, picture, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
        issuer,
        sub,
        row.link_user_id,
        email,
        name,
        picture,
        now(),
      );
      afterSkjoldLogin(row.link_user_id, { ...claims, picture });
      return back({ linked: '1' });
    }

    let userId = link?.user_id;
    if (!userId) {
      if (!getSettings().skjoldIdAutoCreateUsers) throw new HttpError(403, NOT_LINKED_MESSAGE);
      userId = createUser(uniqueUsername(claims), crypto.randomBytes(32).toString('base64url'), false);
      run("UPDATE users SET source = 'skjold' WHERE id = ?", userId);
      run('INSERT INTO skjold_id_links (issuer, sub, user_id, email, name, picture, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)', issuer, sub, userId, email, name, picture, now());
    }
    run(
      'UPDATE skjold_id_links SET last_login_at = ?, email = COALESCE(?, email), name = COALESCE(?, name), picture = COALESCE(?, picture) WHERE issuer = ? AND sub = ?',
      now(),
      email,
      name,
      picture,
      issuer,
      sub,
    );
    afterSkjoldLogin(userId, { ...claims, picture });
    return back({ code: createExchangeCode(userId, VIA_SKJOLD).code });
  } catch (e) {
    req.log.warn({ err: e }, 'Skjold-ID callback failed');
    const own = ownError(e);
    return back({ error: own ? own.message : `Innlogging med Skjold feilet: ${describe(e)}` });
  }
}

/** Our own HttpError (e.g. the «not JSON» message from jsonOnlyFetch), possibly wrapped by openid-client as `cause`. */
export function ownError(e: unknown): HttpError | null {
  for (let cur: unknown = e, i = 0; cur && i < 5; cur = (cur as { cause?: unknown }).cause, i++) if (cur instanceof HttpError) return cur;
  return null;
}

/** Short Norwegian description of openid-client / oauth4webapi errors. */
export function describe(e: unknown): string {
  const err = e as { code?: string; error?: string; error_description?: string; message?: string; cause?: { message?: string } };
  const text = `${err?.message ?? ''} ${err?.cause?.message ?? ''}`;
  if (err?.error === 'invalid_grant') return 'koden er ugyldig eller utløpt (gyldig i 2 min, kan brukes én gang) – prøv igjen';
  if (err?.error === 'invalid_client') return 'klient-ID eller hemmeligheten er feil';
  if (/signature/i.test(text)) return 'signaturen på id_token kunne ikke verifiseres mot Skjold-IDs nøkler (JWKS)';
  if (/nonce/i.test(text)) return 'nonce i id_token stemmer ikke';
  if (/\baud\b|audience/i.test(text)) return 'id_token er ikke utstedt til denne klienten (aud)';
  if (/\bexp\b|expired|timestamp/i.test(text)) return 'id_token er utløpt – sjekk klokken på serveren';
  return err?.error_description || err?.cause?.message || err?.message || 'ukjent feil';
}

export function linkStatus(userId: string) {
  const row = get<{ issuer: string; sub: string; email: string | null; name: string | null; picture: string | null; created_at: string; last_login_at: string | null }>(
    'SELECT * FROM skjold_id_links WHERE user_id = ? ORDER BY created_at DESC LIMIT 1',
    userId,
  );
  return row
    ? { linked: true, issuer: row.issuer, sub: row.sub, email: row.email, name: row.name, picture: row.picture, createdAt: row.created_at, lastLoginAt: row.last_login_at }
    : { linked: false };
}

export function unlink(userId: string) {
  run('DELETE FROM skjold_id_links WHERE user_id = ?', userId);
  return { ok: true };
}
