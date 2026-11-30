/**
 * Omkoding i Jellyfin: ffmpeg-feil og reserve til programvarekoding.
 *
 * Jellyfin starter ffmpeg først når spilleren ber om det første segmentet. Feiler ffmpeg (f.eks. vaapi uten /dev/dri),
 * svarer Jellyfin bare 500 på segmentet – spilleren ser et svart bilde og Skjold-loggen sa ingenting. Her leses
 * Jellyfins ffmpeg-logg (FFmpeg.Transcode-…-<mediekilde>-….log via /System/Logs), feilen skrives i Skjold-loggen
 * (synlig i Unraid / docker logs) og i Varsler, og når maskinvarekoding er på, slås den av i Jellyfin (programvare-
 * koding) og forespørselen prøves på nytt. Reserven gjelder til administratoren endrer maskinvareinnstillingene.
 */
import fs from 'node:fs';
import type { FastifyBaseLogger } from 'fastify';
import { getSettings, onSettingsChange, type Settings } from '../../settings.js';
import { recordAlert } from '../../admin/alerts.js';
import { engineState } from '../state.js';
import { jf } from './client.js';

type Dto = Record<string, any>;

/** Settings that decide hardware coding – changing one of them clears the fallback (the admin may have fixed it). */
const HW_KEYS: (keyof Settings)[] = ['hwAccel', 'vaapiDevice', 'hwEncoding'];

export const hwFallback = { active: false, reason: null as string | null, since: null as string | null };

let log: Pick<FastifyBaseLogger, 'warn' | 'error' | 'info'> = console;
export function setTranscodeLogger(l: Pick<FastifyBaseLogger, 'warn' | 'error' | 'info'>) {
  log = l;
}

/** Hardware acceleration Jellyfin should use now (none while the fallback is active). */
export function effectiveHwAccel(s: Settings = getSettings()): Settings['hwAccel'] {
  return hwFallback.active ? 'none' : s.hwAccel;
}

/**
 * VAAPI / QSV need a render device (/dev/dri/renderD128 …). Only checked for the bundled Jellyfin (same container);
 * an external Jellyfin runs elsewhere.
 */
export function missingRenderDevice(s: Settings, managed: boolean, list: () => string[] = renderDevices): string | null {
  if (!managed || (s.hwAccel !== 'vaapi' && s.hwAccel !== 'qsv')) return null;
  const devs = list();
  if (!devs.length) return `${s.hwAccel} er valgt, men /dev/dri mangler i containeren (legg til enheten /dev/dri i Unraid-malen / docker-compose)`;
  if (s.hwAccel === 'vaapi' && s.vaapiDevice && !devs.includes(s.vaapiDevice)) {
    return `${s.hwAccel} er valgt, men ${s.vaapiDevice} finnes ikke (har: ${devs.join(', ')})`;
  }
  return null;
}

function renderDevices(): string[] {
  try {
    return fs.readdirSync('/dev/dri').filter((d) => d.startsWith('render')).map((d) => `/dev/dri/${d}`);
  } catch {
    return [];
  }
}

const HW_PATTERNS = [
  /vaapi|qsv|\bmfx\b|libvpl|cuda|nvenc|nvdec|cuvid|videotoolbox|hwupload|hwdownload|hwmap|hw_?frames|hwaccel/i,
  /\/dev\/dri|renderD\d+|DRM|libva|va_?initialize|Device creation failed|Failed to (?:create|initiali[sz]e) .*device/i,
];

export interface FfmpegFailure {
  /** Jellyfin log file name */
  name: string;
  /** The ffmpeg command line (first line of the log) */
  command: string | null;
  /** The last meaningful lines (the actual error) */
  errorLines: string[];
  /** The failure looks like a hardware coding problem (or ffmpeg used a hardware encoder / filter) */
  hardware: boolean;
}

/** Pure: pick the ffmpeg command and the error lines out of a Jellyfin FFmpeg.Transcode log. */
export function parseFfmpegLog(name: string, text: string): FfmpegFailure {
  const lines = text.split(/\r?\n/).map((l) => l.trimEnd()).filter((l) => l.trim());
  const command = lines.find((l) => /ffmpeg\S*\s+-/.test(l)) ?? null;
  // ffmpeg prints the banner, the configuration and the input/stream description before the error – skip those.
  const noise = /^(ffmpeg version|\s*built with|\s*configuration:|\s*lib(av|sw|post)\w+\s|Input #|Output #|\s+(Metadata|Duration|Stream #|Chapter|Side data|ENCODER|DURATION|BPS|NUMBER_OF|_STATISTICS|title|language|handler_name|vendor_id|creation_time|major_brand|minor_version|compatible_brands)\b|\s*\[?\{|frame=|size=)/i;
  const tail = lines.filter((l) => l !== command && !noise.test(l)).slice(-12);
  const errorLines = tail.filter((l) => /error|fail|invalid|unable|cannot|could not|not supported|no such|denied|exited|unknown/i.test(l));
  const relevant = (errorLines.length ? errorLines : tail).slice(-8).map((l) => l.slice(0, 400));
  const hardware = HW_PATTERNS.some((re) => relevant.some((l) => re.test(l))) || (!!command && /_vaapi|_qsv|_nvenc|_cuvid|_videotoolbox|hwupload|-hwaccel|init_hw_device/i.test(command));
  return { name, command: command ? command.slice(0, 2000) : null, errorLines: relevant, hardware };
}

/**
 * Newest ffmpeg log for a media source in Jellyfin (written after `sinceMs`). Uses /System/Logs so it works for the
 * bundled and an external Jellyfin.
 */
export async function ffmpegFailureFor(mediaSourceId: string, sinceMs: number): Promise<FfmpegFailure | null> {
  const id = mediaSourceId.replace(/-/g, '').toLowerCase();
  const files = await jf<Dto[]>('GET', '/System/Logs', { timeoutMs: 10_000 });
  const hit = (files ?? [])
    .filter((f) => /^FFmpeg\.(Transcode|Remux|DirectStream)/i.test(String(f.Name)) && String(f.Name).toLowerCase().includes(id))
    .filter((f) => !f.DateModified || Date.parse(f.DateModified) >= sinceMs - 5_000)
    .sort((a, b) => String(b.DateModified ?? b.Name).localeCompare(String(a.DateModified ?? a.Name)))[0];
  if (!hit) return null;
  const text = await jf<string>('GET', '/System/Logs/Log', { query: { name: hit.Name }, timeoutMs: 10_000 });
  return parseFfmpegLog(String(hit.Name), typeof text === 'string' ? text : JSON.stringify(text));
}

let pending: Promise<boolean> | null = null;

/**
 * Turn hardware coding off in Jellyfin (programvarekoding) and remember it until the hardware settings change.
 * Returns true when Jellyfin now encodes in software (also when it already did).
 */
export function activateHwFallback(reason: string): Promise<boolean> {
  if (hwFallback.active) return Promise.resolve(true);
  if (pending) return pending;
  const hw = getSettings().hwAccel;
  pending = (async () => {
    try {
      const enc = await jf<Dto>('GET', '/System/Configuration/encoding');
      await jf('POST', '/System/Configuration/encoding', { body: { ...enc, HardwareAccelerationType: 'none', EnableHardwareEncoding: false } });
      Object.assign(hwFallback, { active: true, reason, since: new Date().toISOString() });
      const msg = `Maskinvarekoding (${hw}) feilet – Skjold bruker programvarekoding (libx264) til innstillingene endres. Årsak: ${reason}`;
      log.warn({ hwAccel: hw, reason }, msg);
      try {
        recordAlert('warning', 'ffmpeg', msg, { hwAccel: hw });
      } catch {
        /* alerts must not break playback */
      }
      return true;
    } catch (e: any) {
      log.error({ err: String(e?.message ?? e) }, 'Kunne ikke slå av maskinvarekoding i Jellyfin');
      return false;
    } finally {
      pending = null;
    }
  })();
  return pending;
}

/** Engine ready / settings saved: VAAPI or QSV without a render device can never work – fall back right away. */
export async function checkHwAtStart(): Promise<void> {
  const why = missingRenderDevice(getSettings(), engineState.managed);
  if (why) await activateHwFallback(why);
}

let started = false;
export function startHwFallbackWatch() {
  if (started) return;
  started = true;
  onSettingsChange((changed) => {
    if (!changed.some((k) => HW_KEYS.includes(k))) return;
    if (hwFallback.active) log.info({ hwAccel: getSettings().hwAccel }, 'Maskinvareinnstillingene er endret – prøver maskinvarekoding igjen');
    Object.assign(hwFallback, { active: false, reason: null, since: null });
  });
}
