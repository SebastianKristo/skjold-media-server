/**
 * Server settings for the Plex-style admin pages (Bibliotek, Planlagte oppgaver, Transkoder, Nettverk, Nedlastinger,
 * Hjem-seksjoner). Merged into `Settings` (settings.ts) – this module must not import settings.ts (it is evaluated
 * while settings.ts initialises its defaults).
 */
import path from 'node:path';
import { config, paths } from '../config.js';

export type MarkerMode = 'never' | 'scheduled' | 'scheduledAndAdded';
export type CompletionMode = 'threshold' | 'credits' | 'earliest';
export type TranscodeQuality = 'auto' | 'speed' | 'quality';
export type ToneMapAlgorithm = 'hable' | 'reinhard' | 'mobius' | 'bt2390';
export type X264Preset = 'ultrafast' | 'superfast' | 'veryfast' | 'faster' | 'fast' | 'medium' | 'slow';

export const X264_PRESETS: X264Preset[] = ['ultrafast', 'superfast', 'veryfast', 'faster', 'fast', 'medium', 'slow'];

/** Home rows the admin can switch off / reorder (Biblioteker › Hjem-seksjoner). */
export const HOME_SECTIONS = ['continueWatching', 'nextUp', 'recentMovies', 'recentShows', 'because', 'genre', 'toprated', 'favorites', 'unwatched'] as const;
export type HomeSection = (typeof HOME_SECTIONS)[number];

export interface MediaSettings {
  // ── Bibliotek
  libraryAutoScan: boolean; // fs watch (builtin) / EnableRealtimeMonitor (Jellyfin)
  libraryMonitorDelaySec: number; // debounce after a change (builtin) / LibraryMonitorDelay (Jellyfin)
  libraryScanIntervalHours: number; // 0 = never
  libraryEmptyTrash: boolean; // remove missing files after every scan
  allowMediaDeletion: boolean; // admins may delete media files from Skjold
  cwWeeks: number; // weeks to consider for «Fortsett å se»
  cwMaxItems: number;
  cwSeasonPremieres: boolean; // include the first episode of a new season in «Neste episode»
  playedThresholdPct: number; // video counts as played after this share
  playCompletion: CompletionMode;
  trickplayMode: MarkerMode;
  introMarkersMode: MarkerMode;
  creditsMarkersMode: MarkerMode;
  dbCacheSizeMB: number;
  libraryOrder: string[]; // library ids in display order (drag handles)
  autoCollections: boolean; // Jellyfin: AutomaticallyAddToCollection (Biblioteker › Samlinger)
  homeSections: { id: HomeSection; enabled: boolean }[];
  // ── Planlagte oppgaver
  maintenanceStartHour: number; // 0-23
  maintenanceEndHour: number; // 0-23 (exclusive; may wrap past midnight)
  backupEnabled: boolean; // every 3 days
  backupDir: string;
  backupKeep: number;
  optimizeDbWeekly: boolean;
  cleanCacheWeekly: boolean;
  imageCacheMaxAgeDays: number;
  refreshMetadataEnabled: boolean; // every 3 days
  analyzeMediaEnabled: boolean;
  // ── Transkoder (extends hwAccel / vaapiDevice / transcodeThreads)
  transcodeQuality: TranscodeQuality;
  transcodeTempDir: string;
  downloadsDir: string;
  throttleBufferSec: number; // 0 = never pause the encoder
  backgroundPreset: X264Preset;
  hdrToneMapping: boolean;
  toneMapAlgorithm: ToneMapAlgorithm;
  disableVideoTranscoding: boolean;
  hwEncoding: boolean; // false = hardware decoding only
  maxTranscodes: number; // 0 = unlimited
  maxBackgroundTranscodes: number; // 1-8
  // ── Nettverk
  localNetworks: string; // comma separated CIDRs treated as «hjemme»
  remoteStreamLimitMbps: number; // 0 = unlimited
}

export const DEFAULT_TRANSCODE_DIR = paths.transcode;
export const DEFAULT_DOWNLOADS_DIR = paths.downloads;

export const mediaDefaults: MediaSettings = {
  libraryAutoScan: config.watchFs,
  libraryMonitorDelaySec: 30,
  libraryScanIntervalHours: config.scanIntervalHours,
  libraryEmptyTrash: true,
  allowMediaDeletion: false,
  cwWeeks: 16,
  cwMaxItems: 20,
  cwSeasonPremieres: true,
  playedThresholdPct: 90,
  playCompletion: 'earliest',
  trickplayMode: 'scheduledAndAdded',
  introMarkersMode: 'scheduledAndAdded',
  creditsMarkersMode: 'scheduledAndAdded',
  dbCacheSizeMB: 16,
  libraryOrder: [],
  autoCollections: false,
  homeSections: HOME_SECTIONS.map((id) => ({ id, enabled: true })),
  maintenanceStartHour: 2,
  maintenanceEndHour: 5,
  backupEnabled: true,
  backupDir: path.join(config.dataDir, 'backups'),
  backupKeep: 5,
  optimizeDbWeekly: true,
  cleanCacheWeekly: true,
  imageCacheMaxAgeDays: 60,
  refreshMetadataEnabled: true,
  analyzeMediaEnabled: true,
  transcodeQuality: 'auto',
  transcodeTempDir: DEFAULT_TRANSCODE_DIR,
  downloadsDir: DEFAULT_DOWNLOADS_DIR,
  throttleBufferSec: 60,
  backgroundPreset: 'veryfast',
  hdrToneMapping: true,
  toneMapAlgorithm: 'hable',
  disableVideoTranscoding: false,
  hwEncoding: true,
  maxTranscodes: 0,
  maxBackgroundTranscodes: 1,
  localNetworks: '',
  remoteStreamLimitMbps: 0,
};

export const MEDIA_KEYS = Object.keys(mediaDefaults) as (keyof MediaSettings)[];

/** ffmpeg preset + CRF for real-time HLS transcodes. */
export function x264For(q: TranscodeQuality): { preset: X264Preset; crf: number } {
  if (q === 'speed') return { preset: 'superfast', crf: 23 };
  if (q === 'quality') return { preset: 'medium', crf: 19 };
  return { preset: 'veryfast', crf: 21 };
}
