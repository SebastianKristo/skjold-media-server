/**
 * Jellyfin mode: maps the Skjold admin settings (Biblioteker › Innstillinger, Avspilling › Innstillinger, Planlagte
 * oppgaver) onto Jellyfin's configuration. Runs after settings are saved (onSettingsChange, debounced) and once when the
 * engine becomes ready. Uses only the shared client (client.ts); the other engine files are not touched.
 *
 *  /System/Configuration           MaxResumePct ← playedThresholdPct, LibraryMonitorDelay ← libraryMonitorDelaySec,
 *                                  PreferredMetadataLanguage / MetadataCountryCode ← metadataLanguage
 *  /System/Configuration/encoding  HardwareAccelerationType, VaapiDevice, QsvDevice, EnableHardwareEncoding, EnableTonemapping,
 *                                  TonemappingAlgorithm, EncodingThreadCount, EncoderPreset, H264Crf/H265Crf, TranscodingTempPath
 *                                  (bundled Jellyfin only – same file system), EnableThrottling = false (seeking)
 *  LibraryOptions (per library)    EnableRealtimeMonitor ← libraryAutoScan, EnableTrickplayImageExtraction /
 *                                  ExtractTrickplayImagesDuringLibraryScan ← trickplayMode, AutomaticallyAddToCollection ← autoCollections,
 *                                  EnableAutomaticSeriesGrouping = false (bundled Jellyfin; recursive refresh when it was on)
 *  User policy (Skjold users)      EnableVideoPlaybackTranscoding ← !disableVideoTranscoding
 *  ScheduledTasks triggers         RefreshLibrary ← libraryScanIntervalHours; trickplay / chapter images / media segments /
 *                                  cache + transcode cleanup / database optimisation run inside the maintenance window
 */
import fs from 'node:fs';
import path from 'node:path';
import { getSettings, onSettingsChange, type Settings } from '../../settings.js';
import { engineActive, engineState } from '../state.js';
import { jf } from './client.js';
import { recordAlert } from '../../admin/alerts.js';
import { x264For } from '../../admin/mediaSettings.js';

type Dto = Record<string, any>;

const HOUR_TICKS = 36_000_000_000;

export const SYNC_KEYS: (keyof Settings)[] = [
  'playedThresholdPct', 'libraryMonitorDelaySec', 'metadataLanguage', 'hwAccel', 'vaapiDevice', 'hwEncoding', 'hdrToneMapping', 'toneMapAlgorithm',
  'transcodeThreads', 'transcodeQuality', 'transcodeTempDir', 'libraryAutoScan', 'trickplayMode', 'autoCollections',
  'disableVideoTranscoding', 'libraryScanIntervalHours', 'maintenanceStartHour', 'maintenanceEndHour', 'cleanCacheWeekly', 'optimizeDbWeekly', 'engineMode',
];

export interface SyncResult {
  at: string | null;
  ok: boolean;
  error: string | null;
  applied: string[];
}
export const lastSync: SyncResult = { at: null, ok: false, error: null, applied: [] };

/** System configuration fields derived from the settings (pure – tested). */
export function systemConfigPatch(s: Settings): Dto {
  const [lang, country] = (s.metadataLanguage || 'nb-NO').split('-');
  return {
    MaxResumePct: s.playedThresholdPct,
    LibraryMonitorDelay: s.libraryMonitorDelaySec,
    PreferredMetadataLanguage: (lang || 'nb').toLowerCase(),
    MetadataCountryCode: (country || 'NO').toUpperCase(),
  };
}

/** The device the chosen hardware acceleration needs, when it is missing here (null when fine or not checkable). */
export function hwDeviceMissing(s: Settings, exists: (p: string) => boolean = fs.existsSync): string | null {
  if (s.hwAccel === 'vaapi' || s.hwAccel === 'qsv') {
    const dev = s.vaapiDevice || '/dev/dri/renderD128';
    return exists(dev) ? null : dev;
  }
  if (s.hwAccel === 'nvenc') return exists('/dev/nvidia0') ? null : '/dev/nvidia0';
  if (s.hwAccel === 'videotoolbox') return process.platform === 'darwin' ? null : 'VideoToolbox (bare macOS)';
  return null;
}

/** Encoding options derived from the settings (pure – tested). */
export function encodingPatch(s: Settings, managed: boolean): Dto {
  const x = x264For(s.transcodeQuality);
  const patch: Dto = {
    HardwareAccelerationType: s.hwAccel,
    VaapiDevice: s.vaapiDevice,
    QsvDevice: s.hwAccel === 'qsv' ? s.vaapiDevice : '',
    EnableHardwareEncoding: s.hwAccel !== 'none' && s.hwEncoding,
    EnableTonemapping: s.hdrToneMapping,
    TonemappingAlgorithm: s.toneMapAlgorithm,
    EncodingThreadCount: s.transcodeThreads > 0 ? s.transcodeThreads : -1,
    EncoderPreset: s.transcodeQuality === 'auto' ? 'auto' : x.preset,
    H264Crf: x.crf + 2, // Jellyfin's default 23 ≈ Skjold's 21 with veryfast
    H265Crf: x.crf + 7,
    // Never throttle in Jellyfin: Jellyfin itself turned throttling off on all servers (migration «DisableTranscodingThrottling»)
    // because a paused ffmpeg stalls players that seek or buffer ahead. throttleBufferSec only applies to builtin.
    EnableThrottling: false,
  };
  if (managed) patch.TranscodingTempPath = path.join(s.transcodeTempDir, 'jellyfin');
  return patch;
}

/**
 * LibraryOptions for one library (pure – tested). The bundled Jellyfin always has EnableAutomaticSeriesGrouping off:
 * with it on, Jellyfin 10.11 orphans a new show's seasons/episodes (series key changes after its first scan, see items.ts).
 * An external Jellyfin keeps the owner's choice there (items.ts heals affected shows).
 */
export function libraryOptionsPatch(o: Dto, s: Settings, managed: boolean): Dto {
  const next: Dto = {
    ...o,
    EnableRealtimeMonitor: s.libraryAutoScan,
    EnableTrickplayImageExtraction: s.trickplayMode !== 'never',
    ExtractTrickplayImagesDuringLibraryScan: s.trickplayMode === 'scheduledAndAdded',
    AutomaticallyAddToCollection: s.autoCollections,
  };
  if (managed) next.EnableAutomaticSeriesGrouping = false;
  return next;
}

const daily = (start: number, end: number) => ({
  Type: 'DailyTrigger',
  TimeOfDayTicks: start * HOUR_TICKS,
  MaxRuntimeTicks: (((end - start + 24) % 24) || 24) * HOUR_TICKS,
});
const weekly = (start: number, end: number) => ({ ...daily(start, end), Type: 'WeeklyTrigger', DayOfWeek: 'Sunday' });

/** Triggers for Jellyfin's scheduled tasks (by Key, falling back to the name). null = leave the task alone. */
export function triggersFor(task: { Key?: string; Name?: string }, s: Settings): Dto[] | null {
  const k = `${task.Key ?? ''} ${task.Name ?? ''}`.toLowerCase();
  const w = (fn: typeof daily) => fn(s.maintenanceStartHour, s.maintenanceEndHour);
  if (/refreshlibrary|scan media library/.test(k)) return s.libraryScanIntervalHours > 0 ? [{ Type: 'IntervalTrigger', IntervalTicks: s.libraryScanIntervalHours * HOUR_TICKS }] : [];
  if (/trickplay/.test(k)) return s.trickplayMode === 'never' ? [] : [w(daily)];
  if (/chapter/.test(k)) return [w(daily)];
  if (/segment/.test(k)) return [w(daily)];
  if (/deletecachefiles|clean cache|cache file/.test(k)) return s.cleanCacheWeekly ? [w(weekly)] : [];
  if (/transcod/.test(k)) return [w(daily)];
  if (/optimi[sz]e/.test(k)) return s.optimizeDbWeekly ? [w(weekly)] : [];
  return null;
}

async function syncNow(): Promise<SyncResult> {
  const s = getSettings();
  const applied: string[] = [];
  const errors: string[] = [];
  // Every step is independent: one failing step (e.g. a bad path) must never block the others.
  const step = async (label: string, fn: () => Promise<string | void>) => {
    try {
      applied.push((await fn()) || label);
    } catch (e: any) {
      errors.push(`${label}: ${String(e?.message ?? e)}`);
    }
  };

  await step('System/Configuration', async () => {
    const sys = await jf<Dto>('GET', '/System/Configuration');
    await jf('POST', '/System/Configuration', { body: { ...sys, ...systemConfigPatch(s) } });
  });

  await step('System/Configuration/encoding', async () => {
    const patch = encodingPatch(s, engineState.managed);
    // Bundled Jellyfin: hardware acceleration without the device in the container makes every transcode fail at once
    // (players only show a black picture). Fall back to software and say why instead.
    const device = hwDeviceMissing(s);
    if (engineState.managed && device) {
      patch.HardwareAccelerationType = 'none';
      patch.EnableHardwareEncoding = false;
      recordAlert('warning', 'ffmpeg', `Maskinvareakselerasjon (${s.hwAccel}) er slått av i Jellyfin: fant ikke ${device} i containeren. Legg til enheten i Docker/Unraid (Intel/AMD GPU: /dev/dri) eller velg «Ingen» under Transkoding.`);
    }
    if (patch.TranscodingTempPath) {
      try {
        fs.mkdirSync(patch.TranscodingTempPath, { recursive: true });
      } catch {
        delete patch.TranscodingTempPath; // keep Jellyfin's own default rather than failing
      }
    }
    const enc = await jf<Dto>('GET', '/System/Configuration/encoding');
    await jf('POST', '/System/Configuration/encoding', { body: { ...enc, ...patch } });
  });

  await step('LibraryOptions', async () => {
    const vfs = await jf<Dto[]>('GET', '/Library/VirtualFolders');
    let rekeyed = 0;
    for (const v of vfs) {
      const o = v.LibraryOptions ?? {};
      const next = libraryOptionsPatch(o, s, engineState.managed);
      if (JSON.stringify(next) === JSON.stringify(o)) continue;
      await jf('POST', '/Library/VirtualFolders/LibraryOptions', { body: { Id: v.ItemId, LibraryOptions: next } });
      if (o.EnableAutomaticSeriesGrouping && !next.EnableAutomaticSeriesGrouping) {
        // Grouping was on: realign the seasons'/episodes' SeriesPresentationUniqueKey with a recursive refresh
        await jf('POST', `/Items/${v.ItemId}/Refresh`, {
          query: { recursive: true, metadataRefreshMode: 'Default', imageRefreshMode: 'Default', replaceAllMetadata: false, replaceAllImages: false },
        });
        rekeyed++;
      }
    }
    return `LibraryOptions (${vfs.length}${rekeyed ? `, ${rekeyed} uten seriegruppering` : ''})`;
  });

  await step('brukerpolicy', async () => {
    const { mappedUsers } = await import('./users.js');
    const ids = new Set(mappedUsers().map((m: Dto) => m.jf_user_id));
    const users = await jf<Dto[]>('GET', '/Users');
    let n = 0;
    for (const u of users) {
      if (!ids.has(u.Id) || !u.Policy) continue;
      const want = !s.disableVideoTranscoding;
      if (u.Policy.EnableVideoPlaybackTranscoding === want) continue;
      await jf('POST', `/Users/${u.Id}/Policy`, { body: { ...u.Policy, EnableVideoPlaybackTranscoding: want } });
      n++;
    }
    return `brukerpolicy (${n})`;
  });

  await step('planlagte oppgaver', async () => {
    const tasks = await jf<Dto[]>('GET', '/ScheduledTasks', { query: { isHidden: false } });
    let t = 0;
    for (const task of tasks) {
      const triggers = triggersFor(task, s);
      if (!triggers) continue;
      const cur = (task.Triggers ?? []).map((x: Dto) => ({ Type: x.Type, TimeOfDayTicks: x.TimeOfDayTicks, IntervalTicks: x.IntervalTicks, DayOfWeek: x.DayOfWeek, MaxRuntimeTicks: x.MaxRuntimeTicks }));
      const norm = (a: Dto[]) => JSON.stringify(a.map((x) => Object.fromEntries(Object.entries(x).filter(([, v]) => v !== undefined && v !== null))));
      if (norm(cur) === norm(triggers)) continue;
      await jf('POST', `/ScheduledTasks/${task.Id}/Triggers`, { body: triggers });
      t++;
    }
    return `planlagte oppgaver (${t})`;
  });

  const error = errors.length ? errors.join(' · ') : null;
  Object.assign(lastSync, { at: new Date().toISOString(), ok: !error, error, applied });
  if (error) {
    try {
      recordAlert('error', 'jellyfin', `Kunne ikke overføre innstillinger til Jellyfin: ${error}`);
    } catch {
      /* never let alerting break the sync */
    }
  }
  return { ...lastSync };
}

let timer: NodeJS.Timeout | null = null;
let chain: Promise<unknown> = Promise.resolve();

/** Debounced sync (no-op unless the Jellyfin engine is active and ready). */
export function scheduleJellyfinSync(delayMs = 1000): void {
  if (timer) clearTimeout(timer);
  timer = setTimeout(() => {
    timer = null;
    if (!engineActive() || !engineState.ready) return;
    chain = chain.then(syncNow, syncNow);
  }, delayMs);
}

export async function syncJellyfinSettingsNow() {
  if (!engineActive() || !engineState.ready) return { ...lastSync, ok: false, error: 'Medie-motoren (Jellyfin) er ikke aktiv' };
  chain = chain.then(syncNow, syncNow);
  await chain;
  return { ...lastSync };
}

let started = false;
export function startJellyfinSettingsSync() {
  if (started) return;
  started = true;
  onSettingsChange((changed) => {
    if (changed.some((k) => SYNC_KEYS.includes(k))) scheduleJellyfinSync();
  });
  // Once each time the engine (re)becomes ready
  let wasReady = false;
  setInterval(() => {
    const ready = engineActive() && engineState.ready;
    if (ready && !wasReady) scheduleJellyfinSync(3000);
    wasReady = ready;
  }, 10_000).unref();
}

async function tasksMatching(re: RegExp) {
  const tasks = await jf<Dto[]>('GET', '/ScheduledTasks', { query: { isHidden: false } });
  return tasks.filter((t) => re.test(`${t.Key ?? ''} ${t.Name ?? ''}`));
}

/** Planlagte oppgaver › Oppdater metadata in Jellyfin mode. */
export async function jellyfinRefreshLibraries() {
  await jf('POST', '/Library/Refresh');
}

/** Planlagte oppgaver › Analyser media in Jellyfin mode: start trickplay / segment / keyframe tasks. */
export async function jellyfinAnalyze(): Promise<string[]> {
  const s = getSettings();
  const re = s.trickplayMode === 'never' ? /segment|keyframe/i : /trickplay|segment|keyframe/i;
  const started: string[] = [];
  for (const t of await tasksMatching(re)) {
    if (t.State === 'Running') continue;
    await jf('POST', `/ScheduledTasks/Running/${t.Id}`).catch(() => undefined);
    started.push(t.Name ?? t.Key);
  }
  // Skjold's own intro/credits detection (analysis.ts) for seasons not analysed yet
  const { queueSeasonScan } = await import('./analysis.js');
  const seasons = await queueSeasonScan('scheduled').catch(() => 0);
  if (seasons) started.push(`Intro/rulletekst (${seasons} sesonger)`);
  return started;
}

/** Library monitor status per Jellyfin library (Biblioteker table). */
export async function jellyfinLibraryStatus(): Promise<{ id: string; name: string; monitor: boolean; trickplay: boolean; collections: boolean; refreshStatus: string | null; locations: string[] }[]> {
  const vfs = await jf<Dto[]>('GET', '/Library/VirtualFolders');
  return vfs.map((v) => ({
    id: v.ItemId, name: v.Name, monitor: !!v.LibraryOptions?.EnableRealtimeMonitor, trickplay: !!v.LibraryOptions?.EnableTrickplayImageExtraction,
    collections: !!v.LibraryOptions?.AutomaticallyAddToCollection, refreshStatus: v.RefreshStatus ?? null, locations: v.Locations ?? [],
  }));
}
