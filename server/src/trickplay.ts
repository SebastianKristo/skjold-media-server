/**
 * Trickplay: thumbnail sheets for scrubbing previews (builtin engine).
 * One JPEG sheet holds `columns × rows` thumbnails taken every `interval` seconds.
 */
import fs from 'node:fs';
import path from 'node:path';
import { get, json } from './db.js';
import { config, paths } from './config.js';
import { run as exec } from './library/probe.js';
import { enqueue } from './tasks.js';
import type { VideoInfo } from './library/probe.js';

export const TRICKPLAY_WIDTH = 320;
const INTERVAL = 10;
const COLUMNS = 10;
const ROWS = 10;

export interface TrickplayInfo {
  interval: number;
  width: number;
  height: number;
  columns: number;
  rows: number;
  count: number;
  sheetUrl: string;
}

const root = path.join(paths.transcode, '..', 'trickplay');
fs.mkdirSync(root, { recursive: true });

const dirFor = (itemId: string, width = TRICKPLAY_WIDTH) => path.join(root, itemId, String(width));

interface Meta {
  sourceMtime: number;
  interval: number;
  width: number;
  height: number;
  columns: number;
  rows: number;
  count: number;
}

function readMeta(itemId: string): Meta | null {
  try {
    return JSON.parse(fs.readFileSync(path.join(dirFor(itemId), 'meta.json'), 'utf8')) as Meta;
  } catch {
    return null;
  }
}

function primarySource(itemId: string) {
  return get<{ id: string; path: string; duration: number; mtime: number; video: string | null }>(
    'SELECT id, path, duration, mtime, video FROM media_sources WHERE item_id = ? ORDER BY size DESC LIMIT 1',
    itemId,
  );
}

/** Trickplay info for an item, or null when not generated yet / outdated. */
export function trickplayInfo(itemId: string): TrickplayInfo | null {
  const meta = readMeta(itemId);
  const src = primarySource(itemId);
  if (!meta || !src || meta.sourceMtime !== src.mtime) return null;
  return {
    interval: meta.interval,
    width: meta.width,
    height: meta.height,
    columns: meta.columns,
    rows: meta.rows,
    count: meta.count,
    sheetUrl: `/api/trickplay/${itemId}/${meta.width}/{index}.jpg`,
  };
}

export function trickplaySheet(itemId: string, width: number, index: number): string | null {
  if (!/^[a-f0-9-]{8,64}$/i.test(itemId) || !Number.isInteger(index) || index < 0) return null;
  const file = path.join(dirFor(itemId, width), `${index}.jpg`);
  return fs.existsSync(file) ? file : null;
}

export async function generateTrickplay(itemId: string, progress: (p: number) => void = () => {}) {
  const src = primarySource(itemId);
  if (!src || !src.duration || src.duration < 30) return;
  const existing = readMeta(itemId);
  if (existing && existing.sourceMtime === src.mtime) return;
  const video = json<VideoInfo | null>(src.video, null);
  if (!video?.width || !video.height) return;
  const width = TRICKPLAY_WIDTH;
  const height = Math.max(2, Math.round((width * video.height) / video.width / 2) * 2);
  const dir = dirFor(itemId, width);
  const tmp = `${dir}.tmp`;
  fs.rmSync(tmp, { recursive: true, force: true });
  fs.mkdirSync(tmp, { recursive: true });
  // Keyframe-only decoding keeps this fast even for long 4K files; fps picks one frame per interval.
  const args = [
    '-hide_banner', '-v', 'error', '-nostdin', '-y',
    '-skip_frame', 'nokey', '-i', src.path,
    '-map', '0:v:0', '-an', '-sn',
    '-vf', `fps=1/${INTERVAL},scale=${width}:${height}:flags=bicubic,tile=${COLUMNS}x${ROWS}`,
    '-q:v', '5', '-start_number', '0',
    path.join(tmp, '%d.jpg'),
  ];
  progress(0.05);
  const { code, stderr } = await exec(config.ffmpeg, args, { timeoutMs: 60 * 60_000 });
  if (code !== 0) {
    fs.rmSync(tmp, { recursive: true, force: true });
    throw new Error(`trickplay feilet: ${stderr.slice(0, 300)}`);
  }
  const count = Math.max(1, Math.floor(src.duration / INTERVAL));
  const meta: Meta = { sourceMtime: src.mtime, interval: INTERVAL, width, height, columns: COLUMNS, rows: ROWS, count };
  fs.writeFileSync(path.join(tmp, 'meta.json'), JSON.stringify(meta));
  fs.rmSync(dir, { recursive: true, force: true });
  fs.renameSync(tmp, dir);
  progress(1);
}

export function queueTrickplay(itemIds: string[]) {
  for (const id of itemIds) {
    const item = get<{ title: string; type: string }>('SELECT title, type FROM items WHERE id = ?', id);
    if (!item || (item.type !== 'movie' && item.type !== 'episode')) continue;
    enqueue('trickplay', 'trickplay', `Lager forhåndsvisninger: ${item.title}`, (p) => generateTrickplay(id, p), `trick:${id}`);
  }
}
