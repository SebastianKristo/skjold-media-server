// Sonarr / Radarr (docs/ARR.md) and household profiles (docs/PROFILES.md).
import { request } from './client';
import type { AuthResponse, User } from './types';

const id = encodeURIComponent;

export type ArrKind = 'sonarr' | 'radarr';
export type SearchStatus = 'available' | 'requested' | 'downloading' | 'missing' | 'notRequested';
export type EpisodeStatus = 'available' | 'downloading' | 'queued' | 'missing' | 'upcoming' | 'unmonitored';
export type DownloadState = 'queued' | 'downloading' | 'missing' | 'available' | 'upcoming';

export interface ArrMovieHit {
  tmdbId: number;
  imdbId: string | null;
  title: string;
  year: number | null;
  overview: string | null;
  runtime: number | null;
  officialRating: string | null;
  posterUrl: string | null;
  fanartUrl: string | null;
  inCinemas: string | null;
  digitalRelease: string | null;
  status: SearchStatus;
  libraryItemId: string | null;
  radarrId: number | null;
  requestId: string | null;
}

export interface ArrShowHit {
  tvdbId: number;
  tmdbId: number | null;
  title: string;
  year: number | null;
  overview: string | null;
  network: string | null;
  officialRating: string | null;
  seasonCount: number | null;
  showStatus: string | null;
  posterUrl: string | null;
  fanartUrl: string | null;
  status: SearchStatus;
  libraryItemId: string | null;
  sonarrId: number | null;
  requestId: string | null;
  episodeFileCount: number | null;
  episodeCount: number | null;
}

export interface ArrEpisode {
  season: number;
  episode: number;
  title: string | null;
  overview: string | null;
  airDateUtc: string | null;
  status: EpisodeStatus;
  libraryItemId: string | null;
  inLibrary: boolean;
  episodeId: number | null;
  monitored: boolean;
  hasFile: boolean;
  progress: number | null;
}

export interface ArrSeason {
  seasonNumber: number;
  title: string;
  monitored: boolean;
  episodeCount: number;
  availableCount: number;
  missingCount: number;
  episodes: ArrEpisode[];
}

export interface ArrShowDetail {
  tvdbId: number;
  tmdbId: number | null;
  title: string;
  year: number | null;
  overview: string | null;
  network: string | null;
  officialRating: string | null;
  showStatus: string | null;
  posterUrl: string | null;
  fanartUrl: string | null;
  sonarrId: number | null;
  monitored: boolean;
  libraryItemId: string | null;
  requestId: string | null;
  episodesSource: 'sonarr' | 'tmdb' | 'none';
  seasons: ArrSeason[];
  missingCount: number;
}

export type RequestStatus = 'pending' | 'approved' | 'declined' | 'done' | 'failed';
export interface ArrRequest {
  id: string;
  kind: 'movie' | 'show' | 'episodes';
  userId: string;
  username: string;
  tmdbId: number | null;
  tvdbId: number | null;
  seasons: number[] | 'all' | 'future' | null;
  episodes: { season: number; episode: number }[] | null;
  title: string;
  year: number | null;
  posterUrl: string | null;
  status: RequestStatus;
  createdAt: string;
  decidedBy: string | null;
  decidedAt: string | null;
  message: string | null;
  summary: string;
}

export type RequestBody =
  | { kind: 'movie'; tmdbId: number }
  | { kind: 'show'; tvdbId: number; seasons: number[] | 'all' | 'future' }
  | { kind: 'episodes'; tvdbId: number; episodes: { season: number; episode: number }[] };

export interface QueueItem {
  id: number;
  kind: ArrKind;
  title: string;
  subtitle: string | null;
  posterUrl: string | null;
  progress: number;
  size: number | null;
  sizeLeft: number | null;
  timeLeft: number | null;
  eta: string | null;
  status: 'downloading' | 'queued' | 'paused' | 'importing' | 'completed' | 'warning' | 'failed';
  statusText: string | null;
  quality: string | null;
  requestedBy: string | null;
  releaseTitle: string | null;
  downloadClient: string | null;
}

export interface ArrTestResult {
  ok: boolean;
  version?: string;
  appName?: string;
  error?: string;
  qualityProfiles?: { id: number; name: string }[];
  rootFolders?: { path: string; freeSpace: number | null }[];
  languageProfiles?: { id: number; name: string }[];
}

/** Calendar item fields added by Sonarr/Radarr (also set on library items that Sonarr knows). */
export interface ArrCalendarFields {
  source?: 'library' | 'sonarr' | 'radarr';
  airDateUtc?: string | null;
  downloadState?: DownloadState;
  progress?: number | null;
  monitored?: boolean;
  hasFile?: boolean;
  libraryItemId?: string | null;
  releaseKind?: 'cinema' | 'digital' | 'physical';
  premiere?: boolean;
  network?: string | null;
  tvdbId?: number | null;
  tmdbId?: number | null;
}

/** One calendar entry: a library item (ItemSummary) or a Sonarr/Radarr item, with the arr fields when known. */
export interface CalendarEntry extends ArrCalendarFields {
  id: string;
  type: 'movie' | 'show' | 'season' | 'episode';
  title: string;
  showTitle?: string | null;
  showId?: string | null;
  seasonNumber?: number | null;
  episodeNumber?: number | null;
  premiereDate?: string | null;
  posterUrl?: string | null;
  thumbUrl?: string | null;
  year?: number | null;
  overview?: string | null;
  officialRating?: string | null;
}

export const arrApi = {
  calendar: (from: string, to: string, scope: 'mine' | 'all', signal?: AbortSignal) =>
    request<{ days: { date: string; items: CalendarEntry[] }[] }>('/api/calendar', { query: { from, to, scope: scope === 'mine' ? 'mine' : undefined }, signal }),
  search: (q: string, type: 'movie' | 'show' | 'all', signal?: AbortSignal) =>
    request<{ movies: ArrMovieHit[]; shows: ArrShowHit[]; errors?: { kind: ArrKind; error: string }[] }>('/api/arr/search', { query: { q, type }, signal }),
  show: (tvdbOrTmdb: string | number, signal?: AbortSignal) => request<ArrShowDetail>(`/api/arr/show/${id(String(tvdbOrTmdb))}`, { signal }),
  requests: (q: { mine?: boolean; status?: string } = {}) => request<ArrRequest[]>('/api/arr/requests', { query: { mine: q.mine, status: q.status } }),
  request: (body: RequestBody) => request<ArrRequest>('/api/arr/requests', { method: 'POST', body }),
  approve: (rid: string) => request<ArrRequest>(`/api/arr/requests/${id(rid)}/approve`, { method: 'POST', body: {} }),
  decline: (rid: string, message?: string) => request<ArrRequest>(`/api/arr/requests/${id(rid)}/decline`, { method: 'POST', body: { message } }),
  withdraw: (rid: string) => request<{ ok: true }>(`/api/arr/requests/${id(rid)}`, { method: 'DELETE' }),
  queue: () => request<{ items: QueueItem[]; errors: { kind: ArrKind; error: string }[] }>('/api/arr/queue'),
  removeQueued: (kind: ArrKind, qid: number, blocklist = false) => request<{ ok: true }>(`/api/arr/queue/${kind}/${qid}`, { method: 'DELETE', query: { blocklist } }),
  test: (kind: ArrKind, url: string, apiKey: string) => request<ArrTestResult>('/api/admin/arr/test', { method: 'POST', body: { kind, url, apiKey } }),
  webhooks: () => request<Record<ArrKind, ArrWebhookStatus>>('/api/admin/arr/webhooks'),
  connectWebhook: (kind: ArrKind) => request<ArrWebhookStatus>('/api/admin/arr/webhooks', { method: 'POST', body: { kind } }),
};

/** «Varsle Skjold» – the webhook Skjold sets up in Sonarr/Radarr (imports, renames, deletions → library refresh). */
export interface ArrWebhookStatus {
  ok: boolean;
  url: string | null;
  error: string | null;
  checkedAt: string | null;
  lastEvent: { type: string; at: string; title: string | null } | null;
}

// ---------- profiles ----------

export interface ProfileAvatar {
  kind: 'emoji';
  value: string;
  bg: string;
}

export interface Profile {
  id: string;
  name: string;
  avatarUrl: string | null;
  avatar: ProfileAvatar | null;
  isKid: boolean;
  hasPin: boolean;
  isAdmin: boolean;
  active: boolean;
}

export interface DeviceState {
  householdDevice: boolean;
  canChange: boolean;
  explicit: boolean;
  deviceName: string | null;
  deviceType: string | null;
}

export interface ProfileBody {
  name?: string;
  avatar?: ProfileAvatar | null;
  isKid?: boolean;
  maxRating?: string | null;
  pin?: string | null;
  inHousehold?: boolean;
}

export const profilesApi = {
  list: () => request<Profile[]>('/api/profiles'),
  // wrong PIN = 401 { error: 'pin' } – must not sign this device out
  switchTo: (pid: string, pin?: string) => request<AuthResponse>(`/api/profiles/${id(pid)}/switch`, { method: 'POST', body: { pin }, expect401: true }),
  create: (body: ProfileBody) => request<User>('/api/profiles', { method: 'POST', body }),
  update: (pid: string, body: ProfileBody) => request<User>(`/api/profiles/${id(pid)}`, { method: 'PATCH', body }),
  remove: (pid: string) => request<{ ok: true }>(`/api/profiles/${id(pid)}`, { method: 'DELETE' }),
  device: () => request<DeviceState>('/api/me/device'),
  setDevice: (householdDevice: boolean) => request<DeviceState>('/api/me/device', { method: 'PATCH', body: { householdDevice } }),
};

export const MAX_RATINGS: { value: string; label: string }[] = [
  { value: 'A', label: 'Tillatt for alle (A)' },
  { value: '6', label: '6 år' },
  { value: '7', label: '7 år' },
  { value: '9', label: '9 år' },
  { value: '12', label: '12 år' },
  { value: '15', label: '15 år' },
  { value: '16', label: '16 år' },
  { value: '18', label: '18 år' },
];

export const AVATAR_EMOJI = ['🙂', '😎', '🦊', '🐻', '🐼', '🦁', '🐸', '🐙', '🦄', '🚀', '⚽', '🎸', '🌟', '🍕', '🐶', '🐱'];
export const AVATAR_BG = ['#F0C46A', '#D9A441', '#7DD3A8', '#6EA8FE', '#B794F6', '#F78DA7', '#FF8A5B', '#5EC8D8'];
