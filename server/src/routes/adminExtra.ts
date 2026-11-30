/**
 * Admin area (web /admin) and the user's devices (web /settings): dashboard, activity, logs, alerts, history,
 * maintenance, library health, markers, prepared downloads, providers, system info. See docs/API.md «Administrasjon».
 */
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import type { FastifyInstance, FastifyRequest } from 'fastify';
import { all, get, run, json } from '../db.js';
import { config, paths } from '../config.js';
import { requireAdmin } from '../auth.js';
import { getSettings } from '../settings.js';
import { HttpError, badRequest, notFound } from '../util/misc.js';
import { engineActive, engineState } from '../engine/state.js';
import { listSessions, destroySession } from '../playback/hls.js';
import { tokenHash, blockDirectStream } from '../admin/hooks.js';
import { liveSessions, markStopped, historyRows, historyEntry, readFfmpegLog, activeUsers, clearHistory, getLive, type LiveSession } from '../admin/history.js';
import { listAlerts, alertCounts, clearAlerts, recordAlert } from '../admin/alerts.js';
import { readLogs } from '../admin/logbuf.js';
import { currentMbps, series, RANGES, type RangeId } from '../admin/metrics.js';
import { taskRuns, runTask, listBackups, TASKS, type MaintenanceTask, cleanCache, optimizeDatabase } from '../admin/maintenance.js';
import { folderMonitors, fsTypeOf, trashCount, trashList, emptyTrash } from '../admin/libraryAuto.js';
import { capabilities } from '../admin/capabilities.js';
import { enqueue } from '../tasks.js';
import { lastSync, syncJellyfinSettingsNow, jellyfinLibraryStatus, jellyfinAnalyze } from '../engine/jellyfin/settingsSync.js';

const here = path.dirname(fileURLToPath(import.meta.url));
const REPO = path.resolve(here, '..', '..', '..');
const startedAt = Date.now();

function gitSha(): string | null {
  if (process.env.SKJOLD_GIT_SHA) return process.env.SKJOLD_GIT_SHA.slice(0, 7);
  try {
    const head = fs.readFileSync(path.join(REPO, '.git', 'HEAD'), 'utf8').trim();
    if (!head.startsWith('ref:')) return head.slice(0, 7);
    const ref = head.slice(5).trim();
    const f = path.join(REPO, '.git', ref);
    if (fs.existsSync(f)) return fs.readFileSync(f, 'utf8').trim().slice(0, 7);
    const packed = fs.readFileSync(path.join(REPO, '.git', 'packed-refs'), 'utf8').split('\n').find((l) => l.endsWith(` ${ref}`));
    return packed?.slice(0, 7) ?? null;
  } catch {
    return null;
  }
}
const SHA = gitSha();

// CPU usage of this process, sampled every 5 s
let cpuPct = 0;
let lastCpu = process.cpuUsage();
let lastCpuAt = Date.now();
setInterval(() => {
  const u = process.cpuUsage(lastCpu);
  const dt = (Date.now() - lastCpuAt) * 1000;
  cpuPct = Math.round(((u.user + u.system) / Math.max(1, dt)) * 1000) / 10;
  lastCpu = process.cpuUsage();
  lastCpuAt = Date.now();
}, 5000).unref();

function systemLoad() {
  const cores = os.cpus().length || 1;
  const mem = process.memoryUsage();
  return {
    processCpuPct: cpuPct,
    loadPct: Math.round((os.loadavg()[0]! / cores) * 1000) / 10,
    cores,
    rssBytes: mem.rss,
    heapBytes: mem.heapUsed,
    totalMemBytes: os.totalmem(),
    freeMemBytes: os.freemem(),
  };
}

function dbPing() {
  const t = process.hrtime.bigint();
  try {
    get('SELECT 1 AS ok');
    return { ok: true, pingMs: Number(process.hrtime.bigint() - t) / 1e6 };
  } catch {
    return { ok: false, pingMs: null };
  }
}

// ───────────── Jellyfin helpers (engine mode)

async function jfx<T = any>(method: string, p: string, query?: Record<string, any>): Promise<T> {
  const { jf } = await import('../engine/jellyfin/client.js');
  return jf<T>(method, p, { query });
}

let jfSessionsCache: { at: number; list: any[] } | null = null;
async function jellyfinSessions(): Promise<any[]> {
  if (!engineActive() || !engineState.ready) return [];
  if (jfSessionsCache && Date.now() - jfSessionsCache.at < 3000) return jfSessionsCache.list;
  const list = await jfx<any[]>('GET', '/Sessions', { activeWithinSeconds: 120 }).catch(() => []);
  jfSessionsCache = { at: Date.now(), list };
  return list;
}

// ───────────── sessions view

async function sessionViews() {
  const s = getSettings();
  const hls = new Map(listSessions().map((h) => [h.id, h]));
  const jfs = await jellyfinSessions();
  return liveSessions().map((l: LiveSession) => {
    const h = hls.get(l.sessionId);
    let bitrate: number | null = l.bitrate;
    let hw: 'hw' | 'hw-decode' | 'sw' | null = null;
    let throttled = false;
    let encoder: string | null = null;
    if (h) {
      throttled = h.paused;
      const kbps = h.plan.method === 'transcode' ? (h.plan.videoBitrate ?? 0) + h.plan.audioBitrate : Math.round((h.video?.bitrate ?? 0) / 1000) + (h.plan.audioCopy ? 0 : h.plan.audioBitrate);
      bitrate = kbps > 0 ? kbps * 1000 : null;
      if (h.plan.method === 'transcode') hw = s.hwAccel === 'none' ? 'sw' : s.hwEncoding ? 'hw' : 'hw-decode';
      encoder = h.plan.method === 'transcode' ? (s.hwAccel === 'none' || !s.hwEncoding ? 'libx264' : `h264_${s.hwAccel === 'nvenc' ? 'nvenc' : s.hwAccel}`) : 'copy';
    } else if (engineActive()) {
      const j = jfs.find((x) => x.NowPlayingItem?.Id === l.itemId && String(x.DeviceId ?? '').startsWith(`skjold-${l.userId.slice(0, 16)}`));
      const ti = j?.TranscodingInfo;
      if (ti) {
        bitrate = ti.Bitrate ?? null;
        if (!ti.IsVideoDirect) hw = ti.HardwareAccelerationType && ti.HardwareAccelerationType !== 'none' ? 'hw' : 'sw';
        encoder = ti.VideoCodec ?? null;
      } else if (j?.NowPlayingItem?.MediaStreams) {
        bitrate = j.NowPlayingItem.Bitrate ?? null;
      }
    }
    return {
      id: l.sessionId,
      userId: l.userId,
      user: l.username,
      device: l.device,
      itemId: l.itemId,
      title: l.title,
      method: l.method,
      quality: l.quality,
      position: l.position,
      duration: l.duration,
      progress: l.duration > 0 ? Math.min(1, l.position / l.duration) : 0,
      paused: l.paused,
      bitrate,
      hw,
      encoder,
      throttled,
      remote: l.remote,
      ip: l.ip,
      reasons: l.reasons,
      startedAt: new Date(l.startedAt).toISOString(),
      lastSeenAt: new Date(l.lastAt).toISOString(),
      engine: engineActive() ? 'jellyfin' : 'builtin',
    };
  });
}

// ───────────── library helpers

async function libraryList(app: FastifyInstance, req: FastifyRequest): Promise<any[]> {
  const res = await app.inject({ method: 'GET', url: '/api/libraries', headers: { authorization: `Bearer ${req.user.token}` } });
  if (res.statusCode >= 300) throw new HttpError(res.statusCode, (res.json() as any)?.error ?? 'Kunne ikke hente bibliotekene');
  return res.json() as any[];
}

function storageFor(roots: string[]) {
  const seen = new Set<string>();
  let total = 0;
  let free = 0;
  const volumes: { path: string; totalBytes: number; freeBytes: number; fsType: string | null }[] = [];
  for (const r of roots) {
    try {
      const dev = String(fs.statSync(r).dev);
      if (seen.has(dev)) continue;
      seen.add(dev);
      const st = fs.statfsSync(r);
      const t = Number(st.blocks) * Number(st.bsize);
      const f = Number(st.bavail) * Number(st.bsize);
      total += t;
      free += f;
      volumes.push({ path: r, totalBytes: t, freeBytes: f, fsType: fsTypeOf(r).name });
    } catch {
      /* not reachable from this machine (external Jellyfin) */
    }
  }
  return { totalBytes: total, freeBytes: free, volumes };
}

const YEAR = /(\(|\[|\.|\s|^)(19|20)\d{2}(\)|\]|\.|\s|$)/;
const ID_TAG = /\{(tmdb|tvdb|imdb)(id)?-[^}]+\}|\[(tmdb|tvdb|imdb)(id)?-[^\]]+\]/i;

async function libraryHealth() {
  if (engineActive()) {
    if (!engineState.ready) return { unmatched: { count: 0, items: [] }, pending: { count: 0 }, troubleshooting: { count: 0, items: [] } };
    const r = await jfx<any>('GET', '/Items', { recursive: true, includeItemTypes: 'Movie,Series', hasTmdbId: false, fields: 'Path,ProductionYear', limit: 50 }).catch(() => ({ Items: [], TotalRecordCount: 0 }));
    const items = (r.Items ?? []).map((d: any) => ({ id: d.Id, title: d.Name, year: d.ProductionYear ?? null, type: d.Type === 'Series' ? 'show' : 'movie', path: d.Path ?? null }));
    const trouble = items.filter((i: any) => i.path && !YEAR.test(path.basename(i.path)) && !ID_TAG.test(i.path));
    return { unmatched: { count: r.TotalRecordCount ?? items.length, items }, pending: { count: 0 }, troubleshooting: { count: trouble.length, items: trouble } };
  }
  const unmatched = all<any>("SELECT id, title, year, type, path FROM items WHERE type IN ('movie','show') AND tmdb_id IS NULL ORDER BY title LIMIT 50");
  const unmatchedCount = get<{ c: number }>("SELECT COUNT(*) AS c FROM items WHERE type IN ('movie','show') AND tmdb_id IS NULL")!.c;
  const pending = get<{ c: number }>("SELECT COUNT(*) AS c FROM items WHERE type IN ('movie','show') AND metadata_at IS NULL")!.c;
  const trouble = all<any>("SELECT id, title, year, type, path FROM items WHERE type IN ('movie','show') AND path IS NOT NULL ORDER BY title")
    .filter((i) => !YEAR.test(path.basename(i.path)) && !ID_TAG.test(i.path) && (i.type === 'movie' ? !YEAR.test(path.basename(path.join(i.path, '..'))) : true));
  return {
    unmatched: { count: unmatchedCount, items: unmatched },
    pending: { count: pending, tmdb: !!getSettings().tmdbApiKey },
    troubleshooting: { count: trouble.length, items: trouble.slice(0, 50) },
  };
}

async function counts() {
  if (engineActive()) {
    if (!engineState.ready) return { movies: 0, movieFiles: 0, shows: 0, episodes: 0, files: 0, mediaBytes: null as number | null };
    const c = await jfx<any>('GET', '/Items/Counts').catch(() => ({}));
    return { movies: c.MovieCount ?? 0, movieFiles: c.MovieCount ?? 0, shows: c.SeriesCount ?? 0, episodes: c.EpisodeCount ?? 0, files: (c.MovieCount ?? 0) + (c.EpisodeCount ?? 0), mediaBytes: null };
  }
  const n = (sql: string) => get<{ c: number }>(sql)!.c;
  return {
    movies: n("SELECT COUNT(*) AS c FROM items WHERE type = 'movie'"),
    movieFiles: n("SELECT COUNT(*) AS c FROM media_sources ms JOIN items i ON i.id = ms.item_id WHERE i.type = 'movie'"),
    shows: n("SELECT COUNT(*) AS c FROM items WHERE type = 'show'"),
    episodes: n("SELECT COUNT(*) AS c FROM items WHERE type = 'episode'"),
    files: n('SELECT COUNT(*) AS c FROM media_sources'),
    mediaBytes: get<{ s: number | null }>('SELECT SUM(size) AS s FROM media_sources')!.s ?? 0,
  };
}

async function libraryRoots(app: FastifyInstance, req: FastifyRequest): Promise<string[]> {
  if (!engineActive()) return all<{ paths: string }>('SELECT paths FROM libraries').flatMap((l) => json<string[]>(l.paths, []));
  return (await libraryList(app, req).catch(() => [])).flatMap((l) => l.paths ?? []);
}

async function attention(health: Awaited<ReturnType<typeof libraryHealth>>) {
  const s = getSettings();
  const out: { id: string; level: 'warning' | 'error'; title: string; text: string; href: string; action: string }[] = [];
  if (!engineActive() && !s.tmdbApiKey) out.push({ id: 'tmdb', level: 'warning', title: 'Ingen metadata-kilde', text: 'Filmer og serier får ikke treff, omslag eller rollelister. Bytt til Jellyfin-motoren (henter alt uten nøkler) eller legg inn en TMDB-nøkkel.', href: '/settings/server/metadata', action: 'Bytt motor' });
  if (!s.openSubtitlesApiKey) out.push({ id: 'opensubtitles', level: 'warning', title: 'OpenSubtitles er ikke satt opp', text: 'Søk etter undertekster på nett krever en API-nøkkel.', href: '/settings/server/metadata', action: 'Sett opp' });
  if (!s.cloudPairedAt) out.push({ id: 'cloud', level: 'warning', title: 'Skjold Cloud er ikke tilkoblet', text: 'Koble til for «Logg inn med Skjold» og ekstern tilgang uten portåpning.', href: '/settings/server/fjerntilgang', action: 'Sett opp' });
  if (health.unmatched.count > 0) out.push({ id: `unmatched-${health.unmatched.count}`, level: 'warning', title: `${health.unmatched.count} ${health.unmatched.count === 1 ? 'element' : 'elementer'} uten treff`, text: 'Disse har ingen metadata. Velg riktig film eller serie.', href: '/admin/biblioteker/biblioteker?vis=umatchede', action: 'Sett opp' });
  if (engineActive() && engineState.error) out.push({ id: `engine-${engineState.error.slice(0, 20)}`, level: 'error', title: 'Medie-motoren (Jellyfin) har feil', text: engineState.error, href: '/settings/server/metadata', action: 'Sett opp' });
  if (engineActive() && lastSync.at && !lastSync.ok) out.push({ id: 'jfsync', level: 'error', title: 'Innstillinger ble ikke overført til Jellyfin', text: lastSync.error ?? '', href: '/admin/avspilling/innstillinger', action: 'Se detaljer' });
  if (!engineActive()) {
    const unsupported = all<{ id: string; name: string }>('SELECT id, name FROM libraries').filter((l) => folderMonitors(l.id).some((m) => m.status === 'unsupported' || m.status === 'error'));
    if (unsupported.length && s.libraryAutoScan) out.push({ id: `monitor-${unsupported.map((u) => u.id).join('')}`, level: 'warning', title: 'Filsystemovervåking virker ikke for alle mapper', text: `${unsupported.map((u) => u.name).join(', ')} – nye filer oppdages ved periodisk skanning.`, href: '/admin/biblioteker/biblioteker', action: 'Se detaljer' });
    const trash = trashCount();
    if (trash > 0) out.push({ id: `trash-${trash}`, level: 'warning', title: `${trash} ${trash === 1 ? 'fil' : 'filer'} i papirkurven`, text: 'Filer som mangler på disk. Tøm papirkurven når du er sikker.', href: '/admin/biblioteker/biblioteker', action: 'Se detaljer' });
  }
  const backup = taskRuns().find((t) => t.id === 'backup');
  if (backup?.enabled && backup.lastStatus === 'failed') out.push({ id: `backup-${backup.lastRunAt}`, level: 'error', title: 'Sikkerhetskopien feilet', text: backup.lastError ?? '', href: '/admin/server/planlagte-oppgaver', action: 'Se detaljer' });
  return out;
}

const adminOnly = { preHandler: async (req: FastifyRequest) => requireAdmin(req) };

export default async function adminExtraRoutes(app: FastifyInstance) {
  // ───────────── Devices (any user; admins may list everyone's)
  app.get<{ Querystring: { all?: string } }>('/api/me/devices', async (req) => {
    const everyone = req.query.all === '1' && req.user.isAdmin;
    const rows = all<any>(
      `SELECT t.token, t.user_id, t.device_name, t.device_type, t.created_at, t.last_seen_at, u.username FROM tokens t JOIN users u ON u.id = t.user_id
       ${everyone ? '' : 'WHERE t.user_id = ?'} ORDER BY t.last_seen_at DESC`,
      ...(everyone ? [] : [req.user.id]),
    );
    return rows.map((t) => {
      const h = tokenHash(t.token);
      const seen = get<{ ip: string | null; user_agent: string | null; seen_at: string }>('SELECT ip, user_agent, seen_at FROM token_seen WHERE token_hash = ?', h);
      return {
        id: h, userId: t.user_id, username: t.username, name: t.device_name ?? 'Ukjent enhet', type: t.device_type ?? 'ukjent',
        createdAt: t.created_at, lastSeenAt: seen?.seen_at && seen.seen_at > t.last_seen_at ? seen.seen_at : t.last_seen_at,
        ip: seen?.ip ?? null, userAgent: seen?.user_agent ?? null, current: t.token === req.user.token,
      };
    });
  });

  app.delete<{ Params: { id: string } }>('/api/me/devices/:id', async (req) => {
    const rows = all<{ token: string; user_id: string }>(req.user.isAdmin ? 'SELECT token, user_id FROM tokens' : 'SELECT token, user_id FROM tokens WHERE user_id = ?', ...(req.user.isAdmin ? [] : [req.user.id]));
    const hit = rows.find((r) => tokenHash(r.token) === req.params.id);
    if (!hit) throw notFound('Enheten finnes ikke');
    run('DELETE FROM tokens WHERE token = ?', hit.token);
    run('DELETE FROM token_seen WHERE token_hash = ?', req.params.id);
    return { ok: true, current: hit.token === req.user.token };
  });

  // ───────────── Dashboard
  app.get('/api/admin/overview', adminOnly, async (req) => {
    const s = getSettings();
    const [sessions, c, health, roots] = await Promise.all([sessionViews(), counts(), libraryHealth(), libraryRoots(app, req)]);
    const storage = storageFor(roots);
    const errs = alertCounts();
    const users = get<{ c: number }>('SELECT COUNT(*) AS c FROM users')!.c;
    return {
      updatedAt: new Date().toISOString(),
      attention: await attention(health),
      stats: {
        activeStreams: sessions.length,
        transcodes: sessions.filter((x) => x.method === 'transcode').length,
        outMbps: currentMbps(),
        profiles24h: activeUsers(86_400_000),
        users,
        ...c,
        storage: { ...storage, mediaBytes: c.mediaBytes },
      },
      system: {
        version: config.version,
        sha: SHA,
        uptimeSec: Math.round((Date.now() - startedAt) / 1000),
        db: dbPing(),
        engine: { mode: engineActive() ? 'jellyfin' : 'builtin', ready: engineActive() ? engineState.ready : true, version: engineState.version, error: engineActive() ? engineState.error : null },
        hardware: s.hwAccel,
        hwEncoding: s.hwEncoding,
        errors24h: errs.errors,
        warnings24h: errs.warnings,
        load: systemLoad(),
      },
      sessions,
    };
  });

  app.get<{ Querystring: { range?: string } }>('/api/admin/metrics', adminOnly, async (req) => {
    const r = (req.query.range ?? '24h') as RangeId;
    if (!(r in RANGES)) throw badRequest('range må være 1h, 24h, 7d eller 30d');
    return series(r);
  });

  // ───────────── Activity
  app.get('/api/admin/sessions', adminOnly, async () => sessionViews());

  app.delete<{ Params: { id: string } }>('/api/admin/sessions/:id', adminOnly, async (req) => {
    const l = getLive(req.params.id);
    const hls = listSessions().find((h) => h.id === req.params.id);
    if (!l && !hls) throw notFound('Økten finnes ikke');
    if (l?.method === 'direct' && l.mediaSourceId) blockDirectStream(l.userId, l.mediaSourceId);
    if (hls) destroySession(hls.id);
    if (engineActive()) {
      const { endSession } = await import('../engine/jellyfin/playback.js');
      endSession(req.params.id);
    }
    markStopped(req.params.id);
    return { ok: true };
  });

  // ───────────── Logs / alerts
  app.get<{ Querystring: { level?: string; q?: string; after?: string; limit?: string } }>('/api/admin/logs', adminOnly, async (req) =>
    readLogs({ level: req.query.level, q: req.query.q, after: req.query.after ? Number(req.query.after) : undefined, limit: req.query.limit ? Number(req.query.limit) : undefined }),
  );
  app.get<{ Querystring: { level?: string; source?: string } }>('/api/admin/alerts', adminOnly, async (req) => ({ alerts: listAlerts(req.query), ...alertCounts() }));
  app.delete('/api/admin/alerts', adminOnly, async () => {
    clearAlerts();
    return { ok: true };
  });

  // ───────────── History
  app.get<{ Querystring: Record<string, string> }>('/api/admin/history', adminOnly, async (req) => {
    const q = req.query;
    const out = historyRows({ userId: q.userId, device: q.device, status: q.status, method: q.method, limit: q.limit ? Number(q.limit) : 25, offset: q.offset ? Number(q.offset) : 0 });
    const users = all<{ id: string; username: string }>('SELECT id, username FROM users ORDER BY username');
    return { ...out, users };
  });
  app.get<{ Params: { id: string } }>('/api/admin/history/:id', adminOnly, async (req) => {
    const h = historyEntry(req.params.id);
    if (!h) throw notFound();
    const { logPath, ...rest } = h;
    return { ...rest, ffmpegLog: logPath ? readFfmpegLog(logPath) : null };
  });
  app.delete('/api/admin/history', adminOnly, async () => {
    clearHistory();
    return { ok: true };
  });

  // ───────────── Maintenance (Planlagte oppgaver)
  app.get('/api/admin/maintenance', adminOnly, async () => ({ tasks: taskRuns(), backups: listBackups(), windowOpen: (await import('../admin/maintenance.js')).windowOpen() }));
  app.post<{ Params: { task: string } }>('/api/admin/maintenance/:task/run', adminOnly, async (req) => {
    if (!TASKS.some((t) => t.id === req.params.task)) throw notFound('Ukjent oppgave');
    const t = runTask(req.params.task as MaintenanceTask, true);
    return { taskId: t.id };
  });

  // ───────────── System
  app.get('/api/admin/system', adminOnly, async () => ({
    version: config.version,
    sha: SHA,
    node: process.version,
    platform: `${os.type()} ${os.release()} (${os.arch()})`,
    uptimeSec: Math.round((Date.now() - startedAt) / 1000),
    dataDir: config.dataDir,
    capabilities: capabilities(),
    engine: { mode: engineActive() ? 'jellyfin' : 'builtin', ready: engineState.ready, version: engineState.version, managed: engineState.managed, error: engineState.error },
    jellyfinSync: lastSync,
    load: systemLoad(),
    db: { ...dbPing(), sizeBytes: fs.existsSync(paths.db) ? fs.statSync(paths.db).size : 0 },
  }));

  let updateCache: { at: number; data: unknown } | null = null;
  app.post('/api/admin/system/check-update', adminOnly, async () => {
    if (updateCache && Date.now() - updateCache.at < 6 * 3600_000) return updateCache.data;
    const repo = process.env.SKJOLD_UPDATE_REPO || 'sebastiankristo/skjold-media-server';
    let data: any;
    try {
      const res = await fetch(`https://api.github.com/repos/${repo}/releases/latest`, { headers: { Accept: 'application/vnd.github+json', 'User-Agent': 'skjold-media-server' }, signal: AbortSignal.timeout(6000) });
      if (res.status === 404) data = { checked: true, latest: null, current: config.version, updateAvailable: false, message: 'Ingen publiserte utgivelser funnet – oppdater ved å hente nyeste Docker-image' };
      else if (!res.ok) data = { checked: false, message: `GitHub svarte ${res.status}` };
      else {
        const j: any = await res.json();
        const latest = String(j.tag_name ?? '').replace(/^v/, '');
        data = { checked: true, latest, current: config.version, updateAvailable: !!latest && latest !== config.version, url: j.html_url, publishedAt: j.published_at };
      }
    } catch {
      data = { checked: false, message: 'Fikk ikke kontakt med GitHub' };
    }
    updateCache = { at: Date.now(), data };
    return data;
  });

  app.post('/api/admin/jellyfin/sync', adminOnly, async () => syncJellyfinSettingsNow());

  // ───────────── Libraries (table, health, actions)
  app.get('/api/admin/libraries', adminOnly, async (req) => {
    const libs = await libraryList(app, req);
    const jfStatus = engineActive() && engineState.ready ? await jellyfinLibraryStatus().catch(() => []) : [];
    return {
      engine: engineActive() ? 'jellyfin' : 'builtin',
      autoScan: getSettings().libraryAutoScan,
      trash: engineActive() ? 0 : trashCount(),
      libraries: libs.map((l) => {
        const j = jfStatus.find((x) => x.id === l.id);
        const monitors = engineActive()
          ? (l.paths ?? []).map((p: string) => ({ path: p, status: j?.monitor ? 'active' : 'off', fsType: null, message: j?.monitor ? null : 'Overvåking er slått av' }))
          : folderMonitors(l.id);
        const files = engineActive() ? null : get<{ c: number; s: number | null }>('SELECT COUNT(*) AS c, SUM(ms.size) AS s FROM media_sources ms JOIN items i ON i.id = ms.item_id WHERE i.library_id = ?', l.id);
        return {
          ...l, enabled: true, monitors, files: files?.c ?? null, sizeBytes: files?.s ?? null, trash: engineActive() ? 0 : trashCount(l.id),
          refreshStatus: j?.refreshStatus ?? null,
        };
      }),
    };
  });

  app.get('/api/admin/library-health', adminOnly, async () => libraryHealth());
  app.get('/api/admin/trash', adminOnly, async () => trashList());

  app.post<{ Params: { id: string } }>('/api/admin/libraries/:id/refresh-metadata', adminOnly, async (req) => {
    if (engineActive()) {
      await jfx('POST', `/Items/${encodeURIComponent(req.params.id)}/Refresh`, { recursive: true, metadataRefreshMode: 'FullRefresh', imageRefreshMode: 'Default', replaceAllMetadata: false, replaceAllImages: false });
      return { ok: true };
    }
    const lib = get<{ id: string; name: string }>('SELECT id, name FROM libraries WHERE id = ?', req.params.id);
    if (!lib) throw notFound();
    const { refreshLibraryMetadata } = await import('../metadata/matcher.js');
    const t = enqueue('scan', 'metadata', `Oppdaterer metadata: ${lib.name}`, (p) => refreshLibraryMetadata(lib.id, true, p), `meta:${lib.id}`);
    return { taskId: t.id };
  });

  app.post<{ Params: { id: string } }>('/api/admin/libraries/:id/analyze', adminOnly, async (req) => {
    if (engineActive()) return { started: await jellyfinAnalyze() };
    const lib = get<{ id: string; name: string }>('SELECT id, name FROM libraries WHERE id = ?', req.params.id);
    if (!lib) throw notFound();
    const s = getSettings();
    const { queueSeasonDetection, detectMovieChapters } = await import('../segments/detect.js');
    const { queueTrickplay } = await import('../trickplay.js');
    const kinds = { intro: s.introMarkersMode !== 'never', credits: s.creditsMarkersMode !== 'never' };
    let seasons = 0;
    if (kinds.intro || kinds.credits) {
      for (const se of all<{ id: string }>("SELECT id FROM items WHERE library_id = ? AND type = 'season'", lib.id)) {
        queueSeasonDetection(se.id, kinds);
        seasons++;
      }
      for (const m of all<{ id: string }>("SELECT id FROM items WHERE library_id = ? AND type = 'movie'", lib.id)) enqueue('segments', 'segments', 'Leser kapitler', () => detectMovieChapters(m.id), `seg:${m.id}`);
    }
    const playable = s.trickplayMode === 'never' ? [] : all<{ id: string }>("SELECT id FROM items WHERE library_id = ? AND type IN ('movie','episode')", lib.id).map((r) => r.id);
    queueTrickplay(playable);
    return { seasons, trickplay: playable.length };
  });

  app.post('/api/admin/libraries/maintenance', adminOnly, async () => {
    const t = enqueue('maintenance', 'maintenance', 'Katalogvedlikehold', async (p) => {
      const removed = engineActive() ? 0 : emptyTrash();
      p(0.4, 'Katalogvedlikehold: rydder buffer');
      cleanCache();
      p(0.7, 'Katalogvedlikehold: optimaliserer databasen');
      optimizeDatabase();
      if (removed) recordAlert('warning', 'scan', `Katalogvedlikehold fjernet ${removed} manglende ${removed === 1 ? 'fil' : 'filer'}`);
    }, 'catalog-maintenance');
    return { taskId: t.id };
  });

  app.post<{ Querystring: { libraryId?: string } }>('/api/admin/trash/empty', adminOnly, async (req) => ({ removed: emptyTrash(req.query.libraryId) }));

  // ───────────── Collections (Jellyfin only)
  app.get('/api/admin/collections', adminOnly, async () => {
    if (!engineActive()) return { supported: false, reason: 'Samlinger krever Jellyfin som medie-motor (Innstillinger › Server › Metadata og plugins)', items: [] };
    if (!engineState.ready) return { supported: true, items: [], auto: getSettings().autoCollections };
    const r = await jfx<any>('GET', '/Items', { recursive: true, includeItemTypes: 'BoxSet', fields: 'ChildCount,Overview', sortBy: 'SortName', limit: 500 }).catch(() => ({ Items: [] }));
    return {
      supported: true, auto: getSettings().autoCollections,
      items: (r.Items ?? []).map((d: any) => ({ id: d.Id, name: d.Name, count: d.ChildCount ?? 0, posterUrl: d.ImageTags?.Primary ? `/api/images/items/${d.Id}/poster` : null })),
    };
  });

  // ───────────── Subtitle files (downloaded / uploaded / edited)
  app.get('/api/admin/subtitle-files', adminOnly, async () => {
    const builtin = all<any>(
      `SELECT s.id, s.item_id, s.source, s.language, s.title, s.format, s.path, s.edited_path, s.offset_ms, s.provider, s.created_at, i.title AS item_title, i.type AS item_type
       FROM subtitles s LEFT JOIN items i ON i.id = s.item_id WHERE s.source IN ('downloaded','uploaded') OR s.edited_path IS NOT NULL OR s.offset_ms != 0
       ORDER BY s.created_at DESC LIMIT 500`,
    ).map((s) => ({
      id: s.id, itemId: s.item_id, itemTitle: s.item_title, source: s.source, language: s.language, title: s.title, format: s.format, provider: s.provider,
      edited: !!s.edited_path, offsetMs: s.offset_ms, createdAt: s.created_at, sizeBytes: [s.edited_path, s.path].filter(Boolean).map((f: string) => (fs.existsSync(f) ? fs.statSync(f).size : 0)).reduce((a: number, b: number) => a + b, 0),
    }));
    let engineRows: any[] = [];
    try {
      engineRows = all<any>('SELECT id, item_id, language, title, edited_path, offset_ms, source, updated_at FROM jf_subtitles WHERE edited_path IS NOT NULL OR offset_ms != 0 ORDER BY updated_at DESC LIMIT 500').map((s) => ({
        id: s.id, itemId: s.item_id, itemTitle: null, source: s.source ?? 'embedded', language: s.language, title: s.title, format: 'srt', provider: null,
        edited: !!s.edited_path, offsetMs: s.offset_ms, createdAt: s.updated_at, sizeBytes: s.edited_path && fs.existsSync(s.edited_path) ? fs.statSync(s.edited_path).size : 0,
      }));
    } catch {
      /* engine tables not created */
    }
    return engineActive() ? [...engineRows, ...builtin] : builtin;
  });

  // ───────────── Markers (Hopp-over-markører)
  app.get('/api/admin/markers', adminOnly, async () => {
    const s = getSettings();
    const modes = { intro: s.introMarkersMode, credits: s.creditsMarkersMode };
    if (engineActive()) {
      const overrides = (() => {
        try {
          return get<{ c: number }>('SELECT COUNT(*) AS c FROM jf_segment_overrides')!.c;
        } catch {
          return 0;
        }
      })();
      // Skjold detects intro/credits for Jellyfin items itself (engine/jellyfin/analysis.ts), on top of Jellyfin plugins
      if (engineState.ready) {
        const { markerCoverage } = await import('../engine/jellyfin/analysis.js');
        const shows = await markerCoverage().catch(() => null);
        if (shows) return { supported: true, modes, overrides, shows };
      }
      return { supported: false, reason: 'Med Jellyfin som motor finner Skjold intro og rulletekst selv (lydavtrykk og kapitler), i tillegg til markører fra Jellyfin-plugins som Intro Skipper. Manuelle markører lagres i Skjold.', overrides, modes, shows: [] };
    }
    const shows = all<any>(
      `SELECT sh.id, sh.title, COUNT(e.id) AS episodes,
         SUM(EXISTS (SELECT 1 FROM segments g WHERE g.item_id = e.id AND g.type = 'intro')) AS intro,
         SUM(EXISTS (SELECT 1 FROM segments g WHERE g.item_id = e.id AND g.type = 'credits')) AS credits,
         SUM(EXISTS (SELECT 1 FROM segments g WHERE g.item_id = e.id AND g.source = 'manual')) AS manual,
         SUM(EXISTS (SELECT 1 FROM fingerprints f JOIN media_sources ms ON ms.id = f.media_source_id WHERE ms.item_id = e.id)) AS analysed
       FROM items sh JOIN items e ON e.show_id = sh.id AND e.type = 'episode' WHERE sh.type = 'show' GROUP BY sh.id ORDER BY sh.sort_title`,
    );
    const movies = get<any>(
      `SELECT COUNT(*) AS total, SUM(EXISTS (SELECT 1 FROM segments g WHERE g.item_id = i.id AND g.type = 'credits')) AS credits FROM items i WHERE i.type = 'movie'`,
    );
    return { supported: true, modes, shows, movies: { total: movies?.total ?? 0, credits: movies?.credits ?? 0 } };
  });

  // ───────────── Prepared downloads (all users)
  app.get('/api/admin/downloads', adminOnly, async () => {
    const users = new Map(all<{ id: string; username: string }>('SELECT id, username FROM users').map((u) => [u.id, u.username]));
    const builtin = all<any>('SELECT d.*, i.title AS item_title FROM downloads d LEFT JOIN items i ON i.id = d.item_id ORDER BY d.created_at DESC').map((d) => ({
      id: d.id, engine: 'builtin', user: users.get(d.user_id) ?? null, itemId: d.item_id, title: d.item_title, quality: d.quality, status: d.status, progress: d.progress, size: d.size, error: d.error, createdAt: d.created_at,
      shared: !!d.file_key && get<{ c: number }>('SELECT COUNT(*) AS c FROM downloads WHERE file_key = ?', d.file_key)!.c > 1, original: String(d.file_key ?? '').startsWith('source:'),
    }));
    let engine: any[] = [];
    try {
      engine = all<any>('SELECT * FROM jf_downloads ORDER BY created_at DESC').map((d) => ({
        id: d.id, engine: 'jellyfin', user: users.get(d.user_id) ?? null, itemId: d.item_id, title: json<any>(d.item_json, {})?.title ?? null, quality: d.quality, status: d.status, progress: d.progress, size: d.size, error: d.error, createdAt: d.created_at,
        shared: false, original: String(d.file_key ?? '').startsWith('source:'),
      }));
    } catch {
      /* no engine tables */
    }
    const dir = paths.downloads;
    let diskBytes = 0;
    try {
      for (const f of fs.readdirSync(dir)) diskBytes += fs.statSync(path.join(dir, f)).size;
    } catch {
      /* ignore */
    }
    return { dir, diskBytes, jobs: [...engine, ...builtin].sort((a, b) => String(b.createdAt).localeCompare(String(a.createdAt))) };
  });

  app.delete<{ Params: { id: string } }>('/api/admin/downloads/:id', adminOnly, async (req) => {
    const b = get<any>('SELECT * FROM downloads WHERE id = ?', req.params.id);
    if (b) {
      const { deleteDownload } = await import('../downloads.js');
      deleteDownload(b);
      return { ok: true };
    }
    let e: any;
    try {
      e = get<any>('SELECT * FROM jf_downloads WHERE id = ?', req.params.id);
    } catch {
      e = null;
    }
    if (!e) throw notFound();
    run('DELETE FROM jf_downloads WHERE id = ?', e.id);
    if (e.file_key && !String(e.file_key).startsWith('source:') && !get('SELECT 1 FROM jf_downloads WHERE file_key = ?', e.file_key)) {
      fs.rmSync(path.join(paths.downloads, `${e.file_key}.mp4`), { force: true });
    }
    return { ok: true };
  });

  // ───────────── Providers (Leverandører)
  app.get('/api/admin/providers', adminOnly, async () => {
    const s = getSettings();
    const os_ = !s.openSubtitlesApiKey ? 'disconnected' : s.openSubtitlesUsername && s.openSubtitlesPassword ? 'connected' : 'needsSetup';
    return {
      engine: engineActive() ? 'jellyfin' : 'builtin',
      subtitles: [{ id: 'opensubtitles', name: 'OpenSubtitles.com', status: os_, detail: os_ === 'needsSetup' ? 'API-nøkkel er satt – brukernavn og passord trengs for nedlasting' : null }],
      markers: [{ id: 'local', name: 'Skjold lokal analyse', status: 'connected', detail: engineActive() ? 'Manuelle markører i Skjold; automatiske markører kommer fra Jellyfin' : 'Lydfingeravtrykk og kapittelnavn – alltid på' }],
      metadata: [{
        id: 'tmdb', name: 'TMDB (The Movie Database)',
        status: engineActive() ? 'connected' : s.tmdbApiKey ? 'connected' : 'disconnected',
        detail: engineActive() ? 'Hentes av Jellyfin (TMDb-pluginen). Flere kilder under Plugins.' : s.tmdbApiKey ? null : 'API-nøkkel trengs for omslag og beskrivelser',
      }],
    };
  });

  app.post('/api/admin/providers/opensubtitles/test', adminOnly, async () => {
    const s = getSettings();
    if (!s.openSubtitlesApiKey) throw badRequest('API-nøkkel mangler');
    try {
      const headers = { 'Api-Key': s.openSubtitlesApiKey, 'User-Agent': `Skjold v${config.version}`, 'Content-Type': 'application/json', Accept: 'application/json' };
      if (s.openSubtitlesUsername && s.openSubtitlesPassword) {
        const r = await fetch('https://api.opensubtitles.com/api/v1/login', { method: 'POST', headers, body: JSON.stringify({ username: s.openSubtitlesUsername, password: s.openSubtitlesPassword }), signal: AbortSignal.timeout(8000) });
        if (!r.ok) return { ok: false, error: r.status === 401 ? 'Feil brukernavn eller passord' : `OpenSubtitles svarte ${r.status}` };
        const j: any = await r.json();
        return { ok: true, detail: `Innlogget – ${j.user?.allowed_downloads ?? '?'} nedlastinger per dag` };
      }
      const r = await fetch('https://api.opensubtitles.com/api/v1/infos/formats', { headers, signal: AbortSignal.timeout(8000) });
      return r.ok ? { ok: true, detail: 'API-nøkkelen virker (søk). Legg inn brukernavn og passord for nedlasting.' } : { ok: false, error: `OpenSubtitles avviste nøkkelen (${r.status})` };
    } catch {
      return { ok: false, error: 'Fikk ikke kontakt med OpenSubtitles' };
    }
  });

  // ───────────── Delete media from disk (Biblioteker › Innstillinger «Tillat sletting av media»)
  app.delete<{ Params: { id: string } }>('/api/admin/items/:id/media', adminOnly, async (req) => {
    if (!getSettings().allowMediaDeletion) throw new HttpError(403, 'Sletting av media er slått av (Biblioteker › Innstillinger)');
    if (engineActive()) {
      await jfx('DELETE', `/Items/${encodeURIComponent(req.params.id)}`);
      return { ok: true, deleted: 1 };
    }
    const item = get<{ id: string; type: string; library_id: string; title: string }>('SELECT id, type, library_id, title FROM items WHERE id = ?', req.params.id);
    if (!item) throw notFound();
    const col = item.type === 'show' ? 'show_id' : item.type === 'season' ? 'season_id' : null;
    const files = all<{ id: string; path: string }>(
      col ? `SELECT ms.id, ms.path FROM media_sources ms JOIN items e ON e.id = ms.item_id WHERE e.${col} = ?` : 'SELECT id, path FROM media_sources WHERE item_id = ?',
      item.id,
    );
    let deleted = 0;
    for (const f of files) {
      try {
        fs.rmSync(f.path, { force: true });
        run('DELETE FROM media_sources WHERE id = ?', f.id);
        deleted++;
      } catch (e: any) {
        recordAlert('error', 'scan', `Kunne ikke slette ${f.path}: ${e?.message ?? e}`);
      }
    }
    const { removeEmptyItems } = await import('../admin/libraryAuto.js');
    removeEmptyItems(item.library_id);
    console.info(`[admin] ${req.user.username} slettet ${deleted} fil(er) for «${item.title}»`);
    return { ok: true, deleted };
  });
}
