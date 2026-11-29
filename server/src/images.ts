import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { get } from './db.js';
import { paths, config } from './config.js';
import { TMDB_IMAGE_BASE } from './metadata/tmdb.js';
import { run as exec } from './library/probe.js';
import type { ItemRow } from './metadata/matcher.js';

const TMDB_SIZES = { poster: [92, 154, 185, 342, 500, 780], backdrop: [300, 780, 1280], still: [92, 185, 300], profile: [45, 185], logo: [92, 154, 185, 300, 500] };

function tmdbSize(kind: keyof typeof TMDB_SIZES, w?: number) {
  const sizes = TMDB_SIZES[kind];
  if (!w) return kind === 'backdrop' ? 'w1280' : kind === 'logo' ? 'w500' : kind === 'profile' ? 'h632' : kind === 'still' ? 'w300' : 'w780';
  const s = sizes.find((x) => x >= w);
  return s ? `w${s}` : 'original';
}

const inflight = new Map<string, Promise<string | null>>();

async function cached(key: string, produce: (target: string) => Promise<boolean>): Promise<string | null> {
  const hash = crypto.createHash('sha1').update(key).digest('hex');
  const target = path.join(paths.images, hash.slice(0, 2), hash);
  if (fs.existsSync(target)) return target;
  const existing = inflight.get(target);
  if (existing) return existing;
  const p = (async () => {
    fs.mkdirSync(path.dirname(target), { recursive: true });
    try {
      return (await produce(target)) ? target : null;
    } catch (e: any) {
      console.warn('[image]', key, e?.message);
      return null;
    }
  })();
  inflight.set(target, p);
  try {
    return await p;
  } finally {
    inflight.delete(target);
  }
}

async function fetchTmdb(filePath: string, size: string): Promise<string | null> {
  return cached(`tmdb:${size}:${filePath}`, async (target) => {
    const res = await fetch(`${TMDB_IMAGE_BASE}${size}${filePath}`, { signal: AbortSignal.timeout(20_000) });
    if (!res.ok) return false;
    fs.writeFileSync(target, Buffer.from(await res.arrayBuffer()));
    return true;
  });
}

async function scaleLocal(file: string, w?: number): Promise<string | null> {
  if (!fs.existsSync(file)) return null;
  if (!w) return file;
  const st = fs.statSync(file);
  return cached(`file:${file}:${st.mtimeMs}:${w}`, async (target) => {
    const { code } = await exec(config.ffmpeg, ['-v', 'error', '-y', '-i', file, '-vf', `scale='min(${w},iw)':-2`, '-q:v', '3', '-f', 'mjpeg', target], { timeoutMs: 30_000 });
    return code === 0;
  });
}

async function frameFrom(sourceId: string, at: number, w = 640): Promise<string | null> {
  const src = get<{ path: string; duration: number; mtime: number }>('SELECT path, duration, mtime FROM media_sources WHERE id = ?', sourceId);
  if (!src) return null;
  return cached(`frame:${src.path}:${src.mtime}:${at}:${w}`, async (target) => {
    const t = Math.max(1, (src.duration || 60) * at);
    const { code } = await exec(
      config.ffmpeg,
      ['-v', 'error', '-y', '-ss', t.toFixed(1), '-i', src.path, '-frames:v', '1', '-vf', `scale=${w}:-2`, '-q:v', '4', '-f', 'mjpeg', target],
      { timeoutMs: 60_000 },
    );
    return code === 0 && fs.existsSync(target) && fs.statSync(target).size > 0;
  });
}

async function resolveRef(ref: string | null, kind: keyof typeof TMDB_SIZES, w?: number): Promise<string | null> {
  if (!ref) return null;
  if (ref.startsWith('tmdb:')) return fetchTmdb(ref.slice(5), tmdbSize(kind, w));
  if (ref.startsWith('file:')) return scaleLocal(ref.slice(5), w);
  return null;
}

/** Resolve an item image to a local file, walking up to the show when the item has none. */
export async function itemImage(item: ItemRow, kind: 'poster' | 'backdrop' | 'logo' | 'thumb', w?: number): Promise<string | null> {
  const show = item.show_id ? get<ItemRow>('SELECT * FROM items WHERE id = ?', item.show_id) : undefined;
  const season = item.season_id ? get<ItemRow>('SELECT * FROM items WHERE id = ?', item.season_id) : undefined;
  const firstSource = () =>
    item.type === 'show' || item.type === 'season'
      ? get<{ id: string }>(
          `SELECT ms.id FROM media_sources ms JOIN items e ON e.id = ms.item_id WHERE e.${item.type === 'show' ? 'show_id' : 'season_id'} = ?
           ORDER BY e.season_number, e.episode_number LIMIT 1`,
          item.id,
        )?.id
      : get<{ id: string }>('SELECT id FROM media_sources WHERE item_id = ? ORDER BY size DESC LIMIT 1', item.id)?.id;
  switch (kind) {
    case 'poster':
      return (
        (await resolveRef(item.poster, 'poster', w)) ??
        (await resolveRef(season?.poster ?? null, 'poster', w)) ??
        (await resolveRef(show?.poster ?? null, 'poster', w))
      );
    case 'backdrop': {
      const r = (await resolveRef(item.backdrop, 'backdrop', w)) ?? (await resolveRef(show?.backdrop ?? null, 'backdrop', w));
      if (r) return r;
      const sid = firstSource();
      return sid ? frameFrom(sid, 0.2, Math.min(w ?? 1280, 1920)) : null;
    }
    case 'logo':
      return (await resolveRef(item.logo, 'logo', w)) ?? (await resolveRef(show?.logo ?? null, 'logo', w));
    case 'thumb': {
      if (item.type === 'episode') {
        const r = await resolveRef(item.thumb, 'still', w);
        if (r) return r;
        const sid = firstSource();
        return sid ? frameFrom(sid, 0.15, Math.min(w ?? 640, 1280)) : null;
      }
      return (await resolveRef(item.backdrop, 'backdrop', w ?? 780)) ?? (await resolveRef(show?.backdrop ?? null, 'backdrop', w ?? 780)) ?? (firstSource() ? frameFrom(firstSource()!, 0.2, w ?? 640) : null);
    }
  }
}

export async function personImage(personId: string, w?: number) {
  const p = get<{ profile: string | null }>('SELECT profile FROM people WHERE id = ?', personId);
  return resolveRef(p?.profile ?? null, 'profile', w);
}

export function contentTypeFor(file: string) {
  const buf = Buffer.alloc(12);
  const fd = fs.openSync(file, 'r');
  fs.readSync(fd, buf, 0, 12, 0);
  fs.closeSync(fd);
  if (buf[0] === 0x89 && buf[1] === 0x50) return 'image/png';
  if (buf.toString('ascii', 0, 4) === 'RIFF' && buf.toString('ascii', 8, 12) === 'WEBP') return 'image/webp';
  if (buf.toString('ascii', 0, 4).startsWith('<svg') || buf.toString('ascii', 0, 5) === '<?xml') return 'image/svg+xml';
  return 'image/jpeg';
}
