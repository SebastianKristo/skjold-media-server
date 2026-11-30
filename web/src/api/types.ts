// Typed models mirroring docs/API.md (v1). Times are seconds unless suffixed `Ms`.

export type QualityId =
  | 'original'
  | '1080p-20'
  | '1080p-8'
  | '1080p-4'
  | '1080p-2'
  | '720p-3'
  | '720p-2'
  | '720p-1.5'
  | '480p-1'
  | '360p-0.5';

export interface SystemInfo {
  name: string;
  version: string;
  setupRequired: boolean;
  remoteUrl: string | null;
  /** Request reached the server via Cloudflare / the internet. */
  isRemote?: boolean;
  /** Passwordless sign-in options (API v2). */
  auth?: { passkeys: boolean; deviceLogin: boolean; skjoldId: { enabled: boolean; label: string; appClientId?: string }; cloud?: { paired: boolean } };
  /** Media engine: 'builtin' or 'jellyfin' (Jellyfin fetches metadata itself). */
  engine?: { mode: string; version: string | null };
  /** Sonarr/Radarr set up (docs/ARR.md) – «Søk og last ned», calendar releases and the server queue */
  arr?: { sonarr: boolean; radarr: boolean; requests: boolean };
  /** Household profiles (docs/PROFILES.md) */
  profiles?: { enabled: boolean };
}

export type SubtitleMode = 'off' | 'auto' | 'always' | 'forcedOnly';

export interface Preferences {
  subtitleLanguage: string | null;
  subtitleMode: SubtitleMode;
  audioLanguage: string | null;
  qualityWifi: QualityId;
  qualityCellular: QualityId;
  autoSkipIntro: boolean;
  autoPlayNext: boolean;
  metadataLanguage: string;
}

export interface User {
  id: string;
  username: string;
  isAdmin: boolean;
  preferences: Preferences;
  /** false for accounts created from a Skjold account until a password is chosen */
  hasPassword?: boolean;
  /** Name from Skjold (shown instead of the username when set) */
  displayName?: string | null;
  /** `/api/users/:id/avatar?v=…` (public) or null */
  avatarUrl?: string | null;
  /** 'skjold' = created from a Skjold account (Skjold Cloud) */
  source?: string | null;
  /** true when this session came from «Logg inn med Skjold» / Skjold Cloud – the web shows the Skjold ring.
   * Only on the signed-in user (`/api/me`, `AuthResponse.user`). */
  skjoldSession?: boolean;
  active?: boolean;
  /** Household profile fields (docs/PROFILES.md) */
  avatar?: { kind: 'emoji'; value: string; bg: string } | null;
  isKid?: boolean;
  maxRating?: string | null;
  hasPin?: boolean;
  inHousehold?: boolean;
}

export interface AuthResponse {
  token: string;
  user: User;
}

export interface Quality {
  id: QualityId;
  label: string;
  maxHeight: number | null;
  videoBitrate: number | null;
  audioBitrate: number | null;
}

export type ItemType = 'movie' | 'show' | 'season' | 'episode';

export interface UserData {
  played: boolean;
  position: number;
  progress: number;
  lastPlayedAt: string | null;
  favorite: boolean;
  playCount: number;
}

export interface ItemSummary {
  id: string;
  type: ItemType;
  title: string;
  year: number | null;
  posterUrl: string | null;
  backdropUrl: string | null;
  thumbUrl: string | null;
  logoUrl: string | null;
  rating: number | null;
  officialRating: string | null;
  runtime: number | null;
  genres: string[];
  showId: string | null;
  showTitle: string | null;
  seasonId: string | null;
  seasonNumber: number | null;
  episodeNumber: number | null;
  /** Multi-episode files (S01E01E02). */
  episodeEnd?: number | null;
  childCount: number | null;
  unplayedCount: number | null;
  premiereDate?: string | null;
  addedAt?: string;
  /** Episodes only (for episode lists). */
  overview?: string | null;
  /** Short quality badges, e.g. ["4K", "HDR", "ATMOS"]. May be missing on older servers. */
  badges?: string[];
  userData: UserData;
}

export interface Credit {
  personId: string;
  name: string;
  role: string;
  profileUrl: string | null;
  /** Episodes: guest star of this episode (the show's regulars come first). */
  guest?: boolean;
}

export type HdrType = 'SDR' | 'HDR10' | 'HLG' | 'DV';

export interface VideoInfo {
  codec: string;
  width: number;
  height: number;
  profile: string | null;
  hdr: HdrType;
  bitDepth: number;
}

export interface AudioTrack {
  index: number;
  language: string | null;
  title: string | null;
  codec: string;
  channels: number;
  default: boolean;
}

export type SubtitleSource = 'embedded' | 'external' | 'downloaded' | 'uploaded';

export interface SubtitleTrack {
  id: string;
  language: string | null;
  title: string | null;
  format: string;
  source: SubtitleSource;
  forced: boolean;
  default: boolean;
  textBased: boolean;
  offsetMs: number;
  edited: boolean;
  url: string | null;
}

export interface MediaSource {
  id: string;
  path: string;
  container: string;
  size: number;
  duration: number;
  bitrate: number;
  video: VideoInfo | null;
  audioTracks: AudioTrack[];
  subtitleTracks: SubtitleTrack[];
}

export type SegmentType = 'intro' | 'recap' | 'credits' | 'preview';

export interface MediaSegment {
  id: string;
  type: SegmentType;
  start: number;
  end: number;
  source: 'detected' | 'manual' | 'chapter';
}

export interface ExternalIds {
  tmdb: number | null;
  imdb: string | null;
  tvdb: number | null;
}

export interface ItemDetail extends ItemSummary {
  originalTitle: string | null;
  overview: string | null;
  tagline: string | null;
  premiereDate: string | null;
  studios: string[];
  status: string | null;
  externalIds: ExternalIds;
  cast: Credit[];
  crew: Credit[];
  mediaSources: MediaSource[];
  seasons: ItemSummary[] | null;
  nextUp: ItemSummary | null;
  segments: MediaSegment[];
  lockedFields: string[];
  trailerUrl: string | null;
}

export type HomeRowReason = 'because' | 'genre' | 'favorites' | 'toprated' | 'unwatched';

export interface HomeRow {
  title: string;
  reason: HomeRowReason;
  items: ItemSummary[];
}

export interface HomeResponse {
  continueWatching: ItemSummary[];
  nextUp: ItemSummary[];
  recentMovies: ItemSummary[];
  recentShows: ItemSummary[];
  featured: ItemDetail[];
  rows: HomeRow[];
  /** Enabled home sections in display order (Administrer › Biblioteker › Hjem-seksjoner). */
  sectionOrder?: string[];
}

export interface Library {
  id: string;
  name: string;
  type: 'movies' | 'shows';
  paths: string[];
  itemCount: number;
  lastScanAt: string | null;
}

export type SortKey = 'title' | 'year' | 'added' | 'rating' | 'played' | 'random';

export interface ItemsQuery {
  libraryId?: string;
  type?: ItemType | ItemType[];
  genre?: string;
  search?: string;
  sort?: SortKey;
  order?: 'asc' | 'desc';
  unplayed?: boolean;
  favorite?: boolean;
  limit?: number;
  offset?: number;
}

export interface ItemsResponse {
  items: ItemSummary[];
  total: number;
}

export interface Genre {
  name: string;
  count: number;
  backdropUrl: string | null;
}

export interface Person {
  id: string;
  name: string;
  profileUrl: string | null;
  knownFor: string | null;
}

export interface PersonDetail extends Person {
  biography: string | null;
  birthday: string | null;
  deathday: string | null;
  placeOfBirth: string | null;
  items: (ItemSummary & { role: string })[];
}

export interface SearchResponse {
  movies: ItemSummary[];
  shows: ItemSummary[];
  episodes: ItemSummary[];
  people: Person[];
}

export interface IdentifyResult {
  tmdbId: number;
  title: string;
  year: number | null;
  overview: string | null;
  posterUrl: string | null;
  type: string;
}

export interface MetadataPatch {
  title?: string;
  sortTitle?: string;
  year?: number | null;
  overview?: string;
  tagline?: string;
  genres?: string[];
  officialRating?: string;
}

export interface DeviceProfile {
  name: string;
  containers: string[];
  videoCodecs: string[];
  audioCodecs: string[];
  maxHeight?: number;
  supportsHdr?: boolean;
  /** Exact direct-play combinations (canPlayType per container). */
  directPlay?: DirectPlayEntry[];
  /** What the HLS player decodes (MSE for hls.js). */
  hlsVideoCodecs?: string[];
  hlsAudioCodecs?: string[];
}

export interface DirectPlayEntry {
  container: string;
  videoCodecs: string[];
  audioCodecs: string[];
}

export interface PlaybackRequest {
  mediaSourceId?: string;
  quality?: QualityId;
  startPosition?: number;
  audioIndex?: number;
  subtitleId?: string | null;
  burnSubtitles?: boolean;
  device: DeviceProfile;
  /** The browser could not play the direct file – ask for HLS (remux / transcode). */
  noDirectPlay?: boolean;
  /** The browser could not play the HLS stream either – full transcode to H.264 / AAC. */
  forceTranscode?: boolean;
}

export interface PlaybackInfo {
  sessionId: string;
  method: 'direct' | 'remux' | 'transcode';
  url: string;
  isHls: boolean;
  duration: number;
  startPosition: number;
  mediaSourceId: string;
  quality: QualityId;
  audioTracks: AudioTrack[];
  subtitleTracks: SubtitleTrack[];
  selectedAudioIndex: number | null;
  selectedSubtitleId: string | null;
  /** Image subtitle burned into the video – don't render it client side. */
  subtitleBurnedIn?: boolean;
  segments: MediaSegment[];
  nextEpisode: ItemSummary | null;
  /** Human readable (Norwegian), e.g. "lydkodek dts støttes ikke". */
  transcodeReasons?: string[];
  trickplayUrl: string | null;
  /** Thumbnail sheets for scrubbing previews (null until generated). */
  trickplay?: Trickplay | null;
}

export interface Trickplay {
  interval: number;
  width: number;
  height: number;
  columns: number;
  rows: number;
  count: number;
  /** Template with {index}, e.g. "/api/trickplay/<id>/320/{index}.jpg". */
  sheetUrl: string;
}

export interface ProgressReport {
  itemId: string;
  sessionId?: string;
  position: number;
  paused: boolean;
  event?: 'start' | 'progress' | 'stop';
}

export interface SubtitleCue {
  index: number;
  start: number;
  end: number;
  text: string;
}

export interface SubtitleSearchResult {
  provider: string;
  id: string;
  language: string;
  release: string;
  downloads: number;
  rating: number;
  hearingImpaired: boolean;
  fileName: string;
}

export type DownloadStatus = 'queued' | 'processing' | 'ready' | 'failed';

export interface DownloadJob {
  id: string;
  itemId: string;
  quality: QualityId;
  status: DownloadStatus;
  progress: number;
  size: number | null;
  fileUrl: string | null;
  item: ItemSummary;
  subtitles: SubtitleTrack[];
}

export interface FsListing {
  path: string;
  parent: string | null;
  dirs: string[];
}

export type HwAccel = 'none' | 'vaapi' | 'qsv' | 'nvenc' | 'videotoolbox';

export interface ServerSettings {
  serverName: string;
  tmdbApiKey: string;
  openSubtitlesApiKey: string;
  openSubtitlesUsername: string;
  openSubtitlesPassword: string;
  metadataLanguage: string;
  remoteUrl: string;
  hwAccel: HwAccel;
  transcodeThreads: number;
  segmentDetection: boolean;
}

export interface AdminUser {
  id: string;
  username: string;
  isAdmin: boolean;
}

export interface Task {
  id: string;
  type: string;
  title: string;
  progress: number;
  status: string;
  startedAt: string | null;
}

export interface Device {
  id: string;
  name: string;
  type: string;
  createdAt: string;
  lastSeenAt: string | null;
  current: boolean;
}

export interface PlaybackSession {
  id: string;
  user?: string;
  itemId: string;
  device?: string;
  method: string;
  position?: number;
  active?: boolean;
  title: string | null;
}

/** GET /api/calendar?from&to – episodes grouped by air date. */
export interface CalendarDay {
  date: string;
  items: (ItemSummary & { premiere?: boolean })[];
}

/** The signed-in user's own rating of an item (1–10, shown as 1–5 stars), or null. */
export interface UserRating {
  rating: number | null;
}
