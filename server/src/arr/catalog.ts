/** What Sonarr/Radarr already have (cached for a minute) + lookups. */
import { arr, arrConfigured, cached, type ArrKind } from './client.js';

export interface ArrSeries {
  id: number;
  title: string;
  year?: number;
  tvdbId: number;
  tmdbId?: number;
  imdbId?: string;
  network?: string;
  overview?: string;
  status?: string;
  monitored?: boolean;
  certification?: string;
  seasons?: { seasonNumber: number; monitored: boolean; statistics?: { episodeFileCount?: number; episodeCount?: number; totalEpisodeCount?: number; percentOfEpisodes?: number } }[];
  statistics?: { seasonCount?: number; episodeFileCount?: number; episodeCount?: number; totalEpisodeCount?: number; percentOfEpisodes?: number };
  images?: { coverType: string; url?: string; remoteUrl?: string }[];
  remotePoster?: string;
  [k: string]: unknown;
}

export interface ArrMovie {
  id: number;
  title: string;
  year?: number;
  tmdbId: number;
  imdbId?: string;
  overview?: string;
  hasFile?: boolean;
  monitored?: boolean;
  isAvailable?: boolean;
  status?: string;
  certification?: string;
  runtime?: number;
  inCinemas?: string;
  digitalRelease?: string;
  physicalRelease?: string;
  images?: { coverType: string; url?: string; remoteUrl?: string }[];
  remotePoster?: string;
  [k: string]: unknown;
}

const seriesCache = cached<ArrSeries[]>(60_000);
const movieCache = cached<ArrMovie[]>(60_000);

export const allSeries = (fresh = false) => {
  if (!arrConfigured('sonarr')) return Promise.resolve([] as ArrSeries[]);
  if (fresh) seriesCache.clear();
  return seriesCache('all', () => arr<ArrSeries[]>('sonarr', 'GET', '/api/v3/series'));
};
export const allMovies = (fresh = false) => {
  if (!arrConfigured('radarr')) return Promise.resolve([] as ArrMovie[]);
  if (fresh) movieCache.clear();
  return movieCache('all', () => arr<ArrMovie[]>('radarr', 'GET', '/api/v3/movie'));
};
export function forgetCatalog(kind?: ArrKind) {
  if (!kind || kind === 'sonarr') seriesCache.clear();
  if (!kind || kind === 'radarr') movieCache.clear();
}

export async function seriesByTvdb(tvdbId: number, fresh = false) {
  return (await allSeries(fresh)).find((s) => s.tvdbId === tvdbId) ?? null;
}
export async function movieByTmdb(tmdbId: number, fresh = false) {
  return (await allMovies(fresh)).find((m) => m.tmdbId === tmdbId) ?? null;
}

const lookupCache = cached<any[]>(5 * 60_000);
export const lookupSeries = (term: string): Promise<ArrSeries[]> => lookupCache(`s:${term}`, () => arr<ArrSeries[]>('sonarr', 'GET', '/api/v3/series/lookup', { query: { term } }));
export const lookupMovies = (term: string): Promise<ArrMovie[]> => lookupCache(`m:${term}`, () => arr<ArrMovie[]>('radarr', 'GET', '/api/v3/movie/lookup', { query: { term } }));

/** One series by tvdb id: Sonarr's own copy if added, else the lookup result (id 0). */
export async function resolveSeries(tvdbId: number): Promise<ArrSeries | null> {
  const own = await seriesByTvdb(tvdbId);
  if (own) return own;
  const r = await lookupSeries(`tvdb:${tvdbId}`);
  return (r.find((x: ArrSeries) => x.tvdbId === tvdbId) as ArrSeries) ?? r[0] ?? null;
}
export async function resolveMovie(tmdbId: number): Promise<ArrMovie | null> {
  const own = await movieByTmdb(tmdbId);
  if (own) return own;
  const r = await lookupMovies(`tmdb:${tmdbId}`);
  return (r.find((x: ArrMovie) => x.tmdbId === tmdbId) as ArrMovie) ?? r[0] ?? null;
}

const episodeCache = cached<any[]>(30_000);
export const seriesEpisodes = (seriesId: number, fresh = false) => {
  if (fresh) episodeCache.clear();
  return episodeCache(String(seriesId), () => arr<any[]>('sonarr', 'GET', '/api/v3/episode', { query: { seriesId } }));
};
export const forgetEpisodes = () => episodeCache.clear();
