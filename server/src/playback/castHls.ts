/**
 * Builtin engine glue for casting (see cast.ts): subtitle renditions in the session's master playlist, WebVTT under the
 * session capability path (/api/hls/<sid>/sub-<id>.m3u8 | .hls.vtt | .vtt – the receiver sends no auth headers) and a
 * progress fallback from segment requests when the phone is asleep and doesn't report.
 */
import type { FastifyReply } from 'fastify';
import { getItem, isTextSub, savePosition, type SubtitleRow } from '../items.js';
import { getSubtitle, loadCues } from '../subtitles/manager.js';
import { toVtt } from '../subtitles/format.js';
import { SEGMENT_LENGTH, type HlsSession } from './hls.js';
import {
  CAST_KEEPALIVE_MS, TS_TIMESTAMP_ORIGIN, addSubtitleRenditions, subtitleMediaPlaylist, withTimestampMap, type CastRequest, type CastTarget,
} from './cast.js';

interface CastSession {
  target: CastTarget | null;
  hlsSubtitles: boolean;
  subtitleIds: string[]; // text subtitles of the item / source
  defaultId: string | null;
  lastProgressAt: number;
  lastAutoSave: number;
}

const info = new WeakMap<HlsSession, CastSession>();

export function castInfo(s: HlsSession) {
  return info.get(s);
}

/** Remember cast options for a new HLS session (no-op for ordinary playback). */
export function markCastSession(s: HlsSession, cast: CastRequest, subs: SubtitleRow[], selectedId: string | null) {
  if (!cast.target && !cast.hlsSubtitles) return;
  if (cast.target) s.idleTtlMs = CAST_KEEPALIVE_MS;
  const text = subs.filter((x) => isTextSub(x.format));
  info.set(s, {
    target: cast.target,
    hlsSubtitles: cast.hlsSubtitles,
    subtitleIds: text.map((x) => x.id),
    defaultId: text.some((x) => x.id === selectedId) ? selectedId : null,
    lastProgressAt: 0,
    lastAutoSave: 0,
  });
}

export function castMaster(s: HlsSession, master: string): string {
  const c = info.get(s);
  if (!c?.hlsSubtitles || !c.subtitleIds.length) return master;
  const subs = c.subtitleIds.map((id) => getSubtitle(id)).filter((x): x is SubtitleRow => !!x);
  return addSubtitleRenditions(
    master,
    subs.map((x) => ({ id: x.id, language: x.language, title: x.title, forced: !!x.forced, isDefault: x.id === c.defaultId, uri: `sub-${x.id}.m3u8` })),
  );
}

/** Serves sub-<id>.m3u8 / sub-<id>.hls.vtt / sub-<id>.vtt for cast sessions; null when `file` isn't a subtitle file. */
export async function castHlsFile(s: HlsSession, file: string, reply: FastifyReply): Promise<FastifyReply | null> {
  const m = /^sub-([A-Za-z0-9_-]+)\.(m3u8|hls\.vtt|vtt)$/.exec(file);
  if (!m) return null;
  const c = info.get(s);
  const id = m[1]!;
  const sub = c?.subtitleIds.includes(id) ? getSubtitle(id) : undefined;
  if (!sub) return reply.code(404).send({ error: 'Undertekst ikke funnet' });
  reply.header('Cache-Control', 'private, no-cache');
  if (m[2] === 'm3u8') return reply.type('application/vnd.apple.mpegurl').send(subtitleMediaPlaylist(s.duration, `sub-${id}.hls.vtt`));
  const vtt = toVtt(await loadCues(sub), sub.offset_ms);
  const body = m[2] === 'hls.vtt' ? withTimestampMap(vtt, s.plan.segmentType === 'ts' ? TS_TIMESTAMP_ORIGIN : 0) : vtt;
  return reply.type('text/vtt; charset=utf-8').send(body);
}

/** The phone reported progress for this session (it speaks for the receiver). */
export function noteCastProgress(s: HlsSession | undefined) {
  const c = s ? info.get(s) : undefined;
  if (c) c.lastProgressAt = Date.now();
}

/**
 * The TV fetched segment n. When the phone has been silent for a while (asleep, app suspended), keep «Fortsett å se»
 * moving from the receiver's requests: position ≈ segment start minus the receiver's read-ahead buffer.
 */
export function noteCastSegment(s: HlsSession, n: number) {
  const c = info.get(s);
  if (!c?.target) return;
  const t = Date.now();
  if (t - c.lastProgressAt < 45_000 || t - c.lastAutoSave < 30_000) return;
  const position = n * SEGMENT_LENGTH - 60;
  if (position < 30) return;
  const item = getItem(s.itemId);
  if (!item) return;
  c.lastAutoSave = t;
  s.position = position;
  savePosition(s.userId, item, position);
}
