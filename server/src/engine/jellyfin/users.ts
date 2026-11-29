/**
 * Every Skjold user gets a hidden Jellyfin user (random password) so watch state and favourites live in Jellyfin.
 * Browsing uses the API key + explicit userId; playback reporting uses the user's own access token so Jellyfin
 * attributes sessions and progress correctly.
 */
import crypto from 'node:crypto';
import { all, get, run } from '../../db.js';
import { now } from '../../util/misc.js';
import { jf, authHeader, baseUrl, JellyfinError } from './client.js';
import { engineState } from '../state.js';
import './store.js';

interface Mapping {
  user_id: string;
  server_id: string;
  jf_user_id: string;
  jf_name: string;
  jf_password: string;
  jf_token: string | null;
}

const pending = new Map<string, Promise<Mapping>>();

function mappingFor(userId: string): Mapping | undefined {
  return get<Mapping>('SELECT * FROM jf_users WHERE user_id = ? AND server_id = ?', userId, engineState.serverId ?? '');
}

async function createJfUser(userId: string): Promise<Mapping> {
  const u = get<{ username: string }>('SELECT username FROM users WHERE id = ?', userId);
  if (!u) throw new JellyfinError(404, 'Bruker finnes ikke', 404, '');
  const password = crypto.randomBytes(24).toString('base64url');
  const existing = await jf<{ Name: string; Id: string }[]>('GET', '/Users');
  const taken = new Set(existing.map((x) => x.Name.toLowerCase()));
  const base = u.username.replace(/[^\p{L}\p{N}._@ -]/gu, '').trim() || 'bruker';
  let name = base;
  for (let i = 2; taken.has(name.toLowerCase()); i++) name = `${base}-${i}`;
  const created = await jf<{ Id: string }>('POST', '/Users/New', { body: { Name: name, Password: password } });
  try {
    const full = await jf<any>('GET', `/Users/${created.Id}`);
    const policy = { ...full.Policy, IsHidden: true, IsDisabled: false, EnableContentDeletion: false, EnableRemoteControlOfOtherUsers: false };
    await jf('POST', `/Users/${created.Id}/Policy`, { body: policy });
  } catch {
    /* defaults are fine */
  }
  run('DELETE FROM jf_users WHERE user_id = ? AND server_id = ?', userId, engineState.serverId ?? '');
  run(
    'INSERT INTO jf_users (user_id, server_id, jf_user_id, jf_name, jf_password, jf_token, created_at) VALUES (?, ?, ?, ?, ?, NULL, ?)',
    userId, engineState.serverId ?? '', created.Id, name, password, now(),
  );
  return mappingFor(userId)!;
}

async function ensureMapping(userId: string): Promise<Mapping> {
  const m = mappingFor(userId);
  if (m) return m;
  let p = pending.get(userId);
  if (!p) {
    p = createJfUser(userId).finally(() => pending.delete(userId));
    pending.set(userId, p);
  }
  return p;
}

/** Jellyfin user id for a Skjold user (creates the Jellyfin user on first use). */
export async function jfUser(userId: string): Promise<string> {
  return (await ensureMapping(userId)).jf_user_id;
}

/** Device id Jellyfin sees for a Skjold user's playback. */
export const deviceIdFor = (userId: string) => `skjold-${userId.slice(0, 16)}`;

/** Access token of the mapped Jellyfin user (logs in on first use / after the token was revoked). */
export async function jfUserToken(userId: string, refresh = false): Promise<string> {
  const m = await ensureMapping(userId);
  if (m.jf_token && !refresh) return m.jf_token;
  const res = await fetch(`${baseUrl()}/Users/AuthenticateByName`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: authHeader(null, deviceIdFor(userId), 'Skjold') },
    body: JSON.stringify({ Username: m.jf_name, Pw: m.jf_password }),
  });
  if (res.status === 401) {
    // Password changed in Jellyfin – reset it with the API key
    await jf('POST', `/Users/${m.jf_user_id}/Password`, { body: { NewPw: m.jf_password, ResetPassword: false } }).catch(() => undefined);
  }
  if (!res.ok) {
    const retry = await fetch(`${baseUrl()}/Users/AuthenticateByName`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: authHeader(null, deviceIdFor(userId), 'Skjold') },
      body: JSON.stringify({ Username: m.jf_name, Pw: m.jf_password }),
    });
    if (!retry.ok) throw new JellyfinError(502, 'Kunne ikke logge inn brukeren i Jellyfin', retry.status, '');
    const tok = ((await retry.json()) as any).AccessToken as string;
    run('UPDATE jf_users SET jf_token = ? WHERE user_id = ? AND server_id = ?', tok, userId, m.server_id);
    return tok;
  }
  const tok = ((await res.json()) as any).AccessToken as string;
  run('UPDATE jf_users SET jf_token = ? WHERE user_id = ? AND server_id = ?', tok, userId, m.server_id);
  return tok;
}

/** Remove Jellyfin users whose Skjold user was deleted. */
export async function pruneUsers() {
  const orphans = all<Mapping>('SELECT * FROM jf_users WHERE user_id NOT IN (SELECT id FROM users)');
  for (const o of orphans) {
    if (o.server_id === engineState.serverId) await jf('DELETE', `/Users/${o.jf_user_id}`).catch(() => undefined);
    run('DELETE FROM jf_users WHERE user_id = ? AND server_id = ?', o.user_id, o.server_id);
  }
}

export function mappedUsers() {
  return all<Mapping>('SELECT * FROM jf_users WHERE server_id = ?', engineState.serverId ?? '');
}
