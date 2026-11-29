/**
 * Requests («Be om / last ned», docs/ARR.md §4). Approved requests (admins, or auto-approval) are sent to Sonarr/Radarr
 * straight away; others wait as `pending` until an admin approves or declines them (Administrer › Forespørsler).
 */
import { all, db, get, json, run } from '../db.js';
import { getSettings } from '../settings.js';
import { badRequest, forbidden, HttpError, newId, notFound, now, sleep } from '../util/misc.js';
import type { AuthUser } from '../auth.js';
import { arr, arrConfigured, arrImageUrl, ARR_NAME, type ArrKind } from './client.js';
import { forgetCatalog, forgetEpisodes, movieByTmdb, resolveMovie, resolveSeries, seriesByTvdb, seriesEpisodes, type ArrMovie, type ArrSeries } from './catalog.js';
import { arrHooks, watcher, type QueueEntry } from './queue.js';

db.exec(`CREATE TABLE IF NOT EXISTS arr_requests (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL,
  payload TEXT NOT NULL,
  status TEXT NOT NULL,
  created TEXT NOT NULL,
  decided_by TEXT,
  message TEXT
)`);
{
  const cols = (db.prepare('PRAGMA table_info(arr_requests)').all() as { name: string }[]).map((c) => c.name);
  if (!cols.includes('decided_at')) db.exec('ALTER TABLE arr_requests ADD COLUMN decided_at TEXT');
}
db.exec('CREATE INDEX IF NOT EXISTS arr_requests_user ON arr_requests(user_id, created)');

export type RequestKind = 'movie' | 'show' | 'episodes';
export type RequestStatus = 'pending' | 'approved' | 'declined' | 'done' | 'failed';
export type SeasonSel = number[] | 'all' | 'future';

export interface RequestPayload {
  tmdbId?: number;
  tvdbId?: number;
  seasons?: SeasonSel;
  episodes?: { season: number; episode: number }[];
  title: string;
  year: number | null;
  posterUrl: string | null;
}

interface Row {
  id: string;
  user_id: string;
  kind: RequestKind;
  payload: string;
  status: RequestStatus;
  created: string;
  decided_by: string | null;
  decided_at: string | null;
  message: string | null;
}

export function requestView(r: Row) {
  const p = json<RequestPayload>(r.payload, { title: '', year: null, posterUrl: null });
  const u = get<{ username: string; display_name: string | null }>('SELECT username, display_name FROM users WHERE id = ?', r.user_id);
  const d = r.decided_by ? get<{ username: string }>('SELECT username FROM users WHERE id = ?', r.decided_by) : undefined;
  return {
    id: r.id,
    kind: r.kind,
    userId: r.user_id,
    username: u?.display_name || u?.username || 'Ukjent',
    tmdbId: p.tmdbId ?? null,
    tvdbId: p.tvdbId ?? null,
    seasons: p.seasons ?? null,
    episodes: p.episodes ?? null,
    title: p.title,
    year: p.year,
    posterUrl: p.posterUrl,
    status: r.status,
    createdAt: r.created,
    decidedBy: d?.username ?? null,
    decidedAt: r.decided_at,
    message: r.message,
    summary: describe(r.kind, p),
  };
}

function describe(kind: RequestKind, p: RequestPayload) {
  if (kind === 'movie') return 'Film';
  if (kind === 'episodes') {
    const n = p.episodes?.length ?? 0;
    if (n === 1) return `S${p.episodes![0]!.season} · E${p.episodes![0]!.episode}`;
    return `${n} episoder`;
  }
  if (p.seasons === 'all') return 'Alle sesonger';
  if (p.seasons === 'future') return 'Kun nye episoder';
  const s = (p.seasons ?? []) as number[];
  return s.length === 1 ? `Sesong ${s[0]}` : `Sesong ${s.join(', ')}`;
}

export const getRequest = (id: string) => get<Row>('SELECT * FROM arr_requests WHERE id = ?', id);

export function listRequests(opts: { userId?: string; status?: string } = {}) {
  const where: string[] = [];
  const params: string[] = [];
  if (opts.userId) {
    where.push('user_id = ?');
    params.push(opts.userId);
  }
  if (opts.status) {
    const list = opts.status.split(',').filter((s) => ['pending', 'approved', 'declined', 'done', 'failed'].includes(s));
    if (list.length) where.push(`status IN (${list.map(() => '?').join(',')})`), params.push(...list);
  }
  return all<Row>(`SELECT * FROM arr_requests ${where.length ? `WHERE ${where.join(' AND ')}` : ''} ORDER BY created DESC LIMIT 500`, ...params).map(requestView);
}

/** tvdb/tmdb ids the user has asked for (calendar scope=mine, search status) */
export function requestedIds(userId?: string) {
  const shows = new Set<number>();
  const movies = new Set<number>();
  const pendingShows = new Set<number>();
  const pendingMovies = new Set<number>();
  const rows = userId
    ? all<Row>("SELECT * FROM arr_requests WHERE user_id = ? AND status != 'declined'", userId)
    : all<Row>("SELECT * FROM arr_requests WHERE status != 'declined'");
  for (const r of rows) {
    const p = json<RequestPayload>(r.payload, { title: '', year: null, posterUrl: null });
    if (p.tvdbId) (r.status === 'pending' ? pendingShows : shows).add(p.tvdbId);
    if (p.tmdbId && r.kind === 'movie') (r.status === 'pending' ? pendingMovies : movies).add(p.tmdbId);
  }
  return { shows, movies, pendingShows, pendingMovies };
}

export function pendingRequestFor(kind: 'movie' | 'show', id: number) {
  const rows = all<Row>("SELECT * FROM arr_requests WHERE status = 'pending' AND kind IN (?, ?)", kind === 'movie' ? 'movie' : 'show', kind === 'movie' ? 'movie' : 'episodes');
  return rows.find((r) => {
    const p = json<RequestPayload>(r.payload, { title: '', year: null, posterUrl: null });
    return kind === 'movie' ? p.tmdbId === id : p.tvdbId === id;
  }) ?? null;
}

const posInt = (v: unknown) => Number.isInteger(v) && (v as number) > 0;

// ---------- create ----------

export interface CreateBody {
  kind?: string;
  tmdbId?: number;
  tvdbId?: number;
  seasons?: unknown;
  episodes?: unknown;
}

export function autoApproves(user: AuthUser) {
  return user.isAdmin || getSettings().requestsAutoApprove === 'everyone';
}

export async function createRequest(user: AuthUser, body: CreateBody) {
  const s = getSettings();
  if ((user as any).isKid) throw forbidden('Barneprofiler kan ikke be om innhold');
  if (!user.isAdmin && !s.requestsEnabled) throw forbidden('Forespørsler er slått av på denne serveren');
  const kind = body?.kind as RequestKind;
  let payload: RequestPayload;
  if (kind === 'movie') {
    if (!arrConfigured('radarr')) throw new HttpError(409, 'Radarr er ikke satt opp');
    const tmdbId = Number(body.tmdbId);
    if (!posInt(tmdbId)) throw badRequest('tmdbId mangler');
    const m = await resolveMovie(tmdbId);
    if (!m) throw notFound('Fant ikke filmen i Radarr');
    payload = { tmdbId, title: m.title, year: m.year ?? null, posterUrl: arrImageUrl('radarr', m.id, m.images, 'poster', m.remotePoster) };
  } else if (kind === 'show' || kind === 'episodes') {
    if (!arrConfigured('sonarr')) throw new HttpError(409, 'Sonarr er ikke satt opp');
    const tvdbId = Number(body.tvdbId);
    if (!posInt(tvdbId)) throw badRequest('tvdbId mangler');
    const sr = await resolveSeries(tvdbId);
    if (!sr) throw notFound('Fant ikke serien i Sonarr');
    payload = { tvdbId, tmdbId: sr.tmdbId || undefined, title: sr.title, year: sr.year ?? null, posterUrl: arrImageUrl('sonarr', sr.id, sr.images, 'poster', sr.remotePoster) };
    if (kind === 'show') {
      const sel = body.seasons;
      if (sel === 'all' || sel === 'future') payload.seasons = sel;
      else if (Array.isArray(sel) && sel.length && sel.every((n) => Number.isInteger(n) && n >= 0)) payload.seasons = [...new Set(sel as number[])].sort((a, b) => a - b);
      else throw badRequest("seasons må være en liste med sesongnumre, 'all' eller 'future'");
    } else {
      const eps = body.episodes;
      if (!Array.isArray(eps) || !eps.length) throw badRequest('episodes mangler');
      payload.episodes = eps.map((e: any) => {
        if (!Number.isInteger(e?.season) || !Number.isInteger(e?.episode) || e.season < 0 || e.episode < 0) throw badRequest('Ugyldig episode');
        return { season: e.season, episode: e.episode };
      });
    }
  } else throw badRequest("kind må være 'movie', 'show' eller 'episodes'");

  const id = newId();
  const auto = autoApproves(user);
  run(
    'INSERT INTO arr_requests (id, user_id, kind, payload, status, created, decided_by, decided_at, message) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL)',
    id, user.id, kind, JSON.stringify(payload), auto ? 'approved' : 'pending', now(), auto ? user.id : null, auto ? now() : null,
  );
  if (auto) await executeRequest(id);
  return requestView(getRequest(id)!);
}

export async function approveRequest(id: string, admin: AuthUser) {
  const r = getRequest(id);
  if (!r) throw notFound('Forespørselen finnes ikke');
  if (r.status !== 'pending' && r.status !== 'failed' && r.status !== 'declined') throw new HttpError(409, 'Forespørselen er allerede behandlet');
  run("UPDATE arr_requests SET status = 'approved', decided_by = ?, decided_at = ?, message = NULL WHERE id = ?", admin.id, now(), id);
  await executeRequest(id);
  return requestView(getRequest(id)!);
}

export function declineRequest(id: string, admin: AuthUser, message?: string) {
  const r = getRequest(id);
  if (!r) throw notFound('Forespørselen finnes ikke');
  if (r.status !== 'pending') throw new HttpError(409, 'Bare ventende forespørsler kan avslås');
  run("UPDATE arr_requests SET status = 'declined', decided_by = ?, decided_at = ?, message = ? WHERE id = ?", admin.id, now(), message?.slice(0, 300) || null, id);
  return requestView(getRequest(id)!);
}

export function deleteRequest(id: string, user: AuthUser) {
  const r = getRequest(id);
  if (!r) throw notFound('Forespørselen finnes ikke');
  if (!user.isAdmin && (r.user_id !== user.id || r.status !== 'pending')) throw forbidden('Du kan bare trekke tilbake dine egne ventende forespørsler');
  run('DELETE FROM arr_requests WHERE id = ?', id);
  return { ok: true };
}

// ---------- execute (Sonarr / Radarr) ----------

async function executeRequest(id: string) {
  const r = getRequest(id)!;
  const p = json<RequestPayload>(r.payload, { title: '', year: null, posterUrl: null });
  try {
    if (r.kind === 'movie') await addMovie(p.tmdbId!);
    else if (r.kind === 'show') await addShow(p.tvdbId!, p.seasons ?? 'all');
    else await searchEpisodes(p.tvdbId!, p.episodes ?? []);
    run("UPDATE arr_requests SET status = 'approved', message = NULL WHERE id = ?", id);
    watcher.kick();
  } catch (e: any) {
    run("UPDATE arr_requests SET status = 'failed', message = ? WHERE id = ?", String(e?.message ?? e).slice(0, 300), id);
  }
}

async function profileAndRoot(kind: ArrKind) {
  const s = getSettings();
  let qp = kind === 'sonarr' ? s.sonarrQualityProfileId : s.radarrQualityProfileId;
  let root = kind === 'sonarr' ? s.sonarrRootFolder : s.radarrRootFolder;
  if (!qp) {
    const list = await arr<any[]>(kind, 'GET', '/api/v3/qualityprofile');
    qp = Number(list?.[0]?.id ?? 0);
    if (!qp) throw new HttpError(409, `${ARR_NAME[kind]} har ingen kvalitetsprofiler`);
  }
  if (!root) {
    const list = await arr<any[]>(kind, 'GET', '/api/v3/rootfolder');
    root = String(list?.[0]?.path ?? '');
    if (!root) throw new HttpError(409, `${ARR_NAME[kind]} har ingen rotmappe`);
  }
  return { qualityProfileId: qp, rootFolderPath: root };
}

const command = (kind: ArrKind, body: Record<string, unknown>) => arr(kind, 'POST', '/api/v3/command', { body });

/** Radarr: POST /api/v3/movie (addOptions.searchForMovie) – or MoviesSearch when it already exists. */
async function addMovie(tmdbId: number) {
  const existing = await movieByTmdb(tmdbId, true);
  if (existing) {
    if (!existing.monitored) await arr('radarr', 'PUT', `/api/v3/movie/${existing.id}`, { body: { ...existing, monitored: true } });
    if (!existing.hasFile) await command('radarr', { name: 'MoviesSearch', movieIds: [existing.id] });
    return existing;
  }
  const m = (await resolveMovie(tmdbId)) as ArrMovie | null;
  if (!m) throw notFound('Fant ikke filmen i Radarr');
  const { qualityProfileId, rootFolderPath } = await profileAndRoot('radarr');
  const added = await arr<ArrMovie>('radarr', 'POST', '/api/v3/movie', {
    body: {
      ...m,
      id: undefined,
      tmdbId,
      title: m.title,
      qualityProfileId,
      rootFolderPath,
      monitored: true,
      minimumAvailability: getSettings().radarrMinimumAvailability || 'released',
      addOptions: { searchForMovie: true },
    },
  });
  forgetCatalog('radarr');
  return added;
}

/** Sonarr: POST /api/v3/series (selected seasons monitored, addOptions.searchForMissingEpisodes) – or update + SeasonSearch. */
async function addShow(tvdbId: number, seasons: SeasonSel | 'none') {
  const existing = await seriesByTvdb(tvdbId, true);
  const want = (n: number) => (seasons === 'all' ? n > 0 : Array.isArray(seasons) ? seasons.includes(n) : false);
  if (existing) {
    const full = await arr<ArrSeries>('sonarr', 'GET', `/api/v3/series/${existing.id}`);
    const next = {
      ...full,
      monitored: true,
      seasons: (full.seasons ?? []).map((s) => ({ ...s, monitored: s.monitored || want(s.seasonNumber) })),
      ...(seasons === 'future' ? { monitorNewItems: 'all' } : {}),
    };
    await arr('sonarr', 'PUT', `/api/v3/series/${existing.id}`, { body: next });
    if (seasons === 'all') await command('sonarr', { name: 'SeriesSearch', seriesId: existing.id });
    else if (Array.isArray(seasons)) for (const n of seasons) await command('sonarr', { name: 'SeasonSearch', seriesId: existing.id, seasonNumber: n });
    forgetCatalog('sonarr');
    forgetEpisodes();
    return existing;
  }
  const look = await resolveSeries(tvdbId);
  if (!look) throw notFound('Fant ikke serien i Sonarr');
  const { qualityProfileId, rootFolderPath } = await profileAndRoot('sonarr');
  const s = getSettings();
  let languageProfileId: number | undefined = s.sonarrLanguageProfileId || undefined;
  if (!languageProfileId) {
    // Sonarr v3 requires one; v4 has none (404 → leave it out)
    const langs = await arr<any[]>('sonarr', 'GET', '/api/v3/languageprofile').catch(() => null);
    if (Array.isArray(langs) && langs[0]?.id) languageProfileId = Number(langs[0].id);
  }
  const added = await arr<ArrSeries>('sonarr', 'POST', '/api/v3/series', {
    body: {
      ...look,
      id: undefined,
      tvdbId,
      title: look.title,
      qualityProfileId,
      ...(languageProfileId ? { languageProfileId } : {}),
      rootFolderPath,
      seasonFolder: true,
      monitored: true,
      seriesType: (look as any).seriesType ?? 'standard',
      seasons: (look.seasons ?? []).map((x) => ({ seasonNumber: x.seasonNumber, monitored: want(x.seasonNumber) })),
      addOptions: {
        // 'unknown' = keep the per-season monitored flags above
        monitor: seasons === 'all' ? 'all' : seasons === 'future' ? 'future' : seasons === 'none' ? 'none' : 'unknown',
        searchForMissingEpisodes: seasons !== 'future' && seasons !== 'none',
        searchForCutoffUnmetEpisodes: false,
        ignoreEpisodesWithFiles: true,
        ignoreEpisodesWithoutFiles: false,
      },
    },
  });
  forgetCatalog('sonarr');
  return added;
}

export const requestTiming = { episodeWaitMs: 15_000 };

/** Sonarr: set the episodes monitored + EpisodeSearch {episodeIds}. Adds the series (nothing monitored) first if needed. */
async function searchEpisodes(tvdbId: number, wanted: { season: number; episode: number }[]) {
  let series = await seriesByTvdb(tvdbId, true);
  if (!series) series = await addShow(tvdbId, 'none');
  const until = Date.now() + requestTiming.episodeWaitMs;
  let ids: number[] = [];
  for (;;) {
    const eps = await seriesEpisodes(series.id, true);
    ids = wanted
      .map((w) => eps.find((e: any) => e.seasonNumber === w.season && e.episodeNumber === w.episode)?.id)
      .filter((x): x is number => typeof x === 'number');
    if (ids.length === wanted.length || Date.now() > until) break;
    await sleep(1000); // a series that was just added gets its episode list from the metadata refresh
  }
  if (!ids.length) throw notFound('Fant ikke episodene i Sonarr');
  // the series itself must be monitored for episode monitoring to matter
  if (!series.monitored) {
    const full = await arr<ArrSeries>('sonarr', 'GET', `/api/v3/series/${series.id}`);
    await arr('sonarr', 'PUT', `/api/v3/series/${series.id}`, { body: { ...full, monitored: true } });
  }
  await arr('sonarr', 'PUT', '/api/v3/episode/monitor', { body: { episodeIds: ids, monitored: true } });
  await command('sonarr', { name: 'EpisodeSearch', episodeIds: ids });
  forgetEpisodes();
  forgetCatalog('sonarr');
}

// Approved requests whose download finished → done
arrHooks.onFinished.push((done: QueueEntry[]) => {
  for (const q of done) {
    for (const r of all<Row>("SELECT * FROM arr_requests WHERE status = 'approved'")) {
      const p = json<RequestPayload>(r.payload, { title: '', year: null, posterUrl: null });
      if ((q.kind === 'radarr' && r.kind === 'movie' && p.tmdbId && p.tmdbId === q.tmdbId) || (q.kind === 'sonarr' && r.kind !== 'movie' && p.tvdbId && p.tvdbId === q.tvdbId)) {
        run("UPDATE arr_requests SET status = 'done' WHERE id = ?", r.id);
      }
    }
  }
});
