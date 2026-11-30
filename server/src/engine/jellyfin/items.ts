/** Item fetching helpers on top of the Jellyfin API (per-user, via API key + explicit userId). */
import { all, get } from '../../db.js';
import { HttpError } from '../../util/misc.js';
import { mergeShowCredits } from '../../items.js';
import { jf, type Query } from './client.js';
import { jfUser } from './users.js';
import {
  DETAIL_FIELDS, LIST_FIELDS, LOCK_FROM_JF, credits, mediaSource, segment, statusOf, summary, type Dto, type Summary,
} from './map.js';
import './store.js';

export const IMAGE_TYPES = 'Primary,Backdrop,Logo,Thumb';

export interface ItemsResult {
  Items: Dto[];
  TotalRecordCount: number;
}

/** GET /Items for a Skjold user. */
export async function queryItems(userId: string, q: Query): Promise<ItemsResult> {
  const uid = await jfUser(userId);
  return jf<ItemsResult>('GET', '/Items', {
    query: { userId: uid, recursive: true, fields: LIST_FIELDS, enableImageTypes: IMAGE_TYPES, imageTypeLimit: 1, ...q },
  });
}

export async function summaries(userId: string, q: Query): Promise<Summary[]> {
  return (await queryItems(userId, q)).Items.map(summary);
}

/** Item without user context (API key). GET /Items/{id} needs a userId in 10.11, /Items?ids= does not. */
export async function itemById(id: string, fields: string | string[] = 'MediaSources,Path'): Promise<Dto | null> {
  if (!/^[0-9a-f]{32}$/i.test(id.replace(/-/g, ''))) return null;
  const r = await jf<ItemsResult>('GET', '/Items', { query: { ids: id, fields, enableImageTypes: IMAGE_TYPES } });
  return r.Items[0] ?? null;
}

const itemCache = new Map<string, { at: number; p: Promise<Dto> }>();

/** One item with detail fields (cached for a few seconds per user). */
export async function getDto(userId: string, id: string, opts: { fresh?: boolean; fields?: string[] } = {}): Promise<Dto> {
  if (!/^[0-9a-f]{32}$/i.test(id.replace(/-/g, ''))) throw new HttpError(404, 'Ikke funnet');
  const key = `${userId}:${id}:${opts.fields?.join(',') ?? ''}`;
  const c = itemCache.get(key);
  if (!opts.fresh && c && Date.now() - c.at < 3000) return c.p;
  const p = (async () => {
    const uid = await jfUser(userId);
    return jf<Dto>('GET', `/Items/${id}`, { query: { userId: uid, fields: opts.fields ?? DETAIL_FIELDS } });
  })();
  itemCache.set(key, { at: Date.now(), p });
  p.catch(() => itemCache.delete(key));
  if (itemCache.size > 2000) itemCache.clear();
  return p;
}

export function forgetItem(id: string) {
  for (const k of itemCache.keys()) if (k.includes(`:${id}:`)) itemCache.delete(k);
}

/** Item that is a movie or episode (playable). */
export async function playableDto(userId: string, id: string) {
  const d = await getDto(userId, id);
  if (d.Type !== 'Movie' && d.Type !== 'Episode') throw new HttpError(404, 'Ikke funnet');
  return d;
}

// ---------- Orphaned seasons / episodes (Jellyfin SeriesPresentationUniqueKey drift) ----------
//
// Jellyfin 10.11 finds a series' seasons and episodes by SeriesPresentationUniqueKey, not by ParentId: /Shows/{id}/Seasons,
// /Shows/{id}/Episodes, /Shows/NextUp, ChildCount and even /Items?parentId={series or season} all filter on it. With the
// library option EnableAutomaticSeriesGrouping the series key becomes "<tvdb>-<lang>-<library>" once provider ids exist,
// but MetadataService computes the key *before* running providers. On a series' first scan the seasons/episodes are
// therefore saved with the old key (the series id) and the final series refresh then switches to the TVDB key: every
// key-based query returns nothing until the series is refreshed again (seen in CI with TMDB: seasons=0 for good).
// Skjold libraries no longer enable grouping (admin.ts / settingsSync.ts); this detects and heals what is left
// (older managed libraries before the sync ran, external Jellyfin servers with grouping on).

interface Orphans {
  at: number;
  seasons: string[];
  episodes: { id: string; seasonId: string | null; s: number; e: number }[];
}
const orphanCache = new Map<string, Promise<Orphans>>();
const healedAt = new Map<string, number>();

/** Recursive Default refresh of a series – realigns SeriesPresentationUniqueKey of its seasons/episodes (max every 10 min). */
export function healSeries(seriesId: string, reason: string) {
  const last = healedAt.get(seriesId) ?? 0;
  if (Date.now() - last < 10 * 60_000) return;
  healedAt.set(seriesId, Date.now());
  console.warn(`[engine] serie ${seriesId}: ${reason} – oppdaterer serien i Jellyfin (SeriesPresentationUniqueKey)`);
  void jf('POST', `/Items/${seriesId}/Refresh`, {
    query: { recursive: true, metadataRefreshMode: 'Default', imageRefreshMode: 'Default', replaceAllMetadata: false, replaceAllImages: false },
  })
    .then(() => setTimeout(() => orphanCache.delete(seriesId), 5000).unref())
    .catch((e) => console.warn(`[engine] oppdatering av serie ${seriesId} feilet: ${e?.message ?? e}`));
}

/** Seasons / episodes whose SeriesId is this series, found without the key-based queries (library-wide, ids only). */
export function orphansOf(seriesId: string): Promise<Orphans> {
  const c = orphanCache.get(seriesId);
  if (c) return c;
  const p = (async (): Promise<Orphans> => {
    const series = await itemById(seriesId, 'Path');
    const parentId = (await libraryIdForPath(series?.Path).catch(() => null)) ?? undefined;
    const r = await jf<ItemsResult>('GET', '/Items', {
      query: { parentId, recursive: true, includeItemTypes: 'Season,Episode', enableImages: false, enableUserData: false, enableTotalRecordCount: false },
      timeoutMs: 120_000,
    });
    const mine = r.Items.filter((x) => x.SeriesId === seriesId);
    return {
      at: Date.now(),
      seasons: mine.filter((x) => x.Type === 'Season').map((x) => x.Id),
      episodes: mine
        .filter((x) => x.Type === 'Episode')
        .map((x) => ({ id: x.Id, seasonId: x.SeasonId ?? x.ParentId ?? null, s: x.ParentIndexNumber ?? 9999, e: x.IndexNumber ?? 9999 }))
        .sort((a, b) => (a.s === 0 ? 9998 : a.s) - (b.s === 0 ? 9998 : b.s) || a.e - b.e),
    };
  })();
  orphanCache.set(seriesId, p);
  p.then(
    () => setTimeout(() => orphanCache.delete(seriesId), 60_000).unref(),
    () => orphanCache.delete(seriesId),
  );
  if (orphanCache.size > 500) orphanCache.clear();
  return p;
}

async function itemsByIds(uid: string, ids: string[]): Promise<Dto[]> {
  if (!ids.length) return [];
  const out: Dto[] = [];
  for (let i = 0; i < ids.length; i += 200) {
    const r = await jf<ItemsResult>('GET', '/Items', { query: { userId: uid, ids: ids.slice(i, i + 200), fields: LIST_FIELDS, enableImageTypes: IMAGE_TYPES, imageTypeLimit: 1 } });
    out.push(...r.Items);
  }
  const order = new Map(ids.map((id, i) => [id, i]));
  return out.sort((a, b) => (order.get(a.Id) ?? 0) - (order.get(b.Id) ?? 0));
}

export async function seasonsOf(userId: string, seriesId: string): Promise<Summary[]> {
  const uid = await jfUser(userId);
  const q = { userId: uid, fields: LIST_FIELDS, enableImageTypes: IMAGE_TYPES };
  let items: Dto[] = [];
  try {
    items = (await jf<ItemsResult>('GET', `/Shows/${seriesId}/Seasons`, { query: q })).Items;
  } catch (e: any) {
    console.warn(`[engine] /Shows/${seriesId}/Seasons feilet: ${e?.message ?? e}`);
  }
  // Fallbacks: seasons as direct children, then seasons derived from the episodes, then seasons found library-wide by SeriesId
  if (!items.length) {
    items = (await jf<ItemsResult>('GET', '/Items', { query: { ...q, parentId: seriesId, includeItemTypes: 'Season', recursive: false, sortBy: 'IndexNumber' } }).catch(() => ({ Items: [] as Dto[] }))).Items;
  }
  if (!items.length) {
    const eps = await episodesOf(userId, seriesId, { limit: 2000 }).catch(() => [] as Dto[]);
    const ids = [...new Set(eps.map((e) => e.SeasonId ?? e.ParentId).filter(Boolean))];
    if (ids.length) items = (await jf<ItemsResult>('GET', '/Items', { query: { ...q, ids, sortBy: 'IndexNumber' } }).catch(() => ({ Items: [] as Dto[] }))).Items;
    if (!items.length && eps.length) console.warn(`[engine] serie ${seriesId}: ${eps.length} episoder men ingen sesonger`);
  }
  if (!items.length) {
    const o = await orphansOf(seriesId).catch((e) => (console.warn(`[engine] serie ${seriesId}: søk etter sesonger feilet: ${e?.message ?? e}`), null));
    if (o?.seasons.length || o?.episodes.length) {
      healSeries(seriesId, `${o.seasons.length} sesonger / ${o.episodes.length} episoder er usynlige for Jellyfins serie-spørringer`);
      items = await itemsByIds(uid, o.seasons).catch(() => [] as Dto[]);
    }
  }
  const s = items.filter((x) => x.Type === 'Season').sort((a, b) => (a.IndexNumber ?? 9999) - (b.IndexNumber ?? 9999)).map(summary);
  // Specials last, like builtin
  return [...s.filter((x) => x.seasonNumber !== 0), ...s.filter((x) => x.seasonNumber === 0)];
}

export async function episodesOf(userId: string, seriesId: string, q: Query = {}): Promise<Dto[]> {
  const uid = await jfUser(userId);
  const r = await jf<ItemsResult>('GET', `/Shows/${seriesId}/Episodes`, { query: { userId: uid, fields: LIST_FIELDS, enableImageTypes: IMAGE_TYPES, ...q } });
  if (r.Items.length || q.limit === 0) return r.Items;
  // Nothing: maybe orphaned by SeriesPresentationUniqueKey drift (see above)
  const o = await orphansOf(seriesId).catch(() => null);
  if (!o?.episodes.length) return r.Items;
  healSeries(seriesId, `${o.episodes.length} episoder er usynlige for /Shows/${seriesId}/Episodes`);
  let eps = q.seasonId ? o.episodes.filter((e) => e.seasonId === q.seasonId) : o.episodes;
  if (q.startItemId) {
    const i = eps.findIndex((e) => e.id === q.startItemId);
    eps = i >= 0 ? eps.slice(i) : [];
  }
  if (typeof q.limit === 'number') eps = eps.slice(0, q.limit);
  return itemsByIds(uid, eps.map((e) => e.id));
}

/** Episode to play when pressing Play on a show: resume → next up → first episode (null when all are watched). */
export async function nextUpFor(userId: string, seriesId: string): Promise<Dto | null> {
  const uid = await jfUser(userId);
  const resume = await jf<ItemsResult>('GET', '/UserItems/Resume', {
    query: { userId: uid, parentId: seriesId, limit: 1, fields: LIST_FIELDS, mediaTypes: 'Video', enableImageTypes: IMAGE_TYPES },
  }).catch(() => ({ Items: [] as Dto[], TotalRecordCount: 0 }));
  if (resume.Items[0]) return resume.Items[0];
  const nu = await jf<ItemsResult>('GET', '/Shows/NextUp', {
    query: { userId: uid, seriesId, limit: 1, fields: LIST_FIELDS, enableImageTypes: IMAGE_TYPES, enableRewatching: false, disableFirstEpisode: false, enableResumable: false },
  });
  if (nu.Items[0]) return nu.Items[0];
  const eps = await episodesOf(userId, seriesId, { limit: 400 });
  const regular = eps.filter((e) => e.ParentIndexNumber !== 0);
  if (!regular.some((e) => e.UserData?.Played)) return regular[0] ?? null;
  return regular.find((e) => !e.UserData?.Played) ?? null;
}

export async function nextEpisodeOf(userId: string, d: Dto): Promise<Dto | null> {
  if (d.Type !== 'Episode' || !d.SeriesId) return null;
  const eps = await episodesOf(userId, d.SeriesId, { startItemId: d.Id, limit: 2 });
  const i = eps.findIndex((e) => e.Id === d.Id);
  return i >= 0 ? eps[i + 1] ?? null : null;
}

// ---------- Segments (Jellyfin media segments + Skjold detection + Skjold manual overrides) ----------

/**
 * An item with a Skjold override uses only its manual segments. Otherwise Jellyfin's media segments (segment provider
 * plugins such as Intro Skipper) come first and Skjold's own detection (analysis.ts – chapter names and audio
 * fingerprints, like builtin) fills in the kinds Jellyfin has none of.
 */
export async function segmentsFor(itemId: string) {
  if (get('SELECT item_id FROM jf_segment_overrides WHERE item_id = ?', itemId)) {
    return all<{ id: string; type: string; start: number; end: number }>(
      `SELECT id, type, start, "end" FROM jf_segments WHERE item_id = ? AND source = 'manual' ORDER BY start`,
      itemId,
    ).map((s) => ({ ...s, source: 'manual' as const }));
  }
  let fromJf: NonNullable<ReturnType<typeof segment>>[] = [];
  try {
    const r = await jf<{ Items: Dto[] }>('GET', `/MediaSegments/${itemId}`);
    fromJf = (r.Items ?? []).map(segment).filter((s): s is NonNullable<typeof s> => !!s);
  } catch {
    /* no segments / no provider */
  }
  const have = new Set(fromJf.map((s) => s.type));
  const own = all<{ id: string; type: string; start: number; end: number; source: string }>(
    `SELECT id, type, start, "end", source FROM jf_segments WHERE item_id = ? AND source <> 'manual'`,
    itemId,
  )
    .filter((s) => !have.has(s.type as any))
    .map((s) => ({ id: s.id, type: s.type, start: s.start, end: s.end, source: (s.source === 'chapter' ? 'chapter' : 'detected') as 'chapter' | 'detected' }));
  return [...fromJf, ...own].sort((a, b) => a.start - b.start);
}

// ---------- Libraries ----------

export interface VirtualFolder {
  Name: string;
  Locations: string[];
  CollectionType?: string;
  ItemId: string;
  LibraryOptions?: Dto;
  RefreshStatus?: string;
  RefreshProgress?: number;
}

let vfCache: { at: number; p: Promise<VirtualFolder[]> } | null = null;
export function virtualFolders(fresh = false): Promise<VirtualFolder[]> {
  if (!fresh && vfCache && Date.now() - vfCache.at < 30_000) return vfCache.p;
  const p = jf<VirtualFolder[]>('GET', '/Library/VirtualFolders');
  vfCache = { at: Date.now(), p };
  p.catch(() => (vfCache = null));
  return p;
}
export const forgetLibraries = () => (vfCache = null);

export async function libraryIdForPath(p: string | null | undefined): Promise<string | null> {
  if (!p) return null;
  const vfs = await virtualFolders().catch(() => []);
  for (const v of vfs) if (v.Locations.some((l) => p === l || p.startsWith(l.endsWith('/') ? l : `${l}/`))) return v.ItemId;
  return null;
}

// ---------- Detail ----------

export async function detail(userId: string, d: Dto) {
  const base = summary(d);
  let seasons: Summary[] | null = null;
  let nextUp: Summary | null = null;
  let { cast, crew } = credits(d.People);
  let series: Dto | null = null;
  if (d.Type === 'Series') {
    // A failing sub-request must not take the whole detail page down
    const [s, n] = await Promise.all([
      seasonsOf(userId, d.Id).catch((e) => (console.warn(`[engine] sesonger for ${d.Id}: ${e?.message ?? e}`), [] as Summary[])),
      nextUpFor(userId, d.Id).catch((e) => (console.warn(`[engine] neste episode for ${d.Id}: ${e?.message ?? e}`), null)),
    ]);
    seasons = s;
    nextUp = n ? summary(n) : null;
  } else if ((d.Type === 'Episode' || d.Type === 'Season') && d.SeriesId) {
    series = await getDto(userId, d.SeriesId).catch(() => null);
    // Series regulars first, then the episode's guest stars (People Type GuestStar); creators stay on episodes
    if (series) ({ cast, crew } = mergeShowCredits({ cast, crew }, credits(series.People)));
  }
  const playable = d.Type === 'Movie' || d.Type === 'Episode';
  const locks = new Set<string>((d.LockedFields ?? []).map((f: string) => LOCK_FROM_JF[f]).filter(Boolean));
  for (const r of all<{ field: string }>('SELECT field FROM jf_locks WHERE item_id = ?', d.Id)) locks.add(r.field);
  const p = d.ProviderIds ?? {};
  const num = (v: unknown) => (v != null && v !== '' && Number.isFinite(Number(v)) ? Number(v) : null);
  return {
    ...base,
    originalTitle: d.OriginalTitle ?? null,
    overview: d.Overview ?? (d.Type === 'Season' ? series?.Overview ?? null : null),
    tagline: d.Taglines?.[0] ?? null,
    premiereDate: d.PremiereDate ?? null,
    studios: (d.Studios ?? []).map((s: Dto) => s.Name).filter(Boolean).length
      ? (d.Studios ?? []).map((s: Dto) => s.Name)
      : (series?.Studios ?? []).map((s: Dto) => s.Name),
    status: statusOf(d.Status),
    externalIds: { tmdb: num(p.Tmdb), imdb: p.Imdb ?? null, tvdb: num(p.Tvdb) },
    cast,
    crew,
    mediaSources: playable ? (d.MediaSources ?? []).map((ms: Dto) => mediaSource(d.Id, ms)) : [],
    seasons,
    nextUp,
    segments: playable ? await segmentsFor(d.Id).catch(() => []) : [],
    lockedFields: [...locks],
    trailerUrl: d.RemoteTrailers?.[0]?.Url ?? null,
    path: d.Path ?? null,
    libraryId: await libraryIdForPath(d.Path).catch(() => null),
  };
}

export async function detailById(userId: string, id: string, fresh = false) {
  return detail(userId, await getDto(userId, id, { fresh }));
}
