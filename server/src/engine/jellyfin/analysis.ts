/**
 * Jellyfin mode: «Hopp over intro» and trickplay without the owner doing anything.
 *
 * Intro / credits markers: Jellyfin 10.11 only has media segments when a segment-provider plugin (e.g. Intro Skipper)
 * is installed – out of the box there is nothing to skip. The bundled Jellyfin sees the same files as Skjold (same
 * container), so Skjold runs its own detector (segments/detect.ts: chapter names + Chromaprint audio fingerprints
 * compared between neighbouring episodes, exactly as in builtin mode) per season and stores the result in
 * jf_segments (source 'detected' / 'chapter'). items.ts segmentsFor() merges them under Jellyfin's own segments.
 *
 *  - A poller finds new or changed seasons (episode ids + file sizes + marker kinds → signature in jf_segment_scans)
 *    and queues them on Skjold's «segments» queue (one at a time) – «… og når media legges til».
 *  - «Analyser media» (Planlagte oppgaver) queues every season not analysed yet – «planlagt oppgave».
 *  - Results from builtin mode (same file paths) are reused, so a server that switched engine keeps its markers.
 *  - Items with a manual Skjold override (jf_segment_overrides) are never touched.
 *
 * Trickplay: Jellyfin makes trickplay during library scans only for items it scans from then on; for libraries that
 * already existed (switch from builtin, older libraries) «Generate Trickplay Images» is started once (Jellyfin runs it
 * at below-normal priority with one thread).
 */
import fs from 'node:fs';
import crypto from 'node:crypto';
import { all, get, run, tx } from '../../db.js';
import { getSettings, onSettingsChange } from '../../settings.js';
import { enqueue } from '../../tasks.js';
import { newId, now } from '../../util/misc.js';
import { engineActive, engineState } from '../state.js';
import { jf, seconds } from './client.js';
import type { Dto } from './map.js';
import {
  detectEpisodes, computeFingerprint, packFingerprint, unpackFingerprint, type Ep, type DetectedSegment,
} from '../../segments/detect.js';
import type { Chapter } from '../../library/probe.js';
import './store.js';

type Kinds = { intro: boolean; credits: boolean };

interface EpisodeRef {
  id: string;
  seasonId: string;
  seriesId: string | null;
  seriesName: string;
  label: string;
  index: number;
  season: number;
  path: string | null;
}

/** Marker kinds for automatic detection of new media and for «Analyser media» (pure – tested). */
export function markerKinds(s: { introMarkersMode: string; creditsMarkersMode: string; segmentDetection?: boolean }, trigger: 'added' | 'scheduled'): Kinds {
  if (s.segmentDetection === false) return { intro: false, credits: false };
  const on = (m: string) => (trigger === 'added' ? m === 'scheduledAndAdded' : m !== 'never');
  return { intro: on(s.introMarkersMode), credits: on(s.creditsMarkersMode) };
}

/** Signature of a season for the given kinds: changes when episodes are added/replaced or the kinds change (pure – tested). */
export function seasonSignature(eps: { id: string; size: number }[], kinds: Kinds): string {
  const body = [...eps].sort((a, b) => a.id.localeCompare(b.id)).map((e) => `${e.id}:${e.size}`).join(',');
  return `${kinds.intro ? 'i' : ''}${kinds.credits ? 'c' : ''}|${crypto.createHash('sha1').update(body).digest('hex')}`;
}

/** Jellyfin chapters (StartPositionTicks + Name) → Skjold chapters with end times (pure – tested). */
export function chaptersOf(list: Dto[] | null | undefined, duration: number): Chapter[] {
  const cs = (list ?? [])
    .map((c) => ({ start: seconds(c.StartPositionTicks ?? 0), title: typeof c.Name === 'string' ? c.Name : null }))
    .sort((a, b) => a.start - b.start);
  return cs.map((c, i) => ({ start: c.start, end: i + 1 < cs.length ? cs[i + 1]!.start : duration, title: c.title }));
}

const fileSize = (p: string | null) => {
  try {
    return p ? fs.statSync(p).size : -1;
  } catch {
    return -1;
  }
};

/** All episodes (light fields), grouped by season and sorted by episode number. */
async function listSeasons(): Promise<Map<string, EpisodeRef[]>> {
  const out = new Map<string, EpisodeRef[]>();
  const pageSize = 1000;
  for (let start = 0; ; start += pageSize) {
    const r = await jf<{ Items: Dto[]; TotalRecordCount: number }>('GET', '/Items', {
      query: {
        recursive: true, includeItemTypes: 'Episode', fields: 'Path', enableImages: false, enableUserData: false,
        isMissing: false, startIndex: start, limit: pageSize, sortBy: 'SortName',
      },
      timeoutMs: 120_000,
    });
    for (const d of r.Items ?? []) {
      if (d.LocationType === 'Virtual' || !d.Path) continue;
      const seasonId = d.SeasonId ?? d.ParentId;
      if (!seasonId) continue;
      const list = out.get(seasonId) ?? [];
      list.push({
        id: d.Id, seasonId, seriesId: d.SeriesId ?? null, seriesName: d.SeriesName ?? '', index: d.IndexNumber ?? 9999, season: d.ParentIndexNumber ?? 0, path: d.Path,
        label: `${d.SeriesName ?? ''} ${d.SeasonName ?? (d.ParentIndexNumber != null ? `Sesong ${d.ParentIndexNumber}` : '')}`.trim(),
      });
      out.set(seasonId, list);
    }
    if (!r.Items?.length || start + pageSize >= (r.TotalRecordCount ?? 0)) break;
  }
  for (const list of out.values()) list.sort((a, b) => a.index - b.index);
  return out;
}

/** Fingerprint cache for Jellyfin media sources (invalidated when the file size changes). */
function fingerprintFn(sizes: Map<string, number>) {
  return async (ep: Ep, region: 'start' | 'end') => {
    const size = sizes.get(ep.sourceId) ?? -1;
    const c = get<{ data: Uint8Array; region_start: number; file_size: number }>(
      'SELECT data, region_start, file_size FROM jf_fingerprints WHERE media_source_id = ? AND region = ?', ep.sourceId, region,
    );
    if (c && c.file_size === size) return { data: unpackFingerprint(c.data), start: c.region_start };
    const fp = await computeFingerprint(ep, region);
    run(
      'INSERT OR REPLACE INTO jf_fingerprints (media_source_id, region, region_start, file_size, data, created_at) VALUES (?, ?, ?, ?, ?, ?)',
      ep.sourceId, region, fp.start, size, packFingerprint(fp.data), now(),
    );
    return fp;
  };
}

/** Segments builtin mode already found for the same file (switch builtin → Jellyfin). */
function builtinSegments(filePath: string): { segs: DetectedSegment[]; manual: boolean; analysed: Set<'start' | 'end'> } | null {
  try {
    const src = get<{ id: string; item_id: string }>('SELECT id, item_id FROM media_sources WHERE path = ? LIMIT 1', filePath);
    if (!src) return null;
    const segs = all<{ type: string; start: number; end: number; source: string }>('SELECT type, start, "end", source FROM segments WHERE item_id = ?', src.item_id);
    const analysed = new Set(all<{ region: 'start' | 'end' }>('SELECT region FROM fingerprints WHERE media_source_id = ?', src.id).map((r) => r.region));
    return {
      segs: segs.map((s) => ({ type: s.type as DetectedSegment['type'], start: s.start, end: s.end, source: s.source === 'chapter' ? 'chapter' : 'detected' })),
      manual: segs.some((s) => s.source === 'manual'),
      analysed,
    };
  } catch {
    return null;
  }
}

function saveSeason(results: Map<string, DetectedSegment[]>, kinds: Kinds) {
  const types = ['recap', 'preview', ...(kinds.intro ? ['intro'] : []), ...(kinds.credits ? ['credits'] : [])];
  tx(() => {
    for (const [itemId, segs] of results) {
      if (get('SELECT 1 FROM jf_segment_overrides WHERE item_id = ?', itemId)) continue; // manual wins
      run(`DELETE FROM jf_segments WHERE item_id = ? AND source <> 'manual' AND type IN (${types.map(() => '?').join(',')})`, itemId, ...types);
      const seen = new Set<string>();
      for (const s of segs) {
        if (seen.has(s.type) || !types.includes(s.type)) continue;
        seen.add(s.type);
        run(
          'INSERT INTO jf_segments (item_id, id, type, start, "end", created_at, source) VALUES (?, ?, ?, ?, ?, ?, ?)',
          itemId, newId(), s.type, Math.round(s.start * 100) / 100, Math.round(s.end * 100) / 100, now(), s.source === 'chapter' ? 'chapter' : 'detected',
        );
      }
    }
  });
}

/** Detect intro / credits for one season of Jellyfin episodes and store them as Skjold segments. */
export async function detectJellyfinSeason(refs: EpisodeRef[], kinds: Kinds, progress: (p: number) => void = () => {}) {
  if (!refs.length || (!kinds.intro && !kinds.credits)) return { episodes: 0 };
  const r = await jf<{ Items: Dto[] }>('GET', '/Items', {
    query: { ids: refs.map((e) => e.id), fields: 'Path,MediaSources,Chapters', enableImages: false, enableUserData: false },
    timeoutMs: 60_000,
  });
  const order = new Map(refs.map((e, i) => [e.id, i]));
  const sizes = new Map<string, number>();
  const eps: Ep[] = [];
  for (const d of (r.Items ?? []).sort((a, b) => (order.get(a.Id) ?? 0) - (order.get(b.Id) ?? 0))) {
    const ms = d.MediaSources?.[0];
    const file = ms?.Path ?? d.Path;
    const duration = seconds(ms?.RunTimeTicks ?? d.RunTimeTicks);
    // Only files Skjold can read itself (bundled Jellyfin: same file system; external Jellyfin: only shared mounts)
    if (!file || !fs.existsSync(file) || duration <= 120) continue;
    sizes.set(ms?.Id ?? d.Id, fileSize(file));
    eps.push({ id: d.Id, sourceId: ms?.Id ?? d.Id, path: file, duration, chapters: chaptersOf(d.Chapters, duration) });
  }
  // Builtin mode analysed these files already: reuse its markers (manual ones stay manual) instead of analysing again
  const imported = new Map<string, DetectedSegment[]>();
  let needDetection = false;
  for (const e of eps) {
    const b = builtinSegments(e.path);
    if (b?.manual && !get('SELECT 1 FROM jf_segment_overrides WHERE item_id = ?', e.id)) {
      tx(() => {
        run('DELETE FROM jf_segments WHERE item_id = ?', e.id);
        for (const s of b.segs) run('INSERT INTO jf_segments (item_id, id, type, start, "end", created_at, source) VALUES (?, ?, ?, ?, ?, ?, ?)', e.id, newId(), s.type, s.start, s.end, now(), 'manual');
        run('INSERT INTO jf_segment_overrides (item_id, updated_at) VALUES (?, ?) ON CONFLICT(item_id) DO NOTHING', e.id, now());
      });
      continue;
    }
    const done = b && (!kinds.intro || b.analysed.has('start')) && (!kinds.credits || b.analysed.has('end'));
    if (done) imported.set(e.id, b!.segs);
    else needDetection = true;
  }
  const results = needDetection ? await detectEpisodes(eps, kinds, fingerprintFn(sizes), progress) : imported;
  saveSeason(results, kinds);
  return { episodes: eps.length, found: [...results.values()].reduce((n, s) => n + s.filter((x) => x.type === 'intro' || x.type === 'credits').length, 0) };
}

// ---------- Queueing ----------

let scanning: Promise<number> | null = null;
let lastProbe = '';
/** Seasons whose analysis failed (signature → time): not retried for a few hours unless they change. */
const failed = new Map<string, number>();

/**
 * Queue detection for every season whose signature changed – one background task «Finner intro/rulletekst» that works
 * through them one season at a time. Returns the number of seasons queued.
 */
export function queueSeasonScan(trigger: 'added' | 'scheduled' = 'added'): Promise<number> {
  if (scanning) return scanning;
  scanning = (async () => {
    if (!engineActive() || !engineState.ready) return 0;
    const kinds = markerKinds(getSettings(), trigger);
    if (!kinds.intro && !kinds.credits) return 0;
    const seasons = await listSeasons();
    const known = new Map(all<{ season_id: string; signature: string }>('SELECT season_id, signature FROM jf_segment_scans').map((r) => [r.season_id, r.signature]));
    const todo: { seasonId: string; refs: EpisodeRef[]; sig: string }[] = [];
    for (const [seasonId, refs] of seasons) {
      const sig = seasonSignature(refs.map((e) => ({ id: e.id, size: fileSize(e.path) })), kinds);
      if (known.get(seasonId) !== sig && Date.now() - (failed.get(`${seasonId}:${sig}`) ?? 0) > 6 * 3600_000) todo.push({ seasonId, refs, sig });
    }
    if (!todo.length) return 0;
    enqueue('segments', 'segments', `Finner intro/rulletekst (${todo.length} ${todo.length === 1 ? 'sesong' : 'sesonger'})`, async (progress) => {
      try {
        for (const [i, t] of todo.entries()) {
          progress(i / todo.length, `Finner intro/rulletekst: ${t.refs[0]!.label} (${i + 1}/${todo.length})`);
          try {
            await detectJellyfinSeason(t.refs, kinds, (p) => progress((i + p) / todo.length));
            run(
              'INSERT INTO jf_segment_scans (season_id, signature, scanned_at) VALUES (?, ?, ?) ON CONFLICT(season_id) DO UPDATE SET signature = excluded.signature, scanned_at = excluded.scanned_at',
              t.seasonId, t.sig, now(),
            );
          } catch (e: any) {
            failed.set(`${t.seasonId}:${t.sig}`, Date.now());
            console.warn(`[engine] markører for ${t.refs[0]!.label}: ${e?.message ?? e}`);
          }
        }
      } finally {
        lastProbe = ''; // seasons added while this ran are picked up by the next probe
      }
    }, 'jfseg-scan');
    return todo.length;
  })().finally(() => (scanning = null));
  return scanning;
}

/** Queue detection for the given items' seasons right away (detail page «Analyser»), ignoring earlier results. */
export async function queueSeasonsOf(itemIds: string[]) {
  const kinds = markerKinds(getSettings(), 'scheduled');
  if (!kinds.intro && !kinds.credits) return 0;
  const seasons = await listSeasons();
  const want = new Set(itemIds);
  let n = 0;
  for (const [seasonId, refs] of seasons) {
    if (!want.has(seasonId) && !refs.some((e) => want.has(e.id))) continue;
    run('DELETE FROM jf_segment_scans WHERE season_id = ?', seasonId);
    run(`DELETE FROM jf_fingerprints WHERE media_source_id IN (${refs.map(() => '?').join(',')})`, ...refs.map((e) => e.id));
    n++;
    enqueue('segments', 'segments', `Finner intro/rulletekst: ${refs[0]!.label}`, async (p) => {
      await detectJellyfinSeason(refs, kinds, p);
      const sig = seasonSignature(refs.map((e) => ({ id: e.id, size: fileSize(e.path) })), markerKinds(getSettings(), 'added'));
      run('INSERT INTO jf_segment_scans (season_id, signature, scanned_at) VALUES (?, ?, ?) ON CONFLICT(season_id) DO UPDATE SET signature = excluded.signature, scanned_at = excluded.scanned_at', seasonId, sig, now());
    }, `jfseg:${seasonId}`);
  }
  return n;
}

/** «Hopp-over-markører» coverage per show (Biblioteker › Innstillinger), same shape as builtin. */
export async function markerCoverage() {
  const seasons = await listSeasons();
  const intro = new Set(all<{ item_id: string }>("SELECT DISTINCT item_id FROM jf_segments WHERE type = 'intro'").map((r) => r.item_id));
  const credits = new Set(all<{ item_id: string }>("SELECT DISTINCT item_id FROM jf_segments WHERE type = 'credits'").map((r) => r.item_id));
  const manual = new Set(all<{ item_id: string }>('SELECT item_id FROM jf_segment_overrides').map((r) => r.item_id));
  const scanned = new Set(all<{ season_id: string }>('SELECT season_id FROM jf_segment_scans').map((r) => r.season_id));
  const shows = new Map<string, { id: string; title: string; episodes: number; intro: number; credits: number; manual: number; analysed: number }>();
  for (const [seasonId, refs] of seasons) {
    for (const e of refs) {
      if (!e.seriesId) continue;
      const sh = shows.get(e.seriesId) ?? { id: e.seriesId, title: e.seriesName, episodes: 0, intro: 0, credits: 0, manual: 0, analysed: 0 };
      sh.episodes++;
      if (intro.has(e.id)) sh.intro++;
      if (credits.has(e.id)) sh.credits++;
      if (manual.has(e.id)) sh.manual++;
      if (scanned.has(seasonId)) sh.analysed++;
      shows.set(e.seriesId, sh);
    }
  }
  return [...shows.values()].sort((a, b) => a.title.localeCompare(b.title, 'nb'));
}

// ---------- Trickplay for existing libraries ----------

const state = (key: string) => get<{ value: string }>('SELECT value FROM jf_state WHERE key = ?', key)?.value ?? null;
const setState = (key: string, value: string) =>
  run('INSERT INTO jf_state (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value', key, value);

/** Start Jellyfin's «Generate Trickplay Images» once per Jellyfin server (existing / migrated libraries). */
export async function kickTrickplayOnce() {
  if (getSettings().trickplayMode === 'never') return false;
  const key = `trickplay-kick:${engineState.serverId ?? ''}`;
  if (state(key)) return false;
  const tasks = await jf<Dto[]>('GET', '/ScheduledTasks', { query: { isHidden: false } });
  const t = tasks.find((x) => x.Key === 'RefreshTrickplayImages') ?? tasks.find((x) => /trickplay/i.test(`${x.Key} ${x.Name}`));
  if (!t) return false;
  if (t.State !== 'Running') await jf('POST', `/ScheduledTasks/Running/${t.Id}`);
  setState(key, now());
  console.log('[engine] trickplay: startet «Generate Trickplay Images» én gang for eksisterende biblioteker');
  return true;
}

// ---------- Lifecycle ----------

let started = false;
let lastProbeAt = 0;
let lastFull = 0;
const PROBE_MS = Number(process.env.SKJOLD_SEGMENT_PROBE_MS || 60_000);
const FULL_MS = 6 * 3600_000;

/** Cheap check every minute: newest episode / episode count changed (and no library scan running) → look for new seasons. */
async function probe() {
  if (!engineActive() || !engineState.ready) return;
  const kinds = markerKinds(getSettings(), 'added');
  if (!kinds.intro && !kinds.credits) return;
  const vfs = await jf<Dto[]>('GET', '/Library/VirtualFolders');
  if (vfs.some((v) => v.RefreshStatus && v.RefreshStatus !== 'Idle')) return; // wait until Jellyfin's scan is done
  const r = await jf<{ Items: Dto[]; TotalRecordCount: number }>('GET', '/Items', {
    query: { recursive: true, includeItemTypes: 'Episode', sortBy: 'DateCreated', sortOrder: 'Descending', limit: 1, enableImages: false, enableUserData: false, enableTotalRecordCount: true },
  });
  const key = `${r.TotalRecordCount}:${r.Items?.[0]?.Id ?? ''}`;
  const since = new Date(lastProbeAt - 10_000).toISOString();
  const probedAt = Date.now();
  // Replaced files keep their item id – Jellyfin saves the item again when it notices the change
  const changed = key === lastProbe && lastProbeAt
    ? (await jf<{ TotalRecordCount: number }>('GET', '/Items', {
        query: { recursive: true, includeItemTypes: 'Episode', minDateLastSaved: since, limit: 0, enableTotalRecordCount: true, enableImages: false },
      })).TotalRecordCount > 0
    : true;
  lastProbeAt = probedAt;
  if (!changed && Date.now() - lastFull < FULL_MS) return;
  lastProbe = key;
  lastFull = Date.now();
  const n = await queueSeasonScan('added');
  if (n) console.log(`[engine] markører: ${n} sesong(er) i kø for intro/rulletekst`);
}

/** Called each time the engine becomes ready. */
export function startJellyfinAnalysis() {
  lastProbe = '';
  // Trickplay kick after Jellyfin had time to start up (its own startup scan runs first)
  setTimeout(() => void kickTrickplayOnce().catch((e) => console.warn(`[engine] trickplay: ${e?.message ?? e}`)), 60_000).unref();
  if (started) return;
  started = true;
  const tick = () => void probe().catch((e) => console.warn(`[engine] markører: ${e?.message ?? e}`));
  setTimeout(tick, 15_000).unref();
  setInterval(tick, PROBE_MS).unref();
  onSettingsChange((changed) => {
    if (changed.some((k) => k === 'introMarkersMode' || k === 'creditsMarkersMode' || k === 'segmentDetection')) {
      lastProbe = '';
      tick();
    }
  });
}
