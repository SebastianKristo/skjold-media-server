/**
 * Sonarr/Radarr download queue (GET /api/arr/queue) + the watcher that polls it every 60 s while it is non-empty and
 * asks for a library scan (builtin) / Jellyfin library refresh when a download has finished.
 */
import { all } from '../db.js';
import { engineActive } from '../engine/state.js';
import { arr, arrConfigured, arrImageUrl, cached, parseTimeLeft, type ArrKind } from './client.js';
import { forgetLibraryIndex } from './library.js';

export interface QueueEntry {
  id: number;
  kind: ArrKind;
  title: string;
  subtitle: string | null; // "S2 · E3"
  posterUrl: string | null;
  progress: number; // 0–1
  size: number | null;
  sizeLeft: number | null;
  timeLeft: number | null; // seconds
  eta: string | null;
  status: 'downloading' | 'queued' | 'paused' | 'importing' | 'completed' | 'warning' | 'failed';
  statusText: string | null;
  quality: string | null;
  requestedBy: string | null;
  releaseTitle: string | null;
  downloadClient: string | null;
  // links
  seriesId?: number | null;
  episodeId?: number | null;
  movieId?: number | null;
  tvdbId?: number | null;
  tmdbId?: number | null;
  seasonNumber?: number | null;
  episodeNumber?: number | null;
}

function mapStatus(r: any): QueueEntry['status'] {
  const s = String(r.status ?? '').toLowerCase();
  const tracked = String(r.trackedDownloadState ?? '').toLowerCase();
  if (tracked === 'importpending' || tracked === 'importing') return 'importing';
  if (s === 'failed' || tracked === 'failed' || tracked === 'failedpending') return 'failed';
  if (s === 'warning' || String(r.trackedDownloadStatus ?? '').toLowerCase() === 'warning') return s === 'downloading' ? 'downloading' : 'warning';
  if (s === 'paused') return 'paused';
  if (s === 'completed') return 'completed';
  if (s === 'downloading') return 'downloading';
  return 'queued'; // queued, delay, downloadClientUnavailable, unknown
}

/** username of whoever requested a tvdb/tmdb id (most recent request) */
function requesters() {
  const map = new Map<string, string>();
  for (const r of all<{ kind: string; payload: string; username: string }>(
    "SELECT r.kind, r.payload, u.username FROM arr_requests r JOIN users u ON u.id = r.user_id WHERE r.status IN ('approved','done','pending') ORDER BY r.created",
  )) {
    try {
      const p = JSON.parse(r.payload);
      if (p.tmdbId && r.kind === 'movie') map.set(`movie:${p.tmdbId}`, r.username);
      if (p.tvdbId) map.set(`show:${p.tvdbId}`, r.username);
    } catch {
      /* ignore */
    }
  }
  return map;
}

function entry(kind: ArrKind, r: any, who: Map<string, string>): QueueEntry {
  const size = typeof r.size === 'number' ? r.size : null;
  const left = typeof r.sizeleft === 'number' ? r.sizeleft : null;
  const series = r.series;
  const ep = r.episode;
  const movie = r.movie;
  const s = ep?.seasonNumber ?? r.seasonNumber ?? null;
  const e = ep?.episodeNumber ?? null;
  return {
    id: Number(r.id),
    kind,
    title: kind === 'sonarr' ? series?.title ?? r.title ?? 'Ukjent serie' : movie?.title ?? r.title ?? 'Ukjent film',
    subtitle: kind === 'sonarr' ? (s != null && e != null ? `S${s} · E${e}${ep?.title ? ` – ${ep.title}` : ''}` : s != null ? `Sesong ${s}` : null) : movie?.year ? String(movie.year) : null,
    posterUrl: kind === 'sonarr' ? arrImageUrl('sonarr', r.seriesId ?? series?.id, series?.images) : arrImageUrl('radarr', r.movieId ?? movie?.id, movie?.images),
    progress: size && left != null ? Math.max(0, Math.min(1, (size - left) / size)) : 0,
    size,
    sizeLeft: left,
    timeLeft: parseTimeLeft(r.timeleft),
    eta: r.estimatedCompletionTime ?? null,
    status: mapStatus(r),
    statusText: (r.statusMessages ?? []).flatMap((m: any) => m.messages ?? []).slice(0, 1)[0] ?? r.errorMessage ?? null,
    quality: r.quality?.quality?.name ?? null,
    requestedBy: kind === 'sonarr' ? who.get(`show:${series?.tvdbId}`) ?? null : who.get(`movie:${movie?.tmdbId}`) ?? null,
    releaseTitle: r.title ?? null,
    downloadClient: r.downloadClient ?? null,
    seriesId: r.seriesId ?? series?.id ?? null,
    episodeId: r.episodeId ?? ep?.id ?? null,
    movieId: r.movieId ?? movie?.id ?? null,
    tvdbId: series?.tvdbId ?? null,
    tmdbId: movie?.tmdbId ?? series?.tmdbId ?? null,
    seasonNumber: s,
    episodeNumber: e,
  };
}

const queueCache = cached<QueueEntry[]>(5_000);

async function loadQueue(kind: ArrKind): Promise<QueueEntry[]> {
  if (!arrConfigured(kind)) return [];
  const query =
    kind === 'sonarr'
      ? { page: 1, pageSize: 250, includeSeries: true, includeEpisode: true, includeUnknownSeriesItems: false }
      : { page: 1, pageSize: 250, includeMovie: true, includeUnknownMovieItems: false };
  const r = await arr<any>(kind, 'GET', '/api/v3/queue', { query });
  const records: any[] = Array.isArray(r) ? r : r?.records ?? [];
  const who = requesters();
  return records.map((x) => entry(kind, x, who));
}

/** Both queues; a failing one is skipped (its error is in `errors`). */
export async function fetchQueue(fresh = false): Promise<{ items: QueueEntry[]; errors: { kind: ArrKind; error: string }[] }> {
  if (fresh) queueCache.clear();
  const errors: { kind: ArrKind; error: string }[] = [];
  const parts = await Promise.all(
    (['sonarr', 'radarr'] as ArrKind[]).map((k) =>
      queueCache(k, () => loadQueue(k)).catch((e) => {
        errors.push({ kind: k, error: String(e?.message ?? e) });
        return [] as QueueEntry[];
      }),
    ),
  );
  const items = parts.flat().sort((a, b) => b.progress - a.progress || a.title.localeCompare(b.title, 'nb'));
  watcher.note(items, (['sonarr', 'radarr'] as ArrKind[]).filter((k) => arrConfigured(k) && !errors.some((e) => e.kind === k)));
  return { items, errors };
}

export async function removeFromQueue(kind: ArrKind, id: number, blocklist: boolean) {
  await arr(kind, 'DELETE', `/api/v3/queue/${id}`, { query: { removeFromClient: true, blocklist } });
  watcher.known.delete(`${kind}:${id}`); // removed, not finished – no library scan
  queueCache.clear();
}

// ---------- watcher ----------

/** Overridable in tests. */
export const arrHooks = {
  /** Called when downloads of these kinds have finished (left the queue / completed). */
  refreshLibrary: async (kinds: ArrKind[]) => {
    forgetLibraryIndex();
    if (engineActive()) {
      const { jf } = await import('../engine/jellyfin/client.js');
      await jf('POST', '/Library/Refresh').catch(() => undefined);
      return;
    }
    const { scanLibraryTask } = await import('../library/scanner.js');
    const types = new Set<string>(kinds.map((k) => (k === "sonarr" ? "shows" : "movies")));
    for (const l of all<{ id: string; type: string }>('SELECT id, type FROM libraries')) if (types.has(l.type)) scanLibraryTask(l.id);
  },
  /** Called with the queue entries that finished (used to mark requests done). */
  onFinished: [] as ((done: QueueEntry[]) => void)[],
  intervalMs: 60_000,
};

const keyOf = (q: QueueEntry) => `${q.kind}:${q.id}`;

export const watcher = {
  known: new Map<string, QueueEntry>(),
  timer: null as NodeJS.Timeout | null,
  /** Compare with the previous poll: entries that are gone or completed count as finished. */
  note(items: QueueEntry[], loaded: ArrKind[] = ['sonarr', 'radarr']) {
    const now = new Map(items.map((q) => [keyOf(q), q]));
    // keep what we knew about a queue that failed to load this time (it didn't finish, we just couldn't see it)
    for (const [k, q] of this.known) if (!loaded.includes(q.kind) && !now.has(k)) now.set(k, q);
    const finished: QueueEntry[] = [];
    for (const [k, q] of this.known) {
      if (!loaded.includes(q.kind)) continue;
      const cur = now.get(k);
      if (!cur && q.status !== 'failed') finished.push(q);
      else if (cur && cur.status === 'completed' && q.status !== 'completed') finished.push(cur);
    }
    this.known = now;
    if (finished.length) {
      queueCache.clear();
      const kinds = [...new Set(finished.map((f) => f.kind))];
      void arrHooks.refreshLibrary(kinds).catch(() => undefined);
      for (const fn of arrHooks.onFinished) {
        try {
          fn(finished);
        } catch {
          /* ignore */
        }
      }
    }
    if (now.size) this.start();
    else this.stop();
  },
  start() {
    if (this.timer) return;
    this.timer = setInterval(() => void this.tick(), arrHooks.intervalMs);
    this.timer.unref();
  },
  stop() {
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
  },
  async tick() {
    if (!arrConfigured('sonarr') && !arrConfigured('radarr')) return this.stop();
    await fetchQueue(true).catch(() => undefined);
  },
  /** A request was just sent to Sonarr/Radarr – start polling (the release shows up in the queue shortly). */
  kick() {
    this.start();
  },
};
