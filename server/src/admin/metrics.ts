/**
 * Dashbord charts: «Avspillingsaktivitet» (sessions) and «Utgående trafikk» (bytes served via HLS / direct / downloads).
 * Bytes are measured on the socket (bytesWritten) while a media request is in flight, sampled every 5 s and stored per
 * minute (kept 31 days).
 */
import type { FastifyRequest } from 'fastify';
import { db, all, run } from '../db.js';

db.exec(`CREATE TABLE IF NOT EXISTS metrics_minute (
  ts INTEGER PRIMARY KEY, sessions INTEGER NOT NULL DEFAULT 0, transcodes INTEGER NOT NULL DEFAULT 0,
  bytes_hls INTEGER NOT NULL DEFAULT 0, bytes_direct INTEGER NOT NULL DEFAULT 0, bytes_download INTEGER NOT NULL DEFAULT 0
)`);

export type TrafficKind = 'hls' | 'direct' | 'download';

/** Which requests count as media traffic. */
export function trafficKind(url: string): TrafficKind | null {
  const p = url.split('?')[0]!;
  if (p.startsWith('/api/hls/') || p.startsWith('/api/engine/s/')) return 'hls';
  if (p.startsWith('/api/stream/')) return /[?&]download=1/.test(url) ? 'download' : 'direct';
  if (/^\/api\/downloads\/[^/]+\/file$/.test(p)) return 'download';
  return null;
}

interface Inflight {
  kind: TrafficKind;
  socket: { bytesWritten: number };
  last: number;
}
const inflight = new Map<FastifyRequest, Inflight>();
const minute = { hls: 0, direct: 0, download: 0 };
const recent: { t: number; bytes: number }[] = [];
let lastSample = Date.now();

export function trackStart(req: FastifyRequest) {
  const kind = trafficKind(req.url);
  const socket = req.raw.socket as unknown as { bytesWritten: number } | undefined;
  if (!kind || !socket) return;
  inflight.set(req, { kind, socket, last: socket.bytesWritten });
}

function collect(f: Inflight) {
  const now = f.socket.bytesWritten;
  const d = Math.max(0, now - f.last);
  f.last = now;
  minute[f.kind] += d;
  return d;
}

export function trackEnd(req: FastifyRequest) {
  const f = inflight.get(req);
  if (!f) return;
  inflight.delete(req);
  pending += collect(f);
}
let pending = 0;

function sample() {
  let bytes = pending;
  pending = 0;
  for (const f of inflight.values()) bytes += collect(f);
  const t = Date.now();
  recent.push({ t, bytes });
  while (recent.length && t - recent[0]!.t > 30_000) recent.shift();
  lastSample = t;
}

/** Outgoing media traffic over the last ~15 s in Mbit/s. */
export function currentMbps() {
  const t = Date.now();
  const win = recent.filter((r) => t - r.t <= 15_000);
  if (!win.length) return 0;
  const bytes = win.reduce((a, r) => a + r.bytes, 0);
  const span = Math.max(5, (lastSample - (win[0]!.t - 5000)) / 1000);
  return Math.round(((bytes * 8) / span / 1e6) * 10) / 10;
}

let sessionsFn: () => { sessions: number; transcodes: number } = () => ({ sessions: 0, transcodes: 0 });
let peak = { sessions: 0, transcodes: 0 };

export function startMetrics(fn: typeof sessionsFn) {
  sessionsFn = fn;
  setInterval(() => {
    sample();
    const c = sessionsFn();
    peak = { sessions: Math.max(peak.sessions, c.sessions), transcodes: Math.max(peak.transcodes, c.transcodes) };
  }, 5_000).unref();
  setInterval(flush, 60_000).unref();
}

export function flush() {
  const ts = Math.floor(Date.now() / 60_000) * 60;
  const c = sessionsFn();
  const row = { sessions: Math.max(peak.sessions, c.sessions), transcodes: Math.max(peak.transcodes, c.transcodes) };
  run(
    `INSERT INTO metrics_minute (ts, sessions, transcodes, bytes_hls, bytes_direct, bytes_download) VALUES (?, ?, ?, ?, ?, ?)
     ON CONFLICT(ts) DO UPDATE SET sessions = MAX(sessions, excluded.sessions), transcodes = MAX(transcodes, excluded.transcodes),
       bytes_hls = bytes_hls + excluded.bytes_hls, bytes_direct = bytes_direct + excluded.bytes_direct, bytes_download = bytes_download + excluded.bytes_download`,
    ts, row.sessions, row.transcodes, minute.hls, minute.direct, minute.download,
  );
  minute.hls = minute.direct = minute.download = 0;
  peak = { sessions: 0, transcodes: 0 };
  run('DELETE FROM metrics_minute WHERE ts < ?', ts - 31 * 86400);
}

export const RANGES = { '1h': { span: 3600, bucket: 60 }, '24h': { span: 86400, bucket: 900 }, '7d': { span: 7 * 86400, bucket: 3600 }, '30d': { span: 30 * 86400, bucket: 6 * 3600 } };
export type RangeId = keyof typeof RANGES;

/** Bucketed series for a chart range: sessions = peak per bucket, bytes = sum per bucket. Missing buckets are 0. */
export function series(range: RangeId, nowSec = Math.floor(Date.now() / 1000)) {
  const r = RANGES[range] ?? RANGES['24h'];
  const end = Math.floor(nowSec / r.bucket) * r.bucket;
  const start = end - r.span + r.bucket;
  const rows = all<{ b: number; sessions: number; transcodes: number; hls: number; direct: number; download: number }>(
    `SELECT (ts / ?) * ? AS b, MAX(sessions) AS sessions, MAX(transcodes) AS transcodes, SUM(bytes_hls) AS hls, SUM(bytes_direct) AS direct, SUM(bytes_download) AS download
     FROM metrics_minute WHERE ts >= ? GROUP BY b ORDER BY b`,
    r.bucket, r.bucket, start,
  );
  const byB = new Map(rows.map((x) => [x.b, x]));
  const points = [];
  for (let b = start; b <= end; b += r.bucket) {
    const x = byB.get(b);
    points.push({ t: new Date(b * 1000).toISOString(), sessions: x?.sessions ?? 0, transcodes: x?.transcodes ?? 0, hls: x?.hls ?? 0, direct: x?.direct ?? 0, download: x?.download ?? 0 });
  }
  return { range, bucketSeconds: r.bucket, points };
}
