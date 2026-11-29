/**
 * Planlagte oppgaver: a maintenance window (start/stop hour) in which Skjold runs its periodic jobs one at a time:
 * database backup (every 3 days, `VACUUM INTO`, keep the last N), database optimisation (weekly, ANALYZE + VACUUM),
 * cache cleanup (weekly: HLS temp, old image cache, orphan trickplay, old ffmpeg logs), metadata refresh (every 3 days)
 * and media analysis (daily: probe missing info, markers and trickplay according to Biblioteker › Innstillinger).
 * In Jellyfin mode the Skjold-only jobs still run here; Jellyfin's own tasks get triggers in the same window
 * (engine/jellyfin/settingsSync.ts), and refresh/analysis start the matching Jellyfin tasks.
 */
import fs from 'node:fs';
import path from 'node:path';
import { db, all, get, run, json } from '../db.js';
import { paths } from '../config.js';
import { getSettings, type Settings } from '../settings.js';
import { enqueue, type Progress, type Task } from '../tasks.js';
import { engineActive } from '../engine/state.js';
import { recordAlert } from './alerts.js';
import { pruneTranscodeDirs, FFMPEG_LOG_DIR } from '../playback/hls.js';
import { pruneFfmpegLogs } from './history.js';

db.exec(`CREATE TABLE IF NOT EXISTS maintenance_runs (
  task TEXT PRIMARY KEY, last_run_at TEXT, last_status TEXT, last_error TEXT, duration_ms INTEGER, detail TEXT
)`);

export type MaintenanceTask = 'backup' | 'optimize' | 'cleanCache' | 'refreshMetadata' | 'analyze';

export const TASKS: { id: MaintenanceTask; title: string; intervalDays: number; setting: keyof Settings }[] = [
  { id: 'backup', title: 'Sikkerhetskopier databasen', intervalDays: 3, setting: 'backupEnabled' },
  { id: 'optimize', title: 'Optimaliser databasen', intervalDays: 7, setting: 'optimizeDbWeekly' },
  { id: 'cleanCache', title: 'Fjern gammel buffer', intervalDays: 7, setting: 'cleanCacheWeekly' },
  { id: 'refreshMetadata', title: 'Oppdater metadata', intervalDays: 3, setting: 'refreshMetadataEnabled' },
  { id: 'analyze', title: 'Analyser media', intervalDays: 1, setting: 'analyzeMediaEnabled' },
];

/** Is `hour` inside [start, end)? The window may wrap past midnight (e.g. 23 → 4). */
export function inWindow(hour: number, start: number, end: number): boolean {
  if (start === end) return false;
  return start < end ? hour >= start && hour < end : hour >= start || hour < end;
}

export interface RunInfo {
  lastRunAt: string | null;
}

/** Tasks that are enabled and whose interval has passed (30 min slack so a daily job keeps its slot). */
export function dueTasks(nowMs: number, runs: Partial<Record<MaintenanceTask, RunInfo>>, s: Pick<Settings, 'backupEnabled' | 'optimizeDbWeekly' | 'cleanCacheWeekly' | 'refreshMetadataEnabled' | 'analyzeMediaEnabled'>): MaintenanceTask[] {
  return TASKS.filter((t) => {
    if (!(s as any)[t.setting]) return false;
    const last = runs[t.id]?.lastRunAt;
    return !last || nowMs - Date.parse(last) >= t.intervalDays * 86_400_000 - 30 * 60_000;
  }).map((t) => t.id);
}

/** Next start of the window after `nowMs` (local time). */
export function nextWindowStart(nowMs: number, start: number): Date {
  const d = new Date(nowMs);
  d.setMinutes(0, 0, 0);
  d.setHours(start);
  if (d.getTime() <= nowMs) d.setDate(d.getDate() + 1);
  return d;
}

export const windowOpen = (nowMs = Date.now()) => {
  const s = getSettings();
  return inWindow(new Date(nowMs).getHours(), s.maintenanceStartHour, s.maintenanceEndHour);
};

// ───────────── jobs

const BACKUP_RE = /^skjold-\d{8}-\d{6}\.db$/;

/** Keep the newest `keep` backups in `dir`, delete the rest. Returns the deleted file names. */
export function rotateBackups(dir: string, keep: number): string[] {
  let files: string[] = [];
  try {
    files = fs.readdirSync(dir).filter((f) => BACKUP_RE.test(f)).sort().reverse(); // names sort by time
  } catch {
    return [];
  }
  const drop = files.slice(Math.max(1, keep));
  for (const f of drop) fs.rmSync(path.join(dir, f), { force: true });
  return drop;
}

const stamp = (d = new Date()) => {
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}-${p(d.getHours())}${p(d.getMinutes())}${p(d.getSeconds())}`;
};

export function backupDatabase(dir = getSettings().backupDir, keep = getSettings().backupKeep) {
  fs.mkdirSync(dir, { recursive: true });
  let file = path.join(dir, `skjold-${stamp()}.db`);
  for (let i = 1; fs.existsSync(file); i++) file = path.join(dir, `skjold-${stamp(new Date(Date.now() + i * 1000))}.db`);
  db.exec(`VACUUM INTO '${file.replace(/'/g, "''")}'`);
  const removed = rotateBackups(dir, keep);
  return { file, size: fs.statSync(file).size, removed };
}

export function listBackups(dir = getSettings().backupDir) {
  try {
    return fs.readdirSync(dir).filter((f) => BACKUP_RE.test(f)).sort().reverse().map((f) => {
      const st = fs.statSync(path.join(dir, f));
      return { name: f, size: st.size, createdAt: st.mtime.toISOString() };
    });
  } catch {
    return [];
  }
}

export function optimizeDatabase() {
  const before = fs.statSync(paths.db).size;
  db.exec('ANALYZE');
  db.exec('VACUUM');
  db.exec('PRAGMA optimize');
  return { before, after: fs.statSync(paths.db).size };
}

function walkFiles(dir: string, fn: (file: string, st: fs.Stats) => void) {
  let entries: fs.Dirent[] = [];
  try {
    entries = fs.readdirSync(dir, { withFileTypes: true });
  } catch {
    return;
  }
  for (const e of entries) {
    const f = path.join(dir, e.name);
    if (e.isDirectory()) walkFiles(f, fn);
    else if (e.isFile()) fn(f, fs.statSync(f));
  }
}

export const TRICKPLAY_DIR = path.join(paths.transcode, '..', 'trickplay');

export function cleanCache(maxAgeDays = getSettings().imageCacheMaxAgeDays) {
  const hls = pruneTranscodeDirs();
  const cutoff = Date.now() - maxAgeDays * 86_400_000;
  let images = 0;
  let bytes = 0;
  walkFiles(paths.images, (f, st) => {
    if (Math.max(st.atimeMs, st.mtimeMs) < cutoff) {
      fs.rmSync(f, { force: true });
      images++;
      bytes += st.size;
    }
  });
  let trickplay = 0;
  // Orphan trickplay only with the builtin engine (in Jellyfin mode items live in Jellyfin)
  if (!engineActive() && fs.existsSync(TRICKPLAY_DIR)) {
    const ids = new Set(all<{ id: string }>("SELECT id FROM items WHERE type IN ('movie','episode')").map((r) => r.id));
    for (const d of fs.readdirSync(TRICKPLAY_DIR)) {
      if (ids.has(d)) continue;
      fs.rmSync(path.join(TRICKPLAY_DIR, d), { recursive: true, force: true });
      trickplay++;
    }
  }
  const logs = pruneFfmpegLogs(FFMPEG_LOG_DIR);
  return { hls, images, bytes, trickplay, logs };
}

type StopCheck = () => boolean;

async function refreshMetadata(progress: Progress, stop: StopCheck) {
  if (engineActive()) {
    const { jellyfinRefreshLibraries } = await import('../engine/jellyfin/settingsSync.js');
    await jellyfinRefreshLibraries();
    return { started: 'Jellyfin: oppdater bibliotek' };
  }
  const { tmdbEnabled } = await import('../metadata/tmdb.js');
  if (!tmdbEnabled()) return { skipped: 'TMDB-nøkkel mangler' };
  const { refreshItem } = await import('../metadata/matcher.js');
  const cutoff = new Date(Date.now() - 3 * 86_400_000).toISOString();
  const rows = all<{ id: string; title: string }>(
    "SELECT id, title FROM items WHERE type IN ('movie','show') AND (metadata_at IS NULL OR metadata_at < ?) ORDER BY metadata_at IS NOT NULL, metadata_at",
    cutoff,
  );
  let done = 0;
  for (const r of rows) {
    if (stop()) break;
    try {
      await refreshItem(r.id);
    } catch (e: any) {
      console.warn('[metadata]', r.title, e?.message ?? e);
    }
    done++;
    progress(done / rows.length, `Oppdaterer metadata (${done}/${rows.length})`);
  }
  return { refreshed: done, total: rows.length, stoppedEarly: done < rows.length };
}

async function analyze(progress: Progress, stop: StopCheck) {
  const s = getSettings();
  if (engineActive()) {
    const { jellyfinAnalyze } = await import('../engine/jellyfin/settingsSync.js');
    return { started: await jellyfinAnalyze() };
  }
  const { probe } = await import('../library/probe.js');
  const out = { probed: 0, seasons: 0, movies: 0, trickplay: 0, stoppedEarly: false };
  // 1. Probe files with missing stream info
  const missing = all<{ id: string; path: string }>('SELECT id, path FROM media_sources WHERE probed_at IS NULL OR duration IS NULL OR duration = 0');
  for (const m of missing) {
    if (stop()) return { ...out, stoppedEarly: true };
    try {
      const info = await probe(m.path);
      run('UPDATE media_sources SET container = ?, duration = ?, bitrate = ?, video = ?, audio = ?, chapters = ?, probed_at = ? WHERE id = ?',
        info.container, info.duration, info.bitrate, JSON.stringify(info.video), JSON.stringify(info.audio), JSON.stringify(info.chapters), new Date().toISOString(), m.id);
      out.probed++;
    } catch (e: any) {
      console.warn('[analyze]', m.path, e?.message);
    }
  }
  progress(0.1, 'Analyserer media: markører');
  // 2. Markers for seasons not analysed yet (no fingerprint for the region)
  const kinds = { intro: s.introMarkersMode !== 'never', credits: s.creditsMarkersMode !== 'never' };
  if ((kinds.intro || kinds.credits) && s.segmentDetection !== false) {
    const { detectSeason, detectMovieChapters } = await import('../segments/detect.js');
    const regions = [...(kinds.intro ? ['start'] : []), ...(kinds.credits ? ['end'] : [])];
    const seasons = all<{ id: string }>(
      `SELECT se.id FROM items se WHERE se.type = 'season' AND (SELECT COUNT(*) FROM items e WHERE e.season_id = se.id AND e.type = 'episode') >= 2
       AND EXISTS (SELECT 1 FROM items e JOIN media_sources ms ON ms.item_id = e.id WHERE e.season_id = se.id AND e.type = 'episode'
         AND (SELECT COUNT(*) FROM fingerprints f WHERE f.media_source_id = ms.id AND f.region IN (${regions.map(() => '?').join(',')})) < ?)`,
      ...regions, regions.length,
    );
    for (const [i, se] of seasons.entries()) {
      if (stop()) return { ...out, stoppedEarly: true };
      try {
        await detectSeason(se.id, () => undefined, kinds);
        out.seasons++;
      } catch (e: any) {
        console.warn('[analyze] segments', e?.message);
      }
      progress(0.1 + (0.5 * (i + 1)) / seasons.length, `Analyserer media: markører (${i + 1}/${seasons.length})`);
    }
    for (const m of all<{ id: string }>("SELECT i.id FROM items i WHERE i.type = 'movie' AND NOT EXISTS (SELECT 1 FROM segments s WHERE s.item_id = i.id)")) {
      if (stop()) return { ...out, stoppedEarly: true };
      await detectMovieChapters(m.id).catch(() => undefined);
      out.movies++;
    }
  }
  // 3. Trickplay
  if (s.trickplayMode !== 'never') {
    const { trickplayInfo, generateTrickplay } = await import('../trickplay.js');
    const items = all<{ id: string }>("SELECT id FROM items WHERE type IN ('movie','episode') ORDER BY added_at DESC").filter((i) => !trickplayInfo(i.id));
    for (const [i, it] of items.entries()) {
      if (stop()) return { ...out, stoppedEarly: true };
      try {
        await generateTrickplay(it.id);
        out.trickplay++;
      } catch (e: any) {
        console.warn('[analyze] trickplay', e?.message);
      }
      progress(0.6 + (0.4 * (i + 1)) / items.length, `Analyserer media: forhåndsvisninger (${i + 1}/${items.length})`);
    }
  }
  return out;
}

// ───────────── runner

const running = new Map<MaintenanceTask, Task>();

export function taskRuns() {
  const rows = all<{ task: string; last_run_at: string | null; last_status: string | null; last_error: string | null; duration_ms: number | null; detail: string | null }>('SELECT * FROM maintenance_runs');
  const by = new Map(rows.map((r) => [r.task, r]));
  const s = getSettings();
  const next = nextWindowStart(Date.now(), s.maintenanceStartHour).toISOString();
  return TASKS.map((t) => {
    const r = by.get(t.id);
    return {
      id: t.id, title: t.title, intervalDays: t.intervalDays, enabled: !!(s as any)[t.setting],
      lastRunAt: r?.last_run_at ?? null, lastStatus: r?.last_status ?? null, lastError: r?.last_error ?? null, durationMs: r?.duration_ms ?? null,
      detail: json<Record<string, unknown> | null>(r?.detail, null), running: running.get(t.id)?.status === 'running' || running.get(t.id)?.status === 'queued',
      nextWindow: next,
    };
  });
}

/** Queue a maintenance job. `manual` ignores the window (the «Kjør nå» button). */
export function runTask(id: MaintenanceTask, manual = false): Task {
  const def = TASKS.find((t) => t.id === id);
  if (!def) throw new Error('Ukjent oppgave');
  const existing = running.get(id);
  if (existing && (existing.status === 'running' || existing.status === 'queued')) return existing;
  const stop: StopCheck = () => !manual && !windowOpen();
  const task = enqueue('maintenance', 'maintenance', def.title, async (progress) => {
    const t0 = Date.now();
    try {
      let detail: unknown;
      switch (id) {
        case 'backup':
          detail = backupDatabase();
          break;
        case 'optimize':
          detail = optimizeDatabase();
          break;
        case 'cleanCache':
          detail = cleanCache();
          break;
        case 'refreshMetadata':
          detail = await refreshMetadata(progress, stop);
          break;
        case 'analyze':
          detail = await analyze(progress, stop);
          break;
      }
      run(
        `INSERT INTO maintenance_runs (task, last_run_at, last_status, last_error, duration_ms, detail) VALUES (?, ?, 'ok', NULL, ?, ?)
         ON CONFLICT(task) DO UPDATE SET last_run_at = excluded.last_run_at, last_status = 'ok', last_error = NULL, duration_ms = excluded.duration_ms, detail = excluded.detail`,
        id, new Date(t0).toISOString(), Date.now() - t0, JSON.stringify(detail ?? null),
      );
    } catch (e: any) {
      const msg = String(e?.message ?? e);
      run(
        `INSERT INTO maintenance_runs (task, last_run_at, last_status, last_error, duration_ms) VALUES (?, ?, 'failed', ?, ?)
         ON CONFLICT(task) DO UPDATE SET last_run_at = excluded.last_run_at, last_status = 'failed', last_error = excluded.last_error, duration_ms = excluded.duration_ms`,
        id, new Date(t0).toISOString(), msg, Date.now() - t0,
      );
      recordAlert('error', 'maintenance', `${def.title} feilet: ${msg}`);
      throw e;
    }
  }, `maint:${id}`);
  running.set(id, task);
  return task;
}

/** One tick per minute: inside the window, start the next due job (one at a time). */
export function maintenanceTick(nowMs = Date.now()) {
  if (!windowOpen(nowMs)) return null;
  if ([...running.values()].some((t) => t.status === 'running' || t.status === 'queued')) return null;
  const runs = Object.fromEntries(taskRuns().map((r) => [r.id, { lastRunAt: r.lastRunAt }])) as Record<MaintenanceTask, RunInfo>;
  const due = dueTasks(nowMs, runs, getSettings());
  return due.length ? runTask(due[0]!) : null;
}

export function startMaintenance() {
  setInterval(() => {
    try {
      maintenanceTick();
    } catch (e: any) {
      console.warn('[maintenance]', e?.message ?? e);
    }
  }, 60_000).unref();
}

