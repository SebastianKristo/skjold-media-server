/**
 * Subtitles in engine mode: tracks come from Jellyfin's MediaStreams, text is fetched from Jellyfin
 * (/Videos/{id}/{mediaSourceId}/Subtitles/{index}/0/Stream.srt) and Skjold's cue editor / offset works on top
 * (edits and offsets are stored in Skjold). Online search uses Jellyfin's subtitle providers, with Skjold's own
 * OpenSubtitles integration as a fallback; results are uploaded into Jellyfin.
 */
import fs from 'node:fs';
import path from 'node:path';
import { get, run } from '../../db.js';
import { paths } from '../../config.js';
import { badRequest, notFound, now, sleep, HttpError } from '../../util/misc.js';
import { normalizeLang } from '../../util/lang.js';
import { parseCues, toSrt, toVtt, sanitizeCues, decodeSubtitle, type Cue } from '../../subtitles/format.js';
import { searchOpenSubtitles, downloadOpenSubtitles } from '../../subtitles/opensubtitles.js';
import { getSettings } from '../../settings.js';
import { requireAdmin } from '../../auth.js';
import { on, PASS } from '../router.js';
import { jf, jfFetch } from './client.js';
import { subtitleKey, subtitleTracks, type Dto, type SubState } from './map.js';
import { getDto, forgetItem, itemById } from './items.js';
import './store.js';

const parseId = (file: string) => file.replace(/\.(vtt|srt)$/i, '');
const isEngineSub = (id: string) => /^js_[0-9a-f]{32}_[ex][0-9a-f]+$/i.test(id);

interface Resolved {
  id: string;
  itemId: string;
  ms: Dto;
  stream: Dto;
  state: SubState | undefined;
}

async function resolve(id: string): Promise<Resolved> {
  const m = /^js_([0-9a-f]{32})_(.+)$/i.exec(id);
  if (!m) throw notFound();
  const msId = m[1]!;
  const d = await itemById(msId, 'MediaSources').catch(() => null);
  const ms = d?.MediaSources?.find((x: Dto) => x.Id === msId) ?? d?.MediaSources?.[0];
  if (!d || !ms) throw notFound();
  const stream = (ms.MediaStreams ?? []).find((s: Dto) => s.Type === 'Subtitle' && subtitleKey(ms, s) === m[2]);
  if (!stream) throw notFound('Undertekst finnes ikke lenger');
  return { id, itemId: d.Id, ms, stream, state: get<SubState>('SELECT * FROM jf_subtitles WHERE id = ?', id) };
}

function track(r: Resolved) {
  return subtitleTracks(r.itemId, r.ms).find((t) => t.id === r.id)!;
}

function upsertState(r: Resolved, patch: Partial<Record<'offset_ms' | 'edited_path' | 'language' | 'title' | 'forced' | 'source', unknown>>) {
  run(
    `INSERT INTO jf_subtitles (id, item_id, media_source_id, stream_index, updated_at) VALUES (?, ?, ?, ?, ?)
     ON CONFLICT(id) DO UPDATE SET stream_index = excluded.stream_index, updated_at = excluded.updated_at`,
    r.id, r.itemId, r.ms.Id, r.stream.Index, now(),
  );
  for (const [k, v] of Object.entries(patch)) run(`UPDATE jf_subtitles SET ${k} = ? WHERE id = ?`, v as any, r.id);
}

const inflight = new Map<string, Promise<Cue[]>>();

async function loadCues(r: Resolved, original = false): Promise<Cue[]> {
  if (!r.stream.IsTextSubtitleStream) throw new HttpError(415, 'Bildebaserte undertekster kan ikke vises som tekst');
  if (!original && r.state?.edited_path && fs.existsSync(r.state.edited_path)) return parseCues(fs.readFileSync(r.state.edited_path, 'utf8'));
  const cache = path.join(paths.subtitles, `${r.id}.srt`);
  if (fs.existsSync(cache)) return parseCues(fs.readFileSync(cache, 'utf8'));
  let p = inflight.get(r.id);
  if (!p) {
    p = (async () => {
      const res = await jfFetch('GET', `/Videos/${r.itemId}/${r.ms.Id}/Subtitles/${r.stream.Index}/0/Stream.srt`, { timeoutMs: 10 * 60_000 });
      if (!res.ok) throw new HttpError(502, `Kunne ikke hente undertekst fra Jellyfin (${res.status})`);
      const cues = parseCues(decodeSubtitle(Buffer.from(await res.arrayBuffer())));
      fs.writeFileSync(cache, toSrt(cues), 'utf8');
      return cues;
    })().finally(() => inflight.delete(r.id));
    inflight.set(r.id, p);
  }
  return p;
}

function dropCache(id: string) {
  fs.rmSync(path.join(paths.subtitles, `${id}.srt`), { force: true });
}

/** Wait for a new subtitle stream to show up on the item after an upload / download. */
async function awaitNewTrack(userId: string, itemId: string, before: Set<string>, mark: 'downloaded' | 'uploaded', meta: { language?: string | null; title?: string | null }) {
  for (let i = 0; i < 20; i++) {
    await sleep(i < 5 ? 500 : 1000);
    forgetItem(itemId);
    const d = await getDto(userId, itemId, { fresh: true }).catch(() => null);
    const ms = d?.MediaSources?.[0];
    if (!ms) continue;
    const tracks = subtitleTracks(d!.Id, ms);
    const fresh = tracks.find((t) => !before.has(t.id));
    if (fresh) {
      const stream = (ms.MediaStreams ?? []).find((s: Dto) => s.Index === fresh.streamIndex);
      const r: Resolved = { id: fresh.id, itemId: d!.Id, ms, stream, state: undefined };
      upsertState(r, { source: mark, ...(meta.title ? { title: meta.title } : {}) });
      return subtitleTracks(d!.Id, ms).find((t) => t.id === fresh.id)!;
    }
  }
  throw new HttpError(504, 'Jellyfin brukte for lang tid på å registrere underteksten');
}

async function currentIds(userId: string, itemId: string) {
  const d = await getDto(userId, itemId, { fresh: true });
  const ms = d.MediaSources?.[0];
  if (!ms) throw notFound('Ingen mediefil');
  return { d, ms, ids: new Set(subtitleTracks(d.Id, ms).map((t) => t.id)) };
}

async function uploadToJellyfin(itemId: string, content: string, fileName: string, language: string | null, forced?: boolean, hi?: boolean) {
  const ext = (path.extname(fileName).slice(1).toLowerCase() || 'srt').replace(/[^a-z0-9]/g, '');
  const format = ext === 'vtt' ? 'vtt' : ['ass', 'ssa', 'srt', 'sub', 'smi'].includes(ext) ? ext : 'srt';
  if ((format === 'srt' || format === 'vtt') && parseCues(content).length === 0) throw badRequest('Fant ingen gyldige undertekster i filen');
  await jf('POST', `/Videos/${itemId}/Subtitles`, {
    body: {
      Language: normalizeLang(language) ?? 'und',
      Format: format,
      IsForced: !!forced,
      IsHearingImpaired: !!hi,
      Data: Buffer.from(content, 'utf8').toString('base64'),
    },
    timeoutMs: 60_000,
  });
}

export function registerSubtitles() {
  on('GET', '/api/subtitles/:file', async (req, reply, p) => {
    const id = parseId(p.file!);
    if (!isEngineSub(id)) return PASS;
    const r = await resolve(id);
    const q = req.query as Record<string, string>;
    const cues = await loadCues(r, q.original === '1');
    const offset = q.offsetMs !== undefined ? Number(q.offsetMs) || 0 : r.state?.offset_ms ?? 0;
    reply.header('Cache-Control', 'no-cache');
    if (p.file!.toLowerCase().endsWith('.srt')) {
      reply.header('Content-Disposition', `attachment; filename="${id}.${normalizeLang(r.stream.Language) ?? 'und'}.srt"`);
      return reply.type('application/x-subrip; charset=utf-8').send(toSrt(cues, offset));
    }
    return reply.type('text/vtt; charset=utf-8').send(toVtt(cues, offset));
  });

  on('GET', '/api/subtitles/:id/cues', async (req, _r, p) => {
    if (!isEngineSub(p.id!)) return PASS;
    const r = await resolve(p.id!);
    return { cues: await loadCues(r, (req.query as any).original === '1'), offsetMs: r.state?.offset_ms ?? 0, edited: !!r.state?.edited_path };
  });

  on('PUT', '/api/subtitles/:id/cues', async (req, _r, p) => {
    if (!isEngineSub(p.id!)) return PASS;
    requireAdmin(req);
    const r = await resolve(p.id!);
    const cues = sanitizeCues((req.body as any)?.cues);
    if (!cues.length) throw badRequest('Ingen gyldige linjer');
    const file = path.join(paths.subtitles, `${r.id}.edited.srt`);
    fs.writeFileSync(file, toSrt(cues), 'utf8');
    upsertState(r, { edited_path: file });
    return track(await resolve(p.id!));
  });

  on('PATCH', '/api/subtitles/:file', async (req, _r, p) => {
    const id = parseId(p.file!);
    if (!isEngineSub(id)) return PASS;
    const r = await resolve(id);
    const b = (req.body ?? {}) as { offsetMs?: number; language?: string; title?: string; forced?: boolean };
    const patch: Record<string, unknown> = {};
    if (b.offsetMs !== undefined) patch.offset_ms = Math.round(Number(b.offsetMs) || 0);
    if (b.language !== undefined || b.title !== undefined || b.forced !== undefined) {
      requireAdmin(req);
      if (b.language !== undefined) patch.language = normalizeLang(b.language);
      if (b.title !== undefined) patch.title = b.title || null;
      if (b.forced !== undefined) patch.forced = b.forced ? 1 : 0;
    }
    upsertState(r, patch);
    return track(await resolve(id));
  });

  on('DELETE', '/api/subtitles/:file', async (req, _r, p) => {
    const id = parseId(p.file!);
    if (!isEngineSub(id)) return PASS;
    requireAdmin(req);
    const r = await resolve(id);
    if ((req.query as any).revert === '1') {
      if (r.state?.edited_path) fs.rmSync(r.state.edited_path, { force: true });
      upsertState(r, { edited_path: null });
      return track(await resolve(id));
    }
    if (!r.stream.IsExternal) throw badRequest('Kan bare slette eksterne, nedlastede eller opplastede undertekster');
    await jf('DELETE', `/Videos/${r.itemId}/Subtitles/${r.stream.Index}`);
    for (const f of [r.state?.edited_path, path.join(paths.subtitles, `${id}.srt`)]) if (f) fs.rmSync(f, { force: true });
    run('DELETE FROM jf_subtitles WHERE id = ?', id);
    forgetItem(r.itemId);
    return { ok: true };
  });

  on('GET', '/api/items/:id/subtitles/search', async (req, _r, p) => {
    const d = await getDto(req.user.id, p.id!);
    const languages = String((req.query as any).language || getSettings().subtitleLanguages || 'nor,eng')
      .split(',').map((s) => normalizeLang(s.trim())).filter(Boolean) as string[];
    const results: any[] = [];
    const jfResults = await Promise.all(
      languages.map((lang) =>
        jf<Dto[]>('GET', `/Items/${d.Id}/RemoteSearch/Subtitles/${lang}`, { query: { isPerfectMatch: false }, timeoutMs: 60_000 }).catch(() => [] as Dto[]),
      ),
    );
    jfResults.forEach((list, i) => {
      for (const s of list ?? []) {
        results.push({
          provider: 'jellyfin',
          id: s.Id,
          language: normalizeLang(s.ThreeLetterISOLanguageName) ?? languages[i],
          release: s.Name ?? s.Comment ?? '',
          fileName: s.Name ?? '',
          downloads: s.DownloadCount ?? 0,
          rating: s.CommunityRating ?? 0,
          hearingImpaired: !!s.HearingImpaired,
          forced: !!s.Forced,
          hashMatch: !!s.IsHashMatch,
          fps: s.FrameRate ?? null,
          source: s.ProviderName ?? null,
        });
      }
    });
    // Fallback: Skjold's own OpenSubtitles integration (no Jellyfin subtitle plugin installed)
    if (!results.length && getSettings().openSubtitlesApiKey) {
      const ms = d.MediaSources?.[0];
      const series = d.Type === 'Episode' && d.SeriesId ? await getDto(req.user.id, d.SeriesId).catch(() => null) : null;
      const os = await searchOpenSubtitles(
        d.Type === 'Episode'
          ? {
              languages,
              parentTmdbId: series?.ProviderIds?.Tmdb ? Number(series.ProviderIds.Tmdb) : null,
              season: d.ParentIndexNumber,
              episode: d.IndexNumber,
              query: `${d.SeriesName ?? ''} S${String(d.ParentIndexNumber).padStart(2, '0')}E${String(d.IndexNumber).padStart(2, '0')}`,
              file: ms?.Path && fs.existsSync(ms.Path) ? ms.Path : undefined,
            }
          : {
              languages,
              tmdbId: d.ProviderIds?.Tmdb ? Number(d.ProviderIds.Tmdb) : null,
              imdbId: d.ProviderIds?.Imdb ?? null,
              query: `${d.Name} ${d.ProductionYear ?? ''}`.trim(),
              file: ms?.Path && fs.existsSync(ms.Path) ? ms.Path : undefined,
            },
      ).catch(() => []);
      results.push(...os);
    }
    return results;
  });

  on('POST', '/api/items/:id/subtitles/download', async (req, _r, p) => {
    const b = (req.body ?? {}) as { provider: string; id: string; language?: string; hearingImpaired?: boolean; forced?: boolean; release?: string };
    const { d, ids } = await currentIds(req.user.id, p.id!);
    if (b.provider === 'jellyfin') {
      await jf('POST', `/Items/${d.Id}/RemoteSearch/Subtitles/${encodeURIComponent(b.id)}`, { timeoutMs: 120_000 });
    } else if (b.provider === 'opensubtitles') {
      const { content, fileName } = await downloadOpenSubtitles(b.id);
      await uploadToJellyfin(d.Id, decodeSubtitle(content), fileName, b.language ?? null, b.forced, b.hearingImpaired);
    } else throw badRequest('Ukjent leverandør');
    return awaitNewTrack(req.user.id, d.Id, ids, 'downloaded', { title: b.release ? b.release.slice(0, 120) : null });
  });

  on('POST', '/api/items/:id/subtitles', async (req, _r, p) => {
    const b = (req.body ?? {}) as { fileName: string; language?: string; content: string; title?: string; forced?: boolean };
    if (!b.content) throw badRequest('Innhold mangler');
    const { d, ids } = await currentIds(req.user.id, p.id!);
    await uploadToJellyfin(d.Id, b.content, b.fileName || 'upload.srt', b.language ?? null, b.forced);
    return awaitNewTrack(req.user.id, d.Id, ids, 'uploaded', { title: b.title ?? b.fileName ?? null });
  });
}

/** WebVTT with Skjold's edits + offset, for cast receivers (served under the playback session's capability path). */
export async function engineVtt(id: string): Promise<string> {
  if (!isEngineSub(id)) throw notFound();
  const r = await resolve(id);
  return toVtt(await loadCues(r), r.state?.offset_ms ?? 0);
}

export { dropCache };
