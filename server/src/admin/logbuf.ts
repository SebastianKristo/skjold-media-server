/**
 * Logger (Logger › Serverlogg): ring buffer of the last server log lines. Fed by the Fastify/pino logger (stream below,
 * passed in index.ts) and by console.* (scanner, tasks, ffmpeg warnings use console).
 */
export type LogLevel = 'debug' | 'info' | 'warn' | 'error';

export interface LogLine {
  seq: number;
  time: string;
  level: LogLevel;
  source: string;
  msg: string;
}

const MAX = 2000;
const buf: LogLine[] = [];
let seq = 0;

const PINO: Record<number, LogLevel> = { 10: 'debug', 20: 'debug', 30: 'info', 40: 'warn', 50: 'error', 60: 'error' };

export function pushLog(level: LogLevel, msg: string, source = 'server', time = new Date().toISOString()) {
  buf.push({ seq: ++seq, time, level, source, msg: msg.length > 4000 ? `${msg.slice(0, 4000)} …` : msg });
  if (buf.length > MAX) buf.splice(0, buf.length - MAX);
}

/** pino destination: tees JSON lines to stdout and the ring buffer. */
export const logStream = {
  write(chunk: string) {
    process.stdout.write(chunk);
    for (const line of String(chunk).split('\n')) {
      if (!line.trim()) continue;
      try {
        const o = JSON.parse(line);
        let msg = String(o.msg ?? '');
        if (o.err?.message) msg = `${msg} ${o.err.message}`.trim();
        else if (o.item || o.method) msg = `${msg} ${JSON.stringify({ item: o.item, method: o.method, reason: o.reason })}`;
        // Playback failures in Jellyfin carry the end of its ffmpeg log – show it under the line in Logger og varsler
        if (Array.isArray(o.ffmpeg) && o.ffmpeg.length) msg = `${msg}\nffmpeg (${o.ffmpegLog ?? 'Jellyfin'}):\n${o.ffmpeg.join('\n')}`;
        pushLog(PINO[o.level as number] ?? 'info', msg, 'http', o.time ? new Date(o.time).toISOString() : undefined);
      } catch {
        pushLog('info', line, 'http');
      }
    }
  },
};

let patched = false;
/** Copy console.* output into the buffer (the original console keeps printing). */
export function captureConsole() {
  if (patched) return;
  patched = true;
  const wrap = (name: 'log' | 'info' | 'warn' | 'error' | 'debug', level: LogLevel) => {
    const orig = console[name].bind(console);
    console[name] = (...args: unknown[]) => {
      orig(...args);
      try {
        const text = args.map((a) => (a instanceof Error ? a.stack ?? a.message : typeof a === 'string' ? a : JSON.stringify(a))).join(' ');
        const m = text.match(/^\[([\w-]+)(?:\s[^\]]*)?\]\s*/);
        pushLog(level, m ? text.slice(m[0].length) : text, m ? m[1]! : 'server');
      } catch {
        /* ignore */
      }
    };
  };
  wrap('log', 'info');
  wrap('info', 'info');
  wrap('warn', 'warn');
  wrap('error', 'error');
  wrap('debug', 'debug');
}

const RANK: Record<LogLevel, number> = { debug: 0, info: 1, warn: 2, error: 3 };

export function readLogs(opts: { level?: string; q?: string; after?: number; limit?: number } = {}) {
  const min = RANK[(opts.level as LogLevel) ?? 'debug'] ?? 0;
  const q = opts.q?.toLowerCase().trim();
  const lines = buf.filter((l) => RANK[l.level] >= min && (!opts.after || l.seq > opts.after) && (!q || l.msg.toLowerCase().includes(q) || l.source.includes(q)));
  const limit = Math.min(MAX, opts.limit ?? 500);
  return { lines: lines.slice(-limit), lastSeq: seq };
}
