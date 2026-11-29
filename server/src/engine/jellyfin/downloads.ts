/**
 * Offline downloads in engine mode: same ffmpeg jobs as builtin (downloads.ts), with the source file path from
 * Jellyfin (Skjold's container mounts the same media). Falls back to reading through Jellyfin's static stream
 * when the path isn't visible to Skjold (external Jellyfin on another machine).
 */
import fs from 'node:fs';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { all, get, run } from '../../db.js';
import { config, paths } from '../../config.js';
import { newId, now, notFound, badRequest, HttpError } from '../../util/misc.js';
import { qualityById, plan, videoEncoderArgs, audioEncoderArgs, type DeviceProfile } from '../../playback/profiles.js';
import { enqueue } from '../../tasks.js';
import { sendFileRange } from '../../routes/playback.js';
import { on, PASS } from '../router.js';
import { authHeader, baseUrl, getTarget, seconds } from './client.js';
import { audioStreams, containerOf, subtitleTracks, summary, videoStream, type Dto } from './map.js';
import { getDto, episodesOf } from './items.js';
import './store.js';

const OFFLINE_DEVICE: DeviceProfile = { name: 'offline', containers: ['mp4', 'm4v', 'mov'], videoCodecs: ['h264'], audioCodecs: ['aac'] };
const fileFor = (key: string) => path.join(paths.downloads, `${key}.mp4`);

interface Row {
  id: string;
  user_id: string;
  item_id: string;
  media_source_id: string;
  quality: string;
  audio_index: number | null;
  status: 'queued' | 'processing' | 'ready' | 'failed';
  progress: number;
  file_key: string | null;
  size: number | null;
  error: string | null;
  item_json: string | null;
  created_at: string;
}

const isEngineDownload = (id: string) => !!get('SELECT id FROM jf_downloads WHERE id = ?', id);

function input(ms: Dto): { args: string[]; local: boolean } {
  if (ms.Path && fs.existsSync(ms.Path)) return { args: ['-i', ms.Path], local: true };
  const t = getTarget();
  return {
    args: ['-headers', `Authorization: ${authHeader(t?.apiKey)}\r\n`, '-i', `${baseUrl()}/Videos/${ms.Id}/stream?static=true&mediaSourceId=${ms.Id}`],
    local: false,
  };
}

async function create(userId: string, d: Dto, qualityId: string, audioIndex: number | null): Promise<Row> {
  const ms = d.MediaSources?.[0];
  if (!ms) throw new HttpError(404, 'Ingen mediefil for dette elementet');
  const quality = qualityById(qualityId);
  const existing = get<Row>(
    "SELECT * FROM jf_downloads WHERE user_id = ? AND item_id = ? AND quality = ? AND COALESCE(audio_index, -1) = COALESCE(?, -1) AND status != 'failed'",
    userId, d.Id, quality.id, audioIndex,
  );
  if (existing) return existing;
  const id = newId();
  run(
    'INSERT INTO jf_downloads (id, user_id, item_id, media_source_id, quality, audio_index, status, progress, item_json, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?, ?)',
    id, userId, d.Id, ms.Id, quality.id, audioIndex, 'queued', JSON.stringify(summary(d)), now(),
  );
  schedule(get<Row>('SELECT * FROM jf_downloads WHERE id = ?', id)!, ms);
  return get<Row>('SELECT * FROM jf_downloads WHERE id = ?', id)!;
}

function schedule(d: Row, ms: Dto) {
  const quality = qualityById(d.quality);
  const video = videoStream(ms.MediaStreams);
  const audio = audioStreams(ms.MediaStreams).map((a) => ({ ...a, audioIndex: a.index, index: a.jfIndex }));
  const duration = seconds(ms.RunTimeTicks);
  const p = plan({
    container: containerOf(ms.Container), bitrate: ms.Bitrate ?? 0, video, audio, device: OFFLINE_DEVICE, quality, audioIndex: d.audio_index, burnSubStream: null,
  });
  if (quality.id === 'original' && p.method === 'direct') {
    run("UPDATE jf_downloads SET status = 'ready', progress = 1, file_key = ?, size = ? WHERE id = ?", `source:${ms.Id}`, ms.Size ?? null, d.id);
    return;
  }
  const key = `jf-${ms.Id}-${quality.id}-a${p.audioIndex}`;
  const target = fileFor(key);
  if (fs.existsSync(target)) {
    run("UPDATE jf_downloads SET status = 'ready', progress = 1, file_key = ?, size = ? WHERE id = ?", key, fs.statSync(target).size, d.id);
    return;
  }
  run('UPDATE jf_downloads SET file_key = ? WHERE id = ?', key, d.id);
  enqueue('downloads', 'download', `Konverterer for nedlasting: ${ms.Name ?? ''}`, async (progress) => {
    const waiting = all<{ id: string }>("SELECT id FROM jf_downloads WHERE file_key = ? AND status IN ('queued','processing')", key);
    if (!waiting.length) return;
    run("UPDATE jf_downloads SET status = 'processing' WHERE file_key = ?", key);
    const tmp = `${target}.part`;
    const args = ['-hide_banner', '-v', 'error', '-nostdin', '-y', '-progress', 'pipe:1'];
    const venc = p.videoCopy ? null : videoEncoderArgs(p, {});
    if (venc) args.push(...venc.pre);
    args.push(...input(ms).args, '-map_metadata', '-1', '-map', '0:v:0');
    if (venc) {
      if (venc.filters.length) args.push('-vf', venc.filters.join(','));
      args.push(...venc.enc);
    } else args.push('-c:v', 'copy');
    args.push('-map', `0:a:${p.audioIndex}?`, ...(p.audioCopy && audio[p.audioIndex]?.codec === 'aac' ? ['-c:a', 'copy'] : audioEncoderArgs({ ...p, audioCopy: false })));
    args.push('-sn', '-movflags', '+faststart', '-f', 'mp4', tmp);
    await new Promise<void>((resolve, reject) => {
      const proc = spawn(config.ffmpeg, args, { stdio: ['ignore', 'pipe', 'pipe'] });
      let err = '';
      proc.stderr.on('data', (x) => (err += x.toString()).length > 4000 && (err = err.slice(-4000)));
      let lastWrite = 0;
      proc.stdout.on('data', (buf: Buffer) => {
        const m = buf.toString().match(/out_time_us=(\d+)/g);
        if (!m) return;
        const frac = Math.min(0.99, Number(m[m.length - 1]!.split('=')[1]) / 1e6 / Math.max(1, duration));
        progress(frac);
        if (Date.now() - lastWrite > 1000) {
          lastWrite = Date.now();
          run("UPDATE jf_downloads SET progress = ? WHERE file_key = ? AND status = 'processing'", frac, key);
          if (!get<{ c: number }>("SELECT COUNT(*) AS c FROM jf_downloads WHERE file_key = ? AND status = 'processing'", key)!.c) proc.kill('SIGKILL');
        }
      });
      proc.on('close', (code) => (code === 0 ? resolve() : reject(new Error(err.slice(-500) || `ffmpeg ${code}`))));
    }).catch((e) => {
      fs.rmSync(tmp, { force: true });
      run("UPDATE jf_downloads SET status = 'failed', error = ? WHERE file_key = ? AND status = 'processing'", String(e.message).slice(0, 500), key);
      throw e;
    });
    fs.renameSync(tmp, target);
    run("UPDATE jf_downloads SET status = 'ready', progress = 1, size = ? WHERE file_key = ?", fs.statSync(target).size, key);
  });
}

async function view(d: Row, userId: string) {
  const dto = await getDto(userId, d.item_id).catch(() => null);
  const ms = dto?.MediaSources?.find((m: Dto) => m.Id === d.media_source_id) ?? dto?.MediaSources?.[0];
  return {
    id: d.id,
    itemId: d.item_id,
    quality: d.quality,
    status: d.status,
    progress: d.progress,
    size: d.size,
    error: d.error,
    createdAt: d.created_at,
    fileUrl: d.status === 'ready' ? `/api/downloads/${d.id}/file` : null,
    item: dto ? summary(dto) : d.item_json ? JSON.parse(d.item_json) : null,
    subtitles: ms ? subtitleTracks(d.item_id, ms).filter((s) => s.textBased) : [],
  };
}

export function registerDownloads() {
  on('POST', '/api/downloads', async (req) => {
    const b = (req.body ?? {}) as { itemId: string; quality?: string; audioIndex?: number };
    const d = await getDto(req.user.id, b.itemId).catch(() => null);
    if (!d) throw notFound();
    const quality = b.quality ?? req.user.preferences.qualityCellular ?? '720p-3';
    if (d.Type === 'Movie' || d.Type === 'Episode') return view(await create(req.user.id, d, quality, b.audioIndex ?? null), req.user.id);
    const eps = (await episodesOf(req.user.id, d.SeriesId ?? d.Id, d.Type === 'Season' ? { seasonId: d.Id } : {})).filter((e) => e.LocationType !== 'Virtual');
    if (!eps.length) throw badRequest('Ingen episoder å laste ned');
    const out = [];
    for (const e of eps) out.push(await view(await create(req.user.id, await getDto(req.user.id, e.Id), quality, b.audioIndex ?? null), req.user.id));
    return out;
  });

  on('GET', '/api/downloads', async (req) =>
    Promise.all(all<Row>('SELECT * FROM jf_downloads WHERE user_id = ? ORDER BY created_at DESC', req.user.id).map((d) => view(d, req.user.id))),
  );

  const own = (id: string, userId: string) => {
    const d = get<Row>('SELECT * FROM jf_downloads WHERE id = ? AND user_id = ?', id, userId);
    if (!d) throw notFound();
    return d;
  };

  on('GET', '/api/downloads/:id', async (req, _r, p) => (isEngineDownload(p.id!) ? view(own(p.id!, req.user.id), req.user.id) : PASS));

  on('GET', '/api/downloads/:id/file', async (req, reply, p) => {
    if (!isEngineDownload(p.id!)) return PASS;
    const d = own(p.id!, req.user.id);
    if (d.status !== 'ready' || !d.file_key) throw notFound('Ikke klar ennå');
    const item = d.item_json ? JSON.parse(d.item_json) : null;
    let file: string;
    if (d.file_key.startsWith('source:')) {
      const dto = await getDto(req.user.id, d.item_id);
      const ms = dto.MediaSources?.find((m: Dto) => m.Id === d.media_source_id) ?? dto.MediaSources?.[0];
      if (!ms?.Path || !fs.existsSync(ms.Path)) {
        reply.redirect(`/api/stream/${d.media_source_id}?download=1${(req.query as any).token ? `&token=${encodeURIComponent((req.query as any).token)}` : ''}`);
        return reply;
      }
      file = ms.Path;
    } else file = fileFor(d.file_key);
    const name = item
      ? (item.showTitle
          ? `${item.showTitle} - S${String(item.seasonNumber).padStart(2, '0')}E${String(item.episodeNumber).padStart(2, '0')} - ${item.title}`
          : `${item.title}${item.year ? ` (${item.year})` : ''}`) + path.extname(file)
      : path.basename(file);
    return sendFileRange(req, reply, file, file.endsWith('.mp4') ? 'video/mp4' : 'application/octet-stream', name.replace(/[/\\]/g, '-'));
  });

  on('DELETE', '/api/downloads/:id', async (req, _r, p) => {
    if (!isEngineDownload(p.id!)) return PASS;
    const d = own(p.id!, req.user.id);
    run('DELETE FROM jf_downloads WHERE id = ?', d.id);
    if (d.file_key && !d.file_key.startsWith('source:') && !get<{ c: number }>('SELECT COUNT(*) AS c FROM jf_downloads WHERE file_key = ?', d.file_key)!.c) {
      fs.rmSync(fileFor(d.file_key), { force: true });
      fs.rmSync(`${fileFor(d.file_key)}.part`, { force: true });
    }
    return { ok: true };
  });
}

/** Requeue interrupted engine download jobs (called once the engine is ready). */
export async function resumeEngineDownloads(getMs: (itemId: string, msId: string) => Promise<Dto | null>) {
  const rows = all<Row>("SELECT * FROM jf_downloads WHERE status IN ('queued','processing')");
  const done = new Set<string>();
  for (const d of rows) {
    if (d.file_key && done.has(d.file_key)) continue;
    const ms = await getMs(d.item_id, d.media_source_id).catch(() => null);
    if (!ms) {
      run("UPDATE jf_downloads SET status = 'failed', error = 'Kildefil mangler' WHERE id = ?", d.id);
      continue;
    }
    run("UPDATE jf_downloads SET status = 'queued' WHERE id = ?", d.id);
    if (d.file_key) done.add(d.file_key);
    schedule(d, ms);
  }
}
