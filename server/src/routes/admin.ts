import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import type { FastifyInstance } from 'fastify';
import { all, get, run, json } from '../db.js';
import { requireAdmin, createUser, hashPassword, publicUser, type UserRow } from '../auth.js';
import { maskedSettings, updateSettings, type Settings } from '../settings.js';
import { scanLibraryTask } from '../library/scanner.js';
import { listTasks } from '../tasks.js';
import { newId, now, notFound, badRequest, HttpError } from '../util/misc.js';

function libraryView(l: any) {
  return {
    id: l.id,
    name: l.name,
    type: l.type,
    paths: json(l.paths, []),
    lastScanAt: l.last_scan_at,
    itemCount: get<{ c: number }>("SELECT COUNT(*) AS c FROM items WHERE library_id = ? AND type IN ('movie','show')", l.id)!.c,
  };
}

function validatePaths(paths: unknown): string[] {
  if (!Array.isArray(paths) || !paths.length) throw badRequest('Minst én mappe kreves');
  return paths.map((p) => {
    const abs = path.resolve(String(p));
    if (!fs.existsSync(abs) || !fs.statSync(abs).isDirectory()) throw badRequest(`Mappen finnes ikke: ${abs}`);
    return abs;
  });
}

export default async function adminRoutes(app: FastifyInstance) {
  app.addHook('preHandler', async (req) => {
    if (req.routeOptions.config && (req.routeOptions.config as any).admin) requireAdmin(req);
  });
  const admin = { config: { admin: true } };

  app.post<{ Body: { name: string; type: 'movies' | 'shows'; paths: string[] } }>('/api/libraries', admin, async (req) => {
    const b = req.body ?? ({} as any);
    if (!b.name?.trim()) throw badRequest('Navn mangler');
    if (b.type !== 'movies' && b.type !== 'shows') throw badRequest('Type må være movies eller shows');
    const id = newId();
    run('INSERT INTO libraries (id, name, type, paths, created_at) VALUES (?, ?, ?, ?, ?)', id, b.name.trim(), b.type, JSON.stringify(validatePaths(b.paths)), now());
    scanLibraryTask(id);
    return libraryView(get('SELECT * FROM libraries WHERE id = ?', id));
  });

  app.patch<{ Params: { id: string }; Body: { name?: string; paths?: string[] } }>('/api/libraries/:id', admin, async (req) => {
    const lib = get<any>('SELECT * FROM libraries WHERE id = ?', req.params.id);
    if (!lib) throw notFound();
    if (req.body?.name) run('UPDATE libraries SET name = ? WHERE id = ?', req.body.name.trim(), lib.id);
    if (req.body?.paths) {
      run('UPDATE libraries SET paths = ? WHERE id = ?', JSON.stringify(validatePaths(req.body.paths)), lib.id);
      scanLibraryTask(lib.id);
    }
    return libraryView(get('SELECT * FROM libraries WHERE id = ?', lib.id));
  });

  app.delete<{ Params: { id: string } }>('/api/libraries/:id', admin, async (req) => {
    run('DELETE FROM libraries WHERE id = ?', req.params.id);
    return { ok: true };
  });

  app.post<{ Params: { id: string }; Querystring: { full?: string } }>('/api/libraries/:id/scan', admin, async (req) => {
    const t = scanLibraryTask(req.params.id, req.query.full === '1');
    return { taskId: t.id };
  });

  app.post('/api/libraries/scan', admin, async () => {
    const ids = all<{ id: string }>('SELECT id FROM libraries').map((l) => scanLibraryTask(l.id).id);
    return { taskIds: ids };
  });

  app.get<{ Querystring: { path?: string } }>('/api/fs', admin, async (req) => {
    const p = path.resolve(req.query.path || (process.platform === 'win32' ? 'C:\\' : '/'));
    let dirs: string[] = [];
    try {
      dirs = fs
        .readdirSync(p, { withFileTypes: true })
        .filter((d) => (d.isDirectory() || d.isSymbolicLink()) && !d.name.startsWith('.'))
        .map((d) => d.name)
        .sort((a, b) => a.localeCompare(b, 'nb'));
    } catch {
      throw badRequest('Kan ikke lese mappen');
    }
    const parent = path.dirname(p);
    return { path: p, parent: parent === p ? null : parent, dirs, home: os.homedir() };
  });

  app.get('/api/settings', admin, async () => maskedSettings());
  app.patch<{ Body: Partial<Settings> }>('/api/settings', admin, async (req) => {
    updateSettings(req.body ?? {});
    return maskedSettings();
  });

  app.get('/api/users', admin, async () =>
    all<UserRow & { created_at: string }>('SELECT * FROM users ORDER BY username').map((u) => ({
      ...publicUser(u),
      createdAt: u.created_at,
      lastSeenAt: get<{ t: string | null }>('SELECT MAX(last_seen_at) AS t FROM tokens WHERE user_id = ?', u.id)?.t ?? null,
      // «Skjold» badge: the user is linked to a Skjold account (Logg inn med Skjold / Skjold Cloud)
      skjoldLinked: !!get('SELECT 1 AS x FROM skjold_id_links WHERE user_id = ? LIMIT 1', u.id),
    })),
  );

  app.post<{ Body: { username: string; password: string; isAdmin?: boolean } }>('/api/users', admin, async (req) => {
    const id = createUser(req.body?.username, req.body?.password, !!req.body?.isAdmin);
    return publicUser(get<UserRow>('SELECT * FROM users WHERE id = ?', id)!);
  });

  app.patch<{ Params: { id: string }; Body: { password?: string; isAdmin?: boolean } }>('/api/users/:id', admin, async (req) => {
    const u = get<UserRow>('SELECT * FROM users WHERE id = ?', req.params.id);
    if (!u) throw notFound();
    if (req.body?.password) {
      if (req.body.password.length < 4) throw badRequest('Passord må ha minst 4 tegn');
      run('UPDATE users SET password_hash = ? WHERE id = ?', hashPassword(req.body.password), u.id);
      run('DELETE FROM tokens WHERE user_id = ? AND token != ?', u.id, req.user.token);
    }
    if (req.body?.isAdmin !== undefined) {
      if (u.id === req.user.id && !req.body.isAdmin) throw badRequest('Du kan ikke fjerne din egen administratortilgang');
      run('UPDATE users SET is_admin = ? WHERE id = ?', req.body.isAdmin ? 1 : 0, u.id);
    }
    return publicUser(get<UserRow>('SELECT * FROM users WHERE id = ?', u.id)!);
  });

  app.delete<{ Params: { id: string } }>('/api/users/:id', admin, async (req) => {
    if (req.params.id === req.user.id) throw new HttpError(400, 'Du kan ikke slette deg selv');
    run('DELETE FROM users WHERE id = ?', req.params.id);
    return { ok: true };
  });

  app.get('/api/tasks', admin, async () => listTasks());

  app.get('/api/devices', async (req) =>
    all<any>('SELECT token, device_name, device_type, created_at, last_seen_at FROM tokens WHERE user_id = ? ORDER BY last_seen_at DESC', req.user.id).map((t) => ({
      id: t.token.slice(0, 8),
      name: t.device_name,
      type: t.device_type,
      createdAt: t.created_at,
      lastSeenAt: t.last_seen_at,
      current: t.token === req.user.token,
    })),
  );
}
