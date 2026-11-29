import { getSettings } from '../settings.js';
import { sleep } from '../util/misc.js';

const BASE = 'https://api.themoviedb.org/3';
export const TMDB_IMAGE_BASE = 'https://image.tmdb.org/t/p/';

export function tmdbEnabled() {
  return !!getSettings().tmdbApiKey;
}

let inflight = 0;
const MAX_CONCURRENT = 6;

/** Low-level GET with key handling (v3 key or v4 read token), retry on 429. */
export async function tmdbGet<T = any>(pathname: string, params: Record<string, string | number | undefined> = {}): Promise<T> {
  const key = getSettings().tmdbApiKey;
  if (!key) throw new Error('TMDB API-nøkkel mangler');
  const url = new URL(BASE + pathname);
  for (const [k, v] of Object.entries(params)) if (v !== undefined && v !== '') url.searchParams.set(k, String(v));
  const headers: Record<string, string> = { accept: 'application/json' };
  if (key.length > 40) headers.authorization = `Bearer ${key}`;
  else url.searchParams.set('api_key', key);

  while (inflight >= MAX_CONCURRENT) await sleep(25);
  inflight++;
  try {
    for (let attempt = 0; attempt < 4; attempt++) {
      const res = await fetch(url, { headers, signal: AbortSignal.timeout(20_000) });
      if (res.status === 429) {
        await sleep(1000 * (attempt + 1));
        continue;
      }
      if (res.status === 404) throw new TmdbNotFound(pathname);
      if (!res.ok) throw new Error(`TMDB ${res.status} ${pathname}`);
      return (await res.json()) as T;
    }
    throw new Error('TMDB rate limit');
  } finally {
    inflight--;
  }
}

export class TmdbNotFound extends Error {}

/** TMDB `vote_average` (0–10) → Skjold `rating` with one decimal; null without votes (season details have no vote_count). */
export function tmdbRating(voteAverage: unknown, voteCount?: unknown): number | null {
  const avg = Number(voteAverage);
  if (!Number.isFinite(avg) || avg <= 0) return null;
  if (voteCount !== undefined && voteCount !== null && !(Number(voteCount) > 0)) return null;
  return Math.round(avg * 10) / 10;
}

export interface TmdbSearchResult {
  id: number;
  title?: string;
  name?: string;
  original_title?: string;
  original_name?: string;
  release_date?: string;
  first_air_date?: string;
  overview?: string;
  poster_path?: string | null;
  backdrop_path?: string | null;
  popularity?: number;
  vote_count?: number;
  media_type?: string;
}

export async function searchMovie(query: string, year: number | null, language: string) {
  const r = await tmdbGet<{ results: TmdbSearchResult[] }>('/search/movie', {
    query,
    year: year ?? undefined,
    language,
    include_adult: 'false',
  });
  return r.results;
}

export async function searchTv(query: string, year: number | null, language: string) {
  const r = await tmdbGet<{ results: TmdbSearchResult[] }>('/search/tv', {
    query,
    first_air_date_year: year ?? undefined,
    language,
    include_adult: 'false',
  });
  return r.results;
}

export async function findByExternal(id: string, source: 'imdb_id' | 'tvdb_id') {
  return tmdbGet<{ movie_results: TmdbSearchResult[]; tv_results: TmdbSearchResult[] }>(`/find/${id}`, { external_source: source });
}

function imageLangs(language: string) {
  const lang = language.split('-')[0];
  const extra = lang === 'nb' || lang === 'nn' ? 'no,nb' : lang;
  return `${extra},en,null`;
}

export async function movieDetails(id: number, language: string) {
  return tmdbGet<any>(`/movie/${id}`, {
    language,
    append_to_response: 'credits,release_dates,images,videos,recommendations,external_ids,translations',
    include_image_language: imageLangs(language),
    include_video_language: `${language.split('-')[0]},en`,
  });
}

export async function tvDetails(id: number, language: string) {
  return tmdbGet<any>(`/tv/${id}`, {
    language,
    append_to_response: 'aggregate_credits,content_ratings,images,videos,recommendations,external_ids,translations',
    include_image_language: imageLangs(language),
    include_video_language: `${language.split('-')[0]},en`,
  });
}

export async function seasonDetails(id: number, season: number, language: string) {
  return tmdbGet<any>(`/tv/${id}/season/${season}`, { language, append_to_response: 'credits' });
}

export async function personDetails(id: number, language: string) {
  return tmdbGet<any>(`/person/${id}`, { language });
}

/** English fallback for an empty overview/tagline using the "translations" block. */
export function englishFallback(details: any, field: 'overview' | 'tagline'): string | null {
  const tr: any[] = details?.translations?.translations ?? [];
  const en = tr.find((t) => t.iso_639_1 === 'en')?.data;
  const v = en?.[field];
  return v && String(v).trim() ? String(v) : null;
}

export function pickLogo(images: any, language: string): string | null {
  const logos: any[] = images?.logos ?? [];
  if (!logos.length) return null;
  const lang = language.split('-')[0];
  const order = lang === 'nb' || lang === 'nn' ? ['no', 'nb', 'en', null] : [lang, 'en', null];
  for (const l of order) {
    const hit = logos.filter((x) => x.iso_639_1 === l && !String(x.file_path).endsWith('.svg')).sort((a, b) => (b.vote_average ?? 0) - (a.vote_average ?? 0))[0];
    if (hit) return hit.file_path;
  }
  return logos[0].file_path;
}

export function pickBackdrop(details: any): string | null {
  const textless = (details.images?.backdrops ?? []).filter((b: any) => b.iso_639_1 === null);
  if (textless.length) return textless.sort((a: any, b: any) => (b.vote_average ?? 0) - (a.vote_average ?? 0))[0].file_path;
  return details.backdrop_path ?? null;
}

export function pickTrailer(details: any): string | null {
  const vids: any[] = details.videos?.results ?? [];
  const t = vids.find((v) => v.site === 'YouTube' && v.type === 'Trailer' && v.official) ?? vids.find((v) => v.site === 'YouTube' && v.type === 'Trailer') ?? vids.find((v) => v.site === 'YouTube' && v.type === 'Teaser');
  return t ? `https://www.youtube.com/watch?v=${t.key}` : null;
}

export function movieCertification(details: any, country = 'NO'): string | null {
  const results: any[] = details.release_dates?.results ?? [];
  for (const c of [country, 'US', 'GB']) {
    const r = results.find((x) => x.iso_3166_1 === c);
    const cert = r?.release_dates?.map((d: any) => d.certification).find((x: string) => x && x.trim());
    if (cert) return cert;
  }
  return null;
}

export function tvCertification(details: any, country = 'NO'): string | null {
  const results: any[] = details.content_ratings?.results ?? [];
  for (const c of [country, 'US', 'GB']) {
    const r = results.find((x) => x.iso_3166_1 === c);
    if (r?.rating) return r.rating;
  }
  return null;
}

/** Score candidates: title similarity + year proximity + popularity. */
export function rankResults(results: TmdbSearchResult[], title: string, year: number | null): TmdbSearchResult[] {
  const norm = (s: string) => s.toLowerCase().normalize('NFKD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9]+/g, ' ').trim();
  const t = norm(title);
  const scored = results.map((r, i) => {
    const names = [r.title, r.name, r.original_title, r.original_name].filter(Boolean).map((x) => norm(x!));
    let score = 0;
    if (names.includes(t)) score += 50;
    else if (names.some((n) => n.startsWith(t) || t.startsWith(n))) score += 20;
    const d = r.release_date || r.first_air_date;
    const ry = d ? Number(d.slice(0, 4)) : null;
    if (year && ry) score += ry === year ? 30 : Math.abs(ry - year) === 1 ? 15 : -10;
    score += Math.min(15, Math.log10((r.vote_count ?? 0) + 1) * 5);
    score -= i; // TMDB relevance order
    return { r, score };
  });
  return scored.sort((a, b) => b.score - a.score).map((x) => x.r);
}
