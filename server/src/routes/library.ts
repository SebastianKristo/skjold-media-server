import fs from 'node:fs';
import type { FastifyInstance } from 'fastify';
import { all, get, run, json, searchNorm } from '../db.js';
import { requireAdmin } from '../auth.js';
import { summary, detail, getItem, setPlayed, setFavorite, userDataFor } from '../items.js';
import { home, similarTo } from '../recommend.js';
import { identifyItem, identifySearch, refreshItem, ensurePersonDetails, type ItemRow } from '../metadata/matcher.js';
import { itemImage, personImage, contentTypeFor } from '../images.js';
import { notFound, badRequest, now, sortTitle } from '../util/misc.js';
import { tmdbEnabled } from '../metadata/tmdb.js';
import { getRating, setRating } from '../ratings.js';

const SORTS: Record<string, string> = {
  title: 'i.sort_title COLLATE NOCASE',
  year: 'COALESCE(i.year, 0)',
  added: 'i.added_at',
  rating: 'COALESCE(i.rating, 0)',
  played: "COALESCE(ud.last_played_at, '')",
  random: 'RANDOM()',
  premiere: "COALESCE(i.premiere_date, '')",
};

export default async function libraryRoutes(app: FastifyInstance) {
  app.get('/api/home', async (req) => home(req.user.id));

  app.get('/api/libraries', async () =>
    all<any>('SELECT * FROM libraries ORDER BY name').map((l) => ({
      id: l.id,
      name: l.name,
      type: l.type,
      paths: json(l.paths, []),
      lastScanAt: l.last_scan_at,
      itemCount: get<{ c: number }>(
        "SELECT COUNT(*) AS c FROM items WHERE library_id = ? AND type IN ('movie','show')",
        l.id,
      )!.c,
    })),
  );

  app.get<{ Querystring: Record<string, string> }>('/api/items', async (req) => {
    const q = req.query;
    const where: string[] = [];
    const params: any[] = [req.user.id];
    const types = (q.type ?? 'movie,show').split(',').filter((t) => ['movie', 'show', 'season', 'episode'].includes(t));
    where.push(`i.type IN (${types.map(() => '?').join(',')})`);
    params.push(...types);
    if (q.libraryId) {
      where.push('i.library_id = ?');
      params.push(q.libraryId);
    }
    if (q.parentId) {
      where.push('i.parent_id = ?');
      params.push(q.parentId);
    }
    if (q.genre) {
      where.push('EXISTS (SELECT 1 FROM json_each(i.genres) g WHERE g.value = ?)');
      params.push(q.genre);
    }
    if (q.year) {
      where.push('i.year = ?');
      params.push(Number(q.year));
    }
    if (q.search) {
      where.push('(norm(i.title) LIKE ? OR norm(i.original_title) LIKE ?)');
      const s = `%${searchNorm(q.search)}%`;
      params.push(s, s);
    }
    if (q.letter) {
      if (q.letter === '#') where.push("substr(i.sort_title, 1, 1) NOT BETWEEN 'a' AND 'z'");
      else {
        where.push('substr(i.sort_title, 1, 1) = ?');
        params.push(q.letter.toLowerCase());
      }
    }
    if (q.favorite === '1') where.push('ud.favorite = 1');
    if (q.unplayed === '1') {
      where.push(`(
        (i.type IN ('movie','episode') AND COALESCE(ud.played, 0) = 0) OR
        (i.type = 'show' AND EXISTS (SELECT 1 FROM items e LEFT JOIN user_data u2 ON u2.item_id = e.id AND u2.user_id = ?
           WHERE e.show_id = i.id AND e.type = 'episode' AND COALESCE(u2.played, 0) = 0))
      )`);
      params.push(req.user.id);
    }
    const sort = SORTS[q.sort ?? 'title'] ?? SORTS.title!;
    const order = q.order === 'desc' ? 'DESC' : q.order === 'asc' ? 'ASC' : ['added', 'rating', 'played', 'year', 'premiere'].includes(q.sort ?? '') ? 'DESC' : 'ASC';
    const limit = Math.min(500, Math.max(1, Number(q.limit) || 100));
    const offset = Math.max(0, Number(q.offset) || 0);
    const base = `FROM items i LEFT JOIN user_data ud ON ud.item_id = i.id AND ud.user_id = ? WHERE ${where.join(' AND ')}`;
    const total = get<{ c: number }>(`SELECT COUNT(*) AS c ${base}`, ...params)!.c;
    const rows = all<ItemRow>(`SELECT i.* ${base} ORDER BY ${sort} ${order}, i.sort_title LIMIT ? OFFSET ?`, ...params, limit, offset);
    return { items: rows.map((r) => summary(r, req.user.id)), total };
  });

  app.get<{ Params: { id: string } }>('/api/items/:id', async (req) => {
    const item = getItem(req.params.id);
    if (!item) throw notFound();
    return detail(item, req.user.id);
  });

  app.get<{ Params: { id: string } }>('/api/items/:id/children', async (req) => {
    const item = getItem(req.params.id);
    if (!item) throw notFound();
    const order = item.type === 'show' ? 'CASE WHEN season_number = 0 THEN 9999 ELSE season_number END' : 'episode_number';
    return all<ItemRow>(`SELECT * FROM items WHERE parent_id = ? ORDER BY ${order}`, item.id).map((r) => summary(r, req.user.id));
  });

  app.get<{ Params: { id: string } }>('/api/items/:id/similar', async (req) => {
    let item = getItem(req.params.id);
    if (!item) throw notFound();
    if (item.type === 'episode' || item.type === 'season') item = getItem(item.show_id!) ?? item;
    return similarTo(req.user.id, item, 20).map((r) => summary(r, req.user.id));
  });

  app.get<{ Querystring: { type?: string; libraryId?: string } }>('/api/genres', async (req) => {
    const type = req.query.type === 'show' ? 'show' : req.query.type === 'movie' ? 'movie' : null;
    const rows = all<{ name: string; count: number }>(
      `SELECT g.value AS name, COUNT(*) AS count FROM items i, json_each(i.genres) g
       WHERE i.type IN ('movie','show') ${type ? 'AND i.type = ?' : ''} ${req.query.libraryId ? 'AND i.library_id = ?' : ''}
       GROUP BY g.value ORDER BY count DESC`,
      ...([type, req.query.libraryId].filter(Boolean) as string[]),
    );
    return rows.map((r) => {
      const sample = get<{ id: string }>(
        `SELECT i.id FROM items i, json_each(i.genres) g WHERE g.value = ? AND i.backdrop IS NOT NULL ${type ? 'AND i.type = ?' : ''} ORDER BY COALESCE(i.rating,0) DESC LIMIT 1`,
        ...([r.name, type].filter(Boolean) as string[]),
      );
      return { name: r.name, count: r.count, backdropUrl: sample ? `/api/images/items/${sample.id}/backdrop` : null };
    });
  });

  app.get<{ Querystring: { q?: string; limit?: string } }>('/api/search', async (req) => {
    const q = searchNorm(req.query.q ?? '');
    if (!q) return { movies: [], shows: [], episodes: [], people: [] };
    const limit = Math.min(50, Number(req.query.limit) || 20);
    const like = `%${q}%`;
    const prefix = `${q}%`;
    const find = (type: string) =>
      all<ItemRow>(
        `SELECT * FROM items WHERE type = ? AND (norm(title) LIKE ? OR norm(original_title) LIKE ?)
         ORDER BY CASE WHEN norm(title) LIKE ? THEN 0 ELSE 1 END, COALESCE(rating, 0) DESC LIMIT ?`,
        type, like, like, prefix, limit,
      ).map((r) => summary(r, req.user.id));
    const people = all<{ id: string; name: string; profile: string | null; known_for: string | null }>(
      `SELECT p.id, p.name, p.profile, p.known_for FROM people p WHERE norm(p.name) LIKE ?
       AND EXISTS (SELECT 1 FROM credits c WHERE c.person_id = p.id)
       ORDER BY (SELECT COUNT(*) FROM credits c WHERE c.person_id = p.id) DESC LIMIT ?`,
      like, limit,
    ).map((p) => ({ id: p.id, name: p.name, profileUrl: p.profile ? `/api/images/people/${p.id}` : null, knownFor: p.known_for }));
    return { movies: find('movie'), shows: find('show'), episodes: find('episode'), people };
  });

  app.get<{ Params: { id: string } }>('/api/people/:id', async (req) => {
    await ensurePersonDetails(req.params.id);
    const p = get<any>('SELECT * FROM people WHERE id = ?', req.params.id);
    if (!p) throw notFound();
    const credits = all<ItemRow & { role: string }>(
      `SELECT i.*, MIN(c.role) AS role FROM credits c JOIN items i ON i.id = (CASE WHEN (SELECT type FROM items WHERE id = c.item_id) = 'episode'
          THEN (SELECT show_id FROM items WHERE id = c.item_id) ELSE c.item_id END)
       WHERE c.person_id = ? GROUP BY i.id ORDER BY COALESCE(i.year, 0) DESC`,
      p.id,
    );
    return {
      id: p.id,
      name: p.name,
      profileUrl: p.profile ? `/api/images/people/${p.id}` : null,
      knownFor: p.known_for,
      biography: p.biography,
      birthday: p.birthday,
      deathday: p.deathday,
      placeOfBirth: p.place_of_birth,
      tmdbId: p.tmdb_id,
      items: credits.map((c) => ({ ...summary(c, req.user.id), role: c.role })),
    };
  });

  for (const [method, played] of [['post', true], ['delete', false]] as const) {
    app[method]<{ Params: { id: string } }>('/api/items/:id/played', async (req) => {
      const item = getItem(req.params.id);
      if (!item) throw notFound();
      setPlayed(req.user.id, item, played);
      return userDataFor(req.user.id, item).userData;
    });
  }
  for (const [method, fav] of [['post', true], ['delete', false]] as const) {
    app[method]<{ Params: { id: string } }>('/api/items/:id/favorite', async (req) => {
      const item = getItem(req.params.id);
      if (!item) throw notFound();
      setFavorite(req.user.id, item.id, fav);
      return userDataFor(req.user.id, item).userData;
    });
  }

  // ---- The user's own rating (1–10, null = none) ----
  app.get<{ Params: { id: string } }>('/api/items/:id/rating', async (req) => ({ rating: getRating(req.user.id, req.params.id) }));
  app.put<{ Params: { id: string }; Body: { rating?: number | null } }>('/api/items/:id/rating', async (req) => ({
    rating: setRating(req.user.id, req.params.id, req.body?.rating ?? null),
  }));

  // ---- Fix match / metadata editing (admin) ----
  app.get<{ Params: { id: string }; Querystring: { q?: string; year?: string } }>('/api/items/:id/identify', async (req) => {
    requireAdmin(req);
    if (!tmdbEnabled()) throw badRequest('Legg inn en TMDB API-nøkkel under Innstillinger for å søke etter metadata');
    const item = getItem(req.params.id);
    if (!item) throw notFound();
    return identifySearch(item.id, req.query.q ?? item.title, req.query.year ? Number(req.query.year) : null);
  });

  app.post<{ Params: { id: string }; Body: { tmdbId: number } }>('/api/items/:id/identify', async (req) => {
    requireAdmin(req);
    const tmdbId = Number(req.body?.tmdbId);
    if (!tmdbId) throw badRequest('tmdbId mangler');
    await identifyItem(req.params.id, tmdbId);
    return detail(getItem(req.params.id)!, req.user.id);
  });

  app.post<{ Params: { id: string } }>('/api/items/:id/refresh', async (req) => {
    requireAdmin(req);
    const item = getItem(req.params.id);
    if (!item) throw notFound();
    run('UPDATE items SET metadata_at = NULL WHERE id = ?', item.id);
    await refreshItem(item.id);
    return detail(getItem(item.id)!, req.user.id);
  });

  const EDITABLE: Record<string, string> = {
    title: 'title', sortTitle: 'sort_title', originalTitle: 'original_title', year: 'year', overview: 'overview',
    tagline: 'tagline', genres: 'genres', officialRating: 'official_rating', studios: 'studios', rating: 'rating',
    premiereDate: 'premiere_date',
  };
  app.patch<{ Params: { id: string }; Body: Record<string, unknown> }>('/api/items/:id', async (req) => {
    requireAdmin(req);
    const item = getItem(req.params.id);
    if (!item) throw notFound();
    const locked = new Set(json<string[]>(item.locked_fields, []));
    for (const [k, v] of Object.entries(req.body ?? {})) {
      const col = EDITABLE[k];
      if (!col) continue;
      const val = Array.isArray(v) ? JSON.stringify(v.map(String)) : v === '' ? null : (v as any);
      run(`UPDATE items SET ${col} = ? WHERE id = ?`, val, item.id);
      if (k === 'title' && !('sortTitle' in (req.body ?? {}))) run('UPDATE items SET sort_title = ? WHERE id = ?', sortTitle(String(v)).toLowerCase(), item.id);
      locked.add(k);
    }
    run('UPDATE items SET locked_fields = ?, updated_at = ? WHERE id = ?', JSON.stringify([...locked]), now(), item.id);
    return detail(getItem(item.id)!, req.user.id);
  });

  app.post<{ Params: { id: string }; Body: { fields: string[] } }>('/api/items/:id/unlock', async (req) => {
    requireAdmin(req);
    const item = getItem(req.params.id);
    if (!item) throw notFound();
    const remove = new Set(req.body?.fields ?? []);
    const locked = json<string[]>(item.locked_fields, []).filter((f) => !remove.has(f));
    run('UPDATE items SET locked_fields = ? WHERE id = ?', JSON.stringify(locked), item.id);
    return detail(getItem(item.id)!, req.user.id);
  });

  // ---- Images (no auth needed; ids are unguessable) ----
  app.get<{ Params: { id: string; kind: string }; Querystring: { w?: string } }>('/api/images/items/:id/:kind', async (req, reply) => {
    const item = getItem(req.params.id);
    const kind = req.params.kind as 'poster' | 'backdrop' | 'logo' | 'thumb';
    if (!item || !['poster', 'backdrop', 'logo', 'thumb'].includes(kind)) throw notFound();
    const w = req.query.w ? Math.min(3840, Math.max(32, Number(req.query.w))) : undefined;
    const file = await itemImage(item, kind, w);
    if (!file) throw notFound('Bilde mangler');
    return sendImage(reply, file, `${item.updated_at}:${kind}:${w ?? ''}`);
  });

  app.get<{ Params: { id: string }; Querystring: { w?: string } }>('/api/images/people/:id', async (req, reply) => {
    const file = await personImage(req.params.id, req.query.w ? Number(req.query.w) : undefined);
    if (!file) throw notFound('Bilde mangler');
    return sendImage(reply, file, req.params.id);
  });
}

function sendImage(reply: any, file: string, tag: string) {
  const etag = `"${Buffer.from(tag + file).toString('base64url').slice(-27)}"`;
  if (reply.request.headers['if-none-match'] === etag) return reply.code(304).send();
  reply.header('Content-Type', contentTypeFor(file));
  reply.header('Cache-Control', 'private, max-age=300, stale-while-revalidate=86400');
  reply.header('ETag', etag);
  return reply.send(fs.createReadStream(file));
}
