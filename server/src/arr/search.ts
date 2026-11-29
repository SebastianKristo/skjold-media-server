/** «Søk og last ned» (GET /api/arr/search) and the show sheet (GET /api/arr/show/:tvdbId), docs/ARR.md §3. */
import { getSettings } from '../settings.js';
import { badRequest, notFound } from '../util/misc.js';
import { arrConfigured, arrImageUrl, type ArrKind } from './client.js';
import { allMovies, allSeries, lookupMovies, lookupSeries, resolveSeries, seriesEpisodes, type ArrMovie, type ArrSeries } from './catalog.js';
import { libraryIndex } from './library.js';
import { fetchQueue, type QueueEntry } from './queue.js';
import { pendingRequestFor, requestedIds } from './requests.js';

export type SearchStatus = 'available' | 'requested' | 'downloading' | 'missing' | 'notRequested';

async function queueSafe(): Promise<QueueEntry[]> {
  return (await fetchQueue().catch(() => ({ items: [] as QueueEntry[] }))).items;
}

export async function searchArr(userId: string, q: string, type: 'movie' | 'show' | 'all') {
  const term = q.trim();
  if (!term) return { movies: [], shows: [] };
  const wantMovies = type !== 'show' && arrConfigured('radarr');
  const wantShows = type !== 'movie' && arrConfigured('sonarr');
  const errors: { kind: ArrKind; error: string }[] = [];
  const [mLook, sLook, mOwn, sOwn, queue, index] = await Promise.all([
    wantMovies ? lookupMovies(term).catch((e) => (errors.push({ kind: 'radarr', error: String(e.message ?? e) }), [] as ArrMovie[])) : Promise.resolve([] as ArrMovie[]),
    wantShows ? lookupSeries(term).catch((e) => (errors.push({ kind: 'sonarr', error: String(e.message ?? e) }), [] as ArrSeries[])) : Promise.resolve([] as ArrSeries[]),
    wantMovies ? allMovies().catch(() => [] as ArrMovie[]) : Promise.resolve([] as ArrMovie[]),
    wantShows ? allSeries().catch(() => [] as ArrSeries[]) : Promise.resolve([] as ArrSeries[]),
    queueSafe(),
    libraryIndex(userId),
  ]);
  const req = requestedIds();
  const ownMovies = new Map(mOwn.map((m) => [m.tmdbId, m]));
  const ownSeries = new Map(sOwn.map((s) => [s.tvdbId, s]));
  const queuedMovies = new Set(queue.filter((x) => x.kind === 'radarr').map((x) => x.tmdbId));
  const queuedShows = new Set(queue.filter((x) => x.kind === 'sonarr').map((x) => x.tvdbId));

  const movies = mLook.slice(0, 20).map((l) => {
    const own = ownMovies.get(l.tmdbId) ?? (l.id > 0 ? l : null);
    const libraryItemId = index.movie(l.tmdbId, l.imdbId);
    const pending = pendingRequestFor('movie', l.tmdbId);
    let status: SearchStatus = 'notRequested';
    if (libraryItemId || own?.hasFile) status = 'available';
    else if (queuedMovies.has(l.tmdbId)) status = 'downloading';
    else if (pending || req.pendingMovies.has(l.tmdbId)) status = 'requested';
    else if (own) status = 'missing';
    return {
      tmdbId: l.tmdbId,
      imdbId: l.imdbId ?? null,
      title: l.title,
      year: l.year ?? null,
      overview: l.overview ?? null,
      runtime: l.runtime ? l.runtime * 60 : null,
      officialRating: l.certification || own?.certification || null,
      posterUrl: arrImageUrl('radarr', own?.id, own?.images ?? l.images, 'poster', l.remotePoster),
      fanartUrl: arrImageUrl('radarr', own?.id, own?.images ?? l.images, 'fanart'),
      inCinemas: l.inCinemas ?? null,
      digitalRelease: l.digitalRelease ?? null,
      status,
      libraryItemId,
      radarrId: own?.id ?? null,
      requestId: pending?.id ?? null,
    };
  });

  const shows = sLook.slice(0, 20).map((l) => {
    const own = ownSeries.get(l.tvdbId) ?? (l.id > 0 ? l : null);
    const libraryItemId = index.show(l.tvdbId, l.tmdbId, l.imdbId);
    const pending = pendingRequestFor('show', l.tvdbId);
    const stats = own?.statistics;
    let status: SearchStatus = 'notRequested';
    const complete = !!stats?.episodeCount && (stats.episodeFileCount ?? 0) >= stats.episodeCount;
    if (queuedShows.has(l.tvdbId)) status = 'downloading';
    else if (complete || (stats?.percentOfEpisodes ?? 0) >= 100 || (libraryItemId && !own)) status = 'available';
    else if (pending) status = 'requested';
    else if (own) status = 'missing';
    return {
      tvdbId: l.tvdbId,
      tmdbId: l.tmdbId || null,
      imdbId: l.imdbId ?? null,
      title: l.title,
      year: l.year ?? null,
      overview: l.overview ?? null,
      network: l.network ?? null,
      officialRating: l.certification || own?.certification || null,
      seasonCount: (l.seasons ?? []).filter((s: { seasonNumber: number }) => s.seasonNumber > 0).length || l.statistics?.seasonCount || null,
      showStatus: l.status ?? null,
      posterUrl: arrImageUrl('sonarr', own?.id, own?.images ?? l.images, 'poster', l.remotePoster),
      fanartUrl: arrImageUrl('sonarr', own?.id, own?.images ?? l.images, 'fanart'),
      status,
      libraryItemId,
      sonarrId: own?.id ?? null,
      requestId: pending?.id ?? null,
      episodeFileCount: stats?.episodeFileCount ?? null,
      episodeCount: stats?.episodeCount ?? null,
    };
  });
  return { movies, shows, errors };
}

export type EpisodeStatus = 'available' | 'downloading' | 'queued' | 'missing' | 'upcoming' | 'unmonitored';

/** `:id` = tvdb id, or `tmdb:<id>` */
export async function showDetail(userId: string, idParam: string) {
  if (!arrConfigured('sonarr')) throw notFound('Sonarr er ikke satt opp');
  let tvdbId = Number(idParam);
  if (!Number.isInteger(tvdbId) || tvdbId <= 0) {
    const m = idParam.match(/^tmdb:(\d+)$/);
    if (!m) throw badRequest('Ugyldig serie-id');
    const r = await lookupSeries(`tmdb:${m[1]}`);
    const hit = r.find((x) => x.tmdbId === Number(m[1])) ?? r[0];
    if (!hit) throw notFound('Fant ikke serien');
    tvdbId = hit.tvdbId;
  }
  const series = await resolveSeries(tvdbId);
  if (!series) throw notFound('Fant ikke serien');
  const added = series.id > 0;
  const [index, queue] = await Promise.all([libraryIndex(userId), queueSafe()]);
  const libShow = index.show(series.tvdbId, series.tmdbId, series.imdbId);
  const libEps = libShow ? await index.episodes(libShow) : new Map<string, string>();
  const queueByEp = new Map(queue.filter((q) => q.kind === 'sonarr' && q.episodeId).map((q) => [q.episodeId!, q]));
  const nowMs = Date.now();

  type Ep = {
    season: number; episode: number; title: string | null; overview: string | null; airDateUtc: string | null; status: EpisodeStatus;
    libraryItemId: string | null; inLibrary: boolean; episodeId: number | null; monitored: boolean; hasFile: boolean; progress: number | null;
  };
  let episodes: Ep[] = [];
  let episodesSource: 'sonarr' | 'tmdb' | 'none' = 'none';
  if (added) {
    episodesSource = 'sonarr';
    for (const e of await seriesEpisodes(series.id).catch(() => [] as any[])) {
      const libId = libEps.get(`${e.seasonNumber}:${e.episodeNumber}`) ?? null;
      const q = queueByEp.get(e.id);
      const air = e.airDateUtc ?? (e.airDate ? `${e.airDate}T00:00:00Z` : null);
      let status: EpisodeStatus;
      if (libId || e.hasFile) status = 'available';
      else if (q) status = q.status === 'downloading' || q.status === 'importing' ? 'downloading' : 'queued';
      else if (!air || Date.parse(air) > nowMs) status = 'upcoming';
      else if (!e.monitored) status = 'unmonitored';
      else status = 'missing';
      episodes.push({
        season: e.seasonNumber, episode: e.episodeNumber, title: e.title ?? null, overview: e.overview ?? null, airDateUtc: air, status,
        libraryItemId: libId, inLibrary: !!libId, episodeId: e.id, monitored: !!e.monitored, hasFile: !!e.hasFile, progress: q ? q.progress : null,
      });
    }
  } else if (series.tmdbId && getSettings().tmdbApiKey) {
    // Not in Sonarr yet: episode list from TMDB (Skjold's metadata key) so single episodes can still be picked
    try {
      const { tvDetails, seasonDetails } = await import('../metadata/tmdb.js');
      const lang = getSettings().metadataLanguage || 'nb-NO';
      const tv = await tvDetails(series.tmdbId, lang);
      const nums: number[] = (tv.seasons ?? []).map((s: any) => s.season_number).filter((n: number) => n > 0).slice(0, 40);
      for (const n of nums) {
        const sd = await seasonDetails(series.tmdbId, n, lang).catch(() => null);
        for (const e of sd?.episodes ?? []) {
          const libId = libEps.get(`${n}:${e.episode_number}`) ?? null;
          const air = e.air_date ? `${e.air_date}T00:00:00Z` : null;
          episodes.push({
            season: n, episode: e.episode_number, title: e.name ?? null, overview: e.overview ?? null, airDateUtc: air,
            status: libId ? 'available' : !air || Date.parse(air) > nowMs ? 'upcoming' : 'unmonitored',
            libraryItemId: libId, inLibrary: !!libId, episodeId: null, monitored: false, hasFile: false, progress: null,
          });
        }
      }
      episodesSource = 'tmdb';
    } catch {
      episodes = [];
    }
  }

  const seasonNums = new Set<number>([...(series.seasons ?? []).map((s) => s.seasonNumber), ...episodes.map((e) => e.season)]);
  const seasons = [...seasonNums]
    .sort((a, b) => (a === 0 ? 9999 : a) - (b === 0 ? 9999 : b))
    .map((n) => {
      const eps = episodes.filter((e) => e.season === n).sort((a, b) => a.episode - b.episode);
      const meta = (series.seasons ?? []).find((s) => s.seasonNumber === n);
      return {
        seasonNumber: n,
        title: n === 0 ? 'Spesialepisoder' : `Sesong ${n}`,
        monitored: !!meta?.monitored && added,
        episodeCount: eps.length || meta?.statistics?.totalEpisodeCount || meta?.statistics?.episodeCount || 0,
        availableCount: eps.filter((e) => e.status === 'available').length,
        missingCount: eps.filter((e) => e.status === 'missing' || e.status === 'unmonitored').length,
        episodes: eps,
      };
    });
  const pending = pendingRequestFor('show', series.tvdbId);
  return {
    tvdbId: series.tvdbId,
    tmdbId: series.tmdbId || null,
    title: series.title,
    year: series.year ?? null,
    overview: series.overview ?? null,
    network: series.network ?? null,
    officialRating: series.certification ?? null,
    showStatus: series.status ?? null,
    posterUrl: arrImageUrl('sonarr', series.id, series.images, 'poster', series.remotePoster),
    fanartUrl: arrImageUrl('sonarr', series.id, series.images, 'fanart'),
    sonarrId: added ? series.id : null,
    monitored: added ? !!series.monitored : false,
    libraryItemId: libShow,
    requestId: pending?.id ?? null,
    episodesSource,
    seasons,
    missingCount: episodes.filter((e) => e.status === 'missing' || e.status === 'unmonitored').length,
  };
}
