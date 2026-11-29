/**
 * Builtin library automation from Biblioteker › Innstillinger: file system monitoring (with per-folder status for the
 * Biblioteker table), periodic scans and the trash («Tøm papirkurven automatisk etter hver skanning»).
 */
import fs from 'node:fs';
import { db, all, get, run, json, tx } from '../db.js';
import { getSettings, onSettingsChange } from '../settings.js';
import { engineActive } from '../engine/state.js';
import { isSubtitleFile, isVideoFile } from '../library/parser.js';

db.exec(`CREATE TABLE IF NOT EXISTS media_trash (
  media_source_id TEXT PRIMARY KEY, library_id TEXT NOT NULL, path TEXT NOT NULL, missing_since TEXT NOT NULL
)`);

export type MonitorStatus = 'active' | 'unsupported' | 'error' | 'off';
export interface FolderMonitor {
  libraryId: string;
  path: string;
  status: MonitorStatus;
  fsType: string | null;
  message: string | null;
}

/** statfs magic numbers of file systems where inotify sees no remote changes. */
const NETWORK_FS: Record<number, string> = {
  0x6969: 'NFS', 0x517b: 'SMB', 0xff534d42: 'CIFS', 0xfe534d42: 'SMB2', 0x65735546: 'FUSE', 0x01021997: '9p', 0x5346414f: 'AFS', 0x47504653: 'GPFS',
};

export function fsTypeOf(p: string): { name: string | null; network: boolean } {
  try {
    const t = Number(fs.statfsSync(p).type) >>> 0;
    const name = NETWORK_FS[t];
    return { name: name ?? null, network: !!name };
  } catch {
    return { name: null, network: false };
  }
}

const monitors = new Map<string, FolderMonitor>();
let watchers: fs.FSWatcher[] = [];
const timers = new Map<string, NodeJS.Timeout>();
let scanFn: (libraryId: string) => void = () => {};

export function folderMonitors(libraryId: string): FolderMonitor[] {
  const lib = get<{ paths: string }>('SELECT paths FROM libraries WHERE id = ?', libraryId);
  if (!lib) return [];
  return json<string[]>(lib.paths, []).map(
    (p) => monitors.get(`${libraryId}:${p}`) ?? { libraryId, path: p, status: 'off', fsType: null, message: getSettings().libraryAutoScan ? null : 'Overvåking er slått av' },
  );
}

function stopWatching() {
  watchers.forEach((w) => w.close());
  watchers = [];
  monitors.clear();
}

/** (Re)start fs.watch for every library folder according to the settings. */
export function restartWatching() {
  stopWatching();
  if (engineActive() || !getSettings().libraryAutoScan) return;
  for (const lib of all<{ id: string; paths: string }>('SELECT id, paths FROM libraries')) {
    for (const p of json<string[]>(lib.paths, [])) {
      const key = `${lib.id}:${p}`;
      const t = fsTypeOf(p);
      if (t.network) {
        // inotify works locally only – changes made on the NAS itself are never reported; periodic scans cover it
        monitors.set(key, { libraryId: lib.id, path: p, status: 'unsupported', fsType: t.name, message: `${t.name} varsler ikke om endringer – bruk periodisk skanning` });
        continue;
      }
      try {
        const w = fs.watch(p, { recursive: true }, (_evt, name) => {
          if (!name || !(isVideoFile(String(name)) || isSubtitleFile(String(name)))) return;
          clearTimeout(timers.get(lib.id));
          timers.set(lib.id, setTimeout(() => scanFn(lib.id), (getSettings().libraryMonitorDelaySec ?? 30) * 1000));
        });
        w.on('error', (e) => monitors.set(key, { libraryId: lib.id, path: p, status: 'error', fsType: t.name, message: e.message }));
        watchers.push(w);
        monitors.set(key, { libraryId: lib.id, path: p, status: 'active', fsType: t.name, message: null });
      } catch (e: any) {
        const msg = e?.code === 'ENOSPC' ? 'For mange overvåkede filer (øk fs.inotify.max_user_watches)' : e?.code === 'ENOENT' ? 'Mappen finnes ikke' : String(e?.message ?? e);
        monitors.set(key, { libraryId: lib.id, path: p, status: e?.code === 'ENOENT' ? 'error' : 'unsupported', fsType: t.name, message: msg });
        console.warn(`[watch] ${p}: ${msg}`);
      }
    }
  }
}

let periodic: NodeJS.Timeout | null = null;
function restartPeriodic() {
  if (periodic) clearInterval(periodic);
  periodic = null;
  const h = getSettings().libraryScanIntervalHours;
  if (!(h > 0)) return;
  periodic = setInterval(() => {
    if (engineActive()) return;
    for (const l of all<{ id: string }>('SELECT id FROM libraries')) scanFn(l.id);
  }, h * 3600_000);
  periodic.unref();
}

/** Called once from index.ts (replaces the env-only SKJOLD_WATCH_FS / SKJOLD_SCAN_INTERVAL_HOURS handling). */
export function startLibraryAutomation(scan: (libraryId: string) => void) {
  scanFn = scan;
  restartWatching();
  restartPeriodic();
  // New / edited libraries: restart the watchers when the folder list changes
  let sig = JSON.stringify(all('SELECT id, paths FROM libraries'));
  setInterval(() => {
    const now = JSON.stringify(all('SELECT id, paths FROM libraries'));
    if (now !== sig) {
      sig = now;
      restartWatching();
    }
  }, 30_000).unref();
  onSettingsChange((changed) => {
    if (changed.some((k) => k === 'libraryAutoScan' || k === 'engineMode')) restartWatching();
    if (changed.includes('libraryScanIntervalHours')) restartPeriodic();
  });
}

// ───────────── Trash

export interface TrashDecision {
  remove: string[]; // media source ids to delete now
  trash: { id: string; path: string }[]; // keep, but list in the trash
}

/**
 * What to do with media sources whose files were not seen in a scan. Files under a library folder that is missing or
 * unreadable (unmounted disk) are always kept; with emptyTrash off the rest go to the trash instead of being deleted.
 */
export function decideMissing(missing: { id: string; path: string }[], roots: string[], emptyTrash: boolean, rootOk: (r: string) => boolean): TrashDecision {
  const offline = roots.filter((r) => !rootOk(r));
  const out: TrashDecision = { remove: [], trash: [] };
  for (const m of missing) {
    if (offline.some((r) => m.path.startsWith(r))) {
      out.trash.push(m);
      continue;
    }
    if (emptyTrash) out.remove.push(m.id);
    else out.trash.push(m);
  }
  return out;
}

export function rootReadable(r: string) {
  try {
    return fs.readdirSync(r).length > 0;
  } catch {
    return false;
  }
}

export function markTrashed(libraryId: string, items: { id: string; path: string }[]) {
  const t = new Date().toISOString();
  for (const m of items) run('INSERT OR IGNORE INTO media_trash (media_source_id, library_id, path, missing_since) VALUES (?, ?, ?, ?)', m.id, libraryId, m.path, t);
}

export function unTrash(sourceIds: string[]) {
  for (const id of sourceIds) run('DELETE FROM media_trash WHERE media_source_id = ?', id);
}

export function trashCount(libraryId?: string) {
  return libraryId
    ? get<{ c: number }>('SELECT COUNT(*) AS c FROM media_trash WHERE library_id = ?', libraryId)!.c
    : get<{ c: number }>('SELECT COUNT(*) AS c FROM media_trash')!.c;
}

export function trashList(limit = 200) {
  return all<{ media_source_id: string; library_id: string; path: string; missing_since: string }>('SELECT * FROM media_trash ORDER BY missing_since DESC LIMIT ?', limit);
}

/** Delete removed items now (Katalogvedlikehold / «Tøm papirkurv»). Files that came back are kept. */
export function emptyTrash(libraryId?: string) {
  const rows = all<{ media_source_id: string; library_id: string; path: string }>(
    libraryId ? 'SELECT * FROM media_trash WHERE library_id = ?' : 'SELECT * FROM media_trash',
    ...(libraryId ? [libraryId] : []),
  );
  let removed = 0;
  tx(() => {
    for (const r of rows) {
      if (fs.existsSync(r.path)) {
        run('DELETE FROM media_trash WHERE media_source_id = ?', r.media_source_id);
        continue;
      }
      run('DELETE FROM media_sources WHERE id = ?', r.media_source_id);
      run('DELETE FROM media_trash WHERE media_source_id = ?', r.media_source_id);
      removed++;
    }
    for (const lib of new Set(rows.map((r) => r.library_id))) removeEmptyItems(lib);
  });
  return removed;
}

export function removeEmptyItems(libraryId: string) {
  run(
    `DELETE FROM items WHERE library_id = ? AND type IN ('movie','episode') AND NOT EXISTS (SELECT 1 FROM media_sources ms WHERE ms.item_id = items.id)`,
    libraryId,
  );
  run(`DELETE FROM items WHERE library_id = ? AND type = 'season' AND NOT EXISTS (SELECT 1 FROM items c WHERE c.parent_id = items.id)`, libraryId);
  run(`DELETE FROM items WHERE library_id = ? AND type = 'show' AND NOT EXISTS (SELECT 1 FROM items c WHERE c.parent_id = items.id)`, libraryId);
}
