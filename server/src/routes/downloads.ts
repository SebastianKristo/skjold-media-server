import path from 'node:path';
import type { FastifyInstance } from 'fastify';
import { all, get } from '../db.js';
import { getItem, summary, subtitlesFor } from '../items.js';
import { createDownload, deleteDownload, downloadFilePath, type DownloadRow } from '../downloads.js';
import { sendFileRange } from './playback.js';
import { notFound, badRequest } from '../util/misc.js';
import type { ItemRow } from '../metadata/matcher.js';

function view(d: DownloadRow, userId: string) {
  const item = getItem(d.item_id);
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
    item: item ? summary(item, userId) : null,
    subtitles: subtitlesFor(d.item_id, d.media_source_id).filter((s) => s.textBased),
  };
}

export default async function downloadRoutes(app: FastifyInstance) {
  app.post<{ Body: { itemId: string; quality?: string; audioIndex?: number } }>('/api/downloads', async (req) => {
    const b = req.body ?? ({} as any);
    const item = getItem(b.itemId);
    if (!item) throw notFound();
    const quality = b.quality ?? req.user.preferences.qualityCellular ?? '720p-3';
    if (item.type === 'movie' || item.type === 'episode') return view(createDownload(req.user.id, item.id, quality, b.audioIndex ?? null), req.user.id);
    const eps = all<ItemRow>(
      `SELECT * FROM items WHERE ${item.type === 'show' ? 'show_id' : 'season_id'} = ? AND type = 'episode' ORDER BY season_number, episode_number`,
      item.id,
    );
    if (!eps.length) throw badRequest('Ingen episoder å laste ned');
    return eps.map((e) => view(createDownload(req.user.id, e.id, quality, b.audioIndex ?? null), req.user.id));
  });

  app.get('/api/downloads', async (req) =>
    all<DownloadRow>('SELECT * FROM downloads WHERE user_id = ? ORDER BY created_at DESC', req.user.id).map((d) => view(d, req.user.id)),
  );

  const own = (id: string, userId: string) => {
    const d = get<DownloadRow>('SELECT * FROM downloads WHERE id = ? AND user_id = ?', id, userId);
    if (!d) throw notFound();
    return d;
  };

  app.get<{ Params: { id: string } }>('/api/downloads/:id', async (req) => view(own(req.params.id, req.user.id), req.user.id));

  app.get<{ Params: { id: string } }>('/api/downloads/:id/file', async (req, reply) => {
    const d = own(req.params.id, req.user.id);
    const file = downloadFilePath(d);
    if (!file) throw notFound('Ikke klar ennå');
    const item = getItem(d.item_id);
    const show = item?.show_id ? getItem(item.show_id) : undefined;
    const name = item
      ? (show
          ? `${show.title} - S${String(item.season_number).padStart(2, '0')}E${String(item.episode_number).padStart(2, '0')} - ${item.title}`
          : `${item.title}${item.year ? ` (${item.year})` : ''}`) + path.extname(file)
      : path.basename(file);
    return sendFileRange(req, reply, file, file.endsWith('.mp4') ? 'video/mp4' : 'application/octet-stream', name.replace(/[/\\]/g, '-'));
  });

  app.delete<{ Params: { id: string } }>('/api/downloads/:id', async (req) => {
    deleteDownload(own(req.params.id, req.user.id));
    return { ok: true };
  });
}
