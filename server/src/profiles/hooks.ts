/**
 * Kids filter (docs/PROFILES.md «Barnefilter»), root level so it covers every route in both engine modes:
 *  - preValidation: detail / children / similar / playback / download of an item rated above the profile's limit → 403
 *    (runs before the Jellyfin interceptor's preHandler, so nothing is fetched or started)
 *  - onSend: every JSON list (home, items, search, calendar, people, similar …) drops items rated above the limit;
 *    unknown ratings are hidden. Episodes/seasons without their own rating use the show's.
 * In Jellyfin mode the profile's Jellyfin user additionally gets MaxParentalRating (profiles/index.ts syncParental).
 */
import type { FastifyInstance, FastifyRequest } from 'fastify';
import { get } from '../db.js';
import { engineActive } from '../engine/state.js';
import { forbidden } from '../util/misc.js';
import { ratingAllowed } from './ageRating.js';
import { syncParental } from './index.js';

const ITEM_TYPES = new Set(['movie', 'show', 'season', 'episode']);
const isItem = (o: any) => o && typeof o === 'object' && !Array.isArray(o) && typeof o.id === 'string' && ITEM_TYPES.has(o.type) && 'officialRating' in o;

const ratingCache = new Map<string, { at: number; rating: string | null; showId: string | null }>();

/** Own rating + parent show of an item id (builtin row or Jellyfin item). */
async function lookup(id: string): Promise<{ rating: string | null; showId: string | null }> {
  const c = ratingCache.get(id);
  if (c && Date.now() - c.at < 5 * 60_000) return c;
  let v: { rating: string | null; showId: string | null } = { rating: null, showId: null };
  if (engineActive()) {
    try {
      const { itemById } = await import('../engine/jellyfin/items.js');
      const d = await itemById(id, 'ParentId');
      if (d) v = { rating: d.OfficialRating ?? null, showId: d.Type === 'Episode' || d.Type === 'Season' ? d.SeriesId ?? null : null };
    } catch {
      /* unknown → hidden */
    }
  } else {
    const r = get<{ official_rating: string | null; show_id: string | null; type: string }>('SELECT official_rating, show_id, type FROM items WHERE id = ?', id);
    if (r) v = { rating: r.official_rating, showId: r.type === 'episode' || r.type === 'season' ? r.show_id : null };
  }
  ratingCache.set(id, { ...v, at: Date.now() });
  if (ratingCache.size > 20_000) ratingCache.clear();
  return v;
}

/** Effective rating of an item id (falls back to the show's). */
export async function ratingOf(id: string): Promise<string | null> {
  const own = await lookup(id);
  if (own.rating || !own.showId) return own.rating;
  return (await lookup(own.showId)).rating;
}

export async function itemAllowed(user: { isKid?: boolean; maxRating?: string | null }, id: string) {
  if (!user.isKid) return true;
  return ratingAllowed(await ratingOf(id), user.maxRating ?? '7');
}

/** Remove items above the limit from every array in a JSON value (in place). */
export async function filterForKid(value: unknown, maxRating: string) {
  const found: any[] = [];
  const walk = (v: any) => {
    if (Array.isArray(v)) v.forEach(walk);
    else if (v && typeof v === 'object') {
      if (isItem(v)) found.push(v);
      for (const k of Object.keys(v)) walk(v[k]);
    }
  };
  walk(value);
  const shows = new Set(found.filter((o) => !o.officialRating && o.showId).map((o) => String(o.showId)));
  const showRating = new Map<string, string | null>();
  await Promise.all([...shows].map(async (s) => showRating.set(s, await ratingOf(s))));
  const ok = (o: any) => ratingAllowed(o.officialRating || (o.showId ? showRating.get(String(o.showId)) : null) || null, maxRating);
  const prune = (v: any) => {
    if (Array.isArray(v)) {
      for (let i = v.length - 1; i >= 0; i--) if (isItem(v[i]) && !ok(v[i])) v.splice(i, 1);
      v.forEach(prune);
    } else if (v && typeof v === 'object') {
      for (const k of Object.keys(v)) {
        if (isItem(v[k]) && !ok(v[k])) v[k] = null; // e.g. nextUp / nextEpisode
        else prune(v[k]);
      }
    }
  };
  const v = value as { items?: unknown[]; total?: number } | null;
  const before = Array.isArray(v?.items) && typeof v?.total === 'number' ? v.items.length : null;
  prune(value);
  if (before != null) v!.total = Math.max(0, v!.total! - (before - v!.items!.length)); // GET /api/items paging total
  return value;
}

const GUARDED: [string, RegExp][] = [
  ['GET', /^\/api\/items\/([^/]+)(?:\/(?:children|similar))?$/],
  ['POST', /^\/api\/items\/([^/]+)\/playback$/],
  ['POST', /^\/api\/items\/([^/]+)\/(?:played|favorite)$/],
];

const kid = (req: FastifyRequest) => !!(req.user as any)?.isKid;

async function profileHooks(app: FastifyInstance) {
  app.addHook('preValidation', async (req) => {
    if (!kid(req)) return;
    const p = req.url.split('?')[0]!;
    if (engineActive()) void syncParental(req.user.id);
    let id: string | null = null;
    for (const [m, re] of GUARDED) {
      const hit = req.method === m ? re.exec(p) : null;
      if (hit) {
        id = decodeURIComponent(hit[1]!);
        break;
      }
    }
    if (!id && req.method === 'POST' && p === '/api/downloads') id = String((req.body as any)?.itemId ?? '') || null;
    if (id && !(await itemAllowed(req.user, id))) throw forbidden('Ikke tilgjengelig for denne profilen');
  });

  app.addHook('onSend', async (req, reply, payload) => {
    if (!kid(req) || req.method !== 'GET' || typeof payload !== 'string' || reply.statusCode >= 300) return payload;
    if (!req.url.startsWith('/api/') || !String(reply.getHeader('content-type') ?? '').includes('json')) return payload;
    try {
      const data = JSON.parse(payload);
      return JSON.stringify(await filterForKid(data, req.user.maxRating ?? '7'));
    } catch {
      return payload;
    }
  });
}

(profileHooks as any)[Symbol.for('skip-override')] = true;
export default profileHooks;
