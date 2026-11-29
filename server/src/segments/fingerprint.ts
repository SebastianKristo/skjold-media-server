/**
 * Audio-fingerprint based detection of shared regions (intros / credits) between episodes.
 * Approach follows the well known technique used by Jellyfin's intro-skipper plugin:
 * Chromaprint fingerprints → inverted index to find candidate time shifts → per-point hamming
 * distance along each shift → longest contiguous run of similar points.
 */
import { config } from '../config.js';
import { run as exec } from '../library/probe.js';

/** Duration of one Chromaprint point (algorithm 1/TEST2: 1365.33 samples at 11025 Hz). */
export const POINT = 4096 / 3 / 11025; // ≈ 0.1238 s

export async function fingerprint(file: string, start: number, duration: number, audioIndex = 0): Promise<Uint32Array> {
  const args = ['-v', 'error', '-nostdin'];
  if (start > 0) args.push('-ss', start.toFixed(3));
  args.push('-t', duration.toFixed(3), '-i', file, '-map', `0:a:${audioIndex}`, '-ac', '2', '-f', 'chromaprint', '-fp_format', 'raw', '-');
  const { stdout, code, stderr } = await exec(config.ffmpeg, args, { timeoutMs: 5 * 60_000 });
  if (code !== 0) throw new Error(`fingerprint feilet: ${stderr.slice(0, 200)}`);
  const n = Math.floor(stdout.length / 4);
  const out = new Uint32Array(n);
  for (let i = 0; i < n; i++) out[i] = stdout.readUInt32LE(i * 4);
  return out;
}

export function popcount(x: number): number {
  x = x - ((x >>> 1) & 0x55555555);
  x = (x & 0x33333333) + ((x >>> 2) & 0x33333333);
  return (((x + (x >>> 4)) & 0x0f0f0f0f) * 0x01010101) >>> 24;
}

export interface SharedRegion {
  aStart: number; // seconds, relative to the fingerprint start
  aEnd: number;
  bStart: number;
  bEnd: number;
  score: number; // matched points
}

export interface CompareOptions {
  maxBitDiff?: number; // per point
  maxGap?: number; // seconds of non-matching points tolerated inside a region
  minLength?: number; // seconds
  maxLength?: number; // seconds
}

export function findSharedRegion(a: Uint32Array, b: Uint32Array, opts: CompareOptions = {}): SharedRegion | null {
  const maxBitDiff = opts.maxBitDiff ?? 6;
  const maxGapPts = Math.round((opts.maxGap ?? 3.5) / POINT);
  const minPts = Math.round((opts.minLength ?? 15) / POINT);
  const maxPts = Math.round((opts.maxLength ?? 1e9) / POINT);
  if (a.length < minPts || b.length < minPts) return null;

  // Inverted index of b (exact values) → candidate shifts.
  const index = new Map<number, number[]>();
  for (let j = 0; j < b.length; j++) {
    const v = b[j]!;
    const arr = index.get(v);
    if (arr) {
      if (arr.length < 16) arr.push(j);
    } else index.set(v, [j]);
  }
  const shiftVotes = new Map<number, number>();
  for (let i = 0; i < a.length; i++) {
    const hits = index.get(a[i]!);
    if (!hits) continue;
    for (const j of hits) shiftVotes.set(i - j, (shiftVotes.get(i - j) ?? 0) + 1);
  }
  // Fallback: no exact matches at all (different encodes) → coarse search over all shifts with sampling.
  let candidates = [...shiftVotes.entries()].filter(([, c]) => c >= 2).sort((x, y) => y[1] - x[1]).slice(0, 12).map(([s]) => s);
  if (!candidates.length) {
    const votes = new Map<number, number>();
    const step = 4;
    for (let shift = -b.length + minPts; shift < a.length - minPts; shift += 1) {
      let m = 0;
      const i0 = Math.max(0, shift);
      const i1 = Math.min(a.length, b.length + shift);
      for (let i = i0; i < i1; i += step) if (popcount(a[i]! ^ b[i - shift]!) <= maxBitDiff) m++;
      if (m > 0) votes.set(shift, m);
    }
    candidates = [...votes.entries()].sort((x, y) => y[1] - x[1]).slice(0, 6).map(([s]) => s);
  }
  // Neighbouring shifts help with slight drift
  const tried = new Set<number>();
  let best: SharedRegion | null = null;
  for (const c of candidates) {
    for (const shift of [c, c - 1, c + 1]) {
      if (tried.has(shift)) continue;
      tried.add(shift);
      const r = bestRunForShift(a, b, shift, maxBitDiff, maxGapPts);
      if (!r) continue;
      let { start, end, matched } = r;
      if (end - start + 1 > maxPts) continue;
      if (end - start + 1 < minPts) continue;
      if (!best || matched > best.score) {
        best = {
          aStart: start * POINT,
          aEnd: (end + 1) * POINT,
          bStart: (start - shift) * POINT,
          bEnd: (end - shift + 1) * POINT,
          score: matched,
        };
      }
    }
  }
  return best;
}

function bestRunForShift(a: Uint32Array, b: Uint32Array, shift: number, maxBitDiff: number, maxGap: number) {
  const i0 = Math.max(0, shift);
  const i1 = Math.min(a.length, b.length + shift);
  let best: { start: number; end: number; matched: number } | null = null;
  let curStart = -1;
  let lastMatch = -1;
  let matched = 0;
  const close = () => {
    if (curStart >= 0 && (!best || matched > best.matched)) best = { start: curStart, end: lastMatch, matched };
  };
  for (let i = i0; i < i1; i++) {
    const ok = popcount(a[i]! ^ b[i - shift]!) <= maxBitDiff;
    if (!ok) continue;
    if (curStart >= 0 && i - lastMatch > maxGap) {
      close();
      curStart = -1;
    }
    if (curStart < 0) {
      curStart = i;
      matched = 0;
    }
    matched++;
    lastMatch = i;
  }
  close();
  return best as { start: number; end: number; matched: number } | null;
}
