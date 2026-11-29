/**
 * Links Sonarr/Radarr items to Skjold library items by tvdb/tmdb id (+ season and episode number), in both engine modes.
 * Builtin: the `items` table. Jellyfin: series/movie provider ids from Jellyfin (cached briefly).
 */
import { all, get } from '../db.js';
import { engineActive } from '../engine/state.js';
import { cached } from './client.js';

export interface LibraryIndex {
  show(tvdbId?: number | null, tmdbId?: number | null, imdbId?: string | null): string | null;
  movie(tmdbId?: number | null, imdbId?: string | null): string | null;
  /** library episode id for show + season/episode, or null */
  episode(showId: string, season: number, episode: number): Promise<string | null>;
  /** all library episodes of a show: "s:e" → id */
  episodes(showId: string): Promise<Map<string, string>>;
}

interface ProviderRow {
  id: string;
  tvdb: number | null;
  tmdb: number | null;
  imdb: string | null;
}

function buildMaps(rows: ProviderRow[]) {
  const tvdb = new Map<number, string>();
  const tmdb = new Map<number, string>();
  const imdb = new Map<string, string>();
  for (const r of rows) {
    if (r.tvdb) tvdb.set(Number(r.tvdb), r.id);
    if (r.tmdb) tmdb.set(Number(r.tmdb), r.id);
    if (r.imdb) imdb.set(String(r.imdb).toLowerCase(), r.id);
  }
  return { tvdb, tmdb, imdb };
}

const num = (v: unknown) => (v != null && v !== '' && Number.isFinite(Number(v)) ? Number(v) : null);

// ---------- builtin ----------

function builtinIndex(): LibraryIndex {
  const shows = buildMaps(all<ProviderRow>("SELECT id, tvdb_id AS tvdb, tmdb_id AS tmdb, imdb_id AS imdb FROM items WHERE type = 'show'"));
  const movies = buildMaps(all<ProviderRow>("SELECT id, NULL AS tvdb, tmdb_id AS tmdb, imdb_id AS imdb FROM items WHERE type = 'movie'"));
  const epCache = new Map<string, Map<string, string>>();
  const episodes = async (showId: string) => {
    let m = epCache.get(showId);
    if (!m) {
      m = new Map();
      for (const e of all<{ id: string; s: number; e: number; end: number | null }>(
        "SELECT id, season_number AS s, episode_number AS e, episode_end AS end FROM items WHERE show_id = ? AND type = 'episode'",
        showId,
      )) {
        for (let n = e.e; n <= (e.end ?? e.e); n++) m.set(`${e.s}:${n}`, e.id);
      }
      epCache.set(showId, m);
    }
    return m;
  };
  return {
    show: (tvdbId, tmdbId, imdbId) =>
      (tvdbId && shows.tvdb.get(tvdbId)) || (tmdbId && shows.tmdb.get(tmdbId)) || (imdbId && shows.imdb.get(imdbId.toLowerCase())) || null,
    movie: (tmdbId, imdbId) => (tmdbId && movies.tmdb.get(tmdbId)) || (imdbId && movies.imdb.get(imdbId.toLowerCase())) || null,
    episode: async (showId, s, e) => (await episodes(showId)).get(`${s}:${e}`) ?? null,
    episodes,
  };
}

// ---------- jellyfin ----------

const jfProviders = cached<{ shows: ReturnType<typeof buildMaps>; movies: ReturnType<typeof buildMaps> }>(120_000);
const jfEpisodes = cached<Map<string, string>>(120_000);

async function jellyfinIndex(userId: string): Promise<LibraryIndex> {
  const { queryItems, episodesOf } = await import('../engine/jellyfin/items.js');
  const maps = await jfProviders(userId, async () => {
    const [series, movies] = await Promise.all([
      queryItems(userId, { includeItemTypes: 'Series', fields: 'ProviderIds', enableImageTypes: '', limit: 20000 }),
      queryItems(userId, { includeItemTypes: 'Movie', fields: 'ProviderIds', enableImageTypes: '', limit: 50000 }),
    ]);
    const rows = (items: any[]) =>
      items.map((d) => ({ id: d.Id, tvdb: num(d.ProviderIds?.Tvdb), tmdb: num(d.ProviderIds?.Tmdb), imdb: d.ProviderIds?.Imdb ?? null }));
    return { shows: buildMaps(rows(series.Items)), movies: buildMaps(rows(movies.Items)) };
  }).catch(() => ({ shows: buildMaps([]), movies: buildMaps([]) }));
  const episodes = (showId: string) =>
    jfEpisodes(`${userId}:${showId}`, async () => {
      const m = new Map<string, string>();
      for (const e of await episodesOf(userId, showId)) {
        if (e.IndexNumber == null) continue;
        for (let n = e.IndexNumber; n <= (e.IndexNumberEnd ?? e.IndexNumber); n++) m.set(`${e.ParentIndexNumber ?? 1}:${n}`, e.Id);
      }
      return m;
    }).catch(() => new Map<string, string>());
  return {
    show: (tvdbId, tmdbId, imdbId) =>
      (tvdbId && maps.shows.tvdb.get(tvdbId)) || (tmdbId && maps.shows.tmdb.get(tmdbId)) || (imdbId && maps.shows.imdb.get(imdbId.toLowerCase())) || null,
    movie: (tmdbId, imdbId) => (tmdbId && maps.movies.tmdb.get(tmdbId)) || (imdbId && maps.movies.imdb.get(imdbId.toLowerCase())) || null,
    episode: async (showId, s, e) => (await episodes(showId)).get(`${s}:${e}`) ?? null,
    episodes,
  };
}

export async function libraryIndex(userId: string): Promise<LibraryIndex> {
  return engineActive() ? jellyfinIndex(userId) : builtinIndex();
}

export function forgetLibraryIndex() {
  jfProviders.clear();
  jfEpisodes.clear();
}

/** Library show ids the user has watched something from or marked as favourite (calendar scope=mine). */
export async function myLibraryShows(userId: string): Promise<Set<string>> {
  if (!engineActive()) {
    return new Set(
      all<{ id: string }>(
        `SELECT DISTINCT COALESCE(x.show_id, x.id) AS id FROM user_data u JOIN items x ON x.id = u.item_id
         WHERE u.user_id = ? AND (u.played = 1 OR u.position > 0 OR u.favorite = 1)`,
        userId,
      ).map((r) => r.id),
    );
  }
  const { queryItems } = await import('../engine/jellyfin/items.js');
  const [played, favs, resume] = await Promise.all([
    queryItems(userId, { includeItemTypes: 'Episode', isPlayed: true, fields: 'ParentId', enableImageTypes: '', limit: 5000 }).catch(() => ({ Items: [] as any[] })),
    queryItems(userId, { includeItemTypes: 'Series', isFavorite: true, fields: 'ParentId', enableImageTypes: '' }).catch(() => ({ Items: [] as any[] })),
    queryItems(userId, { includeItemTypes: 'Episode', isResumable: true, fields: 'ParentId', enableImageTypes: '', limit: 500 } as any).catch(() => ({ Items: [] as any[] })),
  ]);
  return new Set([...played.Items.map((e) => e.SeriesId), ...favs.Items.map((x) => x.Id), ...resume.Items.map((e) => e.SeriesId)].filter(Boolean));
}

/** Movie / show ids of a library item (for «Manglende episoder» on detail pages). Builtin only – Jellyfin details carry externalIds. */
export function builtinExternalIds(itemId: string) {
  return get<{ tmdb_id: number | null; tvdb_id: number | null; type: string }>('SELECT tmdb_id, tvdb_id, type FROM items WHERE id = ?', itemId) ?? null;
}
