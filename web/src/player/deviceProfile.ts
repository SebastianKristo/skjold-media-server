import type { DeviceProfile, Preferences, QualityId } from '../api/types';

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

const supports = (type: string) => mse(type) || canPlay(type);

let cached: DeviceProfile | null = null;

/** Direct-play capabilities of this browser, sent with every /playback request. */
export function buildDeviceProfile(): DeviceProfile {
  if (cached) return cached;
  const videoCodecs = ['h264'];
  if (supports('video/mp4; codecs="hvc1.1.6.L120.90"') || supports('video/mp4; codecs="hev1.1.6.L120.90"')) videoCodecs.push('hevc');
  if (supports('video/mp4; codecs="av01.0.05M.08"') || supports('video/webm; codecs="av01.0.05M.08"')) videoCodecs.push('av1');
  if (supports('video/webm; codecs="vp9"') || supports('video/mp4; codecs="vp09.00.10.08"')) videoCodecs.push('vp9');

  const audioCodecs = ['aac', 'mp3', 'opus', 'flac'];
  if (canPlay('audio/mp4; codecs="ac-3"') || mse('audio/mp4; codecs="ac-3"')) audioCodecs.push('ac3');
  if (canPlay('audio/mp4; codecs="ec-3"') || mse('audio/mp4; codecs="ec-3"')) audioCodecs.push('eac3');

  let supportsHdr = false;
  try {
    supportsHdr = window.matchMedia('(dynamic-range: high)').matches && (videoCodecs.includes('hevc') || videoCodecs.includes('av1') || videoCodecs.includes('vp9'));
  } catch {
    /* ignore */
  }

  cached = {
    name: 'web',
    containers: ['mp4', 'm4v', 'mov', 'webm'],
    videoCodecs,
    audioCodecs,
    supportsHdr,
  };
  return cached;
}

/** Restrictive profile used as a fallback when direct play fails in the browser. */
export function safeDeviceProfile(): DeviceProfile {
  return { name: 'web', containers: [], videoCodecs: ['h264'], audioCodecs: ['aac'], supportsHdr: false };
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
