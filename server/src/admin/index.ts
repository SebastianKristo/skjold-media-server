/** Start-up of the admin features (called from index.ts after the server listens). */
import fs from 'node:fs';
import path from 'node:path';
import { db, get } from '../db.js';
import { paths } from '../config.js';
import { getSettings, onSettingsChange, updateSettings } from '../settings.js';
import { onTaskFailed, setQueueConcurrency, enqueue } from '../tasks.js';
import { engineActive, engineState } from '../engine/state.js';
import { recordAlert } from './alerts.js';
import { captureConsole } from './logbuf.js';
import { detectCapabilities } from './capabilities.js';
import { startMaintenance } from './maintenance.js';
import { startMetrics } from './metrics.js';
import { liveSessions } from './history.js';
import { DEFAULT_DOWNLOADS_DIR } from './mediaSettings.js';
import { startJellyfinSettingsSync } from '../engine/jellyfin/settingsSync.js';

export function applyDbCache() {
  const mb = getSettings().dbCacheSizeMB || 16;
  db.exec(`PRAGMA cache_size = -${Math.round(mb * 1024)}`);
}

/** Offline files live in «Mappe for nedlastinger»; both engines read paths.downloads when they need a file. */
function applyDownloadsDir(move: boolean) {
  const next = getSettings().downloadsDir || DEFAULT_DOWNLOADS_DIR;
  const prev = paths.downloads;
  if (next === prev) return;
  fs.mkdirSync(next, { recursive: true });
  (paths as { downloads: string }).downloads = next;
  if (!move) return;
  enqueue('maintenance', 'maintenance', 'Flytter nedlastingsfiler', async (progress) => {
    const files = fs.existsSync(prev) ? fs.readdirSync(prev).filter((f) => f.endsWith('.mp4')) : [];
    for (const [i, f] of files.entries()) {
      const from = path.join(prev, f);
      const to = path.join(next, f);
      if (fs.existsSync(to)) continue;
      try {
        fs.renameSync(from, to);
      } catch {
        await fs.promises.copyFile(from, to);
        await fs.promises.rm(from, { force: true });
      }
      progress((i + 1) / files.length);
    }
  });
}

let started = false;
export function startAdmin() {
  if (started) return;
  started = true;
  captureConsole();
  void detectCapabilities();
  applyDbCache();
  applyDownloadsDir(false);

  // Marker modes replace the old on/off switch: keep «av» for servers that had it switched off
  if (!get("SELECT 1 FROM settings WHERE key = 'introMarkersMode'") && getSettings().segmentDetection === false) {
    updateSettings({ introMarkersMode: 'never', creditsMarkersMode: 'never' });
  }

  setQueueConcurrency('downloads', () => getSettings().maxBackgroundTranscodes || 1);

  onSettingsChange((changed) => {
    if (changed.includes('dbCacheSizeMB')) applyDbCache();
    if (changed.includes('downloadsDir')) applyDownloadsDir(true);
    if (changed.includes('introMarkersMode') || changed.includes('creditsMarkersMode')) {
      const s = getSettings();
      const on = s.introMarkersMode !== 'never' || s.creditsMarkersMode !== 'never';
      if (s.segmentDetection !== on) updateSettings({ segmentDetection: on });
    }
    if (changed.includes('cloudLastError')) {
      const e = getSettings().cloudLastError;
      if (e) recordAlert('error', 'cloud', `Skjold Cloud: ${e}`);
    }
  });

  onTaskFailed((task, e) => {
    const msg = String((e as Error)?.message ?? e).slice(0, 300);
    recordAlert('error', task.type === 'scan' ? 'scan' : task.type === 'metadata' ? 'metadata' : 'task', `${task.title}: ${msg}`, { taskId: task.id, type: task.type });
  });

  // Jellyfin errors → Varsler (on change)
  let lastEngineError: string | null = null;
  setInterval(() => {
    const err = engineActive() ? engineState.error : null;
    if (err && err !== lastEngineError) recordAlert('error', 'jellyfin', `Medie-motoren: ${err}`);
    lastEngineError = err;
  }, 15_000).unref();

  startMetrics(() => {
    const live = liveSessions();
    return { sessions: live.length, transcodes: live.filter((s) => s.method === 'transcode').length };
  });
  startMaintenance();
  startJellyfinSettingsSync();
}
