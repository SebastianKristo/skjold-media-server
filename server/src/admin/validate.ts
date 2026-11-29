/** Validation for PATCH /api/settings (runs in a preValidation hook, see admin/hooks.ts). Norwegian error messages. */
import fs from 'node:fs';
import path from 'node:path';
import { badRequest } from '../util/misc.js';
import { HOME_SECTIONS, X264_PRESETS, type MediaSettings } from './mediaSettings.js';
import { parseCidrs } from './network.js';

type Patch = Record<string, unknown>;

const bool = (k: string, v: unknown) => {
  if (typeof v !== 'boolean') throw badRequest(`${k} må være true eller false`);
  return v;
};
const int = (k: string, v: unknown, min: number, max: number, label = k) => {
  const n = typeof v === 'string' && v.trim() !== '' ? Number(v) : v;
  if (typeof n !== 'number' || !Number.isFinite(n) || !Number.isInteger(n)) throw badRequest(`${label} må være et heltall`);
  if (n < min || n > max) throw badRequest(`${label} må være mellom ${min} og ${max}`);
  return n;
};
const oneOf = <T extends string>(k: string, v: unknown, values: readonly T[], label = k): T => {
  if (typeof v !== 'string' || !values.includes(v as T)) throw badRequest(`Ugyldig verdi for ${label}`);
  return v as T;
};
const dir = (v: unknown, label: string) => {
  if (typeof v !== 'string' || !v.trim()) throw badRequest(`${label} mangler`);
  const p = v.trim();
  if (!path.isAbsolute(p)) throw badRequest(`${label} må være en absolutt sti (f.eks. /data/backups)`);
  const abs = path.resolve(p);
  if (abs === '/') throw badRequest(`${label} kan ikke være rotmappen`);
  try {
    fs.mkdirSync(abs, { recursive: true });
    fs.accessSync(abs, fs.constants.W_OK);
  } catch {
    throw badRequest(`Kan ikke skrive til ${abs}`);
  }
  return abs;
};

const MARKER = ['never', 'scheduled', 'scheduledAndAdded'] as const;

const RULES: { [K in keyof MediaSettings]?: (v: unknown) => MediaSettings[K] } = {
  libraryAutoScan: (v) => bool('libraryAutoScan', v),
  libraryMonitorDelaySec: (v) => int('libraryMonitorDelaySec', v, 5, 3600, 'Forsinkelse for overvåking'),
  libraryScanIntervalHours: (v) => int('libraryScanIntervalHours', v, 0, 168, 'Skanneintervall'),
  libraryEmptyTrash: (v) => bool('libraryEmptyTrash', v),
  allowMediaDeletion: (v) => bool('allowMediaDeletion', v),
  cwWeeks: (v) => int('cwWeeks', v, 1, 520, 'Uker i «Fortsett å se»'),
  cwMaxItems: (v) => int('cwMaxItems', v, 1, 100, 'Maks elementer i «Fortsett å se»'),
  cwSeasonPremieres: (v) => bool('cwSeasonPremieres', v),
  playedThresholdPct: (v) => int('playedThresholdPct', v, 50, 100, 'Sett-terskel'),
  playCompletion: (v) => oneOf('playCompletion', v, ['threshold', 'credits', 'earliest'] as const, 'fullføring'),
  trickplayMode: (v) => oneOf('trickplayMode', v, MARKER, 'forhåndsvisninger'),
  introMarkersMode: (v) => oneOf('introMarkersMode', v, MARKER, 'intromarkører'),
  creditsMarkersMode: (v) => oneOf('creditsMarkersMode', v, MARKER, 'rulletekstmarkører'),
  dbCacheSizeMB: (v) => int('dbCacheSizeMB', v, 2, 2048, 'Databasebuffer'),
  libraryOrder: (v) => {
    if (!Array.isArray(v) || v.some((x) => typeof x !== 'string')) throw badRequest('libraryOrder må være en liste med id-er');
    return [...new Set(v as string[])].slice(0, 500);
  },
  autoCollections: (v) => bool('autoCollections', v),
  homeSections: (v) => {
    if (!Array.isArray(v)) throw badRequest('homeSections må være en liste');
    const seen = new Set<string>();
    const out: MediaSettings['homeSections'] = [];
    for (const x of v as { id?: unknown; enabled?: unknown }[]) {
      const id = oneOf('homeSections', x?.id, HOME_SECTIONS, 'hjem-seksjon');
      if (seen.has(id)) continue;
      seen.add(id);
      out.push({ id, enabled: x.enabled !== false });
    }
    for (const id of HOME_SECTIONS) if (!seen.has(id)) out.push({ id, enabled: true });
    return out;
  },
  maintenanceStartHour: (v) => int('maintenanceStartHour', v, 0, 23, 'Starttid'),
  maintenanceEndHour: (v) => int('maintenanceEndHour', v, 0, 23, 'Stopptid'),
  backupEnabled: (v) => bool('backupEnabled', v),
  backupDir: (v) => dir(v, 'Mappe for sikkerhetskopier'),
  backupKeep: (v) => int('backupKeep', v, 1, 100, 'Antall sikkerhetskopier'),
  optimizeDbWeekly: (v) => bool('optimizeDbWeekly', v),
  cleanCacheWeekly: (v) => bool('cleanCacheWeekly', v),
  imageCacheMaxAgeDays: (v) => int('imageCacheMaxAgeDays', v, 1, 3650, 'Alder for bildebuffer'),
  refreshMetadataEnabled: (v) => bool('refreshMetadataEnabled', v),
  analyzeMediaEnabled: (v) => bool('analyzeMediaEnabled', v),
  transcodeQuality: (v) => oneOf('transcodeQuality', v, ['auto', 'speed', 'quality'] as const, 'transkoderkvalitet'),
  transcodeTempDir: (v) => dir(v, 'Midlertidig mappe for transkoder'),
  downloadsDir: (v) => dir(v, 'Mappe for nedlastinger'),
  throttleBufferSec: (v) => int('throttleBufferSec', v, 0, 3600, 'Strupebuffer'),
  backgroundPreset: (v) => oneOf('backgroundPreset', v, X264_PRESETS, 'bakgrunnsforhåndsinnstilling'),
  hdrToneMapping: (v) => bool('hdrToneMapping', v),
  toneMapAlgorithm: (v) => oneOf('toneMapAlgorithm', v, ['hable', 'reinhard', 'mobius', 'bt2390'] as const, 'tonemapping-algoritme'),
  disableVideoTranscoding: (v) => bool('disableVideoTranscoding', v),
  hwEncoding: (v) => bool('hwEncoding', v),
  maxTranscodes: (v) => int('maxTranscodes', v, 0, 8, 'Maks samtidige transkodinger'),
  maxBackgroundTranscodes: (v) => int('maxBackgroundTranscodes', v, 1, 8, 'Maks samtidige bakgrunnstranskodinger'),
  localNetworks: (v) => {
    if (typeof v !== 'string') throw badRequest('Lokale nettverk må være tekst');
    const { cidrs, invalid } = parseCidrs(v);
    if (invalid.length) throw badRequest(`Ugyldig nettverk: ${invalid.join(', ')} (bruk f.eks. 192.168.1.0/24)`);
    return cidrs.join(', ');
  },
  remoteStreamLimitMbps: (v) => int('remoteStreamLimitMbps', v, 0, 200, 'Grense for ekstern strømming'),
};

/** Existing keys that the admin pages edit too. */
const EXTRA: Record<string, (v: unknown) => unknown> = {
  serverName: (v) => {
    if (typeof v !== 'string' || !v.trim()) throw badRequest('Servernavn kan ikke være tomt');
    if (v.trim().length > 60) throw badRequest('Servernavn kan ha maks 60 tegn');
    return v.trim();
  },
  metadataLanguage: (v) => {
    if (typeof v !== 'string' || !/^[a-z]{2,3}(-[A-Z]{2})?$/.test(v.trim())) throw badRequest('Metadataspråk må være på formen nb-NO');
    return v.trim();
  },
  remoteUrl: (v) => {
    if (typeof v !== 'string') throw badRequest('Ekstern adresse må være tekst');
    const u = v.trim().replace(/\/+$/, '');
    if (u && !/^https?:\/\/[^\s/]+(\/[^\s]*)?$/i.test(u)) throw badRequest('Ekstern adresse må starte med https:// eller http://');
    return u;
  },
  hwAccel: (v) => oneOf('hwAccel', v, ['none', 'vaapi', 'qsv', 'nvenc', 'videotoolbox'] as const, 'maskinvareakselerasjon'),
  vaapiDevice: (v) => {
    if (typeof v !== 'string' || !/^\/dev\/[\w/.-]+$/.test(v.trim())) throw badRequest('Maskinvareenhet må være en sti under /dev, f.eks. /dev/dri/renderD128');
    return v.trim();
  },
  transcodeThreads: (v) => int('transcodeThreads', v, 0, 64, 'Tråder for transkoding'),
  segmentDetection: (v) => bool('segmentDetection', v),
  subtitleLanguages: (v) => {
    if (typeof v !== 'string') throw badRequest('Undertekstspråk må være tekst');
    const list = v.split(',').map((x) => x.trim().toLowerCase()).filter(Boolean);
    if (list.some((x) => !/^[a-z]{2,3}$/.test(x))) throw badRequest('Undertekstspråk må være språkkoder, f.eks. nor,eng');
    return list.join(',');
  },
};

/** Validate and normalise a settings patch. Unknown keys are left for settings.ts (which ignores them). */
export function validateSettingsPatch(patch: Patch, current?: Partial<MediaSettings>): Patch {
  if (!patch || typeof patch !== 'object' || Array.isArray(patch)) throw badRequest('Ugyldig innhold');
  const out: Patch = { ...patch };
  for (const [k, v] of Object.entries(patch)) {
    if (v === undefined) continue;
    const rule = (RULES as Record<string, (v: unknown) => unknown>)[k] ?? EXTRA[k];
    if (rule) out[k] = rule(v);
  }
  const start = (out.maintenanceStartHour ?? current?.maintenanceStartHour) as number | undefined;
  const end = (out.maintenanceEndHour ?? current?.maintenanceEndHour) as number | undefined;
  if (start !== undefined && end !== undefined && start === end) throw badRequest('Vedlikeholdsvinduet må vare minst én time (start og stopp kan ikke være like)');
  return out;
}
