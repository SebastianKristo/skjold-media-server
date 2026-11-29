/** Libraries, tasks and builtin → Jellyfin migration in engine mode. */
import fs from 'node:fs';
import path from 'node:path';
import { all, json } from '../../db.js';
import { config } from '../../config.js';
import { getSettings, updateSettings } from '../../settings.js';
import { enqueue, listTasks, type Progress } from '../../tasks.js';
import { badRequest, notFound, sleep } from '../../util/misc.js';
import { on } from '../router.js';
import { jf, ticks } from './client.js';
import { jfUser } from './users.js';
import { virtualFolders, forgetLibraries, type VirtualFolder } from './items.js';
import type { Dto } from './map.js';

/** LibraryOptions for a Skjold library: Norwegian metadata, TMDb + OMDb, trickplay on, nothing written to media folders. */
export function libraryOptions(type: 'movies' | 'shows', paths: string[]) {
  const [lang, country] = (getSettings().metadataLanguage || 'nb-NO').split('-');
  const meta = ['TheMovieDb', 'The Open Movie Database'];
  const images = ['TheMovieDb', 'The Open Movie Database', 'Embedded Image Extractor', 'Screen Grabber'];
  const t = (Type: string, m: string[], i: string[]) => ({ Type, MetadataFetchers: m, MetadataFetcherOrder: m, ImageFetchers: i, ImageFetcherOrder: i, ImageOptions: [] });
  return {
    Enabled: true,
    EnablePhotos: false,
    EnableRealtimeMonitor: true,
    EnableInternetProviders: true,
    EnableChapterImageExtraction: false,
    ExtractChapterImagesDuringLibraryScan: false,
    EnableTrickplayImageExtraction: true,
    ExtractTrickplayImagesDuringLibraryScan: true,
    SaveLocalMetadata: false,
    SaveSubtitlesWithMedia: false,
    SaveTrickplayWithMedia: false,
    SaveLyricsWithMedia: false,
    EnableEmbeddedTitles: false,
    // Off (Jellyfin's default): with grouping on, the series key changes to the TVDB id after its first scan and the
    // seasons/episodes stay behind with the old key – Jellyfin then reports the show as empty (see items.ts).
    EnableAutomaticSeriesGrouping: false,
    AutomaticRefreshIntervalDays: 0,
    PreferredMetadataLanguage: (lang || 'nb').toLowerCase(),
    MetadataCountryCode: (country || 'NO').toUpperCase(),
    SeasonZeroDisplayName: 'Spesialepisoder',
    MetadataSavers: [],
    LocalMetadataReaderOrder: ['Nfo'],
    DisabledLocalMetadataReaders: [],
    PathInfos: paths.map((Path) => ({ Path })),
    TypeOptions:
      type === 'movies'
        ? [t('Movie', meta, images)]
        : [t('Series', meta, ['TheMovieDb']), t('Season', ['TheMovieDb'], ['TheMovieDb']), t('Episode', meta, images)],
  };
}

export async function createLibrary(name: string, type: 'movies' | 'shows', paths: string[]) {
  const existing = new Set((await virtualFolders(true)).map((v) => v.Name.toLowerCase()));
  let n = name;
  for (let i = 2; existing.has(n.toLowerCase()); i++) n = `${name} ${i}`;
  await jf('POST', '/Library/VirtualFolders', {
    query: { name: n, collectionType: type === 'shows' ? 'tvshows' : 'movies', refreshLibrary: true },
    body: { LibraryOptions: libraryOptions(type, paths) },
    timeoutMs: 120_000,
  });
  forgetLibraries();
  return (await virtualFolders(true)).find((v) => v.Name === n)!;
}

async function libraryView(v: VirtualFolder, userId: string) {
  const r = await jf<{ TotalRecordCount: number }>('GET', '/Items', {
    query: { userId: await jfUser(userId), parentId: v.ItemId, recursive: true, includeItemTypes: 'Movie,Series', limit: 0 },
  }).catch(() => ({ TotalRecordCount: 0 }));
  return {
    id: v.ItemId, name: v.Name, type: v.CollectionType === 'tvshows' ? 'shows' : 'movies', paths: v.Locations, itemCount: r.TotalRecordCount, lastScanAt: null,
  };
}

function validatePaths(paths: unknown, managedOnly: boolean): string[] {
  if (!Array.isArray(paths) || !paths.length) throw badRequest('Minst én mappe kreves');
  return paths.map((p) => {
    const abs = path.resolve(String(p));
    // With the bundled Jellyfin both processes see the same file system – validate like builtin.
    if (managedOnly && (!fs.existsSync(abs) || !fs.statSync(abs).isDirectory())) throw badRequest(`Mappen finnes ikke: ${abs}`);
    return abs;
  });
}

async function findLibrary(id: string) {
  const v = (await virtualFolders(true)).find((x) => x.ItemId === id);
  if (!v) throw notFound();
  return v;
}

async function scan(id: string | null, full: boolean) {
  if (!id) await jf('POST', '/Library/Refresh');
  else
    await jf('POST', `/Items/${id}/Refresh`, {
      query: { recursive: true, metadataRefreshMode: full ? 'FullRefresh' : 'Default', imageRefreshMode: full ? 'FullRefresh' : 'Default', replaceAllMetadata: false, replaceAllImages: false },
    });
  return `jf:scan:${id ?? 'all'}`;
}

/** Jellyfin scheduled tasks as Skjold tasks (running + finished within the last day). */
async function jellyfinTasks() {
  const tasks = await jf<Dto[]>('GET', '/ScheduledTasks', { query: { isHidden: false } }).catch(() => [] as Dto[]);
  const day = Date.now() - 86_400_000;
  return tasks
    .filter((t) => t.State === 'Running' || t.State === 'Cancelling' || (t.LastExecutionResult?.EndTimeUtc && Date.parse(t.LastExecutionResult.EndTimeUtc) > day))
    .map((t) => ({
      id: `jf:${t.Id}`,
      type: `jellyfin:${t.Key ?? t.Category ?? 'task'}`,
      title: t.Name,
      progress: t.State === 'Running' ? (t.CurrentProgressPercentage ?? 0) / 100 : 1,
      status: t.State === 'Running' || t.State === 'Cancelling' ? 'running' : t.LastExecutionResult?.Status === 'Completed' ? 'done' : 'failed',
      startedAt: t.LastExecutionResult?.StartTimeUtc ?? null,
      finishedAt: t.State === 'Running' ? null : t.LastExecutionResult?.EndTimeUtc ?? null,
      error: t.LastExecutionResult?.ErrorMessage ?? null,
    }));
}

export function registerAdmin() {
  on('POST', '/api/libraries', async (req) => {
    const b = (req.body ?? {}) as { name: string; type: 'movies' | 'shows'; paths: string[] };
    if (!b.name?.trim()) throw badRequest('Navn mangler');
    if (b.type !== 'movies' && b.type !== 'shows') throw badRequest('Type må være movies eller shows');
    const v = await createLibrary(b.name.trim(), b.type, validatePaths(b.paths, getSettings().jellyfinManaged));
    return libraryView(v, req.user.id);
  }, { admin: true });

  on('PATCH', '/api/libraries/:id', async (req, _r, p) => {
    const b = (req.body ?? {}) as { name?: string; paths?: string[] };
    let v = await findLibrary(p.id!);
    if (b.name?.trim() && b.name.trim() !== v.Name) {
      await jf('POST', '/Library/VirtualFolders/Name', { query: { name: v.Name, newName: b.name.trim(), refreshLibrary: false } });
      forgetLibraries();
      v = await findLibrary(p.id!);
    }
    if (b.paths) {
      const next = validatePaths(b.paths, getSettings().jellyfinManaged);
      for (const add of next.filter((x) => !v.Locations.includes(x)))
        await jf('POST', '/Library/VirtualFolders/Paths', { query: { refreshLibrary: true }, body: { Name: v.Name, PathInfo: { Path: add } } });
      for (const rm of v.Locations.filter((x) => !next.includes(x)))
        await jf('DELETE', '/Library/VirtualFolders/Paths', { query: { name: v.Name, path: rm, refreshLibrary: true } });
      forgetLibraries();
      v = await findLibrary(p.id!);
    }
    return libraryView(v, req.user.id);
  }, { admin: true });

  on('DELETE', '/api/libraries/:id', async (_req, _r, p) => {
    const v = await findLibrary(p.id!);
    await jf('DELETE', '/Library/VirtualFolders', { query: { name: v.Name, refreshLibrary: true } });
    forgetLibraries();
    return { ok: true };
  }, { admin: true });

  on('POST', '/api/libraries/:id/scan', async (req, _r, p) => {
    await findLibrary(p.id!);
    return { taskId: await scan(p.id!, (req.query as any).full === '1') };
  }, { admin: true });

  on('POST', '/api/libraries/scan', async () => ({ taskIds: [await scan(null, false)] }), { admin: true });

  on('GET', '/api/tasks', async () => {
    const own = listTasks();
    return [...own.filter((t) => t.status === 'running' || t.status === 'queued'), ...(await jellyfinTasks()), ...own.filter((t) => t.status === 'done' || t.status === 'failed')];
  }, { admin: true });
}

// ---------- Migration from builtin ----------

/** Create Jellyfin libraries for builtin libraries (same paths) – or from SKJOLD_LIBRARIES on a fresh install. */
export async function migrateLibraries(): Promise<string[]> {
  const vfs = await virtualFolders(true);
  const known = new Set(vfs.flatMap((v) => v.Locations));
  const created: string[] = [];
  let libs = all<{ name: string; type: 'movies' | 'shows'; paths: string }>('SELECT name, type, paths FROM libraries ORDER BY created_at').map((l) => ({
    name: l.name, type: l.type, paths: json<string[]>(l.paths, []),
  }));
  if (!libs.length && !vfs.length && config.initialLibraries) {
    libs = config.initialLibraries.split(';').filter(Boolean).map((spec) => {
      const [type, name, ...rest] = spec.split(':');
      return { name: name ?? 'Bibliotek', type: (type === 'shows' ? 'shows' : 'movies') as 'movies' | 'shows', paths: [rest.join(':')] };
    }).filter((l) => l.paths[0] && fs.existsSync(l.paths[0]));
  }
  for (const l of libs) {
    const paths = l.paths.filter((p) => !known.has(p));
    if (!paths.length) continue;
    await createLibrary(l.name, l.type, paths);
    paths.forEach((p) => known.add(p));
    created.push(l.name);
  }
  return created;
}

async function waitForScanIdle(progress: Progress, maxMs = 4 * 3600_000) {
  const until = Date.now() + maxMs;
  await sleep(5000);
  while (Date.now() < until) {
    const vfs = await virtualFolders(true).catch(() => []);
    const tasks = await jf<Dto[]>('GET', '/ScheduledTasks').catch(() => [] as Dto[]);
    const scanTask = tasks.find((t) => t.Key === 'RefreshLibrary');
    const busy = vfs.some((v) => v.RefreshStatus && v.RefreshStatus !== 'Idle') || scanTask?.State === 'Running';
    if (!busy) return;
    progress(Math.min(0.5, (scanTask?.CurrentProgressPercentage ?? 0) / 200), 'Venter på at Jellyfin blir ferdig med skanningen …');
    await sleep(5000);
  }
}

/** Best-effort import of builtin watch state / favourites into Jellyfin (matched by file path, then provider ids). */
export async function importWatchState(progress: Progress = () => {}) {
  await waitForScanIdle(progress);
  const all_ = await jf<{ Items: Dto[] }>('GET', '/Items', {
    query: { recursive: true, includeItemTypes: 'Movie,Episode,Series', fields: 'ProviderIds,Path,MediaSources', enableImages: false },
    timeoutMs: 300_000,
  });
  const byPath = new Map<string, string>();
  const byProvider = new Map<string, string>();
  const seriesByProvider = new Map<string, string>();
  const episodeKey = new Map<string, string>();
  for (const d of all_.Items) {
    for (const ms of d.MediaSources ?? []) if (ms.Path) byPath.set(ms.Path, d.Id);
    if (d.Path) byPath.set(d.Path, d.Id);
    const pid = d.ProviderIds ?? {};
    if (d.Type === 'Movie') {
      if (pid.Tmdb) byProvider.set(`movie:tmdb:${pid.Tmdb}`, d.Id);
      if (pid.Imdb) byProvider.set(`movie:imdb:${pid.Imdb}`, d.Id);
    } else if (d.Type === 'Series') {
      if (pid.Tmdb) seriesByProvider.set(`tmdb:${pid.Tmdb}`, d.Id);
      if (pid.Imdb) seriesByProvider.set(`imdb:${pid.Imdb}`, d.Id);
      if (pid.Tvdb) seriesByProvider.set(`tvdb:${pid.Tvdb}`, d.Id);
    } else if (d.Type === 'Episode' && d.SeriesId) {
      episodeKey.set(`${d.SeriesId}:${d.ParentIndexNumber}:${d.IndexNumber}`, d.Id);
    }
  }
  const rows = all<{
    user_id: string; item_id: string; played: number; position: number; play_count: number; last_played_at: string | null; favorite: number;
    type: string; tmdb_id: number | null; imdb_id: string | null; season_number: number | null; episode_number: number | null;
    show_tmdb: number | null; show_imdb: string | null; show_tvdb: number | null; path: string | null;
  }>(
    `SELECT ud.*, i.type, i.tmdb_id, i.imdb_id, i.season_number, i.episode_number,
       s.tmdb_id AS show_tmdb, s.imdb_id AS show_imdb, s.tvdb_id AS show_tvdb,
       (SELECT path FROM media_sources WHERE item_id = i.id ORDER BY size DESC LIMIT 1) AS path
     FROM user_data ud JOIN items i ON i.id = ud.item_id LEFT JOIN items s ON s.id = i.show_id
     WHERE (ud.played = 1 OR ud.position > 0 OR ud.favorite = 1) AND i.type IN ('movie','episode','show')`,
  );
  const findSeries = (r: { show_tmdb: number | null; show_imdb: string | null; show_tvdb: number | null }) =>
    (r.show_tmdb && seriesByProvider.get(`tmdb:${r.show_tmdb}`)) || (r.show_imdb && seriesByProvider.get(`imdb:${r.show_imdb}`)) || (r.show_tvdb && seriesByProvider.get(`tvdb:${r.show_tvdb}`)) || null;
  let done = 0;
  let matched = 0;
  for (const r of rows) {
    progress(0.5 + (done++ / Math.max(1, rows.length)) * 0.5, 'Flytter visningshistorikk til Jellyfin …');
    let target: string | null = (r.path && byPath.get(r.path)) || null;
    if (!target && r.type === 'movie') target = (r.tmdb_id && byProvider.get(`movie:tmdb:${r.tmdb_id}`)) || (r.imdb_id && byProvider.get(`movie:imdb:${r.imdb_id}`)) || null;
    if (!target && r.type === 'episode') {
      const sid = findSeries(r);
      if (sid) target = episodeKey.get(`${sid}:${r.season_number}:${r.episode_number}`) ?? null;
    }
    if (!target && r.type === 'show') target = findSeries({ show_tmdb: r.tmdb_id, show_imdb: r.imdb_id, show_tvdb: null });
    if (!target) continue;
    try {
      const uid = await jfUser(r.user_id);
      await jf('POST', `/UserItems/${target}/UserData`, {
        query: { userId: uid },
        body: {
          Played: !!r.played,
          PlaybackPositionTicks: r.played ? 0 : ticks(r.position),
          PlayCount: r.play_count,
          IsFavorite: !!r.favorite,
          LastPlayedDate: r.last_played_at ?? undefined,
        },
      });
      matched++;
    } catch {
      /* skip */
    }
  }
  updateSettings({ jellyfinMigratedAt: new Date().toISOString() });
  return { total: rows.length, matched };
}

export function queueMigration(opts: { libraries: boolean; watchState: boolean }) {
  return enqueue('engine', 'engine-migrate', 'Flytter biblioteker og visningshistorikk til Jellyfin', async (progress) => {
    if (opts.libraries) {
      progress(0.02, 'Oppretter biblioteker i Jellyfin …');
      await migrateLibraries();
    }
    if (opts.watchState) {
      const r = await importWatchState(progress);
      progress(1, `Visningshistorikk flyttet (${r.matched} av ${r.total})`);
    } else updateSettings({ jellyfinMigratedAt: new Date().toISOString() });
  }, 'engine-migrate');
}
