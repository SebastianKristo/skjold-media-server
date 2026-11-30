// Passwordless sign-in routes: code / QR (device login), passkeys, «Logg inn med Skjold» (OIDC) and exchange codes.
// See docs/API.md «Innlogging uten passord (v2)».
import type { FastifyInstance, FastifyReply } from 'fastify';
import QRCode from 'qrcode';
import { get } from '../db.js';
import { VIA_SKJOLD, issueToken, requireAdmin, selfUser, type UserRow } from '../auth.js';
import { HttpError } from '../util/misc.js';
import {
  approveDeviceLogin,
  checkLimit,
  consumeExchangeCode,
  createExchangeCode,
  denyDeviceLogin,
  lookupDeviceLogin,
  normalizeDeviceCode,
  pollDeviceLogin,
  publicBase,
  purgeExpired,
  rateLimit,
  startDeviceLogin,
} from '../passwordless/core.js';
import { deletePasskey, listPasskeys, loginOptions, registrationOptions, renamePasskey, verifyLogin, verifyRegistration } from '../passwordless/passkeys.js';
import { cloudPaired } from '../cloud/pairing.js';
import { APP_CLIENT_ID } from '../cloud/tokenExchange.js';
import { DEFAULT_ISSUER, callbackUrl, handleCallback, redirectUriAllowed, linkStatus, skjoldIdFlags, startSkjoldId, testSkjoldId, unlink } from '../passwordless/skjoldId.js';

/** Public (no token) endpoints of this module – merged into the PUBLIC list in index.ts. */
export const PASSWORDLESS_PUBLIC = /^\/api\/auth\/(device\/(start|poll|qr\.svg)|passkey\/login\/(options|verify)|skjold\/(start|callback)|exchange)$/;

/** `auth` flags for GET /api/system/info. */
export function authFlags() {
  return { passkeys: true, deviceLogin: true, skjoldId: { ...skjoldIdFlags(), appClientId: APP_CLIENT_ID }, cloud: { paired: cloudPaired() } };
}

/** `via` = 'skjold' when the user signed in with the Skjold account (stored on the token, see tokens.via). */
export function authResponse(userId: string, deviceName?: unknown, deviceType?: unknown, via?: string | null) {
  const row = get<UserRow>('SELECT * FROM users WHERE id = ?', userId);
  if (!row) throw new HttpError(401, 'Brukeren finnes ikke lenger');
  if (row.active === 0) throw new HttpError(403, 'Brukeren er deaktivert – spør administratoren av serveren');
  const clip = (v: unknown) => (typeof v === 'string' && v.trim() ? v.trim().slice(0, 80) : undefined);
  return { token: issueToken(row.id, clip(deviceName), clip(deviceType), via), user: selfUser(row, via === VIA_SKJOLD) };
}

const noStore = (reply: FastifyReply) => reply.header('Cache-Control', 'no-store');

export default async function passwordlessRoutes(app: FastifyInstance) {
  setInterval(() => purgeExpired(), 10 * 60_000).unref();

  // ───────────── Code / QR
  app.post<{ Body: { deviceName?: string; deviceType?: string } }>('/api/auth/device/start', async (req) => {
    rateLimit(`device-start:${req.ip}`, 20, 10 * 60_000);
    return startDeviceLogin({ deviceName: req.body?.deviceName, deviceType: req.body?.deviceType, ip: req.ip, baseUrl: publicBase(req) });
  });

  app.get<{ Querystring: { pollToken?: string } }>('/api/auth/device/poll', async (req, reply) => {
    noStore(reply);
    rateLimit(`device-poll:${req.ip}`, 120, 60_000);
    const r = pollDeviceLogin(req.query.pollToken);
    if (r.status !== 'approved') return { status: r.status };
    return { status: 'approved', ...authResponse(r.userId, r.deviceName, r.deviceType) };
  });

  app.get<{ Querystring: { code?: string } }>('/api/auth/device/qr.svg', async (req, reply) => {
    const code = normalizeDeviceCode(req.query.code);
    if (!code) throw new HttpError(400, 'Ugyldig kode');
    const svg = await QRCode.toString(`${publicBase(req)}/link?code=${code}`, { type: 'svg', margin: 1, errorCorrectionLevel: 'M', color: { dark: '#000000', light: '#ffffff' } });
    return reply.type('image/svg+xml').header('Cache-Control', 'private, max-age=600').send(svg);
  });

  const codeLimit = (userId: string) => checkLimit(`device-lookup:${userId}`, 20);
  const codeFail = (userId: string, e: unknown) => {
    if (e instanceof HttpError && e.statusCode === 404) rateLimit(`device-lookup:${userId}`, 1e9, 10 * 60_000);
    throw e;
  };

  app.get<{ Params: { code: string } }>('/api/auth/device/:code', async (req) => {
    codeLimit(req.user.id);
    try {
      return lookupDeviceLogin(req.params.code);
    } catch (e) {
      return codeFail(req.user.id, e);
    }
  });
  app.post<{ Params: { code: string } }>('/api/auth/device/:code/approve', async (req) => {
    codeLimit(req.user.id);
    try {
      return approveDeviceLogin(req.params.code, req.user.id);
    } catch (e) {
      return codeFail(req.user.id, e);
    }
  });
  app.post<{ Params: { code: string } }>('/api/auth/device/:code/deny', async (req) => {
    codeLimit(req.user.id);
    try {
      return denyDeviceLogin(req.params.code);
    } catch (e) {
      return codeFail(req.user.id, e);
    }
  });

  // ───────────── Passkeys
  app.post('/api/auth/passkey/register/options', async (req) => registrationOptions(req));
  app.post<{ Body: { response: any; name?: string } }>('/api/auth/passkey/register/verify', async (req) => verifyRegistration(req, req.body ?? ({} as any)));
  app.get('/api/auth/passkeys', async (req) => listPasskeys(req.user.id));
  app.patch<{ Params: { id: string }; Body: { name?: string } }>('/api/auth/passkeys/:id', async (req) => renamePasskey(req.user.id, req.params.id, req.body?.name));
  app.delete<{ Params: { id: string } }>('/api/auth/passkeys/:id', async (req) => deletePasskey(req.user.id, req.params.id));

  app.post<{ Body: { username?: string } }>('/api/auth/passkey/login/options', async (req) => {
    rateLimit(`passkey-options:${req.ip}`, 60, 10 * 60_000);
    return loginOptions(req, req.body?.username);
  });
  app.post<{ Body: { challengeId: string; response: any; deviceName?: string; deviceType?: string } }>('/api/auth/passkey/login/verify', async (req) => {
    const key = `passkey-verify:${req.ip}`;
    checkLimit(key, 10);
    try {
      const userId = await verifyLogin(req, req.body?.challengeId, req.body?.response);
      return authResponse(userId, req.body?.deviceName, req.body?.deviceType);
    } catch (e) {
      if (e instanceof HttpError && e.statusCode === 401) rateLimit(key, 1e9, 5 * 60_000);
      throw e;
    }
  });

  // ───────────── Logg inn med Skjold (OIDC)
  app.get<{ Querystring: { redirect?: string; link?: string; format?: string } }>('/api/auth/skjold/start', async (req, reply) => {
    rateLimit(`skjold-start:${req.ip}`, 30, 10 * 60_000);
    const link = req.query.link === '1' || req.query.link === 'true';
    if (link && !req.user) throw new HttpError(401, 'Ikke innlogget');
    const url = await startSkjoldId(req, { redirect: req.query.redirect, linkUserId: link ? req.user.id : null });
    if (req.query.format === 'json') return { url };
    return reply.redirect(url);
  });
  app.get('/api/auth/skjold/callback', async (req, reply) => {
    rateLimit(`skjold-callback:${req.ip}`, 30, 10 * 60_000);
    return reply.redirect(await handleCallback(req));
  });
  app.get('/api/auth/skjold/link', async (req) => linkStatus(req.user.id));
  app.delete('/api/auth/skjold/link', async (req) => unlink(req.user.id));
  app.get('/api/auth/skjold/config', async (req) => {
    requireAdmin(req);
    const redirectUri = callbackUrl(req);
    return { redirectUri, redirectUriAllowed: redirectUriAllowed(redirectUri), defaultIssuer: DEFAULT_ISSUER, ...skjoldIdFlags() };
  });
  app.post('/api/auth/skjold/test', async (req) => {
    requireAdmin(req);
    return testSkjoldId();
  });

  // ───────────── One-time exchange codes
  app.post<{ Body: { code: string; deviceName?: string; deviceType?: string } }>('/api/auth/exchange', async (req) => {
    const key = `exchange:${req.ip}`;
    checkLimit(key, 20);
    const hit = consumeExchangeCode(req.body?.code);
    if (!hit) {
      rateLimit(key, 1e9, 5 * 60_000);
      throw new HttpError(401, 'Koden er ugyldig eller utløpt');
    }
    return authResponse(hit.userId, req.body?.deviceName, req.body?.deviceType, hit.via);
  });
  /** Mint a one-time code for the signed-in user (browser flow → app, «Fortsett som …»). */
  app.post('/api/auth/exchange/new', async (req) => {
    rateLimit(`exchange-new:${req.user.id}`, 30, 10 * 60_000);
    // The app gets the same kind of session as the browser (Skjold ring only for a Skjold sign-in).
    return createExchangeCode(req.user.id, req.user.skjoldSession ? VIA_SKJOLD : null);
  });
}
