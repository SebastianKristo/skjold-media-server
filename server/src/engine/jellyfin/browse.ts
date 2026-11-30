/** Browsing, metadata and image endpoints of docs/API.md served from Jellyfin. */
import { Readable } from 'node:stream';
import type { FastifyReply, FastifyRequest } from 'fastify';
import { run, tx, all } from '../../db.js';
import { HttpError, badRequest, newId, now, notFound, sleep } from '../../util/misc.js';
import { on } from '../router.js';
import { jf, jfFetch, type Query } from './client.js';
import { jfUser } from './users.js';
import {
  LIST_FIELDS, DETAIL_FIELDS, TYPE_TO_JF, LOCK_FIELDS, cachedRefs, imageRefs, personTag, summary, userData, type Dto, type Kind, type Summary,
} from './map.js';
import {
  IMAGE_TYPES, itemById, queryItems, summaries, getDto, forgetItem, detail, detailById, episodesOf, seasonsOf, segmentsFor, virtualFolders,
  type ItemsResult,
} from './items.js';
import './store.js';

const uid = (req: FastifyRequest) => req.user.id;

const SORTS: Record<string, string> = {
  title: 'SortName',
  year: 'ProductionYear,SortName',
  added: 'DateCreated,SortName',
  rating: 'CommunityRating,SortName',
  played: 'DatePlayed,SortName',
  random: 'Random',
  premiere: 'PremiereDate,SortName',
};

const typesParam = (types: string | undefined, fallback = 'movie,show') =>
  (types ?? fallback).split(',').map((t) => TYPE_TO_JF[t.trim()]).filter(Boolean) as string[];

function seeded(day: number, i: number) {
  return Math.abs(Math.sin(day * 9301 + i * 49297) * 233280) % 1;
}

const watched = (d: Dto) => !!d.UserData?.Played;

// ---------- Home ----------

async function home(userId: string) {
  const u = await jfUser(userId);
  const base = { userId: u, fields: LIST_FIELDS, enableImageTypes: IMAGE_TYPES, imageTypeLimit: 1 };
  const get = (path: string, q: Query) => jf<ItemsResult>('GET', path, { query: { ...base, ...q } }).catch(() => ({ Items: [] as Dto[], TotalRecordCount: 0 }));
  const items = (q: Query) => get('/Items', { recursive: true, ...q });

  const [resume, nextUpR, recentMovies, recentShows, pool0, played, favorites, unwatched, topRated, genreStats] = await Promise.all([
    get('/UserItems/Resume', { limit: 20, mediaTypes: 'Video' }),
    get('/Shows/NextUp', { limit: 24, enableResumable: false, enableRewatching: false, disableFirstEpisode: true }),
    items({ includeItemTypes: 'Movie', sortBy: 'DateCreated,SortName', sortOrder: 'Descending', limit: 24 }),
    items({ includeItemTypes: 'Series', sortBy: 'DateLastContentAdded,SortName', sortOrder: 'Descending', limit: 24 }),
    items({ includeItemTypes: 'Movie,Series', imageTypes: 'Backdrop', isPlayed: false, sortBy: 'CommunityRating,DateCreated', sortOrder: 'Descending', limit: 60 }),
    items({ includeItemTypes: 'Movie,Episode', sortBy: 'DatePlayed', sortOrder: 'Descending', isPlayed: true, limit: 40 }),
    items({ includeItemTypes: 'Movie,Series', isFavorite: true, sortBy: 'SortName', limit: 60 }),
    items({ includeItemTypes: 'Movie', isPlayed: false, sortBy: 'Random', limit: 20 }),
    items({ includeItemTypes: 'Movie,Series', isPlayed: false, sortBy: 'CommunityRating', sortOrder: 'Descending', minCommunityRating: 0.1, limit: 20 }),
    genreTable(userId, null, null),
  ]);

  const continueWatching = resume.Items.map(summary);
  const cwShows = new Set(continueWatching.map((c) => c.showId).filter(Boolean));
  const nextUp = nextUpR.Items.filter((e) => !cwShows.has(e.SeriesId)).slice(0, 20).map(summary);

  // Featured hero: well rated, unwatched, with backdrop – rotated daily
  const day = Math.floor(Date.now() / 86_400_000);
  let pool = pool0.Items;
  if (pool.length < 3) pool = (await items({ includeItemTypes: 'Movie,Series', isPlayed: false, sortBy: 'DateCreated', sortOrder: 'Descending', limit: 20 })).Items;
  const featuredDtos = pool
    .map((x, i) => ({ x, k: seeded(day, i) }))
    .sort((a, b) => a.k - b.k)
    .slice(0, 5)
    .map((v) => v.x);
  const featured = (await Promise.all(featuredDtos.map((d) => detailById(userId, d.Id).catch(() => null)))).filter(Boolean);

  const rows: { title: string; reason: string; items: Summary[] }[] = [];
  // "Fordi du så …" – recently watched movies / shows
  const history: { id: string; name: string }[] = [];
  const seen = new Set<string>();
  for (const d of [...resume.Items.filter((r) => (r.UserData?.PlaybackPositionTicks ?? 0) > 300 * 1e7), ...played.Items]) {
    const id = d.Type === 'Episode' ? d.SeriesId : d.Id;
    const name = d.Type === 'Episode' ? d.SeriesName : d.Name;
    if (!id || seen.has(id)) continue;
    seen.add(id);
    history.push({ id, name });
  }
  const because = await Promise.all(
    history.slice(0, 3).map(async (h) => {
      const r = await jf<ItemsResult>('GET', `/Items/${h.id}/Similar`, { query: { ...base, limit: 24 } }).catch(() => ({ Items: [] as Dto[] }));
      return { h, items: r.Items.filter((x) => !watched(x)).slice(0, 20) };
    }),
  );
  for (const b of because) if (b.items.length >= 3) rows.push({ title: `Fordi du så ${b.h.name}`, reason: 'because', items: b.items.map(summary) });

  // Genres from history, else the library's biggest genres
  const genreScore = new Map<string, number>();
  if (history.length) {
    const tops = await items({ ids: history.slice(0, 20).map((h) => h.id), fields: 'Genres' });
    const order = new Map(history.map((h, i) => [h.id, i]));
    for (const t of tops.Items) for (const g of t.Genres ?? []) genreScore.set(g, (genreScore.get(g) ?? 0) + (20 - (order.get(t.Id) ?? 19)));
  }
  if (genreScore.size < 3) for (const g of genreStats) genreScore.set(g.name, (genreScore.get(g.name) ?? 0) + g.count * 0.1);
  const topGenres = [...genreScore.entries()].sort((a, b) => b[1] - a[1]).slice(0, 4).map(([g]) => g);
  const genreRows = await Promise.all(
    topGenres.map((g) => items({ includeItemTypes: 'Movie,Series', genres: g, isPlayed: false, sortBy: 'CommunityRating', sortOrder: 'Descending', limit: 20 })),
  );
  topGenres.forEach((g, i) => {
    const it = genreRows[i]!.Items;
    if (it.length >= 3) rows.push({ title: g, reason: 'genre', items: it.map(summary) });
  });

  if (topRated.Items.length >= 3) rows.push({ title: 'Høyest rangert', reason: 'toprated', items: topRated.Items.map(summary) });
  if (favorites.Items.length) rows.push({ title: 'Favoritter', reason: 'favorites', items: favorites.Items.map(summary) });
  if (unwatched.Items.length >= 3) rows.push({ title: 'Noe du ikke har sett', reason: 'unwatched', items: unwatched.Items.map(summary) });

  return {
    continueWatching,
    nextUp,
    recentMovies: recentMovies.Items.map(summary),
    recentShows: recentShows.Items.map(summary),
    featured,
    rows,
  };
}

// ---------- Genres ----------

const genreCache = new Map<string, { at: number; p: Promise<{ name: string; count: number; backdropUrl: string | null }[]> }>();
function genreTable(userId: string, type: string | null, libraryId: string | null) {
  const key = `${type}:${libraryId}`;
  const c = genreCache.get(key);
  if (c && Date.now() - c.at < 120_000) return c.p;
  const p = (async () => {
    const r = await queryItems(userId, {
      includeItemTypes: type === 'show' ? 'Series' : type === 'movie' ? 'Movie' : 'Movie,Series',
      parentId: libraryId,
      fields: 'Genres',
      enableImageTypes: 'Backdrop',
      sortBy: 'CommunityRating',
      sortOrder: 'Descending',
    });
    const map = new Map<string, { count: number; sample: string | null }>();
    for (const d of r.Items) {
      const hasBackdrop = !!d.BackdropImageTags?.length;
      if (hasBackdrop) imageRefs(d);
      for (const g of d.Genres ?? []) {
        const e = map.get(g) ?? { count: 0, sample: null };
        e.count++;
        if (!e.sample && hasBackdrop) e.sample = d.Id;
        map.set(g, e);
      }
    }
    return [...map.entries()]
      .sort((a, b) => b[1].count - a[1].count)
      .map(([name, e]) => ({ name, count: e.count, backdropUrl: e.sample ? `/api/images/items/${e.sample}/backdrop` : null }));
  })();
  genreCache.set(key, { at: Date.now(), p });
  p.catch(() => genreCache.delete(key));
  return p;
}

// ---------- Identify ----------

const identifyCache = new Map<string, { at: number; results: Dto[] }>();

/** Pasted TMDB / IMDb links or ids → provider ids. */
export function parseProviderQuery(q: string): { name: string; providerIds: Record<string, string> } {
  const providerIds: Record<string, string> = {};
  let name = q.trim();
  const tmdb = name.match(/themoviedb\.org\/(?:movie|tv)\/(\d+)/i) ?? name.match(/^tmdb[:\s#-]*(\d+)$/i) ?? name.match(/^(\d{2,9})$/);
  if (tmdb) providerIds.Tmdb = tmdb[1]!;
  const imdb = name.match(/(tt\d{5,10})/i);
  if (imdb) providerIds.Imdb = imdb[1]!.toLowerCase();
  const tvdb = name.match(/thetvdb\.com\/.*?(?:id=|series\/)(\d+)/i) ?? name.match(/^tvdb[:\s#-]*(\d+)$/i);
  if (tvdb) providerIds.Tvdb = tvdb[1]!;
  if (Object.keys(providerIds).length) name = '';
  return { name, providerIds };
}

async function identifyTarget(userId: string, id: string) {
  const d = await getDto(userId, id);
  if (d.Type === 'Episode' || d.Type === 'Season') return getDto(userId, d.SeriesId);
  if (d.Type !== 'Movie' && d.Type !== 'Series') throw notFound();
  return d;
}

async function waitForRefresh(userId: string, id: string, before: string | undefined, test?: (d: Dto) => boolean, ms = 20_000) {
  const until = Date.now() + ms;
  while (Date.now() < until) {
    await sleep(1000);
    const d = await getDto(userId, id, { fresh: true }).catch(() => null);
    if (d && (d.DateLastRefreshed !== before || (test && test(d))) && (!test || test(d))) return d;
  }
  return null;
}

/** Re-apply fields that were edited in Skjold (after a refresh / identify). */
async function reapplyLocks(userId: string, id: string) {
  const locks = all<{ field: string; value: string | null }>('SELECT field, value FROM jf_locks WHERE item_id = ?', id);
  if (!locks.length) return;
  const d = await getDto(userId, id, { fresh: true, fields: [...DETAIL_FIELDS, 'Tags'] });
  const patch: Record<string, unknown> = {};
  for (const l of locks) patch[l.field] = l.value == null ? null : JSON.parse(l.value);
  await writeMetadata(d, patch, false);
}

/** BaseItemDto for POST /Items/{id}: drop read-only parts Jellyfin can't deserialize (trickplay, streams …). */
function updateBody(d: Dto): Dto {
  const body: Dto = { ...d };
  for (const k of ['MediaSources', 'MediaStreams', 'UserData', 'Trickplay', 'Chapters', 'ImageBlurHashes', 'MediaSourceCount', 'CurrentProgram']) delete body[k];
  return body;
}

async function writeMetadata(d: Dto, patch: Record<string, unknown>, lock: boolean) {
  const body = updateBody(d);
  const locked = new Set<string>(d.LockedFields ?? []);
  for (const [k, v] of Object.entries(patch)) {
    const s = v === '' ? null : v;
    switch (k) {
      case 'title': body.Name = String(s ?? d.Name); break;
      case 'sortTitle': body.ForcedSortName = s; break;
      case 'originalTitle': body.OriginalTitle = s; break;
      case 'year': body.ProductionYear = s == null ? null : Number(s); break;
      case 'overview': body.Overview = s; break;
      case 'tagline': body.Taglines = s ? [String(s)] : []; break;
      case 'genres': body.Genres = Array.isArray(s) ? s.map(String) : []; break;
      case 'officialRating': body.OfficialRating = s; break;
      case 'studios': body.Studios = (Array.isArray(s) ? s : []).map((n) => ({ Name: String(n) })); break;
      case 'rating': body.CommunityRating = s == null ? null : Number(s); break;
      case 'premiereDate': body.PremiereDate = s; break;
      default: continue;
    }
    if (lock && LOCK_FIELDS[k]) locked.add(LOCK_FIELDS[k]!);
  }
  body.LockedFields = [...locked];
  await jf('POST', `/Items/${d.Id}`, { body });
  forgetItem(d.Id);
}

const EDITABLE = ['title', 'sortTitle', 'originalTitle', 'year', 'overview', 'tagline', 'genres', 'officialRating', 'studios', 'rating', 'premiereDate'];

// ---------- Images ----------

async function sendJfImage(req: FastifyRequest, reply: FastifyReply, path: string, tag: string, w?: number) {
  const etag = `"${tag}-${w ?? 0}"`;
  if (req.headers['if-none-match'] === etag) return reply.code(304).send();
  const res = await jfFetch('GET', path, { query: { tag, maxWidth: w, quality: 90 }, timeoutMs: 60_000 });
  if (!res.ok || !res.body) throw notFound('Bilde mangler');
  reply.header('Content-Type', res.headers.get('content-type') ?? 'image/jpeg');
  const len = res.headers.get('content-length');
  if (len) reply.header('Content-Length', len);
  reply.header('Cache-Control', 'private, max-age=300, stale-while-revalidate=86400');
  reply.header('ETag', etag);
  return reply.send(Readable.fromWeb(res.body as any));
}

const width = (w: string | undefined) => (w ? Math.min(3840, Math.max(32, Number(w) || 0)) || undefined : undefined);

// ---------- Routes ----------

export function registerBrowse() {
  on('GET', '/api/home', async (req) => home(uid(req)));

  on('GET', '/api/libraries', async (req) => {
    const vfs = (await virtualFolders(true)).filter((v) => v.CollectionType === 'movies' || v.CollectionType === 'tvshows');
    const tasks = await jf<Dto[]>('GET', '/ScheduledTasks').catch(() => [] as Dto[]);
    const lastScanAt = tasks.find((t) => t.Key === 'RefreshLibrary')?.LastExecutionResult?.EndTimeUtc ?? null;
    return Promise.all(
      vfs.map(async (v) => {
        const r = await queryItems(uid(req), { parentId: v.ItemId, includeItemTypes: 'Movie,Series', limit: 0, enableTotalRecordCount: true }).catch(() => ({ TotalRecordCount: 0 }));
        return {
          id: v.ItemId,
          name: v.Name,
          type: v.CollectionType === 'tvshows' ? 'shows' : 'movies',
          paths: v.Locations,
          itemCount: r.TotalRecordCount,
          lastScanAt,
          scanning: v.RefreshStatus === 'Active' || v.RefreshStatus === 'Running',
          scanProgress: v.RefreshProgress ?? null,
        };
      }),
    );
  });

  on('GET', '/api/items', async (req) => {
    const q = req.query as Record<string, string>;
    const sort = SORTS[q.sort ?? 'title'] ?? SORTS.title!;
    const desc = q.order === 'desc' || (!q.order && ['added', 'rating', 'played', 'year', 'premiere'].includes(q.sort ?? ''));
    const limit = Math.min(500, Math.max(1, Number(q.limit) || 100));
    const query: Query = {
      includeItemTypes: typesParam(q.type),
      parentId: q.parentId || q.libraryId || undefined,
      genres: q.genre || undefined,
      years: q.year ? Number(q.year) : undefined,
      searchTerm: q.search || undefined,
      isFavorite: q.favorite === '1' ? true : undefined,
      isPlayed: q.unplayed === '1' ? false : undefined,
      sortBy: sort,
      sortOrder: desc ? 'Descending' : 'Ascending',
      limit,
      startIndex: Math.max(0, Number(q.offset) || 0),
      enableTotalRecordCount: true,
    };
    if (q.letter) {
      if (q.letter === '#') query.nameLessThan = 'A';
      else query.nameStartsWith = q.letter;
    }
    if (q.parentId) query.recursive = false;
    const r = await queryItems(uid(req), query);
    return { items: r.Items.map(summary), total: r.TotalRecordCount };
  });

  on('GET', '/api/items/:id', async (req, _r, p) => detailById(uid(req), p.id!));

  on('GET', '/api/items/:id/children', async (req, _r, p) => {
    const d = await getDto(uid(req), p.id!);
    if (d.Type === 'Series') return seasonsOf(uid(req), d.Id);
    if (d.Type === 'Season') {
      let eps = d.SeriesId ? await episodesOf(uid(req), d.SeriesId, { seasonId: d.Id }).catch(() => [] as Dto[]) : [];
      if (!eps.length) eps = (await queryItems(uid(req), { parentId: d.Id, includeItemTypes: 'Episode', sortBy: 'IndexNumber' })).Items;
      return eps.map(summary);
    }
    return [];
  });

  on('GET', '/api/items/:id/similar', async (req, _r, p) => {
    let d = await getDto(uid(req), p.id!);
    if ((d.Type === 'Episode' || d.Type === 'Season') && d.SeriesId) d = await getDto(uid(req), d.SeriesId);
    const u = await jfUser(uid(req));
    const r = await jf<ItemsResult>('GET', `/Items/${d.Id}/Similar`, { query: { userId: u, limit: 20, fields: LIST_FIELDS, enableImageTypes: IMAGE_TYPES } });
    return r.Items.map(summary);
  });

  on('GET', '/api/genres', async (req) => {
    const q = req.query as Record<string, string>;
    const type = q.type === 'show' ? 'show' : q.type === 'movie' ? 'movie' : null;
    return genreTable(uid(req), type, q.libraryId || null);
  });

  // Episode calendar (routes/calendar.ts): library episodes by air date
  on('GET', '/api/calendar', async (req) => {
    const { from, to, scope } = req.query as Record<string, string>;
    const DAY = /^\d{4}-\d{2}-\d{2}$/;
    if (!from || !to || !DAY.test(from) || !DAY.test(to)) throw badRequest('from og to må være på formen ÅÅÅÅ-MM-DD');
    const r = await queryItems(uid(req), {
      includeItemTypes: 'Episode', minPremiereDate: `${from}T00:00:00Z`, maxPremiereDate: `${to}T23:59:59Z`,
      sortBy: 'PremiereDate,SeriesSortName,ParentIndexNumber,IndexNumber', limit: 500,
    });
    let items = r.Items.filter((e) => e.PremiereDate);
    if (scope === 'mine') {
      const [played, favs, resume] = await Promise.all([
        queryItems(uid(req), { includeItemTypes: 'Episode', isPlayed: true, fields: 'ParentId', enableImageTypes: '', limit: 5000 }),
        queryItems(uid(req), { includeItemTypes: 'Series', isFavorite: true, fields: 'ParentId', enableImageTypes: '' }),
        jf<ItemsResult>('GET', '/UserItems/Resume', { query: { userId: await jfUser(uid(req)), mediaTypes: 'Video', limit: 200 } }).catch(() => ({ Items: [] as Dto[] })),
      ]);
      const mine = new Set([...played.Items.map((e) => e.SeriesId), ...favs.Items.map((x) => x.Id), ...resume.Items.map((e) => e.SeriesId)].filter(Boolean));
      items = items.filter((e) => mine.has(e.SeriesId));
    }
    const days = new Map<string, unknown[]>();
    for (const e of items) {
      const day = String(e.PremiereDate).slice(0, 10);
      if (!days.has(day)) days.set(day, []);
      days.get(day)!.push({ ...summary(e), premiere: e.IndexNumber === 1 });
    }
    // + Sonarr episodes / Radarr releases – the same merge as the builtin handler (arr/calendar.ts)
    const { mergeArrCalendar } = await import('../../arr/calendar.js');
    return mergeArrCalendar([...days].map(([date, list]) => ({ date, items: list as any[] })), { from, to, scope, userId: uid(req) });
  });

  on('GET', '/api/search', async (req) => {
    const q = String((req.query as any).q ?? '').trim();
    if (!q) return { movies: [], shows: [], episodes: [], people: [] };
    const limit = Math.min(50, Number((req.query as any).limit) || 20);
    const u = await jfUser(uid(req));
    const find = (t: string) => summaries(uid(req), { searchTerm: q, includeItemTypes: t, limit });
    const [movies, shows, episodes, persons] = await Promise.all([
      find('Movie'),
      find('Series'),
      find('Episode'),
      jf<ItemsResult>('GET', '/Persons', { query: { userId: u, searchTerm: q, limit, enableImageTypes: 'Primary' } }).catch(() => ({ Items: [] as Dto[] })),
    ]);
    return {
      movies,
      shows,
      episodes,
      people: persons.Items.map((p) => ({ id: p.Id, name: p.Name, profileUrl: p.ImageTags?.Primary ? `/api/images/people/${p.Id}` : null, knownFor: null })),
    };
  });

  on('GET', '/api/people/:id', async (req, _r, p) => {
    const person = await getDto(uid(req), p.id!, { fields: ['Overview', 'ProductionLocations', 'ProviderIds'] });
    if (person.Type !== 'Person') throw notFound();
    const r = await queryItems(uid(req), {
      personIds: person.Id,
      includeItemTypes: 'Movie,Series',
      fields: [...LIST_FIELDS, 'People'],
      sortBy: 'ProductionYear,SortName',
      sortOrder: 'Descending',
      limit: 300,
    });
    return {
      id: person.Id,
      name: person.Name,
      profileUrl: person.ImageTags?.Primary ? `/api/images/people/${person.Id}` : null,
      knownFor: null,
      biography: person.Overview ?? null,
      birthday: person.PremiereDate ? String(person.PremiereDate).slice(0, 10) : null,
      deathday: person.EndDate ? String(person.EndDate).slice(0, 10) : null,
      placeOfBirth: person.ProductionLocations?.[0] ?? null,
      tmdbId: person.ProviderIds?.Tmdb ? Number(person.ProviderIds.Tmdb) : null,
      items: r.Items.map((d) => ({ ...summary(d), role: (d.People ?? []).find((x: Dto) => x.Id === person.Id)?.Role || '' })),
    };
  });

  for (const [method, played] of [['POST', true], ['DELETE', false]] as const) {
    on(method, '/api/items/:id/played', async (req, _r, p) => {
      const u = await jfUser(uid(req));
      await jf(played ? 'POST' : 'DELETE', `/UserPlayedItems/${p.id}`, { query: { userId: u } });
      forgetItem(p.id!);
      return userData(await getDto(uid(req), p.id!, { fresh: true }));
    });
    on(method, '/api/items/:id/favorite', async (req, _r, p) => {
      const u = await jfUser(uid(req));
      await jf(played ? 'POST' : 'DELETE', `/UserFavoriteItems/${p.id}`, { query: { userId: u } });
      forgetItem(p.id!);
      return userData(await getDto(uid(req), p.id!, { fresh: true }));
    });
  }

  // ---- Fix match / metadata (admin) ----
  on('GET', '/api/items/:id/identify', async (req, _r, p) => {
    const q = req.query as Record<string, string>;
    const target = await identifyTarget(uid(req), p.id!);
    const kind = target.Type === 'Movie' ? 'Movie' : 'Series';
    const parsed = parseProviderQuery(q.q ?? '');
    const name = q.q ? parsed.name : target.Name;
    const year = q.year ? Number(q.year) : q.q ? undefined : target.ProductionYear;
    const results = await jf<Dto[]>('POST', `/Items/RemoteSearch/${kind}`, {
      body: { SearchInfo: { Name: name || undefined, Year: year || undefined, ProviderIds: parsed.providerIds }, ItemId: target.Id, IncludeDisabledProviders: true },
      timeoutMs: 60_000,
    });
    identifyCache.set(target.Id, { at: Date.now(), results });
    return results.map((r) => ({
      tmdbId: r.ProviderIds?.Tmdb ? Number(r.ProviderIds.Tmdb) : null,
      imdbId: r.ProviderIds?.Imdb ?? null,
      tvdbId: r.ProviderIds?.Tvdb ? Number(r.ProviderIds.Tvdb) : null,
      providerIds: r.ProviderIds ?? {},
      provider: r.SearchProviderName ?? null,
      title: r.Name,
      year: r.ProductionYear ?? (r.PremiereDate ? Number(String(r.PremiereDate).slice(0, 4)) : null),
      overview: r.Overview ?? null,
      posterUrl: r.ImageUrl ?? null,
      type: kind === 'Movie' ? 'movie' : 'show',
    }));
  }, { admin: true });

  on('POST', '/api/items/:id/identify', async (req, _r, p) => {
    const b = (req.body ?? {}) as { tmdbId?: number; imdbId?: string; tvdbId?: number; providerIds?: Record<string, string> };
    const target = await identifyTarget(uid(req), p.id!);
    const providerIds: Record<string, string> = { ...(b.providerIds ?? {}) };
    if (b.tmdbId) providerIds.Tmdb = String(b.tmdbId);
    if (b.imdbId) providerIds.Imdb = b.imdbId;
    if (b.tvdbId) providerIds.Tvdb = String(b.tvdbId);
    if (!Object.keys(providerIds).length) throw badRequest('tmdbId mangler');
    const cached = identifyCache.get(target.Id)?.results ?? [];
    const hit = cached.find((r) => Object.entries(providerIds).some(([k, v]) => r.ProviderIds?.[k] === v));
    const result = hit ?? { Name: target.Name, ProviderIds: providerIds, SearchProviderName: providerIds.Tmdb ? 'TheMovieDb' : undefined };
    const before = target.DateLastRefreshed;
    await jf('POST', `/Items/RemoteSearch/Apply/${target.Id}`, { query: { replaceAllImages: true }, body: result, timeoutMs: 120_000 });
    const key = Object.keys(providerIds)[0]!;
    await waitForRefresh(uid(req), target.Id, before, (d) => d.ProviderIds?.[key] === providerIds[key]);
    await reapplyLocks(uid(req), target.Id).catch(() => undefined);
    forgetItem(target.Id);
    return detailById(uid(req), p.id!, true);
  }, { admin: true });

  on('POST', '/api/items/:id/refresh', async (req, _r, p) => {
    const d = await getDto(uid(req), p.id!, { fresh: true });
    await jf('POST', `/Items/${d.Id}/Refresh`, {
      query: { metadataRefreshMode: 'FullRefresh', imageRefreshMode: 'FullRefresh', replaceAllMetadata: true, replaceAllImages: true, recursive: d.Type === 'Series' || d.Type === 'Season' },
    });
    await waitForRefresh(uid(req), d.Id, d.DateLastRefreshed, undefined, 15_000);
    await reapplyLocks(uid(req), d.Id).catch(() => undefined);
    return detailById(uid(req), d.Id, true);
  }, { admin: true });

  on('PATCH', '/api/items/:id', async (req, _r, p) => {
    const patch = Object.fromEntries(Object.entries((req.body ?? {}) as Record<string, unknown>).filter(([k]) => EDITABLE.includes(k)));
    const d = await getDto(uid(req), p.id!, { fresh: true, fields: [...DETAIL_FIELDS, 'Tags'] });
    await writeMetadata(d, patch, true);
    tx(() => {
      for (const [k, v] of Object.entries(patch)) {
        run('INSERT INTO jf_locks (item_id, field, value) VALUES (?, ?, ?) ON CONFLICT(item_id, field) DO UPDATE SET value = excluded.value', d.Id, k, JSON.stringify(v));
      }
    });
    return detailById(uid(req), d.Id, true);
  }, { admin: true });

  on('POST', '/api/items/:id/unlock', async (req, _r, p) => {
    const fields = ((req.body as any)?.fields ?? []) as string[];
    const d = await getDto(uid(req), p.id!, { fresh: true, fields: [...DETAIL_FIELDS, 'Tags'] });
    const remove = new Set(fields.map((f) => LOCK_FIELDS[f]).filter(Boolean));
    const body = { ...updateBody(d), LockedFields: (d.LockedFields ?? []).filter((f: string) => !remove.has(f)) };
    await jf('POST', `/Items/${d.Id}`, { body });
    for (const f of fields) run('DELETE FROM jf_locks WHERE item_id = ? AND field = ?', d.Id, f);
    return detailById(uid(req), d.Id, true);
  }, { admin: true });

  // ---- Images (public, ids are unguessable) ----
  on('GET', '/api/images/items/:id/:kind', async (req, reply, p) => {
    const kind = p.kind as Kind;
    if (!['poster', 'backdrop', 'logo', 'thumb'].includes(kind)) throw notFound();
    let refs = cachedRefs(p.id!);
    if (!refs) {
      if (!/^[0-9a-f]{32}$/i.test(p.id!)) throw notFound();
      const r = await jf<ItemsResult>('GET', '/Items', { query: { ids: p.id, enableImageTypes: IMAGE_TYPES, fields: 'ParentId', recursive: true } });
      if (!r.Items[0]) throw notFound();
      refs = imageRefs(r.Items[0]);
    }
    const ref = refs[kind];
    if (!ref) throw notFound('Bilde mangler');
    const w = width((req.query as any).w);
    return sendJfImage(req, reply, `/Items/${ref.id}/Images/${ref.type}${ref.type === 'Backdrop' ? '/0' : ''}`, ref.tag, w);
  });

  on('GET', '/api/images/people/:id', async (req, reply, p) => {
    if (!/^[0-9a-f]{32}$/i.test(p.id!)) throw notFound();
    let tag = personTag(p.id!);
    if (!tag) {
      const r = await itemById(p.id!, 'ParentId').catch(() => null);
      tag = r?.ImageTags?.Primary ?? null;
    }
    if (!tag) throw notFound('Bilde mangler');
    return sendJfImage(req, reply, `/Items/${p.id}/Images/Primary`, tag, width((req.query as any).w));
  });

  // ---- Segments ----
  on('GET', '/api/items/:id/segments', async (_req, _r, p) => segmentsFor(p.id!));

  on('PUT', '/api/items/:id/segments', async (req, _r, p) => {
    const raw = (req.body as any)?.segments;
    if (!Array.isArray(raw)) throw badRequest('segments mangler');
    const d = await getDto(uid(req), p.id!);
    const segs = raw.filter(
      (s: any) => ['intro', 'recap', 'credits', 'preview'].includes(s.type) && Number.isFinite(s.start) && Number.isFinite(s.end) && s.end > s.start,
    );
    // Jellyfin 10.11 has no API to write media segments – manual segments are Skjold overrides.
    tx(() => {
      run('DELETE FROM jf_segments WHERE item_id = ?', d.Id);
      for (const s of segs) run('INSERT INTO jf_segments (item_id, id, type, start, "end", created_at) VALUES (?, ?, ?, ?, ?, ?)', d.Id, newId(), s.type, s.start, s.end, now());
      run('INSERT INTO jf_segment_overrides (item_id, updated_at) VALUES (?, ?) ON CONFLICT(item_id) DO UPDATE SET updated_at = excluded.updated_at', d.Id, now());
    });
    return segmentsFor(d.Id);
  }, { admin: true });

  on('POST', '/api/items/:id/detect-segments', async (req, _r, p) => {
    const d = await getDto(uid(req), p.id!);
    // Use Jellyfin's segment providers (chapters, Intro Skipper plugin …): drop Skjold overrides and run the task
    const ids = d.Type === 'Series' || d.Type === 'Season'
      ? (await episodesOf(uid(req), d.SeriesId ?? d.Id, d.Type === 'Season' ? { seasonId: d.Id } : {})).map((e) => e.Id)
      : [d.Id];
    for (const id of ids) {
      run('DELETE FROM jf_segment_overrides WHERE item_id = ?', id);
      run('DELETE FROM jf_segments WHERE item_id = ?', id);
    }
    // …and Skjold's own detection (chapters + audio fingerprints) for the seasons involved
    const { queueSeasonsOf } = await import('./analysis.js');
    await queueSeasonsOf(ids).catch((e) => console.warn(`[engine] markører: ${e?.message ?? e}`));
    const tasks = await jf<Dto[]>('GET', '/ScheduledTasks').catch(() => [] as Dto[]);
    const t =
      tasks.find((x) => /intro|credits|segment/i.test(`${x.Key} ${x.Name}`) && !/clean/i.test(x.Key ?? '')) ?? null;
    if (t) await jf('POST', `/ScheduledTasks/Running/${t.Id}`).catch(() => undefined);
    else await jf('POST', `/Items/${d.Id}/Refresh`, { query: { recursive: true, metadataRefreshMode: 'Default', imageRefreshMode: 'Default' } });
    return { taskId: t ? `jf:${t.Id}` : `jf:refresh:${d.Id}` };
  }, { admin: true });
}

export { HttpError };
