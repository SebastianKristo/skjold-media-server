/**
 * Jellyfin's own ffmpeg logs (bundled Jellyfin only: <data>/jellyfin/log/FFmpeg.Transcode-….log etc.). When a
 * transcode fails Jellyfin only answers 500 – the reason (codec, hardware acceleration, disk) is in these files.
 * Surfaced in Innstillinger › Server › Metadata og plugins › Logg and in the server log when playback fails.
 */
import fs from 'node:fs';
import path from 'node:path';
import { MANAGED_DIR } from './managed.js';

const LOG_DIR = path.join(MANAGED_DIR, 'log');
const FFMPEG_RE = /^FFmpeg\..+\.(?:log|txt)$/i;
const ERROR_RE = /\bno\b.*\bfound\b|not found|error|failed|invalid|cannot|could not|no such|not supported|unsupported|denied|permission|conversion failed|exited/i;

export interface FfmpegLog {
  file: string;
  modified: string;
  lines: string[];
  /** Lines that look like the reason ffmpeg stopped (subset of the whole file, last ones first-to-last). */
  errors: string[];
}

/** Newest ffmpeg log Jellyfin wrote (optionally only one newer than `since` ms). */
export function latestFfmpegLog(maxLines = 120, since = 0): FfmpegLog | null {
  let files: { name: string; mtime: number }[];
  try {
    files = fs.readdirSync(LOG_DIR).filter((n) => FFMPEG_RE.test(n)).map((name) => ({ name, mtime: fs.statSync(path.join(LOG_DIR, name)).mtimeMs }));
  } catch {
    return null;
  }
  const newest = files.filter((f) => f.mtime >= since).sort((a, b) => b.mtime - a.mtime)[0];
  if (!newest) return null;
  let text = '';
  try {
    const full = path.join(LOG_DIR, newest.name);
    const size = fs.statSync(full).size;
    const fd = fs.openSync(full, 'r');
    const len = Math.min(size, 256 * 1024);
    const buf = Buffer.alloc(len);
    fs.readSync(fd, buf, 0, len, size - len);
    fs.closeSync(fd);
    text = buf.toString('utf8');
  } catch {
    return null;
  }
  // The first lines are the JSON header + the ffmpeg command line (long, but the most useful bit); keep it plus the tail
  const all = text.split(/\r?\n/).filter((l) => l.trim());
  const lines = all.length > maxLines ? [...all.slice(0, 3), '…', ...all.slice(-(maxLines - 4))] : all;
  const errors = all.filter((l) => ERROR_RE.test(l) && !/^\{/.test(l)).slice(-12);
  return { file: newest.name, modified: new Date(newest.mtime).toISOString(), lines, errors };
}
