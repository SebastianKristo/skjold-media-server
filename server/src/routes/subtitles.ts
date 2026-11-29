import type { FastifyInstance } from 'fastify';
import { get, run } from '../db.js';
import { requireAdmin } from '../auth.js';
import { getItem, subtitleTrack, type MediaSourceRow } from '../items.js';
import { getSubtitle, loadCues, saveEditedCues, revertEdits, addSubtitleFile, deleteSubtitle } from '../subtitles/manager.js';
import { toVtt, toSrt, sanitizeCues } from '../subtitles/format.js';
import { searchOpenSubtitles, downloadOpenSubtitles } from '../subtitles/opensubtitles.js';
import { getSettings } from '../settings.js';
import { notFound, badRequest } from '../util/misc.js';
import { normalizeLang } from '../util/lang.js';

const parseId = (file: string) => file.replace(/\.(vtt|srt)$/i, '');

export default async function subtitleRoutes(app: FastifyInstance) {
  app.get<{ Params: { file: string }; Querystring: { offsetMs?: string; original?: string } }>('/api/subtitles/:file', async (req, reply) => {
    const sub = getSubtitle(parseId(req.params.file));
    if (!sub) throw notFound();
    const cues = await loadCues(sub, req.query.original === '1');
    const offset = req.query.offsetMs !== undefined ? Number(req.query.offsetMs) || 0 : sub.offset_ms;
    reply.header('Cache-Control', 'no-cache');
    if (req.params.file.toLowerCase().endsWith('.srt')) {
      reply.header('Content-Disposition', `attachment; filename="${sub.id}.${sub.language ?? 'und'}.srt"`);
      return reply.type('application/x-subrip; charset=utf-8').send(toSrt(cues, offset));
    }
    return reply.type('text/vtt; charset=utf-8').send(toVtt(cues, offset));
  });

  app.get<{ Params: { id: string }; Querystring: { original?: string } }>('/api/subtitles/:id/cues', async (req) => {
    const sub = getSubtitle(req.params.id);
    if (!sub) throw notFound();
    return { cues: await loadCues(sub, req.query.original === '1'), offsetMs: sub.offset_ms, edited: !!sub.edited_path };
  });

  app.put<{ Params: { id: string }; Body: { cues: unknown } }>('/api/subtitles/:id/cues', async (req) => {
    requireAdmin(req);
    const sub = getSubtitle(req.params.id);
    if (!sub) throw notFound();
    const cues = sanitizeCues(req.body?.cues);
    if (!cues.length) throw badRequest('Ingen gyldige linjer');
    saveEditedCues(sub, cues);
    return subtitleTrack(getSubtitle(sub.id)!);
  });

  app.patch<{ Params: { file: string }; Body: { offsetMs?: number; language?: string; title?: string; forced?: boolean } }>('/api/subtitles/:file', async (req) => {
    const sub = getSubtitle(parseId(req.params.file));
    if (!sub) throw notFound();
    const b = req.body ?? {};
    // Offset is a per-library correction everyone benefits from; other fields need admin.
    if (b.offsetMs !== undefined) run('UPDATE subtitles SET offset_ms = ? WHERE id = ?', Math.round(Number(b.offsetMs) || 0), sub.id);
    if (b.language !== undefined || b.title !== undefined || b.forced !== undefined) {
      requireAdmin(req);
      if (b.language !== undefined) run('UPDATE subtitles SET language = ? WHERE id = ?', normalizeLang(b.language), sub.id);
      if (b.title !== undefined) run('UPDATE subtitles SET title = ? WHERE id = ?', b.title || null, sub.id);
      if (b.forced !== undefined) run('UPDATE subtitles SET forced = ? WHERE id = ?', b.forced ? 1 : 0, sub.id);
    }
    return subtitleTrack(getSubtitle(sub.id)!);
  });

  app.delete<{ Params: { file: string }; Querystring: { revert?: string } }>('/api/subtitles/:file', async (req) => {
    requireAdmin(req);
    const sub = getSubtitle(parseId(req.params.file));
    if (!sub) throw notFound();
    if (req.query.revert === '1') {
      revertEdits(sub);
      return subtitleTrack(getSubtitle(sub.id)!);
    }
    deleteSubtitle(sub);
    return { ok: true };
  });

  app.get<{ Params: { id: string }; Querystring: { language?: string } }>('/api/items/:id/subtitles/search', async (req) => {
    const item = getItem(req.params.id);
    if (!item) throw notFound();
    const languages = (req.query.language || getSettings().subtitleLanguages || 'nor,eng').split(',').map((s) => s.trim()).filter(Boolean);
    const src = get<MediaSourceRow>('SELECT * FROM media_sources WHERE item_id = ? ORDER BY size DESC LIMIT 1', item.id);
    const show = item.show_id ? getItem(item.show_id) : undefined;
    if (item.type === 'episode') {
      return searchOpenSubtitles({
        languages,
        parentTmdbId: show?.tmdb_id,
        season: item.season_number,
        episode: item.episode_number,
        query: show ? `${show.title} S${String(item.season_number).padStart(2, '0')}E${String(item.episode_number).padStart(2, '0')}` : item.title,
        file: src?.path,
      });
    }
    return searchOpenSubtitles({ languages, tmdbId: item.tmdb_id, imdbId: item.imdb_id, query: `${item.title} ${item.year ?? ''}`.trim(), file: src?.path });
  });

  app.post<{ Params: { id: string }; Body: { provider: string; id: string; language?: string; hearingImpaired?: boolean; forced?: boolean; release?: string } }>(
    '/api/items/:id/subtitles/download',
    async (req) => {
      const item = getItem(req.params.id);
      if (!item) throw notFound();
      const b = req.body ?? ({} as any);
      if (b.provider !== 'opensubtitles') throw badRequest('Ukjent leverandør');
      const { content, fileName } = await downloadOpenSubtitles(b.id);
      const src = get<{ id: string }>('SELECT id FROM media_sources WHERE item_id = ? ORDER BY size DESC LIMIT 1', item.id);
      const row = addSubtitleFile({
        itemId: item.id, mediaSourceId: src?.id ?? null, source: 'downloaded', content, fileName, language: b.language ?? null,
        title: b.release ? `OpenSubtitles – ${b.release}`.slice(0, 120) : 'OpenSubtitles', forced: b.forced, hearingImpaired: b.hearingImpaired,
        provider: 'opensubtitles', providerId: b.id,
      });
      return subtitleTrack(row);
    },
  );

  app.post<{ Params: { id: string }; Body: { fileName: string; language?: string; content: string; title?: string; forced?: boolean } }>(
    '/api/items/:id/subtitles',
    { bodyLimit: 10 * 1024 * 1024 },
    async (req) => {
      const item = getItem(req.params.id);
      if (!item) throw notFound();
      const b = req.body ?? ({} as any);
      if (!b.content) throw badRequest('Innhold mangler');
      const src = get<{ id: string }>('SELECT id FROM media_sources WHERE item_id = ? ORDER BY size DESC LIMIT 1', item.id);
      const row = addSubtitleFile({
        itemId: item.id, mediaSourceId: src?.id ?? null, source: 'uploaded', content: b.content, fileName: b.fileName || 'upload.srt',
        language: b.language ?? null, title: b.title ?? b.fileName ?? null, forced: b.forced,
      });
      return subtitleTrack(row);
    },
  );
}
