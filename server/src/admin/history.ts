/**
 * Avspilling › Historikk and the live session list (Aktivitet / Dashbord). Engine independent: sessions are tracked from
 * the API traffic itself (POST /api/items/:id/playback → start, /api/playback/progress → position, DELETE /api/hls/:sid or
 * event "stop" or 5 min silence → end), see admin/hooks.ts. A finished session becomes a `playback_history` row.
 */
import fs from 'node:fs';
import path from 'node:path';
import { db, all, get, run } from '../db.js';
import { newId } from '../util/misc.js';
import { engineActive } from '../engine/state.js';
import { FFMPEG_LOG_DIR } from '../playback/hls.js';

db.exec(`CREATE TABLE IF NOT EXISTS playback_history (
  id TEXT PRIMARY KEY, session_id TEXT NOT NULL, user_id TEXT, username TEXT, device TEXT, item_id TEXT NOT NULL, title TEXT,
  method TEXT NOT NULL, quality TEXT, watch_sec REAL NOT NULL DEFAULT 0, duration REAL NOT NULL DEFAULT 0, position REAL NOT NULL DEFAULT 0,
  status TEXT NOT NULL, started_at TEXT NOT NULL, ended_at TEXT NOT NULL, log_path TEXT, engine TEXT, remote INTEGER NOT NULL DEFAULT 0,
  ip TEXT, end_reason TEXT
);
CREATE INDEX IF NOT EXISTS playback_history_started ON playback_history(started_at);`);

export interface LiveSession {
  sessionId: string;
  userId: string;
  username: string;
  device: string;
  itemId: string;
  title: string | null;
  method: 'direct' | 'remux' | 'transcode';
  quality: string | null;
  duration: number;
  startPosition: number;
  position: number;
  watchSec: number;
  paused: boolean;
  played: boolean;
  startedAt: number;
  lastAt: number;
  remote: boolean;
  ip: string | null;
  bitrate: number | null; // bits/s of the outgoing stream when known
  reasons: string[];
  logPath: string | null;
  mediaSourceId: string | null;
  stoppedByAdmin: boolean;
}

const live = new Map<string, LiveSession>();
const stopped = new Map<string, number>(); // session id → time stopped by an admin (so the client is told)
const IDLE_MS = 5 * 60_000;

export function startSession(s: Omit<LiveSession, 'position' | 'watchSec' | 'paused' | 'played' | 'startedAt' | 'lastAt' | 'stoppedByAdmin'>) {
  // Changing quality / audio restarts playback with a new session id – end the previous one of the same user+item+device.
  for (const o of live.values()) if (o.userId === s.userId && o.itemId === s.itemId && o.device === s.device) endSession(o.sessionId, 'restart');
  const t = Date.now();
  // Builtin HLS sessions write their ffmpeg output to logs/ffmpeg/<session id>.log (playback/hls.ts)
  const logPath = s.logPath ?? (!engineActive() && s.method !== 'direct' ? path.join(FFMPEG_LOG_DIR, `${s.sessionId}.log`) : null);
  live.set(s.sessionId, { ...s, logPath, position: s.startPosition, watchSec: 0, paused: false, played: false, startedAt: t, lastAt: t, stoppedByAdmin: false });
}

export function reportProgress(sessionId: string, position: number, paused: boolean, played: boolean) {
  const s = live.get(sessionId);
  if (!s) return;
  const t = Date.now();
  const wall = (t - s.lastAt) / 1000;
  const delta = position - s.position;
  // Count media time actually played: forward movement that roughly matches wall time (seeks are ignored)
  if (!s.paused && delta > 0 && delta <= wall * 2 + 5) s.watchSec += delta;
  s.position = position;
  s.paused = paused;
  s.played = s.played || played;
  s.lastAt = t;
}

export function touchSession(sessionId: string) {
  const s = live.get(sessionId);
  if (s) s.lastAt = Date.now();
}

export function endSession(sessionId: string, reason: string) {
  const s = live.get(sessionId);
  if (!s) return null;
  live.delete(sessionId);
  const id = newId();
  run(
    `INSERT INTO playback_history (id, session_id, user_id, username, device, item_id, title, method, quality, watch_sec, duration, position, status,
       started_at, ended_at, log_path, engine, remote, ip, end_reason) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    id, s.sessionId, s.userId, s.username, s.device, s.itemId, s.title, s.method, s.quality, Math.round(s.watchSec), s.duration, s.position,
    s.played ? 'completed' : 'partial', new Date(s.startedAt).toISOString(), new Date(s.lastAt).toISOString(),
    s.logPath && fs.existsSync(s.logPath) ? s.logPath : null, engineActive() ? 'jellyfin' : 'builtin', s.remote ? 1 : 0, s.ip, s.stoppedByAdmin ? 'admin' : reason,
  );
  return id;
}

export function markStopped(sessionId: string) {
  const s = live.get(sessionId);
  if (s) s.stoppedByAdmin = true;
  stopped.set(sessionId, Date.now());
  endSession(sessionId, 'admin');
}

/** True once for a session an admin stopped – the progress response tells the player. */
export function wasStopped(sessionId: string) {
  return stopped.has(sessionId);
}

export function liveSessions(): LiveSession[] {
  const t = Date.now();
  for (const [id, s] of live) if (t - s.lastAt > IDLE_MS) endSession(id, 'idle');
  for (const [id, at] of stopped) if (t - at > 10 * 60_000) stopped.delete(id);
  return [...live.values()].sort((a, b) => b.startedAt - a.startedAt);
}

export const getLive = (id: string) => live.get(id);

setInterval(() => liveSessions(), 60_000).unref();

// ───────────── history queries

export interface HistoryFilter {
  userId?: string;
  device?: string;
  status?: string; // completed | partial
  method?: string;
  limit?: number;
  offset?: number;
}

export function historyRows(f: HistoryFilter) {
  const where: string[] = [];
  const args: (string | number)[] = [];
  if (f.userId) {
    where.push('user_id = ?');
    args.push(f.userId);
  }
  if (f.device) {
    where.push('device = ?');
    args.push(f.device);
  }
  if (f.status === 'completed' || f.status === 'partial') {
    where.push('status = ?');
    args.push(f.status);
  }
  if (f.method && ['direct', 'remux', 'transcode'].includes(f.method)) {
    where.push('method = ?');
    args.push(f.method);
  }
  const w = where.length ? `WHERE ${where.join(' AND ')}` : '';
  const limit = Math.min(200, Math.max(1, f.limit ?? 25));
  const offset = Math.max(0, f.offset ?? 0);
  const totals = get<{ total: number; completed: number; partial: number }>(
    `SELECT COUNT(*) AS total, COALESCE(SUM(status = 'completed'), 0) AS completed, COALESCE(SUM(status = 'partial'), 0) AS partial FROM playback_history ${w}`,
    ...args,
  )!;
  const rows = all<any>(`SELECT * FROM playback_history ${w} ORDER BY started_at DESC LIMIT ? OFFSET ?`, ...args, limit, offset).map(historyView);
  const devices = all<{ device: string }>('SELECT DISTINCT device FROM playback_history WHERE device IS NOT NULL ORDER BY device').map((d) => d.device);
  return { ...totals, rows, devices, limit, offset };
}

function historyView(r: any) {
  return {
    id: r.id, sessionId: r.session_id, userId: r.user_id, username: r.username, device: r.device, itemId: r.item_id, title: r.title,
    method: r.method, quality: r.quality, watchSec: r.watch_sec, duration: r.duration, position: r.position, status: r.status,
    startedAt: r.started_at, endedAt: r.ended_at, hasLog: !!r.log_path, engine: r.engine, remote: !!r.remote, ip: r.ip, endReason: r.end_reason,
  };
}

export function historyEntry(id: string) {
  const r = get<any>('SELECT * FROM playback_history WHERE id = ?', id);
  return r ? { ...historyView(r), logPath: r.log_path as string | null } : null;
}

export function readFfmpegLog(file: string, maxBytes = 200_000): string | null {
  try {
    const st = fs.statSync(file);
    const fd = fs.openSync(file, 'r');
    const start = Math.max(0, st.size - maxBytes);
    const b = Buffer.alloc(st.size - start);
    fs.readSync(fd, b, 0, b.length, start);
    fs.closeSync(fd);
    return (start ? '… (avkortet)\n' : '') + b.toString('utf8');
  } catch {
    return null;
  }
}

/** Distinct users with playback in the window (Dashbord «Profiler · 24 t»). */
export function activeUsers(sinceMs: number) {
  const since = new Date(Date.now() - sinceMs).toISOString();
  const ids = new Set(all<{ user_id: string }>('SELECT DISTINCT user_id FROM playback_history WHERE ended_at > ?', since).map((r) => r.user_id));
  for (const s of live.values()) ids.add(s.userId);
  return ids.size;
}

/** Keep logs for the last 200 sessions – called by the weekly cache cleanup. */
export function pruneFfmpegLogs(dir: string, keep = 200) {
  try {
    const files = fs.readdirSync(dir).filter((f) => f.endsWith('.log')).map((f) => ({ f, t: fs.statSync(path.join(dir, f)).mtimeMs })).sort((a, b) => b.t - a.t);
    let n = 0;
    for (const x of files.slice(keep)) {
      if (live.has(x.f.replace(/\.log$/, ''))) continue;
      fs.rmSync(path.join(dir, x.f), { force: true });
      n++;
    }
    return n;
  } catch {
    return 0;
  }
}

export function clearHistory() {
  run('DELETE FROM playback_history');
}
