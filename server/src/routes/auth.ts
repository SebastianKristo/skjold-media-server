import type { FastifyInstance } from 'fastify';
import { get, run, json } from '../db.js';
import { createUser, hasPassword, issueToken, publicUser, selfUser, verifyPassword, defaultPreferences, type UserRow } from '../auth.js';
import { getSettings, updateSettings } from '../settings.js';
import { config } from '../config.js';
import { HttpError } from '../util/misc.js';
import { authFlags } from './passwordless.js';
import { engineInfo } from '../engine/state.js';
import { ipInNetworks } from '../admin/network.js';
import { arrInfo } from '../arr/index.js';

export function isRemoteRequest(cfIp: string | undefined, ip: string) {
  // «Lokale nettverk» (Nettverk page): addresses the admin listed always count as home
  if (ipInNetworks(cfIp || ip, getSettings().localNetworks ?? '')) return false;
  if (cfIp) return true;
  const v4 = ip.replace(/^::ffff:/, '');
  return !(/^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|169\.254\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.)/.test(v4) || ip === '::1' || /^f[cd]/i.test(ip) || /^fe80/i.test(ip));
}

export function setupRequired() {
  return !get('SELECT id FROM users LIMIT 1');
}

const attempts = new Map<string, { n: number; until: number }>();

export default async function authRoutes(app: FastifyInstance) {
  app.get('/api/system/info', async (req) => {
    const s = getSettings();
    return {
      name: s.serverName,
      version: config.version,
      setupRequired: setupRequired(),
      remoteUrl: s.remoteUrl || null,
      // true when the client reached us through Cloudflare / the internet – clients may pick a lower default quality
      isRemote: isRemoteRequest(req.headers['cf-connecting-ip'] as string | undefined, req.ip),
      auth: authFlags(),
      engine: engineInfo(),
      // Sonarr/Radarr (docs/ARR.md) and household profiles (docs/PROFILES.md)
      arr: arrInfo(),
      profiles: { enabled: true },
    };
  });

  app.post<{ Body: { username: string; password: string; serverName?: string; tmdbApiKey?: string } }>('/api/setup', async (req) => {
    if (!setupRequired()) throw new HttpError(409, 'Serveren er allerede satt opp');
    const { username, password, serverName, tmdbApiKey } = req.body ?? ({} as any);
    const id = createUser(username, password, true);
    updateSettings({ ...(serverName ? { serverName } : {}), ...(tmdbApiKey ? { tmdbApiKey } : {}) });
    const token = issueToken(id, 'Oppsett', 'web');
    return { token, user: selfUser(get<UserRow>('SELECT * FROM users WHERE id = ?', id)!, false) };
  });

  app.post<{ Body: { username: string; password: string; deviceName?: string; deviceType?: string } }>('/api/auth/login', async (req) => {
    const { username, password, deviceName, deviceType } = req.body ?? ({} as any);
    const key = `${req.ip}:${String(username).toLowerCase()}`;
    const a = attempts.get(key);
    if (a && a.until > Date.now()) throw new HttpError(429, 'For mange forsøk – vent litt');
    const row = username ? get<UserRow>('SELECT * FROM users WHERE username = ?', String(username).trim()) : undefined;
    if (!row || row.active === 0 || !verifyPassword(String(password ?? ''), row.password_hash)) {
      const n = (a?.n ?? 0) + 1;
      attempts.set(key, { n, until: n >= 5 ? Date.now() + 60_000 : 0 });
      throw new HttpError(401, 'Feil brukernavn eller passord');
    }
    attempts.delete(key);
    return { token: issueToken(row.id, deviceName, deviceType), user: selfUser(row, false) };
  });

  app.post('/api/auth/logout', async (req) => {
    run('DELETE FROM tokens WHERE token = ?', req.user.token);
    return { ok: true };
  });

  app.get('/api/me', async (req) => selfUser(get<UserRow>('SELECT * FROM users WHERE id = ?', req.user.id)!, req.user.skjoldSession));

  app.patch<{ Body: Record<string, unknown> }>('/api/me/preferences', async (req) => {
    const row = get<UserRow>('SELECT * FROM users WHERE id = ?', req.user.id)!;
    const current = { ...defaultPreferences, ...json(row.preferences, {}) };
    const next: any = { ...current };
    for (const [k, v] of Object.entries(req.body ?? {})) if (k in defaultPreferences) next[k] = v;
    run('UPDATE users SET preferences = ? WHERE id = ?', JSON.stringify(next), req.user.id);
    return selfUser(get<UserRow>('SELECT * FROM users WHERE id = ?', req.user.id)!, req.user.skjoldSession);
  });

  app.post<{ Body: { currentPassword: string; newPassword: string } }>('/api/me/password', async (req) => {
    const row = get<UserRow>('SELECT * FROM users WHERE id = ?', req.user.id)!;
    // Accounts created from a Skjold account have no password yet – the first one needs no current password.
    if (hasPassword(row.password_hash) && !verifyPassword(req.body?.currentPassword ?? '', row.password_hash)) throw new HttpError(401, 'Feil passord');
    if (!req.body.newPassword || req.body.newPassword.length < 4) throw new HttpError(400, 'Nytt passord må ha minst 4 tegn');
    const { hashPassword } = await import('../auth.js');
    run('UPDATE users SET password_hash = ? WHERE id = ?', hashPassword(req.body.newPassword), req.user.id);
    return { ok: true };
  });
}
