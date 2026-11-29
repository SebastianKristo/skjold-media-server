import { request } from './client';
import type {
  AdminUser,
  AuthResponse,
  CalendarDay,
  Device,
  DownloadJob,
  FsListing,
  Genre,
  HomeResponse,
  IdentifyResult,
  ItemDetail,
  ItemSummary,
  ItemsQuery,
  ItemsResponse,
  Library,
  MediaSegment,
  MetadataPatch,
  PersonDetail,
  PlaybackInfo,
  PlaybackRequest,
  PlaybackSession,
  Preferences,
  ProgressReport,
  Quality,
  QualityId,
  SearchResponse,
  SegmentType,
  ServerSettings,
  SubtitleCue,
  SubtitleSearchResult,
  SubtitleTrack,
  SystemInfo,
  Task,
  User,
  UserData,
  UserRating,
} from './types';

const id = encodeURIComponent;

export const api = {
  // System / auth
  systemInfo: () => request<SystemInfo>('/api/system/info', { anonymous: true }),
  setup: (body: { username: string; password: string; serverName?: string; tmdbApiKey?: string }) =>
    request<AuthResponse>('/api/setup', { method: 'POST', body, anonymous: true }),
  login: (body: { username: string; password: string; deviceName?: string; deviceType?: string }) =>
    request<AuthResponse>('/api/auth/login', { method: 'POST', body, anonymous: true }),
  logout: () => request<{ ok: true }>('/api/auth/logout', { method: 'POST' }),
  me: () => request<User>('/api/me'),
  updatePreferences: (prefs: Partial<Preferences>) =>
    request<User>('/api/me/preferences', { method: 'PATCH', body: prefs }),
  changePassword: (currentPassword: string, newPassword: string) =>
    request<{ ok: true }>('/api/me/password', { method: 'POST', body: { currentPassword, newPassword } }),
  devices: () => request<Device[]>('/api/devices'),
  qualities: () => request<Quality[]>('/api/qualities'),

  // Browsing
  home: () => request<HomeResponse>('/api/home'),
  libraries: () => request<Library[]>('/api/libraries'),
  items: (q: ItemsQuery, signal?: AbortSignal) =>
    request<ItemsResponse>('/api/items', {
      signal,
      query: {
        libraryId: q.libraryId,
        type: q.type,
        genre: q.genre,
        search: q.search,
        sort: q.sort,
        order: q.order,
        unplayed: q.unplayed,
        favorite: q.favorite,
        limit: q.limit,
        offset: q.offset,
      },
    }),
  item: (itemId: string, signal?: AbortSignal) => request<ItemDetail>(`/api/items/${id(itemId)}`, { signal }),
  children: (itemId: string, signal?: AbortSignal) =>
    request<ItemSummary[]>(`/api/items/${id(itemId)}/children`, { signal }),
  similar: (itemId: string, signal?: AbortSignal) =>
    request<ItemSummary[]>(`/api/items/${id(itemId)}/similar`, { signal }),
  genres: (type: 'movie' | 'show', libraryId?: string) => request<Genre[]>('/api/genres', { query: { type, libraryId } }),
  search: (q: string, signal?: AbortSignal) => request<SearchResponse>('/api/search', { query: { q }, signal }),
  person: (personId: string, signal?: AbortSignal) =>
    request<PersonDetail>(`/api/people/${id(personId)}`, { signal }),
  setPlayed: (itemId: string, played: boolean) =>
    request<UserData>(`/api/items/${id(itemId)}/played`, { method: played ? 'POST' : 'DELETE' }),
  setFavorite: (itemId: string, favorite: boolean) =>
    request<UserData>(`/api/items/${id(itemId)}/favorite`, { method: favorite ? 'POST' : 'DELETE' }),
  calendar: (from: string, to: string, scope?: 'mine', signal?: AbortSignal) =>
    request<{ days: CalendarDay[] }>('/api/calendar', { query: { from, to, scope }, signal }),
  rating: (itemId: string, signal?: AbortSignal) => request<UserRating>(`/api/items/${id(itemId)}/rating`, { signal }),
  setRating: (itemId: string, rating: number | null) =>
    request<UserRating>(`/api/items/${id(itemId)}/rating`, { method: 'PUT', body: { rating } }),

  // Metadata (admin)
  identifySearch: (itemId: string, q: string, year?: number | null) =>
    request<IdentifyResult[]>(`/api/items/${id(itemId)}/identify`, { query: { q, year: year ?? undefined } }),
  identify: (itemId: string, tmdbId: number) =>
    request<ItemDetail>(`/api/items/${id(itemId)}/identify`, { method: 'POST', body: { tmdbId } }),
  refresh: (itemId: string) => request<ItemDetail>(`/api/items/${id(itemId)}/refresh`, { method: 'POST' }),
  patchItem: (itemId: string, body: MetadataPatch) =>
    request<ItemDetail>(`/api/items/${id(itemId)}`, { method: 'PATCH', body }),
  unlock: (itemId: string, fields: string[]) =>
    request<unknown>(`/api/items/${id(itemId)}/unlock`, { method: 'POST', body: { fields } }),

  // Segments
  segments: (itemId: string) => request<MediaSegment[]>(`/api/items/${id(itemId)}/segments`),
  saveSegments: (itemId: string, segments: { type: SegmentType; start: number; end: number }[]) =>
    request<MediaSegment[] | unknown>(`/api/items/${id(itemId)}/segments`, { method: 'PUT', body: { segments } }),
  detectSegments: (itemId: string) =>
    request<{ taskId: string }>(`/api/items/${id(itemId)}/detect-segments`, { method: 'POST' }),

  // Playback
  playback: (itemId: string, body: PlaybackRequest) =>
    request<PlaybackInfo>(`/api/items/${id(itemId)}/playback`, { method: 'POST', body }),
  progress: (body: ProgressReport, keepalive = false) =>
    request<unknown>('/api/playback/progress', { method: 'POST', body, keepalive }),
  stopHls: (sessionId: string, keepalive = false) =>
    request<unknown>(`/api/hls/${id(sessionId)}`, { method: 'DELETE', keepalive }),

  // Subtitles
  subtitleCues: (subId: string) => request<{ cues: SubtitleCue[] }>(`/api/subtitles/${id(subId)}/cues`),
  saveSubtitleCues: (subId: string, cues: SubtitleCue[]) =>
    request<SubtitleTrack | unknown>(`/api/subtitles/${id(subId)}/cues`, { method: 'PUT', body: { cues } }),
  patchSubtitle: (subId: string, body: { offsetMs?: number; language?: string; title?: string; forced?: boolean }) =>
    request<SubtitleTrack>(`/api/subtitles/${id(subId)}`, { method: 'PATCH', body }),
  deleteSubtitle: (subId: string, revert = false) =>
    request<unknown>(`/api/subtitles/${id(subId)}`, { method: 'DELETE', query: { revert } }),
  searchSubtitles: (itemId: string, languages: string[]) =>
    request<SubtitleSearchResult[]>(`/api/items/${id(itemId)}/subtitles/search`, {
      query: { language: languages },
    }),
  downloadSubtitle: (itemId: string, provider: string, subId: string) =>
    request<SubtitleTrack>(`/api/items/${id(itemId)}/subtitles/download`, {
      method: 'POST',
      body: { provider, id: subId },
    }),
  uploadSubtitle: (itemId: string, body: { fileName: string; language: string; content: string }) =>
    request<SubtitleTrack>(`/api/items/${id(itemId)}/subtitles`, { method: 'POST', body }),

  // Downloads
  createDownload: (body: { itemId: string; quality: QualityId; audioIndex?: number }) =>
    request<DownloadJob | DownloadJob[]>('/api/downloads', { method: 'POST', body }),
  downloads: () => request<DownloadJob[]>('/api/downloads'),
  download: (jobId: string) => request<DownloadJob>(`/api/downloads/${id(jobId)}`),
  deleteDownload: (jobId: string) => request<unknown>(`/api/downloads/${id(jobId)}`, { method: 'DELETE' }),

  // Admin
  createLibrary: (body: { name: string; type: 'movies' | 'shows'; paths: string[] }) =>
    request<Library>('/api/libraries', { method: 'POST', body }),
  updateLibrary: (libId: string, body: Partial<{ name: string; paths: string[] }>) =>
    request<Library>(`/api/libraries/${id(libId)}`, { method: 'PATCH', body }),
  deleteLibrary: (libId: string) => request<unknown>(`/api/libraries/${id(libId)}`, { method: 'DELETE' }),
  scanLibrary: (libId: string, full = false) =>
    request<unknown>(`/api/libraries/${id(libId)}/scan`, { method: 'POST', query: { full } }),
  fs: (path?: string) => request<FsListing>('/api/fs', { query: { path } }),
  settings: () => request<ServerSettings>('/api/settings'),
  patchSettings: (body: Partial<ServerSettings>) =>
    request<ServerSettings>('/api/settings', { method: 'PATCH', body }),
  users: () => request<AdminUser[]>('/api/users'),
  createUser: (body: { username: string; password: string; isAdmin: boolean }) =>
    request<AdminUser>('/api/users', { method: 'POST', body }),
  deleteUser: (userId: string) => request<unknown>(`/api/users/${id(userId)}`, { method: 'DELETE' }),
  tasks: () => request<Task[]>('/api/tasks'),
  sessions: () => request<PlaybackSession[]>('/api/sessions'),
};
