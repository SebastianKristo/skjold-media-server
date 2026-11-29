/**
 * Varsler (Logger › Varsler): recent warnings and errors – failed scans and tasks, ffmpeg errors, Skjold Cloud and
 * Jellyfin errors. Stored in a small table (last 500) so they survive restarts.
 */
import { db, all, get, run } from '../db.js';

db.exec(`CREATE TABLE IF NOT EXISTS admin_alerts (
  id INTEGER PRIMARY KEY AUTOINCREMENT, at TEXT NOT NULL, last_at TEXT NOT NULL, level TEXT NOT NULL, source TEXT NOT NULL,
  message TEXT NOT NULL, data TEXT, count INTEGER NOT NULL DEFAULT 1
)`);

export type AlertLevel = 'warning' | 'error';
export type AlertSource = 'scan' | 'task' | 'ffmpeg' | 'cloud' | 'jellyfin' | 'maintenance' | 'metadata' | 'server';

export interface Alert {
  id: number;
  at: string;
  lastAt: string;
  level: AlertLevel;
  source: AlertSource;
  message: string;
  data: Record<string, unknown> | null;
  count: number;
}

const KEEP = 500;

export function recordAlert(level: AlertLevel, source: AlertSource, message: string, data?: Record<string, unknown>) {
  try {
    const t = new Date().toISOString();
    // Same message within 10 min → bump the counter instead of flooding the list
    const recent = get<{ id: number }>(
      'SELECT id FROM admin_alerts WHERE source = ? AND message = ? AND last_at > ? ORDER BY id DESC LIMIT 1',
      source, message, new Date(Date.now() - 10 * 60_000).toISOString(),
    );
    if (recent) {
      run('UPDATE admin_alerts SET count = count + 1, last_at = ? WHERE id = ?', t, recent.id);
      return;
    }
    run('INSERT INTO admin_alerts (at, last_at, level, source, message, data) VALUES (?, ?, ?, ?, ?, ?)', t, t, level, source, message.slice(0, 1000), data ? JSON.stringify(data) : null);
    run('DELETE FROM admin_alerts WHERE id <= (SELECT MAX(id) FROM admin_alerts) - ?', KEEP);
  } catch {
    /* alerts must never break the caller */
  }
}

export function listAlerts(opts: { level?: string; source?: string; limit?: number } = {}): Alert[] {
  const where: string[] = [];
  const args: string[] = [];
  if (opts.level === 'error' || opts.level === 'warning') {
    where.push('level = ?');
    args.push(opts.level);
  }
  if (opts.source) {
    where.push('source = ?');
    args.push(opts.source);
  }
  const rows = all<any>(
    `SELECT * FROM admin_alerts ${where.length ? `WHERE ${where.join(' AND ')}` : ''} ORDER BY last_at DESC LIMIT ${Math.min(500, opts.limit ?? 200)}`,
    ...args,
  );
  return rows.map((r) => ({ id: r.id, at: r.at, lastAt: r.last_at, level: r.level, source: r.source, message: r.message, data: r.data ? JSON.parse(r.data) : null, count: r.count }));
}

export function alertCounts(sinceMs = 24 * 3600_000) {
  const since = new Date(Date.now() - sinceMs).toISOString();
  const r = all<{ level: string; c: number }>('SELECT level, SUM(count) AS c FROM admin_alerts WHERE last_at > ? GROUP BY level', since);
  return { errors: r.find((x) => x.level === 'error')?.c ?? 0, warnings: r.find((x) => x.level === 'warning')?.c ?? 0 };
}

export function clearAlerts() {
  run('DELETE FROM admin_alerts');
}
