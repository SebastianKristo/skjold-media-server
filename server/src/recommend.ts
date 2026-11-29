import { all, get, json } from './db.js';
import type { ItemRow } from './metadata/matcher.js';
import { summary, detail, nextUpFor } from './items.js';
import { getSettings } from './settings.js';
import { cwCutoff, filterNextUp } from './admin/playRules.js';

type Summary = ReturnType<typeof summary>;

function playedTop(userId: string): ItemRow[] {
  // Recently watched movies and shows (shows via their episodes)
  return all<ItemRow>(
    `SELECT i.* FROM (
       SELECT CASE WHEN e.type = 'episode' THEN e.show_id ELSE e.id END AS top_id, MAX(ud.last_played_at) AS last
       FROM user_data ud JOIN items e ON e.id = ud.item_id
       WHERE ud.user_id = ? AND (ud.played = 1 OR ud.position > 300)
       GROUP BY top_id ORDER BY last DESC LIMIT 20
     ) t JOIN items i ON i.id = t.top_id ORDER BY t.last DESC`,
    userId,
  );
}

function isWatched(userId: string, item: ItemRow) {
  if (item.type === 'movie') return !!get<{ played: number }>('SELECT played FROM user_data WHERE user_id = ? AND item_id = ? AND played = 1', userId, item.id);
  const r = get<{ total: number; played: number }>(
    `SELECT COUNT(*) AS total, COALESCE(SUM(ud.played),0) AS played FROM items e
     LEFT JOIN user_data ud ON ud.item_id = e.id AND ud.user_id = ? WHERE e.show_id = ? AND e.type = 'episode'`,
    userId, item.id,
  )!;
  return r.total > 0 && r.played >= r.total;
}

/** Items in the library recommended by TMDB for `item` ("Because you watched"). */
export function similarTo(userId: string, item: ItemRow, limit = 20): ItemRow[] {
  const recs = json<string[]>(item.recommendations, []);
  const out: ItemRow[] = [];
  const seen = new Set<string>([item.id]);
  for (const r of recs) {
    const [kind, id] = r.split(':');
    const type = kind === 'movie' ? 'movie' : 'show';
    const hit = get<ItemRow>('SELECT * FROM items WHERE tmdb_id = ? AND type = ?', Number(id), type);
    if (hit && !seen.has(hit.id)) {
      out.push(hit);
      seen.add(hit.id);
    }
  }
  if (out.length < limit) {
    // Fill with genre-overlap
    const genres = json<string[]>(item.genres, []);
    if (genres.length) {
      const candidates = all<ItemRow>("SELECT * FROM items WHERE type = ? AND id != ? AND genres != '[]'", item.type, item.id);
      const scored = candidates
        .filter((c) => !seen.has(c.id))
        .map((c) => {
          const g = json<string[]>(c.genres, []);
          const inter = g.filter((x) => genres.includes(x)).length;
          const union = new Set([...g, ...genres]).size;
          return { c, score: (inter / Math.max(1, union)) * 10 + (c.rating ?? 5) / 10 };
        })
        .filter((x) => x.score > 2)
        .sort((a, b) => b.score - a.score);
      for (const s of scored) {
        if (out.length >= limit) break;
        out.push(s.c);
      }
    }
  }
  return out.slice(0, limit);
}

export function home(userId: string) {
  const sum = (rows: ItemRow[]) => rows.map((r) => summary(r, userId));

  // «Fortsett å se»-regler (Biblioteker › Innstillinger): uker tilbake, maks antall, sesongpremierer
  const rules = getSettings();
  const cutoff = cwCutoff(rules);
  const continueWatching = sum(
    all<ItemRow>(
      `SELECT i.* FROM user_data ud JOIN items i ON i.id = ud.item_id
       WHERE ud.user_id = ? AND ud.played = 0 AND ud.position > 30 AND i.type IN ('movie','episode') AND ud.last_played_at >= ?
       ORDER BY ud.last_played_at DESC LIMIT ?`,
      userId, cutoff, rules.cwMaxItems,
    ),
  );
  const cwShows = new Set(continueWatching.map((c) => c.showId).filter(Boolean));

  const recentShowIds = all<{ show_id: string; last: string }>(
    `SELECT e.show_id, MAX(ud.last_played_at) AS last FROM user_data ud JOIN items e ON e.id = ud.item_id
     WHERE ud.user_id = ? AND e.type = 'episode' AND ud.last_played_at IS NOT NULL
     GROUP BY e.show_id HAVING last >= ? ORDER BY last DESC LIMIT 60`,
    userId, cutoff,
  );
  const candidates: Summary[] = [];
  for (const r of recentShowIds) {
    if (cwShows.has(r.show_id)) continue;
    const n = nextUpFor(userId, r.show_id);
    if (n && !n.resume) candidates.push(summary(n.item, userId));
  }
  const nextUp = filterNextUp(candidates, rules, { continueCount: continueWatching.length });

  const recentMovies = sum(all<ItemRow>("SELECT * FROM items WHERE type = 'movie' ORDER BY added_at DESC LIMIT 24"));
  const recentShows = sum(
    all<ItemRow>(
      `SELECT s.* FROM items s WHERE s.type = 'show'
       ORDER BY (SELECT MAX(e.added_at) FROM items e WHERE e.show_id = s.id) DESC LIMIT 24`,
    ),
  );

  // Featured hero: well-rated items with backdrops, prefer unwatched, rotate daily
  const day = Math.floor(Date.now() / 86_400_000);
  // Items without artwork are only used when the library has no metadata yet (backdrop falls back to a video frame)
  let pool = all<ItemRow>(
    "SELECT * FROM items WHERE type IN ('movie','show') AND backdrop IS NOT NULL ORDER BY COALESCE(rating, 5) DESC, added_at DESC LIMIT 60",
  ).filter((i) => !isWatched(userId, i));
  if (pool.length < 3) pool = all<ItemRow>("SELECT * FROM items WHERE type IN ('movie','show') ORDER BY added_at DESC LIMIT 20").filter((i) => !isWatched(userId, i));
  const seeded = (i: number) => Math.abs(Math.sin(day * 9301 + i * 49297) * 233280) % 1;
  const featuredRows = pool
    .map((x, i) => ({ x, k: seeded(i) }))
    .sort((a, b) => a.k - b.k)
    .slice(0, 5)
    .map((v) => v.x);
  const featured = featuredRows.map((r) => detail(r, userId));

  const rows: { title: string; reason: string; items: Summary[] }[] = [];
  const history = playedTop(userId);
  for (const h of history.slice(0, 3)) {
    const items = similarTo(userId, h, 20).filter((i) => !isWatched(userId, i));
    if (items.length >= 3) rows.push({ title: `Fordi du så ${h.title}`, reason: 'because', items: sum(items) });
  }

  // Favourite genres from history; fall back to the library's biggest genres
  const genreScore = new Map<string, number>();
  for (const [i, h] of history.entries()) for (const g of json<string[]>(h.genres, [])) genreScore.set(g, (genreScore.get(g) ?? 0) + (20 - i));
  if (genreScore.size < 3) {
    for (const r of all<{ genres: string }>("SELECT genres FROM items WHERE type IN ('movie','show')"))
      for (const g of json<string[]>(r.genres, [])) genreScore.set(g, (genreScore.get(g) ?? 0) + 0.1);
  }
  const topGenres = [...genreScore.entries()].sort((a, b) => b[1] - a[1]).slice(0, 4).map(([g]) => g);
  for (const g of topGenres) {
    const items = all<ItemRow>(
      "SELECT i.* FROM items i, json_each(i.genres) j WHERE i.type IN ('movie','show') AND j.value = ? ORDER BY COALESCE(i.rating, 0) DESC LIMIT 40",
      g,
    ).filter((i) => !isWatched(userId, i)).slice(0, 20);
    if (items.length >= 3) rows.push({ title: g, reason: 'genre', items: sum(items) });
  }

  const topRated = all<ItemRow>("SELECT * FROM items WHERE type IN ('movie','show') AND rating IS NOT NULL ORDER BY rating DESC LIMIT 40")
    .filter((i) => !isWatched(userId, i))
    .slice(0, 20);
  if (topRated.length >= 3) rows.push({ title: 'Høyest rangert', reason: 'toprated', items: sum(topRated) });

  const favorites = all<ItemRow>(
    "SELECT i.* FROM user_data ud JOIN items i ON i.id = ud.item_id WHERE ud.user_id = ? AND ud.favorite = 1 AND i.type IN ('movie','show') ORDER BY i.sort_title",
    userId,
  );
  if (favorites.length) rows.push({ title: 'Favoritter', reason: 'favorites', items: sum(favorites) });

  const unwatched = all<ItemRow>("SELECT * FROM items WHERE type = 'movie' ORDER BY RANDOM() LIMIT 60")
    .filter((i) => !isWatched(userId, i))
    .slice(0, 20);
  if (unwatched.length >= 3) rows.push({ title: 'Noe du ikke har sett', reason: 'unwatched', items: sum(unwatched) });

  return { continueWatching, nextUp, recentMovies, recentShows, featured, rows };
}
