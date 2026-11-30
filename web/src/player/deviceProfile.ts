import type { DeviceProfile, DirectPlayEntry, Preferences, QualityId } from '../api/types';

function mse(type: string): boolean {
  try {
    const MS = (window as unknown as { MediaSource?: typeof MediaSource; ManagedMediaSource?: typeof MediaSource }).MediaSource ??
      (window as unknown as { ManagedMediaSource?: typeof MediaSource }).ManagedMediaSource;
    return !!MS && MS.isTypeSupported(type);
  } catch {
    return false;
  }
}

let probe: HTMLVideoElement | null = null;
function canPlay(type: string): boolean {
  try {
    probe ??= document.createElement('video');
    return probe.canPlayType(type) !== '';
  } catch {
    return false;
  }
}

/** canPlayType that only accepts a confident answer ('probably') – used for MKV, where 'maybe' often fails. */
function canPlaySure(type: string): boolean {
  try {
    probe ??= document.createElement('video');
    return probe.canPlayType(type) === 'probably';
  } catch {
    return false;
  }
}

// Codec strings per Jellyfin codec name (the server compares with Jellyfin's names)
const VIDEO: Record<string, string> = { h264: 'avc1.640028', hevc: 'hvc1.1.6.L120.90', av1: 'av01.0.08M.08', vp9: 'vp09.00.40.08' };
const VIDEO_ALT: Record<string, string> = { hevc: 'hev1.1.6.L120.90' };
const AUDIO: Record<string, string> = { aac: 'mp4a.40.2', mp3: 'mp4a.6B', opus: 'opus', flac: 'flac', ac3: 'ac-3', eac3: 'ec-3' };

let cached: DeviceProfile | null = null;

/**
 * What this browser can actually play, sent with every /playback request:
 * - `directPlay`: exact container + codec combinations for the <video> element (canPlayType per container) – a file is
 *   only played directly when its container, video and audio codec are in one entry (no MKV with AC-3 / DTS in Chrome).
 * - `hlsVideoCodecs` / `hlsAudioCodecs`: what the HLS player decodes (MSE for hls.js, the native stack in Safari).
 * - `containers` / `videoCodecs` / `audioCodecs`: the union, for servers that don't know the fields above.
 */
export function buildDeviceProfile(): DeviceProfile {
  if (cached) return cached;
  const mp4Video = Object.keys(VIDEO).filter((c) => canPlay(`video/mp4; codecs="${VIDEO[c]}"`) || (!!VIDEO_ALT[c] && canPlay(`video/mp4; codecs="${VIDEO_ALT[c]}"`)));
  const mp4Audio = Object.keys(AUDIO).filter((c) => canPlay(`audio/mp4; codecs="${AUDIO[c]}"`) || (c === 'mp3' && canPlay('audio/mpeg')));
  const webmVideo = ['vp9', 'av1', 'vp8'].filter((c) => canPlay(`video/webm; codecs="${c === 'av1' ? VIDEO.av1 : c}"`));
  const webmAudio = ['opus', 'vorbis'].filter((c) => canPlay(`audio/webm; codecs="${c}"`));
  const mkvVideo = ['h264', 'hevc', 'vp9', 'av1'].filter((c) => canPlaySure(`video/x-matroska; codecs="${VIDEO[c]}"`));
  const mkvAudio = ['aac', 'mp3', 'opus', 'flac', 'vorbis', 'ac3', 'eac3'].filter((c) => canPlaySure(`video/x-matroska; codecs="${AUDIO[c] ?? c}"`));
  const directPlay: DirectPlayEntry[] = [];
  if (mp4Video.length && mp4Audio.length) directPlay.push({ container: 'mp4,m4v,mov', videoCodecs: mp4Video, audioCodecs: mp4Audio });
  if (webmVideo.length && webmAudio.length) directPlay.push({ container: 'webm', videoCodecs: webmVideo, audioCodecs: webmAudio });
  if (mkvVideo.length && mkvAudio.length) directPlay.push({ container: 'mkv', videoCodecs: mkvVideo, audioCodecs: mkvAudio });

  // HLS: hls.js feeds MSE; Safari / iOS use the native stack (canPlayType). hls.js/light can't demux AC-3 from MPEG-TS,
  // so AC-3 / E-AC-3 only count for hls.js when HEVC (→ fMP4 segments) is there too.
  const nativeHls = typeof document !== 'undefined' && preferNativeHls(probe ?? (probe = document.createElement('video')));
  const hlsOk = (t: string) => (nativeHls ? canPlay(t) : mse(t));
  const hlsVideoCodecs = ['h264', 'hevc'].filter((c) => c === 'h264' || hlsOk(`video/mp4; codecs="${VIDEO[c]}"`) || hlsOk(`video/mp4; codecs="${VIDEO_ALT[c]}"`));
  const fmp4 = hlsVideoCodecs.includes('hevc');
  const hlsAudioCodecs = ['aac', 'mp3', 'ac3', 'eac3'].filter((c) => c === 'aac' || (c === 'mp3' ? hlsOk('audio/mpeg') || hlsOk(`audio/mp4; codecs="${AUDIO.mp3}"`) : (nativeHls || fmp4) && hlsOk(`audio/mp4; codecs="${AUDIO[c]}"`)));

  const uniq = (l: string[]) => [...new Set(l)];
  const videoCodecs = uniq(['h264', ...mp4Video, ...webmVideo, ...mkvVideo]);
  let supportsHdr = false;
  try {
    supportsHdr = window.matchMedia('(dynamic-range: high)').matches && videoCodecs.some((c) => c === 'hevc' || c === 'av1' || c === 'vp9');
  } catch {
    /* ignore */
  }

  cached = {
    name: 'web',
    containers: uniq(['mp4', 'm4v', 'mov', ...(webmVideo.length ? ['webm'] : []), ...(mkvVideo.length && mkvAudio.length ? ['mkv'] : [])]),
    videoCodecs,
    audioCodecs: uniq(['aac', ...mp4Audio, ...webmAudio, ...mkvAudio]),
    supportsHdr,
    directPlay,
    hlsVideoCodecs,
    hlsAudioCodecs,
  };
  return cached;
}

interface NetworkInformationLike {
  type?: string;
  effectiveType?: string;
  saveData?: boolean;
}

export function isCellular(): boolean {
  const c = (navigator as unknown as { connection?: NetworkInformationLike }).connection;
  if (!c) return false;
  return c.type === 'cellular' || c.saveData === true;
}

/** Cellular / data-saver, or reaching the server over the internet (SystemInfo.isRemote) → mobile quality. */
export function preferredQuality(prefs: Preferences | undefined, isRemote = false): QualityId {
  if (!prefs) return 'original';
  return isCellular() || isRemote ? prefs.qualityCellular : prefs.qualityWifi;
}

/** Safari / iOS: use the built-in HLS stack rather than hls.js. */
export function preferNativeHls(video: HTMLVideoElement): boolean {
  const ua = navigator.userAgent;
  const isSafari = /Safari\//.test(ua) && !/Chrome\/|Chromium\/|Edg\/|Android/.test(ua);
  const isIOS = /iPhone|iPad|iPod/.test(ua) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  // Safari with AirPlay: native HLS so the stream can be handed to an Apple TV (MSE/hls.js can't).
  const airplay = typeof window !== 'undefined' && 'WebKitPlaybackTargetAvailabilityEvent' in window;
  return (isSafari || isIOS || airplay) && video.canPlayType('application/vnd.apple.mpegurl') !== '';
}
