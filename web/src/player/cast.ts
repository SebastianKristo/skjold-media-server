// Casting to TVs.
// · Chromecast: Google Cast Web Sender SDK (Chrome / Edge only), Default Media Receiver, HLS from /playback with absolute
//   URLs. Uses the server's `cast` device profile and WebVTT subtitle URLs when it offers them, degrades gracefully if not.
// · AirPlay: Safari plays HLS natively (see preferNativeHls) and the player shows a button that opens the system picker.
// The SDK is loaded lazily (first time the user opens a cast menu) so pages never depend on gstatic.com.
import { useEffect, useState } from 'react';
import { API_BASE, mediaUrl } from '../api/client';
import { api } from '../api/endpoints';
import type { DeviceProfile, ItemSummary, PlaybackInfo, SubtitleTrack } from '../api/types';

const SDK_URL = 'https://www.gstatic.com/cv/js/sender/v1/cast_sender.js?loadCastFramework=1';
const PROGRESS_MS = 10_000;

/* eslint-disable @typescript-eslint/no-explicit-any */
type CastNS = any;
declare global {
  interface Window {
    __onGCastApiAvailable?: (available: boolean) => void;
    cast?: CastNS;
    chrome?: CastNS;
    WebKitPlaybackTargetAvailabilityEvent?: unknown;
  }
}

/** Chrome and Edge (desktop + Android) can use the Cast SDK; other browsers hide the cast icon. */
export function chromecastSupported(): boolean {
  if (typeof navigator === 'undefined') return false;
  const ua = navigator.userAgent;
  if (/iPhone|iPad|iPod|Firefox\/|OPR\/|SamsungBrowser|YaBrowser/.test(ua)) return false;
  return /Chrome\/|Edg\//.test(ua);
}

/** Safari with AirPlay (WebKit playback targets). */
export function airplaySupported(): boolean {
  return typeof window !== 'undefined' && 'WebKitPlaybackTargetAvailabilityEvent' in window;
}

export type CastState = 'unavailable' | 'loading' | 'idle' | 'connecting' | 'connected';

interface CastSnapshot {
  state: CastState;
  device: string | null;
  /** Item currently loaded on the receiver (our id), if we loaded it. */
  itemId: string | null;
  playing: boolean;
  time: number;
  duration: number;
  title: string | null;
}

let snap: CastSnapshot = { state: chromecastSupported() ? 'idle' : 'unavailable', device: null, itemId: null, playing: false, time: 0, duration: 0, title: null };
const listeners = new Set<(s: CastSnapshot) => void>();
const emit = (patch: Partial<CastSnapshot>) => {
  snap = { ...snap, ...patch };
  listeners.forEach((fn) => fn(snap));
};

let loading: Promise<boolean> | null = null;
let player: CastNS = null;
let controller: CastNS = null;
let progressTimer: number | undefined;

/** Load the Cast framework once. Resolves false when unsupported or blocked. */
export function loadCast(): Promise<boolean> {
  if (!chromecastSupported()) return Promise.resolve(false);
  if (loading) return loading;
  emit({ state: snap.state === 'idle' ? 'loading' : snap.state });
  loading = new Promise<boolean>((resolve) => {
    const done = (ok: boolean) => {
      if (!ok) emit({ state: 'idle' });
      resolve(ok);
    };
    window.__onGCastApiAvailable = (available) => {
      if (!available || !window.cast?.framework) return done(false);
      try {
        setup();
        done(true);
      } catch {
        done(false);
      }
    };
    const s = document.createElement('script');
    s.src = SDK_URL;
    s.async = true;
    s.onerror = () => {
      loading = null;
      done(false);
    };
    document.head.appendChild(s);
    window.setTimeout(() => done(!!window.cast?.framework), 15_000);
  });
  return loading;
}

function setup() {
  const cf = window.cast.framework;
  const chromeCast = window.chrome.cast;
  const ctx = cf.CastContext.getInstance();
  ctx.setOptions({
    receiverApplicationId: chromeCast.media.DEFAULT_MEDIA_RECEIVER_APP_ID,
    autoJoinPolicy: chromeCast.AutoJoinPolicy.ORIGIN_SCOPED,
  });
  player = new cf.RemotePlayer();
  controller = new cf.RemotePlayerController(player);
  const sync = () => {
    const session = ctx.getCurrentSession();
    const st = ctx.getCastState();
    emit({
      state: st === cf.CastState.CONNECTED ? 'connected' : st === cf.CastState.CONNECTING ? 'connecting' : 'idle',
      device: session?.getCastDevice?.()?.friendlyName ?? null,
      playing: !!player.isMediaLoaded && !player.isPaused,
      time: player.currentTime || 0,
      duration: player.duration || 0,
      title: player.mediaInfo?.metadata?.title ?? snap.title,
    });
  };
  ctx.addEventListener(cf.CastContextEventType.CAST_STATE_CHANGED, sync);
  ctx.addEventListener(cf.CastContextEventType.SESSION_STATE_CHANGED, sync);
  controller.addEventListener(cf.RemotePlayerEventType.ANY_CHANGE, sync);
  controller.addEventListener(cf.RemotePlayerEventType.IS_MEDIA_LOADED_CHANGED, () => {
    if (!player.isMediaLoaded) stopProgress(true);
  });
  sync();
}

/** Opens Chrome's device picker. Must run from a click (user gesture). */
export async function requestCastSession(): Promise<boolean> {
  if (!(await loadCast())) return false;
  try {
    await window.cast.framework.CastContext.getInstance().requestSession();
    return true;
  } catch {
    return false; // cancelled
  }
}

export function endCastSession() {
  try {
    window.cast?.framework?.CastContext.getInstance().endCurrentSession(true);
  } catch {
    /* ignore */
  }
  stopProgress(true);
  emit({ itemId: null, title: null });
}

export const castControls = {
  playPause: () => controller?.playOrPause(),
  seek: (t: number) => {
    if (!player) return;
    player.currentTime = t;
    controller.seek();
  },
  stop: () => controller?.stop(),
};

/** True while a receiver plays something we loaded (the web player's controls then drive the TV). */
export const isCasting = () => snap.state === 'connected' && !!snap.itemId;
export const castTime = () => snap.time;

export function useCast(): CastSnapshot {
  const [s, setS] = useState(snap);
  useEffect(() => {
    listeners.add(setS);
    setS(snap);
    return () => {
      listeners.delete(setS);
    };
  }, []);
  return s;
}

/* ───────────────────────────── loading media on the receiver */

const absolute = (u: string | null | undefined): string | null => {
  const m = mediaUrl(u);
  if (!m) return null;
  return /^https?:/i.test(m) ? m : new URL(m, API_BASE || window.location.origin).href;
};

const CAST_PROFILE: DeviceProfile = { name: 'cast', containers: ['mp4'], videoCodecs: ['h264'], audioCodecs: ['aac', 'mp3'], maxHeight: 1080, supportsHdr: false };

async function playbackFor(itemId: string, startPosition: number, subtitleId?: string | null): Promise<PlaybackInfo> {
  // The server may add a `subtitleDelivery: 'hls'` option for cast receivers; unknown fields are ignored by older servers.
  const body = { startPosition, subtitleId: subtitleId ?? undefined, device: CAST_PROFILE, subtitleDelivery: 'hls' } as Parameters<typeof api.playback>[1];
  return api.playback(itemId, body);
}

function mediaInfoFor(item: ItemSummary, pb: PlaybackInfo) {
  const chromeCast = window.chrome.cast;
  const url = absolute(pb.url)!;
  const mi = new chromeCast.media.MediaInfo(url, pb.isHls ? 'application/x-mpegurl' : 'video/mp4');
  mi.streamType = chromeCast.media.StreamType.BUFFERED;
  mi.duration = pb.duration;
  if (pb.isHls) {
    mi.hlsSegmentFormat = chromeCast.media.HlsSegmentFormat.TS;
    mi.hlsVideoSegmentFormat = chromeCast.media.HlsVideoSegmentFormat.MPEG2_TS;
  }
  const md = item.type === 'episode' ? new chromeCast.media.TvShowMediaMetadata() : new chromeCast.media.MovieMediaMetadata();
  md.title = item.type === 'episode' ? item.title : item.title;
  if (item.type === 'episode') {
    md.seriesTitle = item.showTitle;
    md.season = item.seasonNumber;
    md.episode = item.episodeNumber;
  }
  const art = absolute(item.type === 'episode' ? item.thumbUrl ?? item.posterUrl : item.posterUrl);
  if (art) md.images = [new chromeCast.Image(art)];
  mi.metadata = md;
  mi.customData = { skjoldId: item.id };
  // WebVTT side-loaded tracks (only text subtitles with a URL).
  const tracks = (pb.subtitleTracks ?? []).filter((t: SubtitleTrack) => t.textBased && t.url);
  if (tracks.length) {
    mi.tracks = tracks.map((t, i) => {
      const tr = new chromeCast.media.Track(i + 1, chromeCast.media.TrackType.TEXT);
      tr.trackContentId = absolute(`${t.url}${t.url!.includes('?') ? '&' : '?'}format=vtt`);
      tr.trackContentType = 'text/vtt';
      tr.subtype = chromeCast.media.TextTrackType.SUBTITLES;
      tr.name = t.title || t.language || `Spor ${i + 1}`;
      tr.language = t.language || undefined;
      return tr;
    });
  }
  const active = tracks.findIndex((t) => t.id === pb.selectedSubtitleId);
  return { mi, activeTrackIds: active >= 0 ? [active + 1] : [] };
}

/**
 * Cast `item` starting at `startPosition`. For episodes the following episodes of the season are queued.
 * Returns false if there is no session or loading failed.
 */
export async function castItem(item: ItemSummary, startPosition = 0, subtitleId?: string | null): Promise<boolean> {
  if (!(await loadCast())) return false;
  const ctx = window.cast.framework.CastContext.getInstance();
  let session = ctx.getCurrentSession();
  if (!session) {
    if (!(await requestCastSession())) return false;
    session = ctx.getCurrentSession();
    if (!session) return false;
  }
  const chromeCast = window.chrome.cast;
  try {
    const pb = await playbackFor(item.id, startPosition, subtitleId);
    const first = mediaInfoFor(item, pb);
    let following: ItemSummary[] = [];
    if (item.type === 'episode' && item.seasonId) {
      const eps = await api.children(item.seasonId).catch(() => [] as ItemSummary[]);
      const idx = eps.findIndex((e) => e.id === item.id);
      following = idx >= 0 ? eps.slice(idx + 1, idx + 6) : [];
    }
    if (following.length) {
      const queue = [new chromeCast.media.QueueItem(first.mi)];
      queue[0].startTime = startPosition;
      queue[0].activeTrackIds = first.activeTrackIds;
      for (const ep of following) {
        try {
          const p = await playbackFor(ep.id, 0, subtitleId);
          queue.push(new chromeCast.media.QueueItem(mediaInfoFor(ep, p).mi));
        } catch {
          break;
        }
      }
      const req = new chromeCast.media.QueueLoadRequest(queue);
      req.startIndex = 0;
      await new Promise<void>((resolve, reject) => session.getSessionObj().queueLoad(req, () => resolve(), reject));
    } else {
      const req = new chromeCast.media.LoadRequest(first.mi);
      req.currentTime = startPosition;
      req.autoplay = true;
      req.activeTrackIds = first.activeTrackIds;
      await session.loadMedia(req);
    }
    emit({ itemId: item.id, title: item.type === 'episode' ? `${item.showTitle ?? ''} – ${item.title}` : item.title });
    startProgress();
    return true;
  } catch {
    return false;
  }
}

function currentItemId(): string | null {
  return player?.mediaInfo?.customData?.skjoldId ?? snap.itemId;
}

function startProgress() {
  stopProgress(false);
  api.progress({ itemId: snap.itemId!, position: player?.currentTime || 0, paused: false, event: 'start' }).catch(() => undefined);
  progressTimer = window.setInterval(() => {
    const id = currentItemId();
    if (!id || !player?.isMediaLoaded) return;
    if (id !== snap.itemId) emit({ itemId: id });
    api.progress({ itemId: id, position: player.currentTime || 0, paused: !!player.isPaused, event: 'progress' }).catch(() => undefined);
  }, PROGRESS_MS);
}

function stopProgress(report: boolean) {
  if (progressTimer) window.clearInterval(progressTimer);
  progressTimer = undefined;
  const id = currentItemId();
  if (report && id) api.progress({ itemId: id, position: snap.time, paused: true, event: 'stop' }).catch(() => undefined);
}
