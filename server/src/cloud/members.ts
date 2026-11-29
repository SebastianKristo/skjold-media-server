// Users and profile pictures from Skjold Cloud (docs/SKJOLD-CLOUD.md F). Hjem lists the people the owner has shared this
// server with (owner included); each gets a local user linked to their Skjold `sub`. Removed members are disabled, never
// deleted (watch history stays). Until hjem has the endpoint (404) the sync is skipped silently.
import crypto from 'node:crypto';
import { all, get, run } from '../db.js';
import { NO_PASSWORD, createUser } from '../auth.js';
import { avatarUrlFor, updateProfile, refreshAvatar, removeAvatar } from '../avatars.js';
import { getSettings, updateSettings, type CloudMember } from '../settings.js';
import { now } from '../util/misc.js';
import { issuerSetting, skjoldLoginHooks, uniqueUsername } from '../passwordless/skjoldId.js';
import { INVALID_LINK_MESSAGE, cloudPaired, hjem } from './pairing.js';

const clip = (v: unknown, max = 200) => (typeof v === 'string' && v.trim() ? v.trim().slice(0, max) : null);

function parseMembers(data: unknown): CloudMember[] | null {
  const list = Array.isArray(data) ? data : Array.isArray((data as { members?: unknown })?.members) ? (data as { members: unknown[] }).members : null;
  if (!list) return null;
  const out: CloudMember[] = [];
  for (const m of list as Record<string, unknown>[]) {
    const sub = clip(m?.sub, 500);
    if (!sub) continue;
    const picture = clip(m.picture, 2048);
    out.push({
      sub,
      name: clip(m.name),
      email: clip(m.email, 320),
      picture: picture && /^https:\/\//i.test(picture) ? picture : null,
      role: m.role === 'owner' ? 'owner' : m.role === 'admin' ? 'admin' : 'member',
      addedAt: clip(m.added_at, 40),
    });
  }
  return out;
}

let running: Promise<MemberSyncResult> | null = null;

export interface MemberSyncResult {
  skipped?: 'not_paired' | 'unsupported' | 'error';
  created: string[];
  updated: string[];
  disabled: string[];
  reactivated: string[];
  avatarErrors: string[];
}

/** Fetch the member list and reconcile local users. Never throws (errors land in cloudMembersError). */
export function syncMembers(log?: (e: unknown) => void): Promise<MemberSyncResult> {
  running ??= doSync(log).finally(() => (running = null));
  return running;
}

async function doSync(log?: (e: unknown) => void): Promise<MemberSyncResult> {
  const result: MemberSyncResult = { created: [], updated: [], disabled: [], reactivated: [], avatarErrors: [] };
  if (!cloudPaired()) return { ...result, skipped: 'not_paired' };
  const s = getSettings();
  let members: CloudMember[] | null;
  try {
    const r = await hjem('GET', `/api/cloud/servers/${encodeURIComponent(s.cloudServerId)}/members`, undefined, { id: s.cloudServerId, secret: s.cloudServerSecret });
    if (r.status === 404 || r.status === 405 || r.status === 501) return { ...result, skipped: 'unsupported' }; // not built on hjem yet
    if (r.status === 401 || r.status === 403) {
      updateSettings({ cloudMembersError: INVALID_LINK_MESSAGE }, { internal: true });
      return { ...result, skipped: 'error' };
    }
    members = r.status === 200 ? parseMembers(r.data) : null;
    if (!members) {
      updateSettings({ cloudMembersError: `Skjold Cloud svarte HTTP ${r.status} på medlemslisten` }, { internal: true });
      return { ...result, skipped: 'error' };
    }
  } catch (e) {
    updateSettings({ cloudMembersError: e instanceof Error ? e.message : String(e) }, { internal: true });
    return { ...result, skipped: 'error' };
  }

  const issuer = issuerSetting();
  // The admin who paired the server (linked to the pairing account) is never demoted or disabled.
  const ownerSub = s.cloudAccount?.sub ?? null;
  const seen = new Set<string>();
  for (const m of members) {
    seen.add(m.sub);
    const link = get<{ user_id: string }>('SELECT user_id FROM skjold_id_links WHERE issuer = ? AND sub = ?', issuer, m.sub);
    let userId = link?.user_id;
    if (!userId) {
      // The owner is normally the admin who paired (linked then); anyone else gets a new user without a password.
      userId = createUser(uniqueUsername({ email: m.email, name: m.name }), crypto.randomBytes(32).toString('base64url'), m.role !== 'member');
      run("UPDATE users SET password_hash = ?, source = 'skjold', display_name = ? WHERE id = ?", NO_PASSWORD, m.name, userId);
      run('INSERT INTO skjold_id_links (issuer, sub, user_id, email, name, picture, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)', issuer, m.sub, userId, m.email, m.name, m.picture, now());
      result.created.push(userId);
    } else {
      const u = get<{ active: number; source: string | null; display_name: string | null; is_admin: number }>('SELECT active, source, display_name, is_admin FROM users WHERE id = ?', userId);
      if (u && u.active === 0 && u.source === 'skjold') {
        run('UPDATE users SET active = 1 WHERE id = ?', userId);
        result.reactivated.push(userId);
      }
      // Roles follow Skjold Cloud (owner/admin → administrator, member → normal user) – only for users that came from Skjold.
      const wantAdmin = m.role !== 'member' ? 1 : 0;
      if (u && u.source === 'skjold' && u.is_admin !== wantAdmin && !(m.sub === ownerSub && !wantAdmin)) {
        run('UPDATE users SET is_admin = ? WHERE id = ?', wantAdmin, userId);
        result.updated.push(userId);
      }
      if (m.name && u?.display_name !== m.name) {
        run('UPDATE users SET display_name = ? WHERE id = ?', m.name, userId);
        result.updated.push(userId);
      }
      run('UPDATE skjold_id_links SET email = COALESCE(?, email), name = COALESCE(?, name), picture = COALESCE(?, picture) WHERE issuer = ? AND sub = ?', m.email, m.name, m.picture, issuer, m.sub);
    }
    if (!m.picture) {
      // no picture in Skjold → initials (an uploaded avatar stays)
      const a = get<{ avatar_src: string | null }>('SELECT avatar_src FROM users WHERE id = ?', userId);
      if (a?.avatar_src && a.avatar_src !== 'upload') removeAvatar(userId);
    } else {
      try {
        await refreshAvatar(userId, m.picture);
      } catch (e) {
        result.avatarErrors.push(`${m.email ?? m.sub}: ${e instanceof Error ? e.message : String(e)}`);
        log?.(e);
      }
    }
  }

  // Removed in Skjold Cloud → disable (keep history). Only users that came from Skjold, never the owner who paired.
  const linked = all<{ id: string; sub: string; active: number }>(
    "SELECT u.id, l.sub, u.active FROM users u JOIN skjold_id_links l ON l.user_id = u.id WHERE l.issuer = ? AND u.source = 'skjold'",
    issuer,
  );
  for (const u of linked) {
    if (seen.has(u.sub) || u.active === 0 || u.sub === ownerSub) continue;
    run('UPDATE users SET active = 0 WHERE id = ?', u.id);
    run('DELETE FROM tokens WHERE user_id = ?', u.id);
    result.disabled.push(u.id);
  }

  updateSettings({ cloudMembers: members, cloudMembersSyncAt: now(), cloudMembersError: result.avatarErrors.length ? `Profilbilder: ${result.avatarErrors.join('; ')}` : '' }, { internal: true });
  return result;
}

/** For the Skjold Cloud panel: the last member list joined with local users (+ disabled Skjold users). */
export function membersView() {
  const s = getSettings();
  const issuer = issuerSetting();
  type Row = { id: string; username: string; display_name: string | null; avatar_etag: string | null; active: number; is_admin: number; sub: string; email: string | null; name: string | null };
  const rows = all<Row>(
    'SELECT u.id, u.username, u.display_name, u.avatar_etag, u.active, u.is_admin, l.sub, l.email, l.name FROM users u JOIN skjold_id_links l ON l.user_id = u.id WHERE l.issuer = ?',
    issuer,
  );
  const bySub = new Map(rows.map((r) => [r.sub, r]));
  const members = (Array.isArray(s.cloudMembers) ? s.cloudMembers : []).map((m) => {
    const u = bySub.get(m.sub);
    bySub.delete(m.sub);
    return {
      sub: m.sub,
      name: m.name ?? u?.display_name ?? null,
      email: m.email,
      role: m.role,
      addedAt: m.addedAt,
      userId: u?.id ?? null,
      username: u?.username ?? null,
      avatarUrl: u ? avatarUrlFor(u) : null,
      isAdmin: !!u?.is_admin,
      active: u ? u.active !== 0 : false,
    };
  });
  const removed = [...bySub.values()]
    .filter((u) => u.active === 0)
    .map((u) => ({ sub: u.sub, name: u.display_name ?? u.name, email: u.email, role: 'member' as const, addedAt: null, userId: u.id, username: u.username, avatarUrl: avatarUrlFor(u), isAdmin: !!u.is_admin, active: false }));
  return { syncedAt: s.cloudMembersSyncAt || null, error: s.cloudMembersError || null, members: [...members, ...removed] };
}

/** Owner's own profile from the pairing `account` (works even before hjem has the members endpoint). */
export function applyAccountProfile(userId: string, account: { name: string | null; picture: string | null }, log?: (e: unknown) => void) {
  updateProfile(userId, account, log);
  if (!account.picture) {
    const a = get<{ avatar_src: string | null }>('SELECT avatar_src FROM users WHERE id = ?', userId);
    if (a?.avatar_src && a.avatar_src !== 'upload') removeAvatar(userId);
  }
}

// Every Skjold login: name + picture from the id_token / userinfo, then a background member sync.
let lastLoginSync = 0;
skjoldLoginHooks.push((userId, claims) => {
  const picture = typeof claims.picture === 'string' && /^https:\/\//i.test(claims.picture) ? claims.picture : null;
  updateProfile(userId, { name: typeof claims.name === 'string' ? claims.name : null, picture });
  if (cloudPaired() && Date.now() - lastLoginSync > 60_000) {
    lastLoginSync = Date.now();
    void syncMembers();
  }
});
