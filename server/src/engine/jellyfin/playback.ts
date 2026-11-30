/**
 * Playback through Jellyfin: PlaybackInfo decides direct play / remux / transcode, HLS is proxied through Skjold
 * under a capability path (/api/engine/s/<sessionKey>/videos/…) so relative playlist URLs keep working, the API
 * key never reaches clients and Jellyfin stays on localhost. Progress is reported to Jellyfin's session API.
 */
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { Readable } from 'node:stream';
import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';
import { all } from '../../db.js';
import { requireAdmin } from '../../auth.js';
import { HttpError, notFound } from '../../util/misc.js';
import { qualityById, DEFAULT_PROFILE, deviceCanDirectPlay, type DeviceProfile, type Quality } from '../../playback/profiles.js';
import { getSettings } from '../../settings.js';
import { activateHwFallback, effectiveHwAccel, ffmpegFailureFor, setTranscodeLogger, type FfmpegFailure } from './transcode.js';
import { sendFileRange } from '../../routes/playback.js';
import { on } from '../router.js';
import { engineActive } from '../state.js';
import { jf, jfFetch, ticks, seconds } from './client.js';
import { jfUser, jfUserToken, deviceIdFor } from './users.js';
import { audioStreams, audioTrack, subtitleTracks, summary, containerOf, type Dto } from './map.js';
import { getDto, playableDto, nextEpisodeOf, segmentsFor, forgetItem, itemById } from './items.js';
import { engineVtt } from './subtitles.js';
import { castRequest, castDevice, castResponse, CAST_KEEPALIVE_MS } from '../../playback/cast.js';

interface PlaySession {
  key: string;
  userId: string;
  itemId: string;
  mediaSourceId: string;
  playSessionId: string;
  deviceId: string;
  deviceName: string;
  method: 'direct' | 'remux' | 'transcode';
  reasons: string[];
  audioJf: number | null;
  subJf: number | null;
  runtime: number;
  position: number;
  lastAccess: number;
  started: boolean;
  stopped: boolean;
  markedPlayed: boolean;
  title: string;
  allowIds: Set<string>;
  /** Cast sessions (and queued cast episodes) live longer than 10 min without requests. */
  keepAliveMs?: number;
  /** Segment requests to Jellyfin, one at a time (see the HLS proxy). */
  segmentChain: Promise<void>;
  /** Last progress report said paused – a paused player makes no requests for a long time. */
  paused?: boolean;
  createdAt: number;
  /** Last time an ffmpeg failure of this session was written to the log. */
  lastFailureLogAt?: number;
}

/** Media segment of a Jellyfin HLS stream (hls1/main/12.mp4, …/-1.mp4 is the fMP4 init segment). */
const SEGMENT_RE = /\/hls1\/[^/]+\/-?\d+\.(?:ts|mp4|m4s|aac)$/i;
const SEGMENT_ABORT_GRACE_MS = 2000;
const PAUSED_KEEPALIVE_MS = 4 * 3600_000;

const sessions = new Map<string, PlaySession>();

/** Direct answers per user + media source that never started playing (loop guard, see playback()). */
const directTries = new Map<string, number[]>();
const DIRECT_TRY_WINDOW_MS = 30_000;
export function failedDirectTries(userId: string, msId: string, now = Date.now()): number {
  const k = `${userId}:${msId.toLowerCase()}`;
  const list = (directTries.get(k) ?? []).filter((t) => now - t < DIRECT_TRY_WINDOW_MS);
  if (list.length) directTries.set(k, list);
  else directTries.delete(k);
  return list.length;
}
export function noteDirectTry(userId: string, msId: string, now = Date.now()) {
  const k = `${userId}:${msId.toLowerCase()}`;
  directTries.set(k, [...(directTries.get(k) ?? []).filter((t) => now - t < DIRECT_TRY_WINDOW_MS), now]);
}
export function clearDirectTries(userId: string, msId: string) {
  directTries.delete(`${userId}:${msId.toLowerCase()}`);
}
const sourcePaths = new Map<string, { path: string; container: string }>();

const VIDEO_REASONS = new Set([
  'VideoCodecNotSupported', 'VideoProfileNotSupported', 'VideoLevelNotSupported', 'VideoResolutionNotSupported', 'VideoBitDepthNotSupported',
  'VideoFramerateNotSupported', 'RefFramesNotSupported', 'AnamorphicVideoNotSupported', 'InterlacedVideoNotSupported', 'VideoBitrateNotSupported',
  'ContainerBitrateExceedsLimit', 'VideoRangeTypeNotSupported', 'SubtitleCodecNotSupported', 'VideoCodecTagNotSupported', 'UnknownVideoStreamInfo',
]);

function reasonText(r: string, ctx: { container: string; vcodec: string; acodec: string; maxH: number | null }): string {
  switch (r) {
    case 'ContainerNotSupported': return `container ${ctx.container} støttes ikke`;
    case 'VideoCodecNotSupported': return `videokodek ${ctx.vcodec} støttes ikke`;
    case 'AudioCodecNotSupported': return `lydkodek ${ctx.acodec} støttes ikke`;
    case 'SubtitleCodecNotSupported': return 'brenner inn undertekst';
    case 'VideoResolutionNotSupported': return ctx.maxH ? `oppløsning over ${ctx.maxH}p` : 'oppløsning støttes ikke';
    case 'ContainerBitrateExceedsLimit':
    case 'VideoBitrateNotSupported': return 'bitrate over valgt kvalitet';
    case 'VideoRangeTypeNotSupported': return 'HDR → SDR';
    case 'SecondaryAudioNotSupported': return 'annet lydspor valgt';
    case 'AudioIsExternal': return 'eksternt lydspor';
    case 'VideoProfileNotSupported': return 'videoprofil støttes ikke';
    case 'VideoLevelNotSupported': return 'videonivå støttes ikke';
    case 'VideoBitDepthNotSupported': return 'bitdybde støttes ikke';
    case 'VideoFramerateNotSupported': return 'bildefrekvens støttes ikke';
    case 'RefFramesNotSupported': return 'antall referanserammer støttes ikke';
    case 'AnamorphicVideoNotSupported': return 'anamorf video støttes ikke';
    case 'InterlacedVideoNotSupported': return 'linjeflettet video støttes ikke';
    case 'AudioChannelsNotSupported': return 'antall lydkanaler støttes ikke';
    case 'AudioBitrateNotSupported': return 'lydbitrate for høy';
    case 'AudioProfileNotSupported':
    case 'AudioSampleRateNotSupported':
    case 'AudioBitDepthNotSupported': return 'lydformat støttes ikke';
    case 'VideoCodecTagNotSupported': return 'videokodek-variant støttes ikke';
    case 'StreamCountExceedsLimit': return 'for mange strømmer';
    case 'DirectPlayError': return 'direkteavspilling feilet';
    default: return r;
  }
}

const TEXT_SUB_FORMATS = ['srt', 'subrip', 'ass', 'ssa', 'vtt', 'webvtt', 'mov_text', 'ttml', 'smi', 'microdvd', 'sub', 'subviewer'];
const IMAGE_SUB_FORMATS = ['pgssub', 'pgs', 'dvdsub', 'dvd_subtitle', 'dvbsub', 'dvb_subtitle', 'vobsub', 'xsub'];
const HLS_AUDIO = ['aac', 'mp3', 'ac3', 'eac3'];

/** Skjold DeviceProfile + quality → Jellyfin DeviceProfile. */
export function jellyfinProfile(device: DeviceProfile, quality: Quality, opts: { hlsSubtitles?: boolean; forceTranscode?: boolean } = {}) {
  const low = (l: unknown) => (Array.isArray(l) ? l.map((c) => String(c).toLowerCase()).filter(Boolean) : []);
  const vc = low(device.videoCodecs);
  const ac = low(device.audioCodecs);
  // What the HLS player decodes (MSE for hls.js) – may differ from progressive playback (canPlayType)
  const hv = device.hlsVideoCodecs?.length ? low(device.hlsVideoCodecs) : vc;
  const ha = device.hlsAudioCodecs?.length ? low(device.hlsAudioCodecs) : ac;
  const maxBitrate = quality.videoBitrate ? (quality.videoBitrate + (quality.audioBitrate ?? 128)) * 1000 : 200_000_000;
  const maxH = Math.min(quality.maxHeight ?? Infinity, device.maxHeight ?? Infinity);
  // Last resort after the client failed on a remux: plain H.264 / AAC in MPEG-TS – the most compatible HLS there is.
  const fmp4 = !opts.forceTranscode && (hv.includes('hevc') || hv.includes('av1'));
  const hlsAudio = HLS_AUDIO.filter((c) => ha.includes(c));
  const codecProfiles: any[] = [];
  const videoConditions: any[] = [];
  if (Number.isFinite(maxH)) {
    videoConditions.push({ Condition: 'LessThanEqual', Property: 'Height', Value: String(maxH), IsRequired: false });
    // Jellyfin's encoder scales by width (MaxWidth) – without it a 1080p source stayed 1920 wide at «720p»
    videoConditions.push({ Condition: 'LessThanEqual', Property: 'Width', Value: String(Math.round((maxH * 16) / 9 / 2) * 2), IsRequired: false });
  }
  if (!device.supportsHdr) videoConditions.push({ Condition: 'EqualsAny', Property: 'VideoRangeType', Value: 'SDR', IsRequired: false });
  if (videoConditions.length) codecProfiles.push({ Type: 'Video', Conditions: videoConditions });
  if (device.name !== 'android' && device.name !== 'androidtv') {
    codecProfiles.push({ Type: 'Video', Codec: 'h264', Conditions: [{ Condition: 'LessThanEqual', Property: 'VideoBitDepth', Value: '8', IsRequired: false }] });
  }
  // An empty Container / VideoCodec / AudioCodec means «any» to Jellyfin – never send one (a profile without
  // containers used to direct play MKV / DTS files the browser can't open).
  const entries = device.directPlay?.length
    ? device.directPlay.map((e) => ({ c: low(String(e?.container ?? '').split(',')), v: low(e?.videoCodecs), a: low(e?.audioCodecs) }))
    : [{ c: low(device.containers), v: vc, a: ac }];
  const directPlayProfiles = opts.forceTranscode
    ? []
    : entries.filter((e) => e.c.length && e.v.length && e.a.length).map((e) => ({ Container: e.c.join(','), Type: 'Video', VideoCodec: e.v.join(','), AudioCodec: e.a.join(',') }));
  return {
    Name: `Skjold ${device.name}`,
    MaxStreamingBitrate: maxBitrate,
    MaxStaticBitrate: maxBitrate,
    MusicStreamingTranscodingBitrate: 384_000,
    DirectPlayProfiles: directPlayProfiles,
    TranscodingProfiles: [
      {
        Container: fmp4 ? 'mp4' : 'ts',
        Type: 'Video',
        Protocol: 'hls',
        Context: 'Streaming',
        VideoCodec: fmp4 ? ['hevc', 'h264'].filter((c) => c === 'h264' || hv.includes(c)).join(',') : 'h264',
        AudioCodec: (quality.id === 'original' && hlsAudio.length && !opts.forceTranscode ? hlsAudio : ['aac']).join(','),
        MaxAudioChannels: '6',
        MinSegments: 1,
        BreakOnNonKeyFrames: true,
        CopyTimestamps: false,
        // Casting: text subtitles as WebVTT renditions in the manifest (SubtitleMethod=Hls) – the TV can't see the app's overlay
        EnableSubtitlesInManifest: !!opts.hlsSubtitles,
      },
    ],
    ContainerProfiles: [],
    CodecProfiles: codecProfiles,
    SubtitleProfiles: [
      ...(opts.hlsSubtitles ? TEXT_SUB_FORMATS.map((f) => ({ Format: f, Method: 'Hls' })) : []),
      ...TEXT_SUB_FORMATS.map((f) => ({ Format: f, Method: 'External' })),
      ...IMAGE_SUB_FORMATS.map((f) => ({ Format: f, Method: 'Encode' })),
    ],
    ResponseProfiles: [],
  };
}

type Track = ReturnType<typeof subtitleTracks>[number];

/** Same rules as builtin pickSubtitle (routes/playback.ts). */
function pickSubtitle(subs: Track[], prefs: { subtitleMode: string; subtitleLanguage: string | null }, audioLang: string | null): Track | null {
  const lang = prefs.subtitleLanguage;
  if (prefs.subtitleMode === 'off' || !lang) return null;
  const inLang = subs.filter((s) => s.language === lang);
  const score = (s: Track) => (s.textBased ? 2 : 0) + (s.source === 'embedded' ? 0 : 1) + (s.hearingImpaired ? -1 : 0);
  const full = inLang.filter((s) => !s.forced).sort((a, b) => score(b) - score(a));
  const forced = inLang.filter((s) => s.forced).sort((a, b) => score(b) - score(a));
  switch (prefs.subtitleMode) {
    case 'always':
      return full[0] ?? forced[0] ?? null;
    case 'forcedOnly':
      return forced[0] ?? null;
    default:
      if (audioLang && audioLang === lang) return forced[0] ?? null;
      return full[0] ?? forced[0] ?? null;
  }
}

/**
 * Trickplay info from the item's `Trickplay` field: { [mediaSourceId]: { [width]: TrickplayInfo } }. The sheet URL
 * names the source whose sheets were found (Jellyfin serves /Videos/{id}/Trickplay/{width}/{index}.jpg?mediaSourceId=).
 */
export function trickplayFor(d: Dto, msId: string) {
  const key = d.Trickplay?.[msId] ? msId : d.Trickplay?.[d.Id] ? d.Id : null;
  const byWidth = key ? d.Trickplay[key] : null;
  if (!key || !byWidth) return null;
  const widths = Object.keys(byWidth).map(Number).sort((a, b) => a - b);
  if (!widths.length) return null;
  const w = widths.find((x) => x >= 320) ?? widths[widths.length - 1]!;
  const t = byWidth[String(w)];
  if (!t?.ThumbnailCount) return null;
  return {
    interval: (t.Interval ?? 10_000) / 1000,
    width: t.Width,
    height: t.Height,
    columns: t.TileWidth,
    rows: t.TileHeight,
    count: t.ThumbnailCount,
    sheetUrl: `/api/trickplay/${key.replace(/-/g, '')}/${w}/{index}.jpg`,
  };
}

/** Remove credentials from a Jellyfin URL / playlist line (Jellyfin may embed ApiKey in TranscodingUrl). */
export function stripKeys(u: string) {
  return u
    .replace(/([?&])(api_key|apikey)=[^&\s"]*/gi, '$1')
    .replace(/\?&+/g, '?')
    .replace(/&&+/g, '&')
    .replace(/[?&](?=["\s]|$)/gm, '');
}

async function stopJellyfin(s: PlaySession) {
  try {
    const token = await jfUserToken(s.userId);
    if (s.started && !s.stopped) {
      s.stopped = true;
      await jf('POST', '/Sessions/Playing/Stopped', {
        token,
        deviceId: s.deviceId,
        body: {
          ItemId: s.itemId, MediaSourceId: s.mediaSourceId, PlaySessionId: s.playSessionId,
          PositionTicks: ticks(s.markedPlayed ? s.runtime : s.position),
        },
      });
    }
    if (s.method !== 'direct') {
      await jf('DELETE', '/Videos/ActiveEncodings', { token, deviceId: s.deviceId, query: { deviceId: s.deviceId, playSessionId: s.playSessionId } });
    }
  } catch {
    /* best effort */
  }
  forgetItem(s.itemId);
}

export function endSession(key: string) {
  const s = sessions.get(key);
  if (!s) return false;
  sessions.delete(key);
  void stopJellyfin(s);
  return true;
}

setInterval(() => {
  const t = Date.now();
  // A paused player makes no requests (and reports progress only once), so it keeps its session much longer –
  // otherwise resuming / seeking after a long pause hit «Avspillingsøkten er utløpt».
  for (const s of sessions.values()) if (t - s.lastAccess > (s.keepAliveMs ?? (s.paused ? PAUSED_KEEPALIVE_MS : 10 * 60_000))) endSession(s.key);
}, 60_000).unref();

async function playback(req: FastifyRequest, itemId: string) {
  const b = (req.body ?? {}) as {
    mediaSourceId?: string; quality?: string; startPosition?: number; audioIndex?: number; subtitleId?: string | null; burnSubtitles?: boolean; device?: DeviceProfile;
    castTarget?: 'chromecast' | 'airplay'; subtitleDelivery?: 'sidecar' | 'hls'; sameNetwork?: boolean; castQueued?: boolean;
    noDirectPlay?: boolean; forceTranscode?: boolean;
  };
  const userId = req.user.id;
  const d = await playableDto(userId, itemId);
  const ms0: Dto | undefined = b.mediaSourceId ? d.MediaSources?.find((m: Dto) => m.Id === b.mediaSourceId) : d.MediaSources?.[0];
  if (!ms0) throw notFound('Ingen mediefil');
  const forceTranscode = b.forceTranscode === true;
  let noDirect = b.noDirectPlay === true || forceTranscode;
  // A client that keeps asking for the same file without ever starting it (direct file it can't open, older clients
  // without a fallback) gets HLS from the third attempt on instead of the same answer in a loop.
  const tries = failedDirectTries(userId, ms0.Id);
  if (!noDirect && tries >= 2) {
    noDirect = true;
    req.log.warn({ item: d.Name, tries }, 'direkteavspilling startet ikke i klienten – bruker remux/omkoding');
  }
  const cast = castRequest(b);
  const device: DeviceProfile = castDevice(b.device, cast, DEFAULT_PROFILE);
  const quality = qualityById(b.quality);
  const prefs = req.user.preferences;

  const audio = audioStreams(ms0.MediaStreams);
  let audioRel: number | null = null;
  if (audio.length) {
    if (b.audioIndex !== undefined && b.audioIndex !== null && audio[b.audioIndex]) audioRel = b.audioIndex;
    else if (prefs.audioLanguage && audio.find((a) => a.language === prefs.audioLanguage)) audioRel = audio.find((a) => a.language === prefs.audioLanguage)!.index;
    else audioRel = (audio.find((a) => a.default) ?? audio[0]!).index;
  }
  const defaultAudio = (audio.find((a) => a.default) ?? audio[0])?.index ?? null;
  const subs = subtitleTracks(d.Id, ms0);
  let selected: Track | null = null;
  if (b.subtitleId === undefined) selected = pickSubtitle(subs, prefs, audioRel !== null ? audio[audioRel]?.language ?? null : null);
  else if (b.subtitleId) selected = subs.find((s) => s.id === b.subtitleId) ?? null;
  const burn = !!selected && !selected.textBased;
  // subtitleDelivery 'hls': the selected text subtitle (and the other text tracks) go into the manifest – SubtitleMethod=Hls.
  // Image subtitles stay SubtitleMethod=Encode (burned in), which also forces a transcode.
  const hlsSubs = cast.hlsSubtitles && !!selected && selected.textBased;
  const otherAudio = audio.length > 1 && audioRel !== defaultAudio;

  const userToken = await jfUserToken(userId);
  const deviceId = deviceIdFor(userId);
  const uid = await jfUser(userId);
  const body = {
    UserId: uid,
    DeviceProfile: jellyfinProfile(device, quality, { hlsSubtitles: hlsSubs, forceTranscode }),
    MaxStreamingBitrate: jellyfinProfile(device, quality).MaxStreamingBitrate,
    AudioStreamIndex: audioRel !== null ? audio[audioRel]!.jfIndex : undefined,
    SubtitleStreamIndex: burn || hlsSubs ? selected!.streamIndex : -1,
    MediaSourceId: ms0.Id,
    // A TV receiver gets HLS (capability URL, no auth headers) – never the raw file
    EnableDirectPlay: !burn && !otherAudio && !cast.target && !hlsSubs && !noDirect,
    EnableDirectStream: !forceTranscode,
    EnableTranscoding: true,
    AllowVideoStreamCopy: !forceTranscode,
    AllowAudioStreamCopy: !forceTranscode,
    AutoOpenLiveStream: false,
    AlwaysBurnInSubtitleWhenTranscoding: false,
  };
  const call = (token: string) =>
    jf<Dto>('POST', `/Items/${d.Id}/PlaybackInfo`, { token, deviceId, query: { userId: uid }, body, timeoutMs: 60_000 });
  let token = userToken;
  const ask = async () => {
    try {
      return await call(token);
    } catch (e: any) {
      if (e?.jfStatus !== 401) throw e;
      token = await jfUserToken(userId, true);
      return call(token);
    }
  };
  let info: Dto = await ask();
  if (info.ErrorCode) throw new HttpError(409, `Jellyfin kan ikke spille av: ${info.ErrorCode}`);
  let ms: Dto = info.MediaSources?.find((m: Dto) => m.Id === ms0.Id) ?? info.MediaSources?.[0];
  if (!ms) throw notFound('Ingen mediefil');
  const selCodec = audioRel !== null ? audio[audioRel]?.codec ?? null : null;
  const vCodec = () => (ms.MediaStreams?.find((x: Dto) => x.Type === 'Video')?.Codec as string | undefined) ?? null;
  // Jellyfin and Skjold must agree that the client can open the file: the exact container + codec combination is
  // checked here too, otherwise ask again without direct play (remux / transcode).
  if (ms.SupportsDirectPlay && body.EnableDirectPlay && !deviceCanDirectPlay(device, String(ms.Container ?? ''), vCodec(), selCodec)) {
    req.log.info({ item: d.Name, container: ms.Container, video: vCodec(), audio: selCodec }, 'Jellyfin foreslo direkteavspilling klienten ikke støtter – ber om HLS');
    body.EnableDirectPlay = false;
    info = await ask();
    if (info.ErrorCode) throw new HttpError(409, `Jellyfin kan ikke spille av: ${info.ErrorCode}`);
    ms = info.MediaSources?.find((m: Dto) => m.Id === ms0.Id) ?? info.MediaSources?.[0];
    if (!ms) throw notFound('Ingen mediefil');
  }
  sourcePaths.set(ms.Id, { path: ms.Path, container: containerOf(ms.Container) });

  const v = ms.MediaStreams?.find((s: Dto) => s.Type === 'Video');
  const ctx = {
    container: containerOf(ms.Container),
    vcodec: String(v?.Codec ?? '?'),
    acodec: audioRel !== null ? audio[audioRel]!.codec : '?',
    maxH: Number.isFinite(Math.min(quality.maxHeight ?? Infinity, device.maxHeight ?? Infinity)) ? Math.min(quality.maxHeight ?? Infinity, device.maxHeight ?? Infinity) : null,
  };
  const key = crypto.randomBytes(18).toString('base64url');
  let method: PlaySession['method'];
  let url: string;
  let reasons: string[] = [];
  if (ms.SupportsDirectPlay && body.EnableDirectPlay) {
    method = 'direct';
    url = `/api/stream/${ms.Id}`;
    if (noDirect) reasons.push('direkteavspilling feilet i klienten');
  } else if (ms.TranscodingUrl) {
    const tu = new URL(ms.TranscodingUrl, 'http://jellyfin');
    const raw = (tu.searchParams.get('TranscodeReasons') ?? '').split(',').filter(Boolean);
    // With direct play turned off Jellyfin only says «DirectPlayError» – the stream's video codec tells whether it encodes
    const outVideo = (tu.searchParams.get('VideoCodec') ?? '').toLowerCase().split(',').filter(Boolean);
    const videoEncoded = !!outVideo.length && ctx.vcodec !== '?' && !outVideo.includes(ctx.vcodec.toLowerCase());
    method = forceTranscode || videoEncoded || raw.some((r) => VIDEO_REASONS.has(r)) || burn ? 'transcode' : 'remux';
    if (videoEncoded && !raw.includes('VideoCodecNotSupported')) raw.push('VideoCodecNotSupported');
    reasons = [...new Set(raw.map((r) => reasonText(r, ctx)))].filter((r) => !(noDirect && r === 'direkteavspilling feilet'));
    if (otherAudio && !reasons.includes('annet lydspor valgt')) reasons.push('annet lydspor valgt');
    if (burn && !reasons.includes('brenner inn undertekst')) reasons.push('brenner inn undertekst');
    // Why HLS although the file itself would have been fine (Jellyfin then gives no / only a generic reason)
    if (forceTranscode) reasons.push('omkoder alt (forrige forsøk feilet i klienten)');
    else if (noDirect && !reasons.length) reasons.push(b.noDirectPlay ? 'direkteavspilling feilet i klienten' : 'direkteavspilling startet ikke');
    url = `/api/engine/s/${key}${stripKeys(ms.TranscodingUrl.startsWith('/') ? ms.TranscodingUrl : `/${ms.TranscodingUrl}`)}`;
  } else {
    // Neither direct play nor a stream URL: handing out the raw file anyway made the browser fail with «Formatet
    // støttes ikke» – usually video transcoding is turned off for the user (Avspilling › Innstillinger).
    req.log.warn({ item: d.Name, container: ms.Container, video: vCodec(), audio: selCodec, supportsDirectStream: ms.SupportsDirectStream, supportsTranscoding: ms.SupportsTranscoding }, 'Jellyfin ga verken direkteavspilling eller strøm-URL');
    throw new HttpError(409, getSettings().disableVideoTranscoding
      ? 'Videoen må omkodes for denne enheten, men videotranskoding er slått av på serveren'
      : 'Jellyfin fant ingen måte å spille av filen på for denne enheten');
  }
  if (method === 'direct') noteDirectTry(userId, ms.Id);
  const runtime = seconds(ms.RunTimeTicks ?? d.RunTimeTicks);
  const startPosition = Math.max(0, Math.min(Number(b.startPosition) || 0, Math.max(0, runtime - 5)));
  sessions.set(key, {
    key, userId, itemId: d.Id, mediaSourceId: ms.Id, playSessionId: info.PlaySessionId, deviceId, deviceName: device.name, method, reasons,
    audioJf: body.AudioStreamIndex ?? null, subJf: burn || hlsSubs ? selected!.streamIndex : null, runtime, position: startPosition, lastAccess: Date.now(),
    started: false, stopped: false, markedPlayed: false,
    title: d.Type === 'Episode' ? `${d.SeriesName ?? ''} – ${d.Name}` : d.Name,
    allowIds: new Set([d.Id, ms.Id].map((x) => x.toLowerCase())),
    keepAliveMs: cast.target ? CAST_KEEPALIVE_MS : undefined,
    segmentChain: Promise.resolve(),
    createdAt: Date.now(),
  });
  const [segments, next] = await Promise.all([segmentsFor(d.Id), nextEpisodeOf(userId, d).catch(() => null)]);
  req.log.info({ item: d.Name, method, reasons, ...(noDirect ? { noDirect } : {}), ...(forceTranscode ? { forceTranscode } : {}) }, 'playback (jellyfin)');
  return {
    sessionId: key,
    method,
    url,
    isHls: method !== 'direct',
    duration: runtime,
    startPosition,
    mediaSourceId: ms.Id,
    quality: quality.id,
    audioTracks: audio.map(audioTrack),
    subtitleTracks: subs,
    selectedAudioIndex: audioRel,
    selectedSubtitleId: selected?.id ?? null,
    subtitleBurnedIn: burn,
    segments,
    nextEpisode: next ? summary(next) : null,
    transcodeReasons: reasons,
    trickplayUrl: null,
    trickplay: trickplayFor(d, ms.Id),
    ...castResponse(req, { ...cast, hlsSubtitles: hlsSubs }, {
      url,
      isHls: method !== 'direct',
      segmentFormat: /mp4/i.test(String(ms.TranscodingContainer ?? '')) ? 'fmp4' : 'ts',
      subtitles: subs.filter((t) => t.textBased)
        .map((t) => ({ id: t.id, language: t.language, title: t.title, forced: t.forced, path: `/api/engine/s/${key}/skjold-subs/${t.id}.vtt` })),
    }),
  };
}

async function sourcePath(id: string) {
  const c = sourcePaths.get(id);
  if (c) return c;
  const d = await itemById(id, 'MediaSources,Path');
  if (!d) throw notFound();
  const ms = d.MediaSources?.find((m: Dto) => m.Id === id) ?? d.MediaSources?.[0];
  const out = { path: ms?.Path ?? d.Path, container: containerOf(ms?.Container ?? d.Container) };
  sourcePaths.set(id, out);
  return out;
}

const MIME: Record<string, string> = {
  mp4: 'video/mp4', m4v: 'video/mp4', mov: 'video/quicktime', mkv: 'video/x-matroska', webm: 'video/webm', avi: 'video/x-msvideo', ts: 'video/mp2t',
  m2ts: 'video/mp2t',
};

/** Pipe a Jellyfin response (status + relevant headers) to the client. */
async function pipe(reply: FastifyReply, res: Response, extra: Record<string, string> = {}) {
  reply.code(res.status);
  for (const h of ['content-type', 'content-length', 'content-range', 'accept-ranges', 'content-disposition']) {
    const v = res.headers.get(h);
    if (v) reply.header(h, v);
  }
  for (const [k, v] of Object.entries(extra)) reply.header(k, v);
  if (!res.body) return reply.send();
  return reply.send(Readable.fromWeb(res.body as any));
}

interface TranscodeFailure {
  /** Hardware coding was just turned off – ask Jellyfin again (it starts ffmpeg anew, in software). */
  retry: boolean;
  message: string;
}

/**
 * Jellyfin answered 5xx on an HLS request: find ffmpeg's error in Jellyfin's transcode log, write it to the Skjold
 * log (docker logs / Unraid) and fall back to software coding when hardware coding was on.
 */
async function transcodeFailed(req: FastifyRequest, s: PlaySession, rest: string, res: Response): Promise<TranscodeFailure> {
  const body = (await res.text().catch(() => '')).slice(0, 500);
  let ff: FfmpegFailure | null = null;
  try {
    ff = await ffmpegFailureFor(s.mediaSourceId, s.createdAt);
  } catch (e: any) {
    req.log.warn({ err: String(e?.message ?? e) }, 'kunne ikke lese ffmpeg-loggen fra Jellyfin');
  }
  const hw = effectiveHwAccel();
  const last = ff?.errorLines.at(-1) ?? null;
  const t = Date.now();
  // One error line per session and minute – hls.js retries a failing segment several times
  if (!s.lastFailureLogAt || t - s.lastFailureLogAt > 60_000) {
    s.lastFailureLogAt = t;
    req.log.error(
      { item: s.title, method: s.method, request: rest.replace(/\?.*$/, ''), status: res.status, jellyfin: body || undefined, hwAccel: hw, ffmpegLog: ff?.name, ffmpeg: ff?.errorLines, command: ff?.command },
      `omkoding feilet i Jellyfin (ffmpeg)${last ? `: ${last}` : ''}`,
    );
  }
  if (hw !== 'none' && (!ff || ff.hardware)) {
    const ok = await activateHwFallback(last ? `ffmpeg: ${last}` : `Jellyfin svarte ${res.status} på omkodingen`);
    if (ok) return { retry: true, message: 'Maskinvarekoding feilet – prøver programvarekoding' };
  }
  return { retry: false, message: `Omkodingen feilet på serveren${last ? ` (ffmpeg: ${last.slice(0, 200)})` : ''} – se serverloggen` };
}

export function registerPlayback(app: FastifyInstance) {
  setTranscodeLogger(app.log);
  on('POST', '/api/items/:id/playback', async (req, _r, p) => playback(req, p.id!));

  on('GET', '/api/stream/:sourceId', async (req, reply, p) => {
    if (!/^[0-9a-f]{32}$/i.test(p.sourceId!)) throw notFound();
    const src = await sourcePath(p.sourceId!).catch(() => null);
    if (!src) throw notFound();
    const download = !!(req.query as any).download;
    // Same media mounts as Jellyfin → serve the file directly (fast, Range support)
    if (src.path && fs.existsSync(src.path)) {
      const ext = path.extname(src.path).slice(1).toLowerCase();
      return sendFileRange(req, reply, src.path, MIME[ext] ?? 'application/octet-stream', download ? path.basename(src.path) : undefined);
    }
    const res = await jfFetch('GET', `/Videos/${p.sourceId}/stream`, {
      query: { static: true, mediaSourceId: p.sourceId },
      headers: req.headers.range ? { Range: String(req.headers.range) } : {},
      timeoutMs: 6 * 3600_000,
    });
    if (!res.ok && res.status !== 206) throw notFound();
    return pipe(reply, res, download && src.path ? { 'Content-Disposition': `attachment; filename*=UTF-8''${encodeURIComponent(path.basename(src.path))}` } : {});
  });

  // HLS through Skjold. Public like /api/hls/*: the session key is an unguessable capability.
  app.get<{ Params: { key: string; '*': string } }>('/api/engine/s/:key/*', async (req, reply) => {
    if (!engineActive()) throw notFound();
    const s = sessions.get(req.params.key);
    if (!s) throw notFound('Avspillingsøkten er utløpt');
    const rest = req.params['*'] ?? '';
    // Sidecar WebVTT for cast receivers (Skjold edits/offset applied), only for this session's media source
    const sub = /^skjold-subs\/(js_([0-9a-f]{32})_[ex][0-9a-f]+)\.vtt$/i.exec(rest);
    if (sub) {
      if (!s.allowIds.has(sub[2]!.toLowerCase())) throw notFound();
      s.lastAccess = Date.now();
      reply.header('Cache-Control', 'private, no-cache');
      return reply.type('text/vtt; charset=utf-8').send(await engineVtt(sub[1]!));
    }
    const m = /^videos\/([0-9a-f-]{32,36})\/[\w./-]+$/i.exec(rest);
    if (!m || rest.includes('..') || !s.allowIds.has(m[1]!.replace(/-/g, '').toLowerCase())) throw notFound();
    s.lastAccess = Date.now();
    const sp = new URLSearchParams(req.url.split('?')[1] ?? '');
    for (const k of [...sp.keys()]) if (/^(api_?key|token)$/i.test(k)) sp.delete(k);
    const q = sp.toString();
    // Seeking: AVPlayer cancels its in-flight segment request on every seek and asks for the segment at the new
    // position. A far segment makes Jellyfin restart ffmpeg while it holds a per-playlist lock that does not observe
    // cancellation, so every abandoned request was still processed (one ffmpeg start each) before the segment the
    // player now wants – rapid seeks / double-taps / scrubbing queued up several restarts (seconds each on a NAS).
    // Segment requests of a session therefore go to Jellyfin one at a time, and a request whose player has already
    // hung up while it waited here is dropped without reaching Jellyfin. An abandoned request that is already in
    // Jellyfin gets a short grace period (it usually finishes the restart the next request needs anyway).
    const isSegment = SEGMENT_RE.test(rest);
    const hangup = new AbortController();
    let gone = false;
    reply.raw.once('close', () => {
      if (reply.raw.writableFinished) return;
      gone = true;
      if (isSegment) setTimeout(() => hangup.abort(), SEGMENT_ABORT_GRACE_MS).unref();
      else hangup.abort();
    });
    let release = () => {};
    if (isSegment) {
      const prev = s.segmentChain;
      let done!: () => void;
      const mine = new Promise<void>((r) => (done = r));
      s.segmentChain = prev.then(() => mine);
      release = () => done();
      await prev;
      if (gone) {
        release();
        return reply.code(499).send();
      }
    }
    const fetchJf = async () =>
      jfFetch('GET', `/${rest}${q ? `?${q}` : ''}`, {
        token: await jfUserToken(s.userId),
        deviceId: s.deviceId,
        headers: req.headers.range ? { Range: String(req.headers.range) } : {},
        timeoutMs: 5 * 60_000,
        signal: hangup.signal,
      });
    let res: Response;
    let failure: TranscodeFailure | null = null;
    try {
      res = await fetchJf();
      // ffmpeg failed inside Jellyfin (Jellyfin answers 500 on the segment / playlist that started it)
      if (res.status >= 500 && s.method !== 'direct' && !gone) {
        failure = await transcodeFailed(req, s, rest, res);
        if (failure.retry && !gone) {
          res = await fetchJf();
          if (res.ok) req.log.info({ item: s.title }, 'omkoding virker med programvarekoding');
          else failure = await transcodeFailed(req, s, rest, res);
        }
      }
    } catch (e) {
      release();
      if (gone) return reply.code(499).send();
      throw e;
    }
    release();
    s.lastAccess = Date.now();
    if (gone) {
      await res.body?.cancel().catch(() => undefined);
      return reply.code(499).send();
    }
    if (!res.ok && res.status !== 206) {
      await res.body?.cancel().catch(() => undefined);
      reply.code(res.status === 404 ? 404 : 502);
      return { error: failure?.message ?? `Jellyfin: ${res.status}` };
    }
    reply.header('Cache-Control', 'private, no-cache');
    if (/\.m3u8$/i.test(rest)) {
      const text = stripKeys(await res.text());
      return reply.type('application/vnd.apple.mpegurl').send(text);
    }
    return pipe(reply, res);
  });

  on('DELETE', '/api/hls/:sid', async (_req, _r, p) => {
    endSession(p.sid!);
    return { ok: true };
  });

  on('POST', '/api/playback/progress', async (req) => {
    const b = (req.body ?? {}) as { itemId: string; sessionId?: string; position: number; paused?: boolean; event?: 'start' | 'progress' | 'stop' };
    if (!b.itemId) throw notFound();
    const userId = req.user.id;
    const position = Math.max(0, Number(b.position) || 0);
    const s = b.sessionId ? sessions.get(b.sessionId) : undefined;
    const uid = await jfUser(userId);
    let runtime = s?.runtime ?? 0;
    if (!runtime) runtime = seconds((await getDto(userId, b.itemId).catch(() => ({}) as Dto)).RunTimeTicks);
    const segs = await segmentsFor(b.itemId);
    const credits = segs.filter((x) => x.type === 'credits').sort((a, b2) => b2.start - a.start)[0];
    const finished = runtime > 0 && (position / runtime >= 0.9 || (!!credits && position >= credits.start && credits.start > runtime * 0.5));
    if (s && s.itemId === b.itemId && s.userId === userId) {
      s.position = position;
      s.lastAccess = Date.now();
      s.paused = !!b.paused && b.event !== 'stop';
      const token = await jfUserToken(userId);
      const info = {
        ItemId: s.itemId, MediaSourceId: s.mediaSourceId, PlaySessionId: s.playSessionId, PositionTicks: ticks(position), IsPaused: !!b.paused,
        PlayMethod: s.method === 'direct' ? 'DirectPlay' : s.method === 'remux' ? 'DirectStream' : 'Transcode', CanSeek: true,
        AudioStreamIndex: s.audioJf ?? undefined, SubtitleStreamIndex: s.subJf ?? -1, EventName: b.paused ? 'Pause' : 'TimeUpdate',
      };
      const o = { token, deviceId: s.deviceId };
      if (!s.started) {
        s.started = true;
        clearDirectTries(s.userId, s.mediaSourceId);
        await jf('POST', '/Sessions/Playing', { ...o, body: info }).catch(() => undefined);
      }
      if (finished && !s.markedPlayed) {
        s.markedPlayed = true;
        await jf('POST', `/UserPlayedItems/${s.itemId}`, { query: { userId: uid } }).catch(() => undefined);
      }
      if (b.event === 'stop') {
        s.stopped = true;
        await jf('POST', '/Sessions/Playing/Stopped', {
          ...o, body: { ItemId: s.itemId, MediaSourceId: s.mediaSourceId, PlaySessionId: s.playSessionId, PositionTicks: ticks(s.markedPlayed ? runtime : position) },
        }).catch(() => undefined);
      } else if (!s.stopped) {
        await jf('POST', '/Sessions/Playing/Progress', { ...o, body: info }).catch(() => undefined);
      }
    } else {
      // Offline progress (downloads) or an expired session: write user data directly
      if (finished) await jf('POST', `/UserPlayedItems/${b.itemId}`, { query: { userId: uid } });
      else if (position >= 15) {
        await jf('POST', `/UserItems/${b.itemId}/UserData`, { query: { userId: uid }, body: { PlaybackPositionTicks: ticks(position), LastPlayedDate: new Date().toISOString(), Played: false } });
      }
    }
    forgetItem(b.itemId);
    return { ok: true, played: finished };
  });

  on('GET', '/api/sessions', async (req) => {
    requireAdmin(req);
    const users = new Map(all<{ id: string; username: string }>('SELECT id, username FROM users').map((u) => [u.id, u.username]));
    const t = Date.now();
    return [...sessions.values()].map((s) => ({
      id: s.key.slice(0, 10), user: users.get(s.userId), itemId: s.itemId, device: s.deviceName, method: s.method, position: s.position,
      reasons: s.reasons, active: t - s.lastAccess < 60_000, title: s.title,
    }));
  });

  // Trickplay sheets from Jellyfin (public like images)
  on('GET', '/api/trickplay/:itemId/:width/:index.jpg', async (req, reply, p) => {
    if (!/^[0-9a-f]{32}$/i.test(p.itemId!) || !/^\d+$/.test(p.width!) || !/^\d+$/.test(p.index!)) throw notFound();
    const etag = `"tp-${p.itemId}-${p.width}-${p.index}"`;
    if (req.headers['if-none-match'] === etag) return reply.code(304).send();
    const res = await jfFetch('GET', `/Videos/${p.itemId}/Trickplay/${p.width}/${p.index}.jpg`, { query: { mediaSourceId: p.itemId } });
    if (!res.ok) throw notFound();
    return pipe(reply, res, { 'Cache-Control': 'private, max-age=86400', ETag: etag });
  });
}
