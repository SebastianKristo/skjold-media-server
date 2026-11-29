/**
 * Casting (Chromecast / AirPlay): the phone is the remote and the TV fetches the HLS stream by itself.
 *
 * - `castTarget` in the playback request (or device profile `cast`) picks a TV-friendly decision: never a direct file
 *   (the receiver can't send auth headers – HLS URLs are capabilities), Chromecast limits (H.264 High ≤ 4.1, 1080p, SDR,
 *   HEVC only if the client lists it) and fMP4 when AC-3/E-AC-3 is passed through.
 * - `subtitleDelivery: 'hls'` puts the text subtitles into the master playlist as WebVTT renditions, so the TV shows them
 *   (the app's own overlay isn't visible there). Image subtitles are burned in (same rule as always).
 * - Absolute URLs (`castUrl`, `castBaseUrl`, `castSubtitles[].url`) because the receiver fetches them itself; LAN address
 *   preferred when the client says it is on the same network as the server.
 *
 * Pure helpers only (no database) – the builtin engine glue is in castHls.ts, Jellyfin's in engine/jellyfin/playback.ts.
 */
import fs from 'node:fs';
import type { FastifyRequest } from 'fastify';
import { getSettings } from '../settings.js';
import { langName, langTo2 } from '../util/lang.js';
import { localUrls } from '../cloud/pairing.js';
import type { DeviceProfile, EncodePlan } from './profiles.js';

export type CastTarget = 'chromecast' | 'airplay';
export interface CastRequest {
  target: CastTarget | null;
  /** Text subtitles as HLS WebVTT renditions in the master playlist. */
  hlsSubtitles: boolean;
  /** The client says it is on the same network as the server – prefer the LAN address for the receiver. */
  sameNetwork: boolean;
}

/** Cast sessions (queued episodes included) live this long without requests – the TV reaches them later. */
export const CAST_KEEPALIVE_MS = 12 * 3600_000;

/**
 * ffmpeg's MPEG-TS muxer starts PTS at 1.4 s (muxdelay + muxpreload, 90 kHz units), with -copyts/-start_at_zero the
 * playlist's time 0 is there. HLS WebVTT segments anchor cue time 0 to it with X-TIMESTAMP-MAP. fMP4 starts at 0.
 */
export const TS_TIMESTAMP_ORIGIN = 126_000;

/** Chromecast / Google TV (Default Media Receiver). */
export const CAST_PROFILE: DeviceProfile = {
  name: 'cast',
  containers: [],
  videoCodecs: ['h264'],
  audioCodecs: ['aac', 'mp3', 'ac3', 'eac3'],
  maxHeight: 1080,
  supportsHdr: false,
  maxH264Level: 41,
};

const HLS_COPY_AUDIO = new Set(['aac', 'mp3', 'ac3', 'eac3']);

type CastBody = { castTarget?: unknown; subtitleDelivery?: unknown; sameNetwork?: unknown; device?: { name?: unknown } | null } | null | undefined;

export function castRequest(body: CastBody): CastRequest {
  const b = body ?? {};
  const target: CastTarget | null =
    b.castTarget === 'chromecast' || b.castTarget === 'airplay' ? b.castTarget : b.device?.name === 'cast' ? 'chromecast' : null;
  return { target, hlsSubtitles: b.subtitleDelivery === 'hls', sameNetwork: b.sameNetwork === true };
}

/** Device profile for the decision. Chromecast: the cast profile, the client may add HEVC / lower maxHeight / HDR. */
export function castDevice(device: Partial<DeviceProfile> | undefined | null, cast: CastRequest, fallback: DeviceProfile): DeviceProfile {
  if (cast.target !== 'chromecast') return { ...fallback, ...(device ?? {}) } as DeviceProfile;
  const d = device ?? {};
  const list = (v: unknown, def: string[]) => (Array.isArray(v) && v.length ? v.map((x) => String(x).toLowerCase()) : def);
  const video = list(d.videoCodecs, CAST_PROFILE.videoCodecs).filter((c) => c === 'h264' || c === 'hevc');
  return {
    ...CAST_PROFILE,
    videoCodecs: video.includes('h264') ? video : ['h264', ...video],
    audioCodecs: list(d.audioCodecs, CAST_PROFILE.audioCodecs),
    maxHeight: typeof d.maxHeight === 'number' && d.maxHeight > 0 ? d.maxHeight : CAST_PROFILE.maxHeight,
    supportsHdr: d.supportsHdr === true,
  };
}

/**
 * Adjust a decision for a TV receiver: a direct file becomes a remux to HLS (AVPlayer on Apple TV handles HLS best and
 * the stream needs no auth), and Chromecast gets fMP4 segments when AC-3 / E-AC-3 is copied.
 */
export function castPlan(p: EncodePlan, cast: CastRequest, videoCodec: string | null, audioCodec: string | null): EncodePlan {
  if (!cast.target) return p;
  let out = p;
  if (p.method === 'direct') {
    const audioCopy = !!audioCodec && HLS_COPY_AUDIO.has(audioCodec);
    out = {
      ...p,
      method: 'remux',
      videoCopy: true,
      audioCopy,
      segmentType: videoCodec === 'h264' ? 'ts' : 'fmp4',
      reason: [...p.reason, cast.target === 'airplay' ? 'HLS til AirPlay' : 'HLS til Chromecast'],
    };
  }
  if (cast.target === 'chromecast' && out.audioCopy && (audioCodec === 'ac3' || audioCodec === 'eac3') && out.segmentType === 'ts') {
    out = { ...out, segmentType: 'fmp4' };
  }
  return out;
}

// ───────────────────────────── Absolute URLs for the receiver

const PRIVATE_V4 = /^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|169\.254\.)/;

export function hostOnly(host: string) {
  const h = host.trim().toLowerCase();
  if (h.startsWith('[')) return h.slice(1, h.indexOf(']'));
  return h.replace(/:\d+$/, '');
}

export function isLoopbackHost(host: string) {
  const h = hostOnly(host);
  return h === 'localhost' || h.startsWith('127.') || h === '::1' || h === '0.0.0.0';
}

/** Addresses a TV on the same network can reach directly (private IPv4, .local / .lan, single-label names). */
export function isLanHost(host: string) {
  const h = hostOnly(host);
  if (isLoopbackHost(h)) return false;
  if (PRIVATE_V4.test(h)) return true;
  if (/^f[cd]|^fe80/.test(h) && h.includes(':')) return true;
  return /\.(local|lan|home|home\.arpa|internal)$/.test(h) || (!h.includes('.') && !h.includes(':'));
}

/** Rank detected LAN addresses: 192.168 › 10 › 172.16/12 (often Docker bridges – skipped inside a container). */
export function rankLanUrls(urls: string[], inContainer: boolean): string[] {
  const score = (u: string) => {
    const h = hostOnly(new URL(u).host);
    if (h.startsWith('192.168.')) return 3;
    if (h.startsWith('10.')) return 2;
    if (/^172\.(1[6-9]|2\d|3[01])\./.test(h)) return inContainer ? -1 : 1;
    return 0;
  };
  return urls.filter((u) => /^https?:\/\//i.test(u) && score(u) >= 0).sort((a, b) => score(b) - score(a));
}

export function chooseCastBase(origin: string, opts: { sameNetwork: boolean; lan: string[]; remote: string | null }): string {
  let host = '';
  try {
    host = new URL(origin).host;
  } catch {
    return opts.lan[0] ?? opts.remote ?? origin;
  }
  // The phone talks to localhost (simulator / dev) – the TV can't; use a LAN or the public address.
  if (isLoopbackHost(host)) return opts.lan[0] ?? opts.remote ?? origin;
  // Phone at home but connected through the public address: the TV is on the LAN too (Cast/AirPlay discovery needs it).
  if (opts.sameNetwork && !isLanHost(host) && opts.lan[0]) return opts.lan[0];
  return origin;
}

export function requestOrigin(req: FastifyRequest) {
  const host = (req as unknown as { host?: string }).host ?? req.hostname;
  return `${req.protocol}://${host}`.replace(/\/+$/, '');
}

let inContainer: boolean | null = null;
const containerized = () => (inContainer ??= fs.existsSync('/.dockerenv') || fs.existsSync('/run/.containerenv'));

/** Base URL (`http(s)://host[:port]`, no slash) the receiver should use. `SKJOLD_LOCAL_URLS` overrides LAN detection. */
export function castBaseFor(req: FastifyRequest, sameNetwork: boolean): string {
  const remote = getSettings().remoteUrl?.trim().replace(/\/+$/, '') || null;
  const lan = rankLanUrls(localUrls(), !process.env.SKJOLD_LOCAL_URLS && containerized());
  return chooseCastBase(requestOrigin(req), { sameNetwork, lan, remote: remote && /^https?:\/\//i.test(remote) ? remote : null });
}

export const absoluteUrl = (base: string, rel: string) => (/^https?:\/\//i.test(rel) ? rel : `${base}${rel.startsWith('/') ? '' : '/'}${rel}`);

// ───────────────────────────── Subtitles in HLS

export interface SubtitleRendition {
  id: string;
  language: string | null; // ISO 639-2/B
  title: string | null;
  forced: boolean;
  isDefault: boolean;
  uri: string;
}

const attr = (v: string) => v.replace(/["\r\n]/g, "'");

/** Inserts `#EXT-X-MEDIA:TYPE=SUBTITLES` renditions and `SUBTITLES="subs"` on every variant stream. */
export function addSubtitleRenditions(master: string, subs: SubtitleRendition[]): string {
  if (!subs.length) return master;
  const used = new Set<string>();
  const media = subs.map((s) => {
    let name = `${langName(s.language)}${s.title && s.title.toLowerCase() !== langName(s.language).toLowerCase() ? ` – ${s.title}` : ''}${s.forced ? ' (tvungen)' : ''}`;
    for (let n = 2; used.has(name); n++) name = `${name.replace(/ \d+$/, '')} ${n}`;
    used.add(name);
    const lang = langTo2(s.language) ?? s.language;
    return [
      '#EXT-X-MEDIA:TYPE=SUBTITLES',
      'GROUP-ID="subs"',
      `NAME="${attr(name)}"`,
      ...(lang && lang !== 'und' ? [`LANGUAGE="${attr(lang)}"`] : []),
      `DEFAULT=${s.isDefault ? 'YES' : 'NO'}`,
      'AUTOSELECT=YES',
      `FORCED=${s.forced ? 'YES' : 'NO'}`,
      `URI="${attr(s.uri)}"`,
    ].join(',');
  });
  const lines = master.split('\n');
  const first = lines.findIndex((l) => l.startsWith('#EXT-X-STREAM-INF:'));
  if (first < 0) return master;
  const out = lines.map((l) => (l.startsWith('#EXT-X-STREAM-INF:') && !/[:,]SUBTITLES=/.test(l) ? `${l},SUBTITLES="subs"` : l));
  out.splice(first, 0, ...media);
  return out.join('\n');
}

/** WebVTT media playlist with one segment covering the whole duration. */
export function subtitleMediaPlaylist(duration: number, vttUri: string): string {
  const d = Math.max(1, duration);
  return [
    '#EXTM3U',
    '#EXT-X-VERSION:3',
    `#EXT-X-TARGETDURATION:${Math.ceil(d)}`,
    '#EXT-X-MEDIA-SEQUENCE:0',
    '#EXT-X-PLAYLIST-TYPE:VOD',
    `#EXTINF:${d.toFixed(3)},`,
    vttUri,
    '#EXT-X-ENDLIST',
    '',
  ].join('\n');
}

/** Anchors WebVTT cue time 0 to the media timeline (`X-TIMESTAMP-MAP` in the header block). */
export function withTimestampMap(vtt: string, mpegts: number): string {
  const map = `X-TIMESTAMP-MAP=MPEGTS:${Math.round(mpegts)},LOCAL:00:00:00.000`;
  if (/^WEBVTT[^\n]*\n/.test(vtt)) return vtt.replace(/^(WEBVTT[^\n]*)\n/, `$1\n${map}\n`);
  return `WEBVTT\n${map}\n\n${vtt}`;
}

export interface CastSubtitleRef {
  id: string;
  language: string | null;
  title: string | null;
  forced: boolean;
  /** Relative capability path of the WebVTT file (no auth needed). */
  path: string;
}

/** Extra PlaybackInfo fields for casting. Absolute URLs – the receiver fetches them itself. */
export function castResponse(req: FastifyRequest, cast: CastRequest, opts: { url: string; isHls: boolean; segmentFormat?: 'ts' | 'fmp4'; subtitles: CastSubtitleRef[] }) {
  const base = castBaseFor(req, cast.sameNetwork);
  return {
    castTarget: cast.target,
    subtitleDelivery: (cast.hlsSubtitles && opts.isHls ? 'hls' : 'sidecar') as 'hls' | 'sidecar',
    castBaseUrl: base,
    castUrl: opts.isHls ? absoluteUrl(base, opts.url) : null,
    /** HLS segment container – Cast senders set hlsSegmentFormat / hlsVideoSegmentFormat from it. */
    hlsSegmentFormat: opts.isHls ? opts.segmentFormat ?? 'ts' : null,
    castSubtitles: opts.isHls && (cast.target || cast.hlsSubtitles)
      ? opts.subtitles.map((s) => ({ id: s.id, language: s.language, title: s.title, forced: s.forced, url: absoluteUrl(base, s.path) }))
      : [],
  };
}
