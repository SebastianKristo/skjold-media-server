import fs from 'node:fs';
import path from 'node:path';
import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';
import { all, get, run, json, tx } from '../db.js';
import { requireAdmin } from '../auth.js';
import {
  getItem, sources, summary, subtitlesFor, audioTracks, segmentsFor, nextEpisode, savePosition, type MediaSourceRow, type SubtitleRow,
  isTextSub,
} from '../items.js';
import { plan, qualityById, QUALITIES, DEFAULT_PROFILE, type DeviceProfile } from '../playback/profiles.js';
import { createSession, getSession, destroySession, masterPlaylist, mediaPlaylist, ensureSegment, ensureInit, listSessions } from '../playback/hls.js';
import type { AudioInfo, VideoInfo } from '../library/probe.js';
import { notFound, badRequest, newId, now } from '../util/misc.js';
import { queueDetectionForItem } from '../segments/detect.js';
import { trickplayInfo, trickplaySheet, queueTrickplay } from '../trickplay.js';
import { getSettings } from '../settings.js';
import { activeTranscodes } from '../playback/hls.js';
import { HttpError } from '../util/misc.js';
import { castRequest, castDevice, castPlan, castResponse } from '../playback/cast.js';
import { markCastSession, castMaster, castHlsFile, noteCastSegment, noteCastProgress } from '../playback/castHls.js';

function trickplayFor(itemId: string) {
  const info = trickplayInfo(itemId);
  // Generated on demand only with «planlagt oppgave og når media legges til» (Biblioteker › Innstillinger)
  if (!info && getSettings().trickplayMode === 'scheduledAndAdded') queueTrickplay([itemId]);
  return info;
}

const MIME: Record<string, string> = {
  mp4: 'video/mp4', m4v: 'video/mp4', mov: 'video/quicktime', mkv: 'video/x-matroska', webm: 'video/webm',
  avi: 'video/x-msvideo', ts: 'video/mp2t', m2ts: 'video/mp2t', wmv: 'video/x-ms-wmv', mpg: 'video/mpeg', mpeg: 'video/mpeg',
};

interface DirectSession {
  id: string;
  userId: string;
  itemId: string;
  deviceName: string;
  lastAccess: number;
  position: number;
  method: string;
}
const directSessions = new Map<string, DirectSession>();

export function sendFileRange(req: FastifyRequest, reply: FastifyReply, file: string, contentType: string, downloadName?: string) {
  const stat = fs.statSync(file);
  const size = stat.size;
  reply.header('Accept-Ranges', 'bytes');
  reply.header('Content-Type', contentType);
  if (downloadName) reply.header('Content-Disposition', `attachment; filename*=UTF-8''${encodeURIComponent(downloadName)}`);
  const range = req.headers.range;
  if (range) {
    const m = range.match(/bytes=(\d*)-(\d*)/);
    if (!m) return reply.code(416).header('Content-Range', `bytes */${size}`).send();
    let start = m[1] ? Number(m[1]) : NaN;
    let end = m[2] ? Number(m[2]) : size - 1;
    if (Number.isNaN(start)) {
      start = size - end;
      end = size - 1;
    }
    end = Math.min(end, size - 1);
    if (start > end || start >= size) return reply.code(416).header('Content-Range', `bytes */${size}`).send();
    reply.code(206);
    reply.header('Content-Range', `bytes ${start}-${end}/${size}`);
    reply.header('Content-Length', String(end - start + 1));
    return reply.send(fs.createReadStream(file, { start, end }));
  }
  reply.header('Content-Length', String(size));
  return reply.send(fs.createReadStream(file));
}

function pickAudio(audio: AudioInfo[], preferred: string | null, requested: number | undefined): number | null {
  if (!audio.length) return null;
  if (requested !== undefined && requested !== null && audio[requested]) return requested;
  if (preferred) {
    const hit = audio.find((a) => a.language === preferred);
    if (hit) return hit.audioIndex;
  }
  const def = audio.find((a) => a.default);
  return def ? def.audioIndex : 0;
}

function pickSubtitle(
  subs: SubtitleRow[],
  prefs: { subtitleMode: string; subtitleLanguage: string | null },
  audioLang: string | null,
): SubtitleRow | null {
  const lang = prefs.subtitleLanguage;
  if (prefs.subtitleMode === 'off' || !lang) return null;
  const inLang = subs.filter((s) => s.language === lang);
  const score = (s: SubtitleRow) => (isTextSub(s.format) ? 2 : 0) + (s.source === 'embedded' ? 0 : 1) + (s.hearing_impaired ? -1 : 0);
  const full = inLang.filter((s) => !s.forced).sort((a, b) => score(b) - score(a));
  const forced = inLang.filter((s) => s.forced).sort((a, b) => score(b) - score(a));
  switch (prefs.subtitleMode) {
    case 'always':
      return full[0] ?? forced[0] ?? null;
    case 'forcedOnly':
      return forced[0] ?? null;
    default: // auto: show full subs when audio is in another language, otherwise only forced
      if (audioLang && audioLang === lang) return forced[0] ?? null;
      return full[0] ?? forced[0] ?? null;
  }
}

export default async function playbackRoutes(app: FastifyInstance) {
  app.get('/api/qualities', async () => QUALITIES);

  // Trickplay sheets – public like images (item ids are unguessable).
  app.get<{ Params: { itemId: string; width: string; file: string } }>('/api/trickplay/:itemId/:width/:file', async (req, reply) => {
    const index = Number(req.params.file.replace(/\.jpg$/i, ''));
    const file = trickplaySheet(req.params.itemId, Number(req.params.width), index);
    if (!file) throw notFound();
    reply.header('Cache-Control', 'private, max-age=86400');
    return reply.type('image/jpeg').send(fs.createReadStream(file));
  });

  app.post<{
    Params: { id: string };
    Body: { mediaSourceId?: string; quality?: string; startPosition?: number; audioIndex?: number; subtitleId?: string | null; burnSubtitles?: boolean; device?: DeviceProfile;
      // Casting (docs/API.md «Casting»): receiver hint, subtitles inside HLS, phone on the server's LAN, queued cast item
      castTarget?: 'chromecast' | 'airplay'; subtitleDelivery?: 'sidecar' | 'hls'; sameNetwork?: boolean; castQueued?: boolean;
      // The client could not play the previous answer (direct file / HLS stream) – see docs/API.md «Playback»
      noDirectPlay?: boolean; forceTranscode?: boolean };
  }>('/api/items/:id/playback', async (req) => {
    const item = getItem(req.params.id);
    if (!item || (item.type !== 'movie' && item.type !== 'episode')) throw notFound();
    const b = req.body ?? {};
    const srcs = sources(item.id);
    const src: MediaSourceRow | undefined = b.mediaSourceId ? srcs.find((s) => s.id === b.mediaSourceId) : srcs[0];
    if (!src) throw notFound('Ingen mediefil');
    if (!fs.existsSync(src.path)) throw notFound('Mediefilen er ikke tilgjengelig (frakoblet disk?)');
    const cast = castRequest(b);
    const device: DeviceProfile = castDevice(b.device, cast, DEFAULT_PROFILE);
    const quality = qualityById(b.quality);
    const audio = json<AudioInfo[]>(src.audio, []);
    const video = json<VideoInfo | null>(src.video, null);
    const prefs = req.user.preferences;
    const audioIndex = pickAudio(audio, prefs.audioLanguage, b.audioIndex);
    const subRows = all<SubtitleRow>('SELECT * FROM subtitles WHERE item_id = ? AND (media_source_id IS NULL OR media_source_id = ?)', item.id, src.id);
    let selectedSub: SubtitleRow | null = null;
    if (b.subtitleId === undefined) selectedSub = pickSubtitle(subRows, prefs, audioIndex !== null ? audio[audioIndex]?.language ?? null : null);
    else if (b.subtitleId) selectedSub = subRows.find((s) => s.id === b.subtitleId) ?? null;
    const burn = selectedSub && (!isTextSub(selectedSub.format) || b.burnSubtitles) && selectedSub.source === 'embedded' && !isTextSub(selectedSub.format)
      ? selectedSub.stream_index
      : null;

    const p0 = plan({ container: src.container, bitrate: src.bitrate, video, audio, device, quality, audioIndex, burnSubStream: burn,
      noDirect: b.noDirectPlay === true, forceTranscode: b.forceTranscode === true });
    const p = castPlan(p0, cast, video?.codec ?? null, audio[p0.audioIndex]?.codec ?? null);
    // Avspilling › Innstillinger: «Slå av videotranskoding» and «Maks samtidige transkodinger»
    const st = getSettings();
    if (p.method === 'transcode' && st.disableVideoTranscoding) {
      throw new HttpError(409, `Videoen må transkodes for denne enheten (${p.reason.join(', ') || 'ikke støttet'}), men videotranskoding er slått av på serveren`);
    }
    if (p.method === 'transcode' && !b.castQueued && st.maxTranscodes > 0 && activeTranscodes() >= st.maxTranscodes) {
      throw new HttpError(503, `Serveren transkoder allerede ${st.maxTranscodes} ${st.maxTranscodes === 1 ? 'strøm' : 'strømmer'} – prøv igjen senere eller velg Original kvalitet`);
    }
    const startPosition = Math.max(0, Math.min(Number(b.startPosition) || 0, Math.max(0, src.duration - 5)));
    let sessionId: string;
    let url: string;
    if (p.method === 'direct') {
      sessionId = newId();
      directSessions.set(sessionId, { id: sessionId, userId: req.user.id, itemId: item.id, deviceName: device.name, lastAccess: Date.now(), position: startPosition, method: 'direct' });
      url = `/api/stream/${src.id}`;
    } else {
      const s = createSession({
        userId: req.user.id, itemId: item.id, sourceId: src.id, sourcePath: src.path, duration: src.duration, plan: p, video, deviceName: device.name,
        audioCodec: audio[p.audioIndex]?.codec ?? null,
      });
      s.position = startPosition;
      markCastSession(s, cast, subRows, selectedSub?.id ?? null);
      // A queued cast episode isn't playing yet – don't count it as an active transcode
      if (b.castQueued) s.lastAccess = Date.now() - 61_000;
      sessionId = s.id;
      url = `/api/hls/${s.id}/master.m3u8`;
    }
    const next = nextEpisode(item);
    req.log.info({ item: item.title, method: p.method, reason: p.reason }, 'playback');
    return {
      sessionId,
      method: p.method,
      url,
      isHls: p.method !== 'direct',
      duration: src.duration,
      startPosition,
      mediaSourceId: src.id,
      quality: quality.id,
      audioTracks: audioTracks(src),
      subtitleTracks: subtitlesFor(item.id, src.id),
      selectedAudioIndex: audioIndex,
      selectedSubtitleId: selectedSub?.id ?? null,
      subtitleBurnedIn: burn !== null,
      segments: segmentsFor(item.id),
      nextEpisode: next ? summary(next, req.user.id) : null,
      transcodeReasons: p.reason,
      trickplayUrl: null,
      trickplay: trickplayFor(item.id),
      ...castResponse(req, cast, {
        url,
        isHls: p.method !== 'direct',
        segmentFormat: p.segmentType,
        subtitles: subRows.filter((x) => isTextSub(x.format))
          .map((x) => ({ id: x.id, language: x.language, title: x.title, forced: !!x.forced, path: `/api/hls/${sessionId}/sub-${x.id}.vtt` })),
      }),
    };
  });

  app.get<{ Params: { sourceId: string }; Querystring: { download?: string } }>('/api/stream/:sourceId', async (req, reply) => {
    const src = get<MediaSourceRow>('SELECT * FROM media_sources WHERE id = ?', req.params.sourceId);
    if (!src || !fs.existsSync(src.path)) throw notFound();
    const ext = path.extname(src.path).slice(1).toLowerCase();
    return sendFileRange(req, reply, src.path, MIME[ext] ?? 'application/octet-stream', req.query.download ? path.basename(src.path) : undefined);
  });

  // HLS endpoints – the session id acts as the capability, so players need no auth headers.
  app.get<{ Params: { sid: string; file: string } }>('/api/hls/:sid/:file', async (req, reply) => {
    const s = getSession(req.params.sid);
    if (!s) throw notFound('Avspillingsøkten er utløpt');
    const f = req.params.file;
    reply.header('Cache-Control', 'private, no-cache');
    if (f === 'master.m3u8') return reply.type('application/vnd.apple.mpegurl').send(castMaster(s, masterPlaylist(s)));
    if (f === 'index.m3u8') return reply.type('application/vnd.apple.mpegurl').send(mediaPlaylist(s));
    if (f === 'init.mp4') {
      const file = await ensureInit(s);
      if (!file) throw notFound();
      return reply.type('video/mp4').send(fs.readFileSync(file));
    }
    const subFile = await castHlsFile(s, f, reply);
    if (subFile) return subFile;
    const m = f.match(/^seg-(\d+)\.(ts|m4s)$/);
    if (!m) throw notFound();
    const n = Number(m[1]);
    noteCastSegment(s, n);
    const file = await ensureSegment(s, n);
    if (!file) throw notFound('Segment ikke tilgjengelig');
    return reply.type(m[2] === 'ts' ? 'video/mp2t' : 'video/iso.segment').send(fs.readFileSync(file));
  });

  app.delete<{ Params: { sid: string } }>('/api/hls/:sid', async (req) => {
    destroySession(req.params.sid);
    directSessions.delete(req.params.sid);
    return { ok: true };
  });

  app.post<{ Body: { itemId: string; sessionId?: string; position: number; paused?: boolean; event?: 'start' | 'progress' | 'stop' } }>(
    '/api/playback/progress',
    async (req) => {
      const b = req.body ?? ({} as any);
      const item = getItem(b.itemId);
      if (!item) throw notFound();
      const position = Math.max(0, Number(b.position) || 0);
      const finished = savePosition(req.user.id, item, position);
      if (b.sessionId) {
        const s = getSession(b.sessionId);
        if (s) s.position = position;
        // Cast: the phone reports for the receiver, whose segment requests come from another IP – keyed by session only
        noteCastProgress(s);
        const d = directSessions.get(b.sessionId);
        if (d) {
          d.position = position;
          d.lastAccess = Date.now();
        }
        if (b.event === 'stop') {
          directSessions.delete(b.sessionId);
        }
      }
      return { ok: true, played: finished };
    },
  );

  app.get('/api/sessions', async (req) => {
    requireAdmin(req);
    const users = new Map(all<{ id: string; username: string }>('SELECT id, username FROM users').map((u) => [u.id, u.username]));
    const t = Date.now();
    for (const [k, d] of directSessions) if (t - d.lastAccess > 5 * 60_000) directSessions.delete(k);
    const out = [
      ...listSessions().map((s) => ({ id: s.id, user: users.get(s.userId), itemId: s.itemId, device: s.deviceName, method: s.plan.method, position: s.position, reasons: s.plan.reason, active: t - s.lastAccess < 60_000 })),
      ...[...directSessions.values()].map((d) => ({ id: d.id, user: users.get(d.userId), itemId: d.itemId, device: d.deviceName, method: 'direct', position: d.position, reasons: [], active: true })),
    ];
    return out.map((o) => {
      const it = getItem(o.itemId);
      return { ...o, title: it ? (it.type === 'episode' ? `${getItem(it.show_id!)?.title ?? ''} – ${it.title}` : it.title) : null };
    });
  });

  // ---- Segments ----
  app.get<{ Params: { id: string } }>('/api/items/:id/segments', async (req) => segmentsFor(req.params.id));

  app.put<{ Params: { id: string }; Body: { segments: { type: string; start: number; end: number }[] } }>('/api/items/:id/segments', async (req) => {
    requireAdmin(req);
    const item = getItem(req.params.id);
    if (!item) throw notFound();
    const segs = (req.body?.segments ?? []).filter(
      (s) => ['intro', 'recap', 'credits', 'preview'].includes(s.type) && Number.isFinite(s.start) && Number.isFinite(s.end) && s.end > s.start,
    );
    if (!Array.isArray(req.body?.segments)) throw badRequest('segments mangler');
    tx(() => {
      // Manual list replaces everything for the given types; types not present are cleared too.
      run('DELETE FROM segments WHERE item_id = ?', item.id);
      for (const s of segs)
        run('INSERT INTO segments (id, item_id, type, start, "end", source, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)', newId(), item.id, s.type, s.start, s.end, 'manual', now());
    });
    return segmentsFor(item.id);
  });

  app.post<{ Params: { id: string } }>('/api/items/:id/detect-segments', async (req) => {
    requireAdmin(req);
    const t = queueDetectionForItem(req.params.id);
    if (!t) throw notFound();
    return { taskId: t.id };
  });
}
