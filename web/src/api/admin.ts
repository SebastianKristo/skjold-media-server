// Admin area (/admin) and the user's devices – docs/API.md «Administrasjon». Admin only unless noted.
import { request } from './client';
import type { ServerSettings } from './types';

const id = encodeURIComponent;

export type MarkerMode = 'never' | 'scheduled' | 'scheduledAndAdded';
export type HomeSectionId = 'continueWatching' | 'nextUp' | 'recentMovies' | 'recentShows' | 'because' | 'genre' | 'toprated' | 'favorites' | 'unwatched';

/** Every server setting the admin pages edit (GET/PATCH /api/settings). */
export interface AdminSettings extends ServerSettings {
  // Sonarr / Radarr (docs/ARR.md) – the API keys are write-only: GET returns sonarrHasKey / radarrHasKey
  sonarrUrl: string;
  sonarrApiKey?: string;
  sonarrHasKey?: boolean;
  sonarrQualityProfileId: number;
  sonarrRootFolder: string;
  sonarrLanguageProfileId: number;
  radarrUrl: string;
  radarrApiKey?: string;
  radarrHasKey?: boolean;
  radarrQualityProfileId: number;
  radarrRootFolder: string;
  radarrMinimumAvailability: 'announced' | 'inCinemas' | 'released';
  requestsEnabled: boolean;
  requestsAutoApprove: 'admins' | 'everyone';
  vaapiDevice: string;
  subtitleLanguages: string;
  engineMode: 'builtin' | 'jellyfin';
  cloudPairedAt?: string;
  libraryAutoScan: boolean;
  libraryMonitorDelaySec: number;
  libraryScanIntervalHours: number;
  libraryEmptyTrash: boolean;
  allowMediaDeletion: boolean;
  cwWeeks: number;
  cwMaxItems: number;
  cwSeasonPremieres: boolean;
  playedThresholdPct: number;
  playCompletion: 'threshold' | 'credits' | 'earliest';
  trickplayMode: MarkerMode;
  introMarkersMode: MarkerMode;
  creditsMarkersMode: MarkerMode;
  dbCacheSizeMB: number;
  libraryOrder: string[];
  autoCollections: boolean;
  homeSections: { id: HomeSectionId; enabled: boolean }[];
  maintenanceStartHour: number;
  maintenanceEndHour: number;
  backupEnabled: boolean;
  backupDir: string;
  backupKeep: number;
  optimizeDbWeekly: boolean;
  cleanCacheWeekly: boolean;
  imageCacheMaxAgeDays: number;
  refreshMetadataEnabled: boolean;
  analyzeMediaEnabled: boolean;
  transcodeQuality: 'auto' | 'speed' | 'quality';
  transcodeTempDir: string;
  downloadsDir: string;
  throttleBufferSec: number;
  backgroundPreset: string;
  hdrToneMapping: boolean;
  toneMapAlgorithm: 'hable' | 'reinhard' | 'mobius' | 'bt2390';
  disableVideoTranscoding: boolean;
  hwEncoding: boolean;
  maxTranscodes: number;
  maxBackgroundTranscodes: number;
  localNetworks: string;
  remoteStreamLimitMbps: number;
  // «Logg inn med Skjold» (OIDC) – filled in by Skjold Cloud pairing; the secret is write-only (GET returns skjoldIdHasSecret)
  skjoldIdIssuer?: string;
  skjoldIdClientId?: string;
  skjoldIdClientSecret?: string;
  skjoldIdHasSecret?: boolean;
  skjoldIdAutoCreateUsers?: boolean;
  skjoldIdLabel?: string;
  skjoldIdScopes?: string;
}

export interface LiveSession {
  id: string;
  userId: string;
  user: string;
  device: string;
  itemId: string;
  title: string | null;
  method: 'direct' | 'remux' | 'transcode';
  quality: string | null;
  position: number;
  duration: number;
  progress: number;
  paused: boolean;
  bitrate: number | null;
  hw: 'hw' | 'hw-decode' | 'sw' | null;
  encoder: string | null;
  throttled: boolean;
  remote: boolean;
  ip: string | null;
  reasons: string[];
  startedAt: string;
  lastSeenAt: string;
  engine: 'builtin' | 'jellyfin';
}

export interface AttentionItem {
  id: string;
  level: 'warning' | 'error';
  title: string;
  text: string;
  href: string;
  action: string;
}

export interface Overview {
  updatedAt: string;
  attention: AttentionItem[];
  stats: {
    activeStreams: number;
    transcodes: number;
    outMbps: number;
    profiles24h: number;
    users: number;
    movies: number;
    movieFiles: number;
    shows: number;
    episodes: number;
    files: number;
    storage: { totalBytes: number; freeBytes: number; mediaBytes: number | null; volumes: { path: string; totalBytes: number; freeBytes: number; fsType: string | null }[] };
  };
  system: {
    version: string;
    sha: string | null;
    uptimeSec: number;
    db: { ok: boolean; pingMs: number | null };
    engine: { mode: 'builtin' | 'jellyfin'; ready: boolean; version: string | null; error: string | null };
    hardware: string;
    hwEncoding: boolean;
    errors24h: number;
    warnings24h: number;
    load: { processCpuPct: number; loadPct: number; cores: number; rssBytes: number; heapBytes: number; totalMemBytes: number; freeMemBytes: number };
  };
  sessions: LiveSession[];
}

export type RangeId = '1h' | '24h' | '7d' | '30d';
export interface MetricPoint {
  t: string;
  sessions: number;
  transcodes: number;
  hls: number;
  direct: number;
  download: number;
}

export interface LogLine {
  seq: number;
  time: string;
  level: 'debug' | 'info' | 'warn' | 'error';
  source: string;
  msg: string;
}

export interface Alert {
  id: number;
  at: string;
  lastAt: string;
  level: 'warning' | 'error';
  source: string;
  message: string;
  count: number;
}

export interface HistoryRow {
  id: string;
  sessionId: string;
  userId: string;
  username: string;
  device: string;
  itemId: string;
  title: string | null;
  method: 'direct' | 'remux' | 'transcode';
  quality: string | null;
  watchSec: number;
  duration: number;
  position: number;
  status: 'completed' | 'partial';
  startedAt: string;
  endedAt: string;
  hasLog: boolean;
  engine: string;
  remote: boolean;
  ip: string | null;
  endReason: string | null;
}

export interface MaintenanceTaskInfo {
  id: 'backup' | 'optimize' | 'cleanCache' | 'refreshMetadata' | 'analyze';
  title: string;
  intervalDays: number;
  enabled: boolean;
  lastRunAt: string | null;
  lastStatus: 'ok' | 'failed' | null;
  lastError: string | null;
  durationMs: number | null;
  detail: Record<string, unknown> | null;
  running: boolean;
  nextWindow: string;
}

export interface SystemInfoAdmin {
  version: string;
  sha: string | null;
  node: string;
  platform: string;
  uptimeSec: number;
  dataDir: string;
  capabilities: {
    ready: boolean;
    ffmpegVersion: string | null;
    toneMap: { zscale: boolean; bt2390: boolean };
    encoders: { vaapi: boolean; qsv: boolean; nvenc: boolean; videotoolbox: boolean; libx264: boolean };
    hwaccels: string[];
    renderDevices: string[];
  };
  engine: { mode: 'builtin' | 'jellyfin'; ready: boolean; version: string | null; managed: boolean; error: string | null };
  jellyfinSync: { at: string | null; ok: boolean; error: string | null; applied: string[] };
  db: { ok: boolean; pingMs: number | null; sizeBytes: number };
}

export interface FolderMonitor {
  path: string;
  status: 'active' | 'unsupported' | 'error' | 'off';
  fsType: string | null;
  message: string | null;
}

export interface AdminLibrary {
  id: string;
  name: string;
  type: 'movies' | 'shows';
  paths: string[];
  itemCount: number;
  lastScanAt: string | null;
  enabled: boolean;
  monitors: FolderMonitor[];
  files: number | null;
  sizeBytes: number | null;
  trash: number;
  refreshStatus: string | null;
}

export interface HealthItem {
  id: string;
  title: string;
  year: number | null;
  type: 'movie' | 'show';
  path: string | null;
}

export interface LibraryHealth {
  unmatched: { count: number; items: HealthItem[] };
  pending: { count: number; tmdb?: boolean };
  troubleshooting: { count: number; items: HealthItem[] };
}

export interface DeviceInfo {
  id: string;
  userId: string;
  username: string;
  name: string;
  type: string;
  createdAt: string;
  lastSeenAt: string | null;
  ip: string | null;
  userAgent: string | null;
  current: boolean;
}

export interface ProviderInfo {
  id: string;
  name: string;
  status: 'connected' | 'disconnected' | 'needsSetup';
  detail: string | null;
}

export const admin = {
  settings: () => request<AdminSettings>('/api/settings'),
  patchSettings: (body: Partial<AdminSettings>) => request<AdminSettings>('/api/settings', { method: 'PATCH', body }),

  overview: () => request<Overview>('/api/admin/overview'),
  metrics: (range: RangeId) => request<{ range: RangeId; bucketSeconds: number; points: MetricPoint[] }>('/api/admin/metrics', { query: { range } }),
  sessions: () => request<LiveSession[]>('/api/admin/sessions'),
  stopSession: (sid: string) => request<{ ok: true }>(`/api/admin/sessions/${id(sid)}`, { method: 'DELETE' }),
  logs: (q: { level?: string; q?: string; after?: number }) => request<{ lines: LogLine[]; lastSeq: number }>('/api/admin/logs', { query: q }),
  alerts: (level?: string) => request<{ alerts: Alert[]; errors: number; warnings: number }>('/api/admin/alerts', { query: { level } }),
  clearAlerts: () => request<{ ok: true }>('/api/admin/alerts', { method: 'DELETE' }),
  history: (q: Record<string, string | number | undefined>) =>
    request<{ total: number; completed: number; partial: number; rows: HistoryRow[]; devices: string[]; users: { id: string; username: string }[]; limit: number; offset: number }>('/api/admin/history', { query: q }),
  historyEntry: (hid: string) => request<HistoryRow & { ffmpegLog: string | null }>(`/api/admin/history/${id(hid)}`),
  clearHistory: () => request<{ ok: true }>('/api/admin/history', { method: 'DELETE' }),
  maintenance: () => request<{ tasks: MaintenanceTaskInfo[]; backups: { name: string; size: number; createdAt: string }[]; windowOpen: boolean }>('/api/admin/maintenance'),
  runMaintenance: (task: string) => request<{ taskId: string }>(`/api/admin/maintenance/${id(task)}/run`, { method: 'POST' }),
  system: () => request<SystemInfoAdmin>('/api/admin/system'),
  checkUpdate: () => request<{ checked: boolean; latest?: string | null; current?: string; updateAvailable?: boolean; url?: string; message?: string }>('/api/admin/system/check-update', { method: 'POST' }),
  jellyfinSync: () => request<SystemInfoAdmin['jellyfinSync']>('/api/admin/jellyfin/sync', { method: 'POST' }),
  scanAll: () => request<{ taskIds: string[] }>('/api/libraries/scan', { method: 'POST' }),
  libraries: () => request<{ engine: string; autoScan: boolean; trash: number; libraries: AdminLibrary[] }>('/api/admin/libraries'),
  libraryHealth: () => request<LibraryHealth>('/api/admin/library-health'),
  refreshLibraryMetadata: (lid: string) => request<unknown>(`/api/admin/libraries/${id(lid)}/refresh-metadata`, { method: 'POST' }),
  analyzeLibrary: (lid: string) => request<unknown>(`/api/admin/libraries/${id(lid)}/analyze`, { method: 'POST' }),
  catalogMaintenance: () => request<{ taskId: string }>('/api/admin/libraries/maintenance', { method: 'POST' }),
  emptyTrash: (libraryId?: string) => request<{ removed: number }>('/api/admin/trash/empty', { method: 'POST', query: { libraryId } }),
  collections: () => request<{ supported: boolean; reason?: string; auto?: boolean; items: { id: string; name: string; count: number; posterUrl: string | null }[] }>('/api/admin/collections'),
  subtitleFiles: () =>
    request<{ id: string; itemId: string; itemTitle: string | null; source: string; language: string | null; title: string | null; format: string; provider: string | null; edited: boolean; offsetMs: number; createdAt: string; sizeBytes: number }[]>('/api/admin/subtitle-files'),
  markers: () =>
    request<{ supported: boolean; reason?: string; overrides?: number; modes: { intro: MarkerMode; credits: MarkerMode }; shows: { id: string; title: string; episodes: number; intro: number; credits: number; manual: number; analysed: number }[]; movies?: { total: number; credits: number } }>('/api/admin/markers'),
  downloads: () =>
    request<{ dir: string; diskBytes: number; jobs: { id: string; engine: string; user: string | null; itemId: string; title: string | null; quality: string; status: string; progress: number; size: number | null; error: string | null; createdAt: string; shared: boolean; original: boolean }[] }>('/api/admin/downloads'),
  deleteDownload: (did: string) => request<{ ok: true }>(`/api/admin/downloads/${id(did)}`, { method: 'DELETE' }),
  providers: () => request<{ engine: string; subtitles: ProviderInfo[]; markers: ProviderInfo[]; metadata: ProviderInfo[] }>('/api/admin/providers'),
  testOpenSubtitles: () => request<{ ok: boolean; detail?: string; error?: string }>('/api/admin/providers/opensubtitles/test', { method: 'POST' }),
  deleteMedia: (itemId: string) => request<{ ok: true; deleted: number }>(`/api/admin/items/${id(itemId)}/media`, { method: 'DELETE' }),

  // Any signed-in user (admins: all=1 lists every user's devices)
  devices: (all = false) => request<DeviceInfo[]>('/api/me/devices', { query: { all } }),
  revokeDevice: (did: string) => request<{ ok: true; current: boolean }>(`/api/me/devices/${id(did)}`, { method: 'DELETE' }),
};
