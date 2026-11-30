import { all, get, run, json, tx } from '../db.js';
import { enqueue } from '../tasks.js';
import { newId, now } from '../util/misc.js';
import { getSettings } from '../settings.js';
import { fingerprint, findSharedRegion, type SharedRegion } from './fingerprint.js';
import type { Chapter } from '../library/probe.js';

/** An episode for detection (builtin item or Jellyfin item – ids are only used as keys). */
export interface Ep {
  id: string;
  sourceId: string;
  path: string;
  duration: number;
  chapters: Chapter[];
}

const INTRO_MAX_REGION = 600; // seconds analysed from the start
const CREDITS_REGION = 360; // seconds analysed at the end

export type SegType = 'intro' | 'credits' | 'recap' | 'preview';
export type DetectedSegment = { type: SegType; start: number; end: number; source: string };
export type FingerprintFn = (ep: Ep, region: 'start' | 'end') => Promise<{ data: Uint32Array; start: number }>;

export function chapterSegments(chapters: Chapter[], duration: number): { type: SegType; start: number; end: number }[] {
  const out: { type: SegType; start: number; end: number }[] = [];
  for (const c of chapters) {
    const t = (c.title ?? '').toLowerCase().trim();
    if (!t) continue;
    let type: SegType | null = null;
    if (/^(intro|opening|op|title sequence|opening credits|åpning|vorspann)$/.test(t) || /\bopening\b|\bintro\b/.test(t)) type = 'intro';
    else if (/(end ?credits|credits|ending|^ed$|closing|rulletekst|abspann)/.test(t)) type = 'credits';
    else if (/(recap|previously|tidligere|forrige gang)/.test(t)) type = 'recap';
    else if (/(preview|next time|neste gang|trailer)/.test(t)) type = 'preview';
    if (type && c.end > c.start) out.push({ type, start: c.start, end: type === 'credits' && duration - c.end < 5 ? duration : c.end });
  }
  return out;
}

/** Packs / unpacks a fingerprint for the database (little-endian uint32). */
export function packFingerprint(data: Uint32Array): Buffer {
  const buf = Buffer.alloc(data.length * 4);
  data.forEach((v, i) => buf.writeUInt32LE(v, i * 4));
  return buf;
}
export function unpackFingerprint(data: Uint8Array): Uint32Array {
  const buf = Buffer.from(data);
  const arr = new Uint32Array(buf.length / 4);
  for (let i = 0; i < arr.length; i++) arr[i] = buf.readUInt32LE(i * 4);
  return arr;
}

/** Fingerprint of the analysed region at the start (intro) or end (credits) of an episode – no caching. */
export async function computeFingerprint(ep: Ep, region: 'start' | 'end'): Promise<{ data: Uint32Array; start: number }> {
  let start = 0;
  let dur: number;
  if (region === 'start') {
    dur = Math.min(INTRO_MAX_REGION, ep.duration * 0.25);
  } else {
    dur = Math.min(CREDITS_REGION, ep.duration * 0.25);
    start = Math.max(0, ep.duration - dur);
  }
  return { data: await fingerprint(ep.path, start, dur), start };
}

async function getFingerprint(ep: Ep, region: 'start' | 'end'): Promise<{ data: Uint32Array; start: number }> {
  const cached = get<{ data: Uint8Array; region_start: number }>(
    'SELECT data, region_start FROM fingerprints WHERE media_source_id = ? AND region = ?',
    ep.sourceId, region,
  );
  if (cached) return { data: unpackFingerprint(cached.data), start: cached.region_start };
  const { data, start } = await computeFingerprint(ep, region);
  run(
    'INSERT OR REPLACE INTO fingerprints (media_source_id, region, region_start, data, created_at) VALUES (?, ?, ?, ?, ?)',
    ep.sourceId, region, start, packFingerprint(data), now(),
  );
  return { data, start };
}

function saveDetected(itemId: string, segs: { type: SegType; start: number; end: number; source: string }[], kinds = { intro: true, credits: true }) {
  tx(() => {
    // Only replace the kinds that were analysed (intro-only detection keeps existing credits markers)
    const types = ['recap', 'preview', ...(kinds.intro ? ['intro'] : []), ...(kinds.credits ? ['credits'] : [])];
    run(`DELETE FROM segments WHERE item_id = ? AND source IN ('detected','chapter') AND type IN (${types.map(() => '?').join(',')})`, itemId, ...types);
    const manualTypes = new Set(all<{ type: string }>("SELECT type FROM segments WHERE item_id = ? AND source = 'manual'", itemId).map((r) => r.type));
    const seen = new Set<string>();
    for (const s of segs) {
      if (manualTypes.has(s.type) || seen.has(s.type)) continue;
      seen.add(s.type);
      run('INSERT INTO segments (id, item_id, type, start, "end", source, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
        newId(), itemId, s.type, Math.round(s.start * 100) / 100, Math.round(s.end * 100) / 100, s.source, now());
    }
  });
}

function episodesOfSeason(seasonId: string): Ep[] {
  return all<{ id: string; sid: string; path: string; duration: number; chapters: string }>(
    `SELECT i.id, ms.id AS sid, ms.path, ms.duration, ms.chapters FROM items i
     JOIN media_sources ms ON ms.id = (SELECT id FROM media_sources WHERE item_id = i.id ORDER BY size DESC LIMIT 1)
     WHERE i.season_id = ? AND i.type = 'episode' ORDER BY i.episode_number`,
    seasonId,
  ).map((r) => ({ id: r.id, sourceId: r.sid, path: r.path, duration: r.duration, chapters: json<Chapter[]>(r.chapters, []) }));
}

/**
 * Shared-region detection for the episodes of one season (sorted by episode number): chapter names first, then intros
 * (start region) and credits (end region) found by comparing audio fingerprints with neighbouring episodes.
 * Used by builtin (detectSeason) and by the Jellyfin engine (engine/jellyfin/segments.ts).
 */
export async function detectEpisodes(
  eps: Ep[],
  kinds: { intro: boolean; credits: boolean },
  getFp: FingerprintFn,
  progress: (p: number) => void = () => {},
): Promise<Map<string, DetectedSegment[]>> {
  const results = new Map<string, DetectedSegment[]>();
  for (const e of eps) results.set(e.id, chapterSegments(e.chapters, e.duration).map((s) => ({ ...s, source: 'chapter' })));

  if (eps.length >= 2) {
    const pairCache = new Map<string, SharedRegion | null>();
    const compare = async (i: number, j: number, region: 'start' | 'end') => {
      const key = `${Math.min(i, j)}:${Math.max(i, j)}:${region}`;
      if (!pairCache.has(key)) {
        const [lo, hi] = [Math.min(i, j), Math.max(i, j)];
        const fa = await getFp(eps[lo]!, region);
        const fb = await getFp(eps[hi]!, region);
        const r = findSharedRegion(fa.data, fb.data, region === 'start' ? { minLength: 15, maxLength: 150 } : { minLength: 15 });
        pairCache.set(key, r);
      }
      const r = pairCache.get(key)!;
      if (!r) return null;
      // Return the region from i's perspective
      return i < j ? { start: r.aStart, end: r.aEnd } : { start: r.bStart, end: r.bEnd };
    };
    let step = 0;
    const total = eps.length * 2;
    for (const region of ['start', 'end'] as const) {
      if (region === 'start' ? !kinds.intro : !kinds.credits) continue;
      for (let i = 0; i < eps.length; i++) {
        const ep = eps[i]!;
        const existing = results.get(ep.id)!;
        const type: SegType = region === 'start' ? 'intro' : 'credits';
        step++;
        progress(step / total);
        if (existing.some((s) => s.type === type)) continue; // chapters already tell us
        let found: { start: number; end: number } | null = null;
        for (const j of [i + 1, i - 1, i + 2, i - 2]) {
          if (j < 0 || j >= eps.length) continue;
          try {
            found = await compare(i, j, region);
          } catch (e: any) {
            console.warn('[segments]', e?.message);
          }
          if (found) break;
        }
        if (!found) continue;
        const fp = await getFp(ep, region);
        let start = fp.start + found.start;
        let end = fp.start + found.end;
        if (type === 'intro' && start < 2) start = 0;
        if (type === 'credits') {
          if (ep.duration - end < 10) end = ep.duration;
          if (start < ep.duration * 0.5) continue; // implausible
        }
        existing.push({ type, start, end, source: 'detected' });
      }
    }
  }
  for (const [id, segs] of results) results.set(id, segs.filter((x) => (x.type !== 'intro' || kinds.intro) && (x.type !== 'credits' || kinds.credits)));
  return results;
}

export async function detectSeason(seasonId: string, progress: (p: number) => void = () => {}, kinds: { intro: boolean; credits: boolean } = { intro: true, credits: true }) {
  const eps = episodesOfSeason(seasonId).filter((e) => e.duration > 120);
  const results = await detectEpisodes(eps, kinds, getFingerprint, progress);
  for (const [id, segs] of results) saveDetected(id, segs, kinds);
}

export async function detectMovieChapters(itemId: string) {
  const src = get<{ duration: number; chapters: string }>('SELECT duration, chapters FROM media_sources WHERE item_id = ? ORDER BY size DESC LIMIT 1', itemId);
  if (!src) return;
  saveDetected(itemId, chapterSegments(json<Chapter[]>(src.chapters, []), src.duration).map((s) => ({ ...s, source: 'chapter' })));
}

export function queueSeasonDetection(seasonId: string, kinds: { intro: boolean; credits: boolean } = { intro: true, credits: true }) {
  const s = get<{ title: string; show: string }>(
    'SELECT se.title, sh.title AS show FROM items se JOIN items sh ON sh.id = se.show_id WHERE se.id = ?',
    seasonId,
  );
  return enqueue('segments', 'segments', `Finner intro/rulletekst: ${s?.show ?? ''} ${s?.title ?? ''}`, (p) => detectSeason(seasonId, p, kinds), `seg:${seasonId}`);
}

export function queueDetectionForItem(itemId: string) {
  const item = get<{ id: string; type: string; season_id: string | null }>('SELECT id, type, season_id FROM items WHERE id = ?', itemId);
  if (!item) return null;
  if (item.type === 'movie') return enqueue('segments', 'segments', 'Leser kapitler', () => detectMovieChapters(item.id), `seg:${item.id}`);
  if (item.type === 'episode') {
    run('DELETE FROM fingerprints WHERE media_source_id IN (SELECT id FROM media_sources WHERE item_id = ?)', item.id);
    return queueSeasonDetection(item.season_id!);
  }
  if (item.type === 'season') return queueSeasonDetection(item.id);
  const seasons = all<{ id: string }>("SELECT id FROM items WHERE parent_id = ? AND type = 'season'", item.id);
  return seasons.map((s) => queueSeasonDetection(s.id))[0] ?? null;
}

/** Marker kinds to detect automatically for new media («… og når media legges til»). */
export function addedKinds() {
  const s = getSettings();
  return { intro: s.introMarkersMode === 'scheduledAndAdded', credits: s.creditsMarkersMode === 'scheduledAndAdded' };
}

export function queueSegmentDetectionForLibrary(libraryId: string, changedItemIds: string[]) {
  const kinds = addedKinds();
  if (!getSettings().segmentDetection || (!kinds.intro && !kinds.credits) || !changedItemIds.length) return;
  const seasons = new Set<string>();
  for (const id of changedItemIds) {
    const it = get<{ type: string; season_id: string | null }>('SELECT type, season_id FROM items WHERE id = ? AND library_id = ?', id, libraryId);
    if (!it) continue;
    if (it.type === 'episode' && it.season_id) seasons.add(it.season_id);
    else if (it.type === 'movie') enqueue('segments', 'segments', 'Leser kapitler', () => detectMovieChapters(id), `seg:${id}`);
  }
  for (const s of seasons) queueSeasonDetection(s, kinds);
}
