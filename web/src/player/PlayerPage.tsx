import type HlsType from 'hls.js';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useNavigate, useParams, useSearchParams } from 'react-router-dom';
import { imageUrl, mediaUrl } from '../api/client';
import { api } from '../api/endpoints';
import type { ItemDetail, MediaSegment, PlaybackInfo, QualityId, SubtitleTrack } from '../api/types';
import { useAuth } from '../auth/AuthContext';
import { Spinner } from '../components/Feedback';
import { Icon } from '../components/Icon';
import { Modal } from '../components/Modal';
import { SubtitleSearchPanel, SubtitleUploadForm } from '../components/SubtitleTools';
import { clamp, episodeCode, formatClock, subtitleLabel } from '../utils/format';
import { errorMessage, useInterval } from '../utils/hooks';
import { airplaySupported, castControls, castItem, castTime, chromecastSupported, endCastSession, isCasting, useCast } from './cast';
import { buildDeviceProfile, isCellular, preferNativeHls, preferredQuality } from './deviceProfile';
import { NextEpisodeCard } from './NextEpisodeCard';
import { clientLog, getWebPrefs, STEP_DOWN, useWebPrefs } from '../utils/webPrefs';
import { cueLine, SUB_BG, SUB_SIZE } from '../pages/settings/subtitleStyle';
import { Scrubber } from './Scrubber';
import { AudioPanel, QualityPanel, SubtitlePanel, type PanelKind } from './TrackPanel';

const VOLUME_KEY = 'skjold.volume';
const HIDE_AFTER_MS = 3000;

export function PlayerRoute() {
  const { id = '' } = useParams();
  // Re-mount for every item so next-episode navigation starts from a clean slate.
  return <Player key={id} itemId={id} />;
}

interface StreamOptions {
  startPosition: number;
  quality: QualityId;
  audioIndex?: number;
  subtitleId?: string | null;
  burn?: boolean;
  mediaSourceId?: string;
}

function readVolume(): number {
  try {
    const v = parseFloat(localStorage.getItem(VOLUME_KEY) ?? '1');
    return isFinite(v) ? clamp(v, 0, 1) : 1;
  } catch {
    return 1;
  }
}

function Player({ itemId }: { itemId: string }) {
  const { user, qualities, system } = useAuth();
  const prefs = user?.preferences;
  const navigate = useNavigate();
  const [params] = useSearchParams();

  const containerRef = useRef<HTMLDivElement>(null);
  const videoRef = useRef<HTMLVideoElement>(null);
  const trackRef = useRef<HTMLTrackElement>(null);
  const hlsRef = useRef<HlsType | null>(null);

  const [item, setItem] = useState<ItemDetail | null>(null);
  const [info, setInfo] = useState<PlaybackInfo | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loadingStream, setLoadingStream] = useState(true);
  const cellular = useMemo(isCellular, []);
  const remote = !!system?.isRemote;
  // Skjold Web › Kvalitet: explicit browser choice, else («Auto») the account preference for home / away
  const webPrefs = useWebPrefs();
  const NEXT_COUNTDOWN = webPrefs.nextCountdown || 10;
  const [quality, setQuality] = useState<QualityId>(() => {
    const w = getWebPrefs();
    const pick = remote || cellular ? w.qualityAway : w.qualityHome;
    return pick === 'auto' ? preferredQuality(prefs, remote) : pick;
  });
  const [subTracks, setSubTracks] = useState<SubtitleTrack[]>([]);
  const [subtitleId, setSubtitleId] = useState<string | null>(null);

  const [playing, setPlaying] = useState(false);
  const [waiting, setWaiting] = useState(true);
  const [time, setTime] = useState(0);
  const [mediaDuration, setMediaDuration] = useState(0);
  const [buffered, setBuffered] = useState(0);
  const [volume, setVolume] = useState(readVolume);
  const [muted, setMuted] = useState(false);
  const [fullscreen, setFullscreen] = useState(false);
  const [pip, setPip] = useState(false);
  const [controls, setControls] = useState(true);
  const [panel, setPanel] = useState<PanelKind | null>(null);
  const [searchOpen, setSearchOpen] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [nextDismissed, setNextDismissed] = useState(false);
  const [countdown, setCountdown] = useState<number | null>(null);
  const [scrubbing, setScrubbing] = useState(false);
  const [autoplayBlocked, setAutoplayBlocked] = useState(false);

  const sessionRef = useRef<{ id: string; isHls: boolean } | null>(null);
  const requestRef = useRef(0);
  const startedRef = useRef(false);
  // Automatic fallback when the browser can't play what the server chose: 0 = normal, 1 = no direct play (HLS remux /
  // transcode), 2 = full transcode to H.264 / AAC. Each step is taken at most once per item, then the error is shown.
  const fallbackRef = useRef<0 | 1 | 2>(0);
  const autoRequestsRef = useRef<number[]>([]);
  const skippedRef = useRef(new Set<string>());
  const lastPosRef = useRef(0);
  const pendingStartRef = useRef<number | null>(null);
  const hideTimer = useRef<number | undefined>(undefined);
  const noticeTimer = useRef<number | undefined>(undefined);
  const offsetTimer = useRef<number | undefined>(undefined);
  const lastSubRef = useRef<string | null>(null);

  const duration = info?.duration || mediaDuration || 0;
  const segments: MediaSegment[] = info?.segments?.length ? info.segments : item?.segments ?? [];
  const next = info?.nextEpisode ?? null;
  // Never render a subtitle client side when the server burned it into the picture.
  const activeSub = subTracks.find((t) => t.id === subtitleId && t.textBased && t.url && !(info?.subtitleBurnedIn && t.id === info.selectedSubtitleId)) ?? null;
  const subSrc = activeSub ? mediaUrl(activeSub.url, { offsetMs: activeSub.offsetMs }) : null;
  const burned = !!info && (info.subtitleBurnedIn ?? subTracks.some((t) => t.id === info.selectedSubtitleId && !t.textBased));

  const showNotice = useCallback((text: string) => {
    setNotice(text);
    clearTimeout(noticeTimer.current);
    noticeTimer.current = window.setTimeout(() => setNotice(null), 2800);
  }, []);

  // ---------------------------------------------------------------- stream setup
  const startStream = useCallback(
    async (o: StreamOptions) => {
      const req = ++requestRef.current;
      setLoadingStream(true);
      setError(null);
      pendingStartRef.current = o.startPosition;
      try {
        const res = await api.playback(itemId, {
          mediaSourceId: o.mediaSourceId,
          quality: o.quality,
          startPosition: o.startPosition,
          audioIndex: o.audioIndex,
          subtitleId: o.subtitleId,
          burnSubtitles: o.burn || undefined,
          device: buildDeviceProfile(),
          noDirectPlay: fallbackRef.current >= 1 || undefined,
          forceTranscode: fallbackRef.current >= 2 || undefined,
        });
        if (req !== requestRef.current) {
          if (res.isHls) api.stopHls(res.sessionId).catch(() => undefined);
          return;
        }
        const prev = sessionRef.current;
        if (prev && prev.id !== res.sessionId && prev.isHls) api.stopHls(prev.id).catch(() => undefined);
        sessionRef.current = { id: res.sessionId, isHls: res.isHls };
        pendingStartRef.current = res.startPosition ?? o.startPosition;
        setSubTracks(res.subtitleTracks);
        setSubtitleId(res.selectedSubtitleId);
        setQuality(res.quality);
        setInfo(res);
      } catch (e) {
        if (req !== requestRef.current) return;
        setError(errorMessage(e));
        setLoadingStream(false);
      }
    },
    [itemId],
  );

  // Load item, then request playback.
  useEffect(() => {
    let cancelled = false;
    api
      .item(itemId)
      .then((it) => {
        if (cancelled) return;
        if (it.type === 'show' || it.type === 'season') {
          if (it.nextUp) navigate(`/play/${encodeURIComponent(it.nextUp.id)}`, { replace: true });
          else setError('Fant ingen episode å spille av');
          return;
        }
        setItem(it);
        const t = params.get('t');
        const start = t != null ? Math.max(0, Number(t) || 0) : !it.userData.played && it.userData.position > 30 ? it.userData.position : 0;
        lastPosRef.current = start;
        const sub = params.get('sub');
        // ?sub=off → explicitly no subtitles; ?sub=<id> → that track; absent → server picks from preferences.
        void startStream({ startPosition: start, quality, subtitleId: sub === 'off' ? null : sub ?? undefined });
      })
      .catch((e) => !cancelled && (setError(errorMessage(e)), setLoadingStream(false)));
    return () => {
      cancelled = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [itemId]);

  // Attach the source whenever PlaybackInfo changes.
  useEffect(() => {
    const video = videoRef.current;
    if (!info || !video) return;
    let disposed = false;
    const url = mediaUrl(info.url)!;
    const start = info.startPosition || 0;

    const tryPlay = () => {
      video.play().then(
        () => setAutoplayBlocked(false),
        (err: DOMException) => {
          if (!disposed && err.name === 'NotAllowedError') setAutoplayBlocked(true);
        },
      );
    };

    (async () => {
      if (info.isHls && !preferNativeHls(video)) {
        const Hls = (await import('hls.js/light')).default;
        if (disposed) return;
        if (Hls.isSupported()) {
          let mediaRecovered = false;
          let netRetries = 0;
          const hls = new Hls({
            startPosition: start,
            enableWebVTT: false,
            enableIMSC1: false,
            enableCEA708Captions: false,
            backBufferLength: 90,
            maxBufferLength: 30,
            // The server starts / restarts ffmpeg for a segment (seconds on a NAS) – hls.js' 10 s first-byte timeout
            // aborted those requests and asked again in a loop. A failing segment (5xx) is retried twice, not six times.
            fragLoadPolicy: {
              default: {
                maxTimeToFirstByteMs: 60_000,
                maxLoadTimeMs: 180_000,
                timeoutRetry: { maxNumRetry: 2, retryDelayMs: 0, maxRetryDelayMs: 0 },
                errorRetry: { maxNumRetry: 2, retryDelayMs: 1000, maxRetryDelayMs: 4000 },
              },
            },
          });
          hlsRef.current = hls;
          hls.on(Hls.Events.ERROR, (_e, data) => {
            if (!data.fatal || disposed) return;
            const code = (data.response as { code?: number } | undefined)?.code ?? 0;
            clientLog.warn('hls.js', data.type, data.details, code || '');
            if (data.type === Hls.ErrorTypes.MEDIA_ERROR && !mediaRecovered) {
              mediaRecovered = true;
              hls.recoverMediaError();
            } else if (data.type === Hls.ErrorTypes.NETWORK_ERROR && code < 500 && netRetries < 3) {
              // Connection trouble: try again from the current position. A 5xx means the server's encoder failed.
              netRetries++;
              window.setTimeout(() => !disposed && hls.startLoad(lastPosRef.current), 1000 * netRetries);
            } else if (!fallBack(code >= 500 ? 'Omkodingen feilet – prøver enklere omkoding' : 'Nettleseren kan ikke spille strømmen – omkoder')) {
              setError(code >= 500 ? 'Omkodingen feilet på serveren (se serverloggen)' : `Avspillingen stoppet (${data.details})`);
            }
          });
          hls.on(Hls.Events.MANIFEST_PARSED, () => {
            setLoadingStream(false);
            tryPlay();
          });
          hls.attachMedia(video);
          hls.loadSource(url);
          return;
        }
      }
      // Direct file or native HLS (Safari / iOS).
      const onMeta = () => {
        if (start > 0 && Math.abs(video.currentTime - start) > 1) video.currentTime = start;
        setLoadingStream(false);
        tryPlay();
      };
      video.addEventListener('loadedmetadata', onMeta, { once: true });
      video.src = url;
      video.load();
    })();

    return () => {
      disposed = true;
      hlsRef.current?.destroy();
      hlsRef.current = null;
      video.removeAttribute('src');
      video.load();
    };
  }, [info]);

  const restart = useCallback(
    (patch: Partial<StreamOptions>) => {
      const pos = lastPosRef.current;
      void startStream({
        startPosition: pos,
        quality: patch.quality ?? quality,
        audioIndex: patch.audioIndex ?? info?.selectedAudioIndex ?? undefined,
        subtitleId: patch.subtitleId !== undefined ? patch.subtitleId : subtitleId,
        burn: patch.burn ?? burned,
        mediaSourceId: info?.mediaSourceId,
      });
    },
    [startStream, quality, info, subtitleId, burned],
  );

  /**
   * The browser failed on the current answer: ask the server once for HLS instead of the direct file, and once for a
   * full transcode (H.264 / AAC) instead of a remux. Returns false when there is nothing left to try – show the error.
   * Never more than 4 automatic /playback calls in 20 s (no loop, whatever the browser reports).
   */
  const fallBack = useCallback(
    (notice: string): boolean => {
      if (!info) return false;
      const stage = fallbackRef.current;
      const next: 1 | 2 | null = info.method === 'direct' && stage < 1 ? 1 : stage < 2 ? 2 : null;
      if (!next) return false;
      const t = Date.now();
      autoRequestsRef.current = [...autoRequestsRef.current.filter((x) => t - x < 20_000), t];
      if (autoRequestsRef.current.length > 4) return false;
      fallbackRef.current = next;
      clientLog.warn('avspilling feilet', info.method, '→', next === 1 ? 'uten direkteavspilling' : 'full omkoding');
      showNotice(notice);
      restart({});
      return true;
    },
    [info, restart, showNotice],
  );

  // Black picture / no sound: time runs but the browser decodes no video (a codec MSE claims but can't decode), or – in
  // Chrome, which plays an MKV whose audio codec it lacks without a word – no audio from a file that has audio → fall back.
  useEffect(() => {
    if (!info || !playing) return;
    const t = window.setTimeout(() => {
      const v = videoRef.current as (HTMLVideoElement & { webkitAudioDecodedByteCount?: number }) | null;
      if (!v || v.paused || v.currentTime <= 0 || v.readyState < 2) return;
      if (v.videoWidth === 0) {
        if (!fallBack('Ingen video fra strømmen – omkoder')) setError('Nettleseren viser ikke noe bilde fra denne videoen');
      } else if (info.audioTracks.length > 0 && v.webkitAudioDecodedByteCount === 0 && !v.muted) {
        clientLog.warn('ingen lyd dekodet', info.method);
        fallBack('Ingen lyd fra filen – omkoder lyden');
      }
    }, 5000);
    return () => window.clearTimeout(t);
  }, [info, playing, fallBack]);

  // ---------------------------------------------------------------- progress reporting
  const report = useCallback(
    (event?: 'start' | 'progress' | 'stop', keepalive = false) => {
      const s = sessionRef.current;
      const v = videoRef.current;
      if (!s) return;
      api
        .progress({ itemId, sessionId: s.id, position: lastPosRef.current, paused: event === 'stop' ? true : v?.paused ?? true, event }, keepalive)
        .then((r) => {
          // An admin pressed «Stopp» on Aktivitet / Dashbord
          const res = r as { stopped?: boolean; message?: string } | undefined;
          if (res?.stopped) {
            videoRef.current?.pause();
            setError(res.message ?? 'Avspillingen ble stoppet av administratoren');
          }
        })
        .catch(() => undefined);
    },
    [itemId],
  );

  useInterval(() => report('progress'), playing ? 10_000 : null);

  useEffect(() => {
    const onHide = () => {
      report('stop', true);
      const s = sessionRef.current;
      if (s?.isHls) api.stopHls(s.id, true).catch(() => undefined);
    };
    window.addEventListener('pagehide', onHide);
    return () => {
      window.removeEventListener('pagehide', onHide);
      onHide();
      sessionRef.current = null;
      requestRef.current++;
    };
  }, [report]);

  // ---------------------------------------------------------------- subtitles
  useEffect(() => {
    const v = videoRef.current;
    if (!v) return;
    const apply = () => {
      const mine = trackRef.current?.track;
      for (const tt of Array.from(v.textTracks)) tt.mode = mine && tt === mine ? 'showing' : 'disabled';
    };
    apply();
    const el = trackRef.current;
    el?.addEventListener('load', apply);
    v.textTracks.addEventListener('addtrack', apply);
    return () => {
      el?.removeEventListener('load', apply);
      v.textTracks.removeEventListener('addtrack', apply);
    };
  }, [subSrc]);

  const showControls = controls || !playing || !!panel || scrubbing || !!error;

  // Lift cues above the control bar while it is visible.
  useEffect(() => {
    const track = trackRef.current?.track;
    if (!track) return;
    const place = () => {
      const cues = track.cues;
      if (!cues) return;
      for (const c of Array.from(cues)) {
        const vc = c as VTTCue;
        if ('line' in vc) vc.line = cueLine(webPrefs.subtitlePosition, showControls);
      }
    };
    place();
    const el = trackRef.current;
    el?.addEventListener('load', place);
    return () => el?.removeEventListener('load', place);
  }, [showControls, subSrc, webPrefs.subtitlePosition]);

  // ---------------------------------------------------------------- «Juster automatisk på tregt nett»
  const stallsRef = useRef<number[]>([]);
  const lastStepRef = useRef(0);
  const onStall = () => {
    setWaiting(true);
    const v = videoRef.current;
    if (!webPrefs.autoAdjustSlow || !v || v.seeking || !startedRef.current || scrubbing) return;
    const t = Date.now();
    stallsRef.current = [...stallsRef.current.filter((x) => t - x < 60_000), t];
    const next = STEP_DOWN[quality];
    if (stallsRef.current.length >= 3 && next && t - lastStepRef.current > 30_000) {
      lastStepRef.current = t;
      stallsRef.current = [];
      clientLog.info('tregt nett – går ned til', next);
      setQuality(next);
      showNotice(`Tregt nett – bytter til ${qualities.find((q) => q.id === next)?.label ?? next}`);
      restart({ quality: next });
    }
  };

  // ---------------------------------------------------------------- «Vis avspillingsstatistikk»
  const [stats, setStats] = useState<Record<string, string> | null>(null);
  useInterval(() => {
    const v = videoRef.current;
    if (!v || !info) return;
    const q = v.getVideoPlaybackQuality?.();
    let ahead = 0;
    for (let i = 0; i < v.buffered.length; i++) if (v.buffered.start(i) <= v.currentTime && v.buffered.end(i) >= v.currentTime) ahead = v.buffered.end(i) - v.currentTime;
    const bw = (hlsRef.current as unknown as { bandwidthEstimate?: number } | null)?.bandwidthEstimate;
    setStats({
      Metode: { direct: 'Direkte', remux: 'Remuks', transcode: 'Transkoding' }[info.method] ?? info.method,
      Kvalitet: qualities.find((x) => x.id === quality)?.label ?? quality,
      Oppløsning: v.videoWidth ? `${v.videoWidth}×${v.videoHeight}` : '–',
      Buffer: `${ahead.toFixed(1)} s`,
      Båndbredde: bw ? `${(bw / 1e6).toFixed(1)} Mbps` : '–',
      'Tapte bilder': q ? `${q.droppedVideoFrames} / ${q.totalVideoFrames}` : '–',
      Spiller: hlsRef.current ? 'hls.js' : info.isHls ? 'Innebygd HLS' : 'Direkte fil',
      Økt: info.sessionId.slice(0, 8),
      ...(info.transcodeReasons?.length ? { Årsak: info.transcodeReasons.join(', ') } : {}),
    });
  }, webPrefs.showStats ? 1000 : null);

  if (subtitleId) lastSubRef.current = subtitleId;

  const selectSubtitle = (id: string | null) => {
    setPanel(null);
    const t = subTracks.find((x) => x.id === id);
    const needsBurn = !!t && !t.textBased;
    setSubtitleId(id);
    if (needsBurn || burned) restart({ subtitleId: id, burn: needsBurn });
  };

  const changeOffset = (nextMs: number) => {
    if (!activeSub) return;
    const value = clamp(Math.round(nextMs / 100) * 100, -600_000, 600_000);
    const id = activeSub.id;
    setSubTracks((ts) => ts.map((t) => (t.id === id ? { ...t, offsetMs: value } : t)));
    clearTimeout(offsetTimer.current);
    offsetTimer.current = window.setTimeout(() => {
      api.patchSubtitle(id, { offsetMs: value }).catch(() => showNotice('Kunne ikke lagre forskyvningen'));
    }, 700);
  };

  // ---------------------------------------------------------------- controls
  const poke = useCallback(() => {
    setControls(true);
    clearTimeout(hideTimer.current);
    hideTimer.current = window.setTimeout(() => setControls(false), HIDE_AFTER_MS);
  }, []);

  useEffect(() => () => {
    clearTimeout(hideTimer.current);
    clearTimeout(noticeTimer.current);
    clearTimeout(offsetTimer.current);
  }, []);

  const togglePlay = useCallback(() => {
    if (isCasting()) return castControls.playPause();
    const v = videoRef.current;
    if (!v) return;
    if (v.paused || v.ended) v.play().catch(() => undefined);
    else v.pause();
  }, []);

  const seek = useCallback(
    (t: number) => {
      if (isCasting()) return castControls.seek(Math.max(0, t));
      const v = videoRef.current;
      if (!v) return;
      const target = clamp(t, 0, Math.max(0, duration - 0.5));
      v.currentTime = target;
      lastPosRef.current = target;
      setTime(target);
    },
    [duration],
  );
  const seekBy = (d: number) => seek((isCasting() ? castTime() : videoRef.current?.currentTime ?? 0) + d);

  const setVol = (v: number) => {
    const video = videoRef.current;
    const value = clamp(v, 0, 1);
    if (video) {
      video.volume = value;
      video.muted = value === 0;
    }
    try {
      localStorage.setItem(VOLUME_KEY, String(value));
    } catch {
      /* ignore */
    }
  };
  const toggleMute = () => {
    const v = videoRef.current;
    if (v) v.muted = !v.muted;
  };

  useEffect(() => {
    if (videoRef.current) videoRef.current.volume = volume;
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const toggleFullscreen = useCallback(() => {
    const el = containerRef.current;
    const v = videoRef.current as (HTMLVideoElement & { webkitEnterFullscreen?: () => void }) | null;
    if (document.fullscreenElement) document.exitFullscreen().catch(() => undefined);
    else if (el?.requestFullscreen) el.requestFullscreen().catch(() => undefined);
    else v?.webkitEnterFullscreen?.();
  }, []);

  useEffect(() => {
    const on = () => setFullscreen(!!document.fullscreenElement);
    document.addEventListener('fullscreenchange', on);
    return () => document.removeEventListener('fullscreenchange', on);
  }, []);

  const pipSupported = typeof document !== 'undefined' && 'pictureInPictureEnabled' in document && document.pictureInPictureEnabled;

  // ---------------------------------------------------------------- casting (Chromecast / AirPlay)
  const cast = useCast();
  const canChromecast = useMemo(chromecastSupported, []);
  const canAirplay = useMemo(airplaySupported, []);
  const casting = cast.state === 'connected' && !!cast.itemId;
  const startCasting = useCallback(async () => {
    if (!item) return;
    videoRef.current?.pause();
    const ok = await castItem(item, lastPosRef.current, subtitleId);
    if (!ok && cast.state === 'connected') showNotice('Kunne ikke spille av på TV-en');
  }, [item, subtitleId, cast.state, showNotice]);
  // A device was picked elsewhere (top bar) while the player is open → hand this item over.
  useEffect(() => {
    if (cast.state === 'connected' && !cast.itemId && item) void startCasting();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [cast.state, cast.itemId, item?.id]);
  useEffect(() => {
    if (casting) videoRef.current?.pause();
  }, [casting]);
  const showAirplayPicker = () => {
    const v = videoRef.current as (HTMLVideoElement & { webkitShowPlaybackTargetPicker?: () => void }) | null;
    v?.webkitShowPlaybackTargetPicker?.();
  };
  const togglePip = async () => {
    const v = videoRef.current;
    if (!v) return;
    try {
      if (document.pictureInPictureElement) await document.exitPictureInPicture();
      else await v.requestPictureInPicture();
    } catch {
      showNotice('Bilde-i-bilde er ikke tilgjengelig');
    }
  };

  useEffect(() => {
    const v = videoRef.current;
    if (!v) return;
    const enter = () => setPip(true);
    const leave = () => setPip(false);
    v.addEventListener('enterpictureinpicture', enter);
    v.addEventListener('leavepictureinpicture', leave);
    return () => {
      v.removeEventListener('enterpictureinpicture', enter);
      v.removeEventListener('leavepictureinpicture', leave);
    };
  }, []);

  const exit = useCallback(() => {
    if (document.fullscreenElement) document.exitFullscreen().catch(() => undefined);
    const idx = (window.history.state as { idx?: number } | null)?.idx ?? 0;
    if (idx > 0) navigate(-1);
    else navigate(item?.type === 'episode' && item.showId ? `/item/${encodeURIComponent(item.showId)}` : `/item/${encodeURIComponent(itemId)}`, { replace: true });
  }, [navigate, item, itemId]);

  const goNext = useCallback(() => {
    if (!next) return;
    navigate(`/play/${encodeURIComponent(next.id)}`, { replace: true });
  }, [navigate, next]);

  // ---------------------------------------------------------------- segments & next episode
  const skipSeg = segments.find((s) => (s.type === 'intro' || s.type === 'recap') && time >= s.start && time < s.end - 0.5) ?? null;

  useEffect(() => {
    if (!skipSeg || !prefs?.autoSkipIntro || scrubbing || skippedRef.current.has(skipSeg.id)) return;
    skippedRef.current.add(skipSeg.id);
    seek(skipSeg.end);
    showNotice(skipSeg.type === 'intro' ? 'Hoppet over intro' : 'Hoppet over sammendrag');
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [skipSeg?.id]);

  const skipSegment = () => {
    if (!skipSeg) return;
    skippedRef.current.add(skipSeg.id);
    seek(skipSeg.end);
  };

  const credits = segments.find((s) => s.type === 'credits');
  const inCredits = !!credits && time >= credits.start;
  const nearEnd = duration > 60 && duration - time <= 30;
  const showNext = !!next && !nextDismissed && !error && time > 0 && (inCredits || nearEnd);
  const autoNext = prefs?.autoPlayNext !== false;

  useEffect(() => {
    setCountdown(showNext && autoNext ? NEXT_COUNTDOWN : null);
  }, [showNext, autoNext]);

  useInterval(() => setCountdown((c) => (c == null ? c : c - 1)), countdown != null && countdown > 0 && playing ? 1000 : null);

  useEffect(() => {
    if (countdown != null && countdown <= 0) goNext();
  }, [countdown, goNext]);

  // ---------------------------------------------------------------- media session
  useEffect(() => {
    if (!item || !('mediaSession' in navigator)) return;
    const art = imageUrl(item.thumbUrl ?? item.backdropUrl ?? item.posterUrl, 512);
    try {
      navigator.mediaSession.metadata = new MediaMetadata({
        title: item.title,
        artist: item.type === 'episode' ? [item.showTitle, episodeCode(item)].filter(Boolean).join(' · ') : item.year ? String(item.year) : '',
        artwork: art ? [{ src: art, sizes: '512x288' }] : [],
      });
      navigator.mediaSession.setActionHandler('seekbackward', () => seekBy(-10));
      navigator.mediaSession.setActionHandler('seekforward', () => seekBy(10));
      navigator.mediaSession.setActionHandler('nexttrack', next ? goNext : null);
    } catch {
      /* unsupported action */
    }
    return () => {
      try {
        navigator.mediaSession.metadata = null;
        navigator.mediaSession.setActionHandler('seekbackward', null);
        navigator.mediaSession.setActionHandler('seekforward', null);
        navigator.mediaSession.setActionHandler('nexttrack', null);
      } catch {
        /* ignore */
      }
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [item, next]);

  // ---------------------------------------------------------------- keyboard
  const keyHandler = useRef<(e: KeyboardEvent) => void>(() => undefined);
  keyHandler.current = (e: KeyboardEvent) => {
    if (document.body.classList.contains('has-modal')) return;
    if (e.ctrlKey || e.metaKey || e.altKey) return;
    const t = e.target as HTMLElement | null;
    if (t && ((t.tagName === 'INPUT' && (t as HTMLInputElement).type !== 'range') || t.tagName === 'TEXTAREA' || t.tagName === 'SELECT')) return;
    if (panel && ['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight', 'Enter', ' ', 'Tab'].includes(e.key)) {
      poke();
      return; // spatial nav / native buttons inside the panel
    }
    switch (e.key) {
      case ' ':
      case 'k':
      case 'MediaPlayPause':
        togglePlay();
        break;
      case 'ArrowLeft':
      case 'j':
        seekBy(-10);
        break;
      case 'ArrowRight':
      case 'l':
        seekBy(10);
        break;
      case 'ArrowUp':
        setVol((videoRef.current?.volume ?? 1) + 0.05);
        break;
      case 'ArrowDown':
        setVol((videoRef.current?.volume ?? 1) - 0.05);
        break;
      case 'f':
        toggleFullscreen();
        break;
      case 'm':
        toggleMute();
        break;
      case 's':
        if (skipSeg) skipSegment();
        else if (showNext) goNext();
        else return;
        break;
      case 'c':
        selectSubtitle(subtitleId ? null : lastSubRef.current ?? subTracks.find((x) => x.textBased)?.id ?? null);
        break;
      case 'N':
        if (next) goNext();
        break;
      case 'Escape':
        if (panel) setPanel(null);
        else if (!document.fullscreenElement) exit();
        break;
      default:
        return;
    }
    e.preventDefault();
    e.stopPropagation();
    poke();
  };
  useEffect(() => {
    const on = (e: KeyboardEvent) => keyHandler.current(e);
    window.addEventListener('keydown', on, true);
    return () => window.removeEventListener('keydown', on, true);
  }, []);

  useEffect(() => {
    document.body.classList.add('is-player');
    return () => document.body.classList.remove('is-player');
  }, []);

  // ---------------------------------------------------------------- video events
  const onTimeUpdate = () => {
    const v = videoRef.current;
    if (!v) return;
    const pending = pendingStartRef.current;
    if (pending != null) {
      // Ignore transient 0-positions while a (re)loaded stream seeks to its start position.
      if (Math.abs(v.currentTime - pending) > 5) return;
      pendingStartRef.current = null;
    }
    lastPosRef.current = v.currentTime;
    setTime(v.currentTime);
    updateBuffered();
  };
  const updateBuffered = () => {
    const v = videoRef.current;
    if (!v) return;
    const b = v.buffered;
    let end = 0;
    for (let i = 0; i < b.length; i++) if (b.start(i) <= v.currentTime + 1 && b.end(i) >= v.currentTime) end = b.end(i);
    setBuffered(end);
  };
  const onPlaying = () => {
    setPlaying(true);
    setWaiting(false);
    setLoadingStream(false);
    if (!startedRef.current) {
      startedRef.current = true;
      report('start');
    }
    poke();
  };
  const onPause = () => {
    setPlaying(false);
    if (startedRef.current && pendingStartRef.current == null && !videoRef.current?.ended) report('progress');
  };
  const onEnded = () => {
    setPlaying(false);
    report('stop');
    if (next && autoNext) goNext();
    else if (!next) exit();
  };
  const onVideoError = () => {
    const v = videoRef.current;
    if (!v || hlsRef.current || !v.getAttribute('src') || !info) return;
    clientLog.warn('videofeil', v.error?.code, v.error?.message, info.method);
    if (fallBack(info.isHls ? 'Nettleseren kan ikke spille strømmen – omkoder' : 'Nettleseren kan ikke spille filen direkte – bytter til omkoding')) return;
    setError(v.error?.code === 4 ? 'Formatet støttes ikke av nettleseren' : 'Avspillingsfeil');
  };

  // ---------------------------------------------------------------- render
  const title = item?.type === 'episode' ? item.showTitle ?? item.title : item?.title ?? '';
  const subtitle = item?.type === 'episode' ? [episodeCode(item), item.title].filter(Boolean).join(' · ') : item?.year ? String(item.year) : '';
  const volIcon = muted || volume === 0 ? 'mute' : volume < 0.5 ? 'volumeLow' : 'volume';
  const currentQualityLabel = qualities.find((q) => q.id === quality)?.label ?? quality;

  return (
    <div
      ref={containerRef}
      className={`player ${showControls ? 'show-controls' : 'hide-controls'}`}
      onPointerMove={poke}
      onPointerDown={poke}
    >
      <video
        ref={videoRef}
        className="player__video"
        playsInline
        x-webkit-airplay="allow"
        crossOrigin="anonymous"
        preload="auto"
        poster={imageUrl(item?.backdropUrl ?? item?.thumbUrl, 1280) ?? undefined}
        onPlay={() => setPlaying(true)}
        onPlaying={onPlaying}
        onPause={onPause}
        onWaiting={onStall}
        onCanPlay={() => setWaiting(false)}
        onSeeking={() => setWaiting(true)}
        onSeeked={() => setWaiting(false)}
        onTimeUpdate={onTimeUpdate}
        onProgress={updateBuffered}
        onDurationChange={(e) => {
          const d = e.currentTarget.duration;
          if (isFinite(d) && d > 0) setMediaDuration(d);
        }}
        onVolumeChange={(e) => {
          setVolume(e.currentTarget.volume);
          setMuted(e.currentTarget.muted);
        }}
        onEnded={onEnded}
        onError={onVideoError}
      >
        {activeSub && subSrc && (
          <track key={subSrc} ref={trackRef} kind="subtitles" src={subSrc} srcLang={activeSub.language ?? 'und'} label={subtitleLabel(activeSub)} default />
        )}
      </video>

      <div
        className="player__click"
        onClick={(e) => {
          if (panel) return setPanel(null);
          if ((e.nativeEvent as PointerEvent).pointerType === 'touch') return;
          togglePlay();
        }}
        onDoubleClick={toggleFullscreen}
      />

      {casting && (
        <div className="player__casting" role="status">
          <Icon name="cast" size={44} />
          <div className="player__casting-label">Spilles på {cast.device ?? 'TV'}</div>
          {cast.title && <div className="player__casting-title">{cast.title}</div>}
        </div>
      )}

      {(waiting || loadingStream) && !error && !autoplayBlocked && !casting && (
        <div className="player__spinner" aria-live="polite">
          <Spinner size={56} label="Laster video" />
        </div>
      )}

      {autoplayBlocked && !playing && !error && (
        <button className="player__bigplay" onClick={togglePlay} aria-label="Spill av" autoFocus>
          <Icon name="play" size={44} />
        </button>
      )}

      <header className="player__top">
        <button className="icon-btn icon-btn--glass" onClick={exit} aria-label="Lukk spiller">
          <Icon name="back" size={22} />
        </button>
        <div className="player__titles">
          <div className="player__title">{title}</div>
          {subtitle && <div className="player__subtitle">{subtitle}</div>}
        </div>
      </header>

      <div className="player__bottom">
        <Scrubber
          current={casting ? cast.time : time}
          duration={casting ? cast.duration || duration : duration}
          buffered={casting ? 0 : buffered}
          segments={segments}
          onSeek={casting ? castControls.seek : seek}
          onScrubbing={setScrubbing}
          trickplay={info?.trickplay ?? null}
        />
        <div className="player__bar">
          <div className="player__group">
            <button
              className="pbtn"
              onClick={casting ? castControls.playPause : togglePlay}
              aria-label={(casting ? cast.playing : playing) ? 'Pause' : 'Spill av'}
              title={(casting ? cast.playing : playing) ? 'Pause (mellomrom)' : 'Spill av (mellomrom)'}
            >
              <Icon name={(casting ? cast.playing : playing) ? 'pause' : 'play'} size={26} />
            </button>
            <button className="pbtn" onClick={() => (casting ? castControls.seek(Math.max(0, cast.time - 10)) : seekBy(-10))} aria-label="Tilbake 10 sekunder" title="−10 s (←)">
              <Icon name="replay10" size={24} />
            </button>
            <button className="pbtn" onClick={() => (casting ? castControls.seek(cast.time + 10) : seekBy(10))} aria-label="Frem 10 sekunder" title="+10 s (→)">
              <Icon name="forward10" size={24} />
            </button>
            <div className="player__volume">
              <button className="pbtn" onClick={toggleMute} aria-label={muted ? 'Slå på lyd' : 'Demp'} title="Demp (m)">
                <Icon name={volIcon} size={24} />
              </button>
              <input
                type="range"
                className="volume-slider"
                min={0}
                max={1}
                step={0.01}
                value={muted ? 0 : volume}
                onChange={(e) => setVol(Number(e.target.value))}
                aria-label="Volum"
                style={{ ['--val' as string]: `${(muted ? 0 : volume) * 100}%` }}
              />
            </div>
            <span className="player__time tabular">
              {formatClock(casting ? cast.time : time)} <span className="muted">/ {formatClock(casting ? cast.duration || duration : duration)}</span>
            </span>
          </div>
          <div className="player__group">
            {next && (
              <button className="pbtn" onClick={goNext} aria-label="Neste episode" title="Neste episode (Shift+N)">
                <Icon name="next" size={22} />
              </button>
            )}
            <button className={`pbtn ${panel === 'subtitles' ? 'is-active' : ''} ${subtitleId ? 'is-on' : ''}`} onClick={() => setPanel(panel === 'subtitles' ? null : 'subtitles')} aria-label="Undertekster" title="Undertekster (c)" aria-expanded={panel === 'subtitles'}>
              <Icon name="subtitles" size={24} />
            </button>
            <button className={`pbtn ${panel === 'audio' ? 'is-active' : ''}`} onClick={() => setPanel(panel === 'audio' ? null : 'audio')} aria-label="Lyd" title="Lydspor" aria-expanded={panel === 'audio'}>
              <Icon name="audio" size={22} />
            </button>
            <button className={`pbtn pbtn--text ${panel === 'quality' ? 'is-active' : ''}`} onClick={() => setPanel(panel === 'quality' ? null : 'quality')} aria-label={`Kvalitet: ${currentQualityLabel}`} title="Kvalitet" aria-expanded={panel === 'quality'}>
              <Icon name="quality" size={22} />
              <span className="pbtn__label">{quality === 'original' ? 'Original' : quality.split('-')[0]}</span>
            </button>
            {pipSupported && (
              <button className={`pbtn ${pip ? 'is-on' : ''}`} onClick={togglePip} aria-label="Bilde i bilde" title="Bilde i bilde">
                <Icon name="pip" size={22} />
              </button>
            )}
            {canAirplay && (
              <button className="pbtn" onClick={showAirplayPicker} aria-label="AirPlay" title="AirPlay">
                <Icon name="airplay" size={22} />
              </button>
            )}
            {canChromecast && (
              <button
                className={`pbtn ${casting ? 'is-on' : ''}`}
                onClick={() => (casting ? endCastSession() : void startCasting())}
                aria-label={casting ? `Slutt å spille av på ${cast.device ?? 'TV'}` : 'Spill av på TV'}
                title={casting ? `Spilles på ${cast.device ?? 'TV'} – trykk for å koble fra` : 'Spill av på TV (Chromecast)'}
              >
                <Icon name="cast" size={22} />
              </button>
            )}
            <button className="pbtn" onClick={toggleFullscreen} aria-label={fullscreen ? 'Avslutt fullskjerm' : 'Fullskjerm'} title="Fullskjerm (f)">
              <Icon name={fullscreen ? 'exitFullscreen' : 'fullscreen'} size={22} />
            </button>
          </div>
        </div>
      </div>

      {panel && (
        <div className="player__panel">
          {panel === 'subtitles' && (
            <SubtitlePanel
              tracks={subTracks}
              selectedId={subtitleId}
              onSelect={selectSubtitle}
              offsetMs={activeSub?.offsetMs ?? 0}
              onOffset={changeOffset}
              onSearch={() => {
                setPanel(null);
                videoRef.current?.pause();
                setSearchOpen(true);
              }}
              onEdit={(id) => navigate(`/subtitles/${encodeURIComponent(id)}/edit?item=${encodeURIComponent(itemId)}`)}
            />
          )}
          {panel === 'audio' && info && (
            <AudioPanel
              tracks={info.audioTracks}
              selectedIndex={info.selectedAudioIndex}
              onSelect={(i) => {
                setPanel(null);
                if (i !== info.selectedAudioIndex) restart({ audioIndex: i });
              }}
            />
          )}
          {panel === 'quality' && info && (
            <QualityPanel
              qualities={qualities}
              current={quality}
              method={info.method}
              cellular={cellular}
              remote={remote}
              reasons={info.transcodeReasons ?? []}
              onSelect={(q) => {
                setPanel(null);
                if (q !== quality) {
                  setQuality(q);
                  restart({ quality: q });
                }
              }}
            />
          )}
        </div>
      )}

      {skipSeg && !scrubbing && !(prefs?.autoSkipIntro && !skippedRef.current.has(skipSeg.id)) && (
        <button className="skip-pill glass" onClick={skipSegment} autoFocus>
          {skipSeg.type === 'intro' ? 'Hopp over intro' : 'Hopp over sammendrag'}
          <Icon name="skip" size={16} />
        </button>
      )}

      {showNext && next && (
        <NextEpisodeCard episode={next} countdown={countdown} total={NEXT_COUNTDOWN} onPlay={goNext} onDismiss={() => setNextDismissed(true)} />
      )}

      {notice && <div className="player__notice glass" role="status">{notice}</div>}

      {/* Skjold Web › Spiller: subtitle size / background */}
      <style>{`.player__video::cue{font-size:calc(clamp(18px,2.6vw,42px) * ${SUB_SIZE[webPrefs.subtitleSize]});background:${SUB_BG[webPrefs.subtitleBackground].bg};text-shadow:${SUB_BG[webPrefs.subtitleBackground].shadow}}`}</style>
      {webPrefs.showStats && stats && (
        <div className="player__stats" aria-label="Avspillingsstatistikk">
          {Object.entries(stats).map(([k, v]) => (
            <div key={k}>
              <span>{k}</span> {v}
            </div>
          ))}
        </div>
      )}
      {error && (
        <div className="player__error">
          <div className="player__error-card glass">
            <h2 className="title">Kan ikke spille av</h2>
            <p className="muted">{error}</p>
            <div className="btn-row">
              <button className="btn btn--secondary" onClick={exit}>
                Tilbake
              </button>
              {item && (
                <button
                  className="btn btn--primary"
                  onClick={() => {
                    setError(null);
                    restart({});
                  }}
                  autoFocus
                >
                  Prøv igjen
                </button>
              )}
            </div>
          </div>
        </div>
      )}

      {searchOpen && (
        <Modal title="Undertekster" onClose={() => setSearchOpen(false)} size="lg" container={containerRef.current}>
          <h3 className="group__title">Søk på nett</h3>
          <SubtitleSearchPanel
            itemId={itemId}
            onAdded={(t) => {
              setSubTracks((ts) => [...ts.filter((x) => x.id !== t.id), t]);
              setSubtitleId(t.id);
              setSearchOpen(false);
              showNotice(`Viser ${subtitleLabel(t)}`);
            }}
          />
          <h3 className="group__title">Last opp egen fil</h3>
          <SubtitleUploadForm
            itemId={itemId}
            onAdded={(t) => {
              setSubTracks((ts) => [...ts.filter((x) => x.id !== t.id), t]);
              setSubtitleId(t.id);
              setSearchOpen(false);
            }}
          />
        </Modal>
      )}
    </div>
  );
}
