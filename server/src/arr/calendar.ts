/**
 * Calendar merge (docs/ARR.md §2). Both engines' `/api/calendar` handlers (routes/calendar.ts and
 * engine/jellyfin/browse.ts) build the library days and hand them to mergeArrCalendar(), which adds Sonarr episodes and
 * Radarr releases. Items that are already in the library are linked (libraryItemId) and not duplicated: the library
 * entry gets the Sonarr fields instead.
 */
import { arr, arrConfigured, arrImageUrl, cached } from './client.js';
import { libraryIndex, myLibraryShows } from './library.js';
import { fetchQueue, type QueueEntry } from './queue.js';
import { requestedIds } from './requests.js';

export interface CalendarDay {
  date: string;
  items: any[];
}

type DownloadState = 'queued' | 'downloading' | 'missing' | 'available' | 'upcoming';

const sonarrCal = cached<any[]>(60_000);
const radarrCal = cached<any[]>(60_000);
export const forgetArrCalendar = () => {
  sonarrCal.clear();
  radarrCal.clear();
};

const ms = (s: string | null | undefined) => (s ? Date.parse(s) : NaN);

/** ItemSummary-shaped defaults so clients that render calendar items as library items don't break on arr entries. */
const SUMMARY_DEFAULTS = {
  year: null, backdropUrl: null, thumbUrl: null, logoUrl: null, rating: null, runtime: null, genres: [], showId: null, showTitle: null,
  seasonId: null, seasonNumber: null, episodeNumber: null, episodeEnd: null, childCount: null, unplayedCount: null, badges: [],
  userData: { played: false, position: 0, progress: 0, lastPlayedAt: null, favorite: false, playCount: 0 },
};

export async function mergeArrCalendar(
  days: CalendarDay[],
  opts: { from: string; to: string; scope?: string; userId: string },
): Promise<{ days: CalendarDay[] }> {
  for (const d of days) for (const it of d.items) if (!it.source) it.source = 'library';
  const sonarr = arrConfigured('sonarr');
  const radarr = arrConfigured('radarr');
  if (!sonarr && !radarr) return { days };

  const start = `${opts.from}T00:00:00Z`;
  const end = `${opts.to}T23:59:59Z`;
  const key = `${opts.from}:${opts.to}`;
  const [eps, movies, queue, index] = await Promise.all([
    sonarr
      ? sonarrCal(key, () => arr<any[]>('sonarr', 'GET', '/api/v3/calendar', { query: { start, end, unmonitored: true, includeSeries: true, includeEpisodeFile: true } })).catch(() => [] as any[])
      : Promise.resolve([] as any[]),
    radarr ? radarrCal(key, () => arr<any[]>('radarr', 'GET', '/api/v3/calendar', { query: { start, end, unmonitored: true } })).catch(() => [] as any[]) : Promise.resolve([] as any[]),
    fetchQueue().then((q) => q.items).catch(() => [] as QueueEntry[]),
    libraryIndex(opts.userId),
  ]);

  let mineShows: Set<string> | null = null;
  let req: ReturnType<typeof requestedIds> | null = null;
  if (opts.scope === 'mine') {
    mineShows = await myLibraryShows(opts.userId).catch(() => new Set<string>());
    req = requestedIds(opts.userId);
  }

  const byId = new Map<string, any>();
  for (const d of days) for (const it of d.items) byId.set(it.id, it);
  const dayMap = new Map(days.map((d) => [d.date, d]));
  const add = (date: string, item: any) => {
    if (date < opts.from || date > opts.to) return;
    let d = dayMap.get(date);
    if (!d) {
      d = { date, items: [] };
      dayMap.set(date, d);
    }
    d.items.push(item);
  };
  const queueByEp = new Map(queue.filter((q) => q.kind === 'sonarr' && q.episodeId).map((q) => [q.episodeId!, q]));
  const queueByMovie = new Map(queue.filter((q) => q.kind === 'radarr' && q.movieId).map((q) => [q.movieId!, q]));
  const nowMs = Date.now();

  // ---- Sonarr episodes
  for (const e of eps) {
    const series = e.series ?? {};
    const libShow = index.show(series.tvdbId, series.tmdbId, series.imdbId);
    if (mineShows && !(libShow && mineShows.has(libShow)) && !(series.tvdbId && req!.shows.has(series.tvdbId)) && !(series.tvdbId && req!.pendingShows.has(series.tvdbId))) continue;
    const libId = libShow ? await index.episode(libShow, e.seasonNumber, e.episodeNumber) : null;
    const q = queueByEp.get(e.id);
    const air = e.airDateUtc ?? (e.airDate ? `${e.airDate}T00:00:00Z` : null);
    let state: DownloadState;
    if (libId || e.hasFile) state = 'available';
    else if (q) state = q.status === 'downloading' || q.status === 'importing' ? 'downloading' : 'queued';
    else if (!air || ms(air) > nowMs) state = 'upcoming';
    else state = 'missing';
    const arrFields = {
      airDateUtc: air,
      hasFile: !!e.hasFile || !!libId,
      monitored: !!e.monitored,
      downloadState: state,
      progress: q ? q.progress : null,
      sonarrId: e.id,
      tvdbId: series.tvdbId ?? null,
    };
    if (libId && byId.has(libId)) {
      // already in the library calendar – enrich, don't duplicate
      Object.assign(byId.get(libId), arrFields, { libraryItemId: libId });
      continue;
    }
    const date = String(e.airDate ?? air ?? '').slice(0, 10);
    if (!date) continue;
    add(date, {
      ...SUMMARY_DEFAULTS,
      addedAt: air,
      id: `sonarr:ep:${e.id}`,
      source: 'sonarr',
      type: 'episode',
      title: e.title ?? `Episode ${e.episodeNumber}`,
      showTitle: series.title ?? null,
      showId: libShow,
      seasonNumber: e.seasonNumber,
      episodeNumber: e.episodeNumber,
      overview: e.overview ?? null,
      premiereDate: air,
      posterUrl: arrImageUrl('sonarr', e.seriesId ?? series.id, series.images),
      officialRating: series.certification || null,
      network: series.network ?? null,
      libraryItemId: libId,
      premiere: e.episodeNumber === 1,
      ...arrFields,
    });
  }

  // ---- Radarr releases: one entry per relevant date (cinema / digital / physical)
  for (const m of movies) {
    if (mineShows && !(m.tmdbId && (req!.movies.has(m.tmdbId) || req!.pendingMovies.has(m.tmdbId)))) continue;
    const libId = index.movie(m.tmdbId, m.imdbId);
    const q = queueByMovie.get(m.id);
    for (const [kind, when] of [['cinema', m.inCinemas], ['digital', m.digitalRelease], ['physical', m.physicalRelease]] as const) {
      if (!when) continue;
      const date = String(when).slice(0, 10);
      if (date < opts.from || date > opts.to) continue;
      let state: DownloadState;
      if (libId || m.hasFile) state = 'available';
      else if (q) state = q.status === 'downloading' || q.status === 'importing' ? 'downloading' : 'queued';
      else if (ms(when) > nowMs || kind === 'cinema') state = 'upcoming';
      else state = 'missing';
      add(date, {
        ...SUMMARY_DEFAULTS,
        addedAt: when,
        id: `radarr:movie:${m.id}:${kind}`,
        source: 'radarr',
        type: 'movie',
        title: m.title,
        year: m.year ?? null,
        overview: m.overview ?? null,
        releaseKind: kind,
        airDateUtc: when,
        premiereDate: when,
        posterUrl: arrImageUrl('radarr', m.id, m.images),
        officialRating: m.certification || null,
        hasFile: !!m.hasFile || !!libId,
        monitored: !!m.monitored,
        libraryItemId: libId,
        premiere: kind === 'cinema',
        downloadState: state,
        progress: q ? q.progress : null,
        radarrId: m.id,
        tmdbId: m.tmdbId ?? null,
      });
    }
  }

  const out = [...dayMap.values()].filter((d) => d.items.length).sort((a, b) => a.date.localeCompare(b.date));
  const t = (x: any) => {
    const v = ms(x.airDateUtc ?? x.premiereDate);
    return Number.isFinite(v) ? v : 0;
  };
  for (const d of out) d.items.sort((a, b) => t(a) - t(b) || String(a.showTitle ?? a.title).localeCompare(String(b.showTitle ?? b.title), 'nb') || (a.seasonNumber ?? 0) - (b.seasonNumber ?? 0) || (a.episodeNumber ?? 0) - (b.episodeNumber ?? 0));
  return { days: out };
}
