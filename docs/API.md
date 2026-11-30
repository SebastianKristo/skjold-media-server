# Skjold API (v1)

Base URL: `http(s)://<server>:7979` (or the Cloudflare hostname). All endpoints are under `/api`.
JSON everywhere, camelCase keys. Times in **seconds** (floats) unless the name ends in `Ms`.
Dates are ISO-8601 strings.

## Auth

Send `Authorization: Bearer <token>` on every request. For URLs consumed by players / `<img>` /
`<video>` / AVPlayer / ExoPlayer, append `?token=<token>` (or `&token=`) instead – the server accepts both.
All URLs returned by the server (`posterUrl`, `url`, ...) are **relative** paths (`/api/...`) that do
NOT contain the token – the client prefixes the base URL and appends `token` (with `&` if the URL already has a `?`).
Public (no token needed): `/api/system/info`, `/api/setup`, `/api/auth/login`, `/api/images/*`, `/api/hls/*`, plus the passwordless
sign-in endpoints listed under «Innlogging uten passord (v2)»
(the HLS session id is an unguessable capability, so AVPlayer/ExoPlayer need no headers).

| Method | Path | Body | Response |
|---|---|---|---|
| GET | `/api/system/info` (no auth) | – | `{ name, version, setupRequired: bool, remoteUrl: string\|null, isRemote: bool /* request came via Cloudflare/internet */ }` |
| POST | `/api/setup` (no auth, only when `setupRequired`) | `{ username, password, serverName?, tmdbApiKey? }` | `AuthResponse` |
| POST | `/api/auth/login` (no auth) | `{ username, password, deviceName?, deviceType? }` | `AuthResponse` |
| POST | `/api/auth/logout` | – | `{ ok: true }` |
| GET | `/api/me` | – | `User` |
| PATCH | `/api/me/preferences` | partial `Preferences` | `User` |
| POST | `/api/me/password` | `{ currentPassword, newPassword }` | `{ ok: true }` |
| GET | `/api/devices` | – | `{ id, name, type, createdAt, lastSeenAt, current }[]` |

```ts
AuthResponse = { token: string, user: User }
User = { id: string, username: string, isAdmin: boolean, preferences: Preferences }
Preferences = {
  subtitleLanguage: string | null   // ISO 639-2/B e.g. "nor", "eng"; null = none
  subtitleMode: "off" | "auto" | "always" | "forcedOnly" // auto = only if audio not in preferred audio language
  audioLanguage: string | null      // e.g. "eng"
  qualityWifi: QualityId            // default "original"
  qualityCellular: QualityId        // default "720p-3"
  autoSkipIntro: boolean            // default false (show button)
  autoPlayNext: boolean             // default true
  metadataLanguage: string          // e.g. "nb-NO"
}
```

## Quality profiles (`QualityId`)

| id | label | maxHeight | video kbps | audio kbps |
|---|---|---|---|---|
| `original` | Original | – | – | – |
| `1080p-20` | 1080p (20 Mbps) | 1080 | 20000 | 256 |
| `1080p-8` | 1080p (8 Mbps) | 1080 | 8000 | 192 |
| `1080p-4` | 1080p (4 Mbps) | 1080 | 4000 | 160 |
| `1080p-2` | 1080p (2 Mbps) | 1080 | 2000 | 128 |
| `720p-3` | 720p (3 Mbps) | 720 | 3000 | 128 |
| `720p-2` | 720p (2 Mbps) | 720 | 2000 | 128 |
| `720p-1.5` | 720p (1,5 Mbps) | 720 | 1500 | 128 |
| `480p-1` | 480p (1 Mbps) | 480 | 1000 | 96 |
| `360p-0.5` | 360p (0,5 Mbps) | 360 | 500 | 64 |

`GET /api/qualities` returns `[{ id, label, maxHeight, videoBitrate, audioBitrate }]`.

## Items

```ts
ItemType = "movie" | "show" | "season" | "episode"
ItemSummary = {
  id: string, type: ItemType, title: string, year: number | null,
  posterUrl: string | null, backdropUrl: string | null, thumbUrl: string | null, // thumb = 16:9 still for episodes
  logoUrl: string | null,
  rating: number | null,            // 0-10 (TMDB vote average)
  officialRating: string | null,    // "15", "PG-13" ...
  runtime: number | null,           // seconds
  genres: string[],
  // episodes / seasons:
  showId: string | null, showTitle: string | null, seasonId: string | null,
  seasonNumber: number | null, episodeNumber: number | null,
  // shows / seasons:
  episodeEnd: number | null,          // multi-episode files (S01E01E02)
  childCount: number | null, unplayedCount: number | null, // show: seasons / unplayed episodes; season: episodes / unplayed
  premiereDate: string | null, addedAt: string,
  overview?: string | null,           // episodes only (for episode lists)
  badges: string[],                   // movies/episodes: quality labels for cards, e.g. ["4K","HDR","ATMOS"] (max ~3)
  userData: UserData
}
UserData = { played: boolean, position: number, /* seconds */ progress: number /* 0..1 */,
             lastPlayedAt: string | null, favorite: boolean, playCount: number }

ItemDetail = ItemSummary & {
  originalTitle: string | null, overview: string | null, tagline: string | null,
  premiereDate: string | null, studios: string[], status: string | null, // shows: "Ended", "Returning Series"
  externalIds: { tmdb: number | null, imdb: string | null, tvdb: number | null },
  cast: Credit[], crew: Credit[],    // crew = directors / writers / creators
  mediaSources: MediaSource[],       // movies / episodes only
  seasons: ItemSummary[] | null,     // shows only
  nextUp: ItemSummary | null,        // shows: episode to play when pressing Play
  segments: MediaSegment[],          // movies / episodes
  lockedFields: string[],            // fields the user edited manually; not overwritten by refresh
  trailerUrl: string | null          // YouTube URL if known
}
Credit = { personId: string, name: string, role: string /* character or job */, profileUrl: string | null,
  guest?: true /* episodes: guest star of this episode */ }
// Crew roles are Norwegian in both engines: "Regi", "Manus", "Roman", "Skaper" (show creator), "Produsent".
// Episodes/seasons: cast = the show's regulars, then the episode's guest stars; crew = own Regi/Manus + the show's creators.
// `rating` (one decimal, null without votes) is set for episodes too – in list summaries as well (TMDB season details /
// Jellyfin CommunityRating).
MediaSource = { id: string, path: string, container: string, size: number, duration: number, bitrate: number,
  video: { codec: string, width: number, height: number, profile: string | null, hdr: "SDR"|"HDR10"|"HLG"|"DV", bitDepth: number } | null,
  audioTracks: AudioTrack[], subtitleTracks: SubtitleTrack[] }
AudioTrack = { index: number, language: string | null, title: string | null, codec: string, channels: number, default: boolean }
SubtitleTrack = { id: string, language: string | null, title: string | null, format: string /* srt, ass, pgs, vtt ... */,
  source: "embedded" | "external" | "downloaded" | "uploaded", forced: boolean, default: boolean,
  textBased: boolean, offsetMs: number, edited: boolean, hearingImpaired: boolean, streamIndex: number | null,
  url: string | null /* WebVTT url for text subs, null for image subs */ }
MediaSegment = { id: string, type: "intro" | "recap" | "credits" | "preview", start: number, end: number,
  source: "detected" | "manual" | "chapter" }
```

| Method | Path | Notes |
|---|---|---|
| GET | `/api/home` | `{ continueWatching: ItemSummary[], nextUp: ItemSummary[], recentMovies: ItemSummary[], recentShows: ItemSummary[], featured: ItemDetail[] /* hero carousel, max 5 */, rows: { title: string, reason: "because"\|"genre"\|"favorites"\|"toprated"\|"unwatched", items: ItemSummary[] }[] }` |
| GET | `/api/libraries` | `Library[]` – `{ id, name, type: "movies"\|"shows", paths: string[], itemCount, lastScanAt }` |
| GET | `/api/items` | query: `libraryId, type (comma list), genre, search, sort (title\|year\|added\|rating\|played\|random), order (asc\|desc), unplayed=1, favorite=1, limit (default 100), offset` → `{ items: ItemSummary[], total: number }` |
| GET | `/api/items/:id` | `ItemDetail` |
| GET | `/api/items/:id/children` | show → seasons, season → episodes: `ItemSummary[]` |
| GET | `/api/items/:id/similar` | `ItemSummary[]` (in library) |
| GET | `/api/genres?type=movie` | `{ name: string, count: number, backdropUrl: string\|null }[]` |
| GET | `/api/search?q=` | `{ movies: ItemSummary[], shows: ItemSummary[], episodes: ItemSummary[], people: Person[] }` |
| GET | `/api/people/:id` | `Person & { biography, birthday, deathday, placeOfBirth, items: (ItemSummary & { role: string })[] }` |
| POST | `/api/items/:id/played` | mark played (show/season → all episodes) → `UserData` |
| DELETE | `/api/items/:id/played` | mark unplayed → `UserData` |
| POST | `/api/items/:id/favorite` / DELETE | → `UserData` |
| GET | `/api/items/:id/rating` | the signed-in user's own rating → `{ rating: number \| null }` (1–10; clients show 1–5 stars, 2 points per star) |
| PUT | `/api/items/:id/rating` | `{ rating: 1–10 \| null }` (null/0 removes it) → `{ rating }` |
| GET | `/api/calendar?from=ÅÅÅÅ-MM-DD&to=ÅÅÅÅ-MM-DD&scope=mine` | episodes by air date → `{ days: { date, items: (ItemSummary & { premiere: boolean })[] }[] }`. With Sonarr/Radarr set up the days also hold their episodes / releases (`source: "sonarr"\|"radarr"`) – see «Sonarr / Radarr» below. Library items get `source: "library"` |

`Person = { id: string, name: string, profileUrl: string | null, knownFor: string | null }`

### Fixing wrong matches / editing metadata (admin)

| Method | Path | Notes |
|---|---|---|
| GET | `/api/items/:id/identify?q=&year=` | search TMDB: `{ tmdbId, title, year, overview, posterUrl /* absolute TMDB url */, type }[]` |
| POST | `/api/items/:id/identify` | `{ tmdbId }` → re-match and refresh, returns `ItemDetail` |
| POST | `/api/items/:id/refresh` | refetch metadata → `ItemDetail` |
| PATCH | `/api/items/:id` | `{ title?, sortTitle?, year?, overview?, tagline?, genres?, officialRating? }` – edited fields become locked → `ItemDetail` |
| POST | `/api/items/:id/unlock` | `{ fields: string[] }` |

## Playback

`POST /api/items/:id/playback` body:
```ts
{ mediaSourceId?: string, quality?: QualityId /* default original */, startPosition?: number,
  audioIndex?: number, subtitleId?: string | null, burnSubtitles?: boolean,
  device: DeviceProfile,
  noDirectPlay?: boolean,   // the client could not play the direct file → HLS (remux / transcode)
  forceTranscode?: boolean } // the client could not play the HLS stream either → full transcode, H.264 + AAC in MPEG-TS
DeviceProfile = { name: string, /* "web" | "ios" | "tvos" | "macos" | "android" | "androidtv" */
  containers: string[],   // direct-play containers e.g. ["mp4","mov","m4v"] (+"mkv","webm" on android)
  videoCodecs: string[],  // "h264","hevc","av1","vp9"
  audioCodecs: string[],  // "aac","mp3","ac3","eac3","opus","flac"
  maxHeight?: number, supportsHdr?: boolean,
  // Optional, more exact (the web client sends them, from canPlayType / MediaSource.isTypeSupported):
  directPlay?: { container: string /* "mp4,m4v,mov" */, videoCodecs: string[], audioCodecs: string[] }[],
                          // direct play only when container + video + audio codec are in ONE entry
  hlsVideoCodecs?: string[], hlsAudioCodecs?: string[] } // what the HLS player decodes (default videoCodecs / audioCodecs)
```
* `direct` is only answered when the server agrees the client can open the file (container + codecs). An empty
  `containers` list means no direct play (Jellyfin reads an empty container as «any»).
* A client that asks for the same file again and again without ever reporting `start` (`/api/playback/progress`) gets
  HLS from the third attempt within 30 s. The web client falls back by itself: direct fails → `noDirectPlay`, the HLS
  stream fails (or shows no picture / plays no sound) → `forceTranscode`; then the error is shown.
* Jellyfin mode: when ffmpeg fails in Jellyfin (HLS request answered 5xx), Skjold writes ffmpeg's error from Jellyfin's
  transcode log to its own log, and with hardware coding on it switches Jellyfin to software coding (warning + alert,
  `GET /api/engine/status` → `hwFallback`) and retries. VAAPI/QSV without `/dev/dri` falls back at start. The fallback
  ends when `hwAccel` / `vaapiDevice` / `hwEncoding` are changed. If software fails too, the segment gets
  `502 { error: "Omkodingen feilet på serveren (ffmpeg: …)" }`.
Response:
```ts
PlaybackInfo = { sessionId: string, method: "direct" | "remux" | "transcode",
  url: string,          // direct: /api/stream/:sourceId ; else HLS master /api/hls/:sessionId/master.m3u8
  isHls: boolean, duration: number, startPosition: number,
  mediaSourceId: string, quality: QualityId,
  audioTracks: AudioTrack[], subtitleTracks: SubtitleTrack[],
  selectedAudioIndex: number | null, selectedSubtitleId: string | null,
  subtitleBurnedIn: boolean,      // image subtitle burned into the video – don't render it client side
  segments: MediaSegment[],
  nextEpisode: ItemSummary | null,
  transcodeReasons: string[],     // human readable (Norwegian), e.g. "lydkodek dts støttes ikke"
  trickplayUrl: string | null,   // deprecated, always null – use `trickplay`
  trickplay: Trickplay | null }
Trickplay = { interval: number /* seconds between thumbnails */, width: number, height: number /* one thumbnail */,
  columns: number, rows: number /* thumbnails per sheet */, count: number /* total thumbnails */,
  sheetUrl: string /* template with {index}: "/api/trickplay/<itemId>/<width>/{index}.jpg" – sheet n holds thumbnails n*columns*rows … */ }
```
* HLS playlists are VOD with full duration, seeking works anywhere (server restarts the encoder at the requested segment).
* Changing audio track / quality / burned-in subtitles = call `/playback` again with `startPosition` = current time.
* Text subtitles are always delivered as side-loaded WebVTT (`SubtitleTrack.url`) – never burned unless image-based.
* `DELETE /api/hls/:sessionId` when the player closes (server also reaps idle sessions after 60 s).

### Casting (AirPlay / Chromecast)

The phone is the remote, the TV fetches the stream by itself. Extra request fields on `POST /api/items/:id/playback`:
```ts
{ castTarget?: "chromecast" | "airplay",   // or device.name = "cast" (Chromecast / Google TV)
  subtitleDelivery?: "sidecar" | "hls",     // "hls": text subtitles as WebVTT renditions inside the master playlist
  sameNetwork?: boolean,                    // phone is on the server's LAN → castUrl uses the LAN address
  castQueued?: boolean }                    // a queued episode (not playing yet) – not counted as an active transcode
```
* `castTarget` never gives `method: "direct"` (the receiver can't send auth headers – HLS URLs are capabilities); a direct
  file is remuxed to HLS instead (AVPlayer on Apple TV handles HLS best). Cast sessions live 12 h without requests (queued
  episodes are fetched by the TV later).
* `cast` profile (default when `castTarget: "chromecast"`): H.264 High ≤ 4.1, ≤ 1080p, SDR, HEVC only if the client lists
  it in `device.videoCodecs`, AAC/MP3 + AC-3/E-AC-3 passthrough (then fMP4 segments). `device.maxH264Level` (41 = 4.1)
  is a general DeviceProfile field.
* Image subtitles (PGS/VobSub) are burned in (`subtitleBurnedIn`, forces a transcode) – also when casting.
* `subtitleDelivery: "hls"`: master playlist gets `#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",…,URI="sub-<id>.m3u8"`
  for every text subtitle (selected one `DEFAULT=YES`) and `SUBTITLES="subs"` on the variant. Each rendition is a WebVTT
  playlist with one segment for the whole duration (`sub-<id>.hls.vtt`, offset and edits applied, `X-TIMESTAMP-MAP`).
  Engine mode: Jellyfin's `SubtitleMethod=Hls` (selected text subtitle + the other text tracks; Skjold cue edits are not
  applied there), image subtitles `SubtitleMethod=Encode`.

Extra response fields (absolute URLs – the receiver fetches them itself):
```ts
{ castTarget: "chromecast" | "airplay" | null, subtitleDelivery: "sidecar" | "hls",
  castBaseUrl: string,          // e.g. "http://192.168.1.10:7979" – make posterUrl etc. absolute with this
  castUrl: string | null,       // absolute HLS master URL (null for direct play)
  hlsSegmentFormat: "ts" | "fmp4" | null, // Cast: hlsSegmentFormat / hlsVideoSegmentFormat
  castSubtitles: { id, language, title, forced, url /* absolute sidecar WebVTT, no auth, CORS */ }[] }
```
Base URL: the request's origin; the LAN address (`SKJOLD_LOCAL_URLS` or detected) when the phone uses the public address
but says `sameNetwork`, or when the origin is localhost. Capability files: `/api/hls/:sid/sub-<id>.m3u8 | .hls.vtt | .vtt`
(engine mode: `/api/engine/s/:key/skjold-subs/<id>.vtt`). `/api/hls/*`, `/api/engine/s/*`, `/api/images/*`, `/api/trickplay/*`
answer CORS preflights (`OPTIONS` 204, `Access-Control-Allow-Origin: *`, `Range` allowed) for the Default Media Receiver.
Progress: the phone reports `/api/playback/progress` with the receiver's position and the cast session id (segments come
from the TV's IP – sessions are matched by id only). If the phone goes silent for > 45 s, the builtin engine keeps
«Fortsett å se» moving from the TV's segment requests.

| Method | Path | Notes |
|---|---|---|
| GET | `/api/stream/:sourceId` | raw file, supports HTTP Range. `?download=1` sets Content-Disposition |
| GET | `/api/hls/:sessionId/master.m3u8` / `index.m3u8` / `seg-:n.ts` | |
| POST | `/api/playback/progress` | `{ itemId, sessionId?, position: number, paused: boolean, event?: "start"\|"progress"\|"stop" }` – every ~10 s and on pause/stop. Position ≥ 90 % (or inside credits segment) marks played. |

## Media segments (intro / credits)

| Method | Path | Notes |
|---|---|---|
| GET | `/api/items/:id/segments` | `MediaSegment[]` |
| PUT | `/api/items/:id/segments` | `{ segments: { type, start, end }[] }` replaces manual segments (admin) |
| POST | `/api/items/:id/detect-segments` | show / season / episode; queues detection → `{ taskId }` |

Detection: audio fingerprints (Chromaprint) of the first 25 % (max 10 min) and last 6 min of every
episode in a season are compared pairwise; the longest shared region is the intro / credits.
Chapter names ("Intro", "Opening", "Credits", "End Credits") are also used.

## Subtitles

| Method | Path | Notes |
|---|---|---|
| GET | `/api/subtitles/:id.vtt` | WebVTT with offset applied. `?offsetMs=` overrides stored offset |
| GET | `/api/subtitles/:id.srt` | SRT export (for offline use) |
| GET | `/api/subtitles/:id/cues` | `{ cues: { index, start, end, text }[] }` |
| PUT | `/api/subtitles/:id/cues` | `{ cues: [...] }` saves an edited copy (original kept) |
| PATCH | `/api/subtitles/:id` | `{ offsetMs?, language?, title?, forced? }` |
| DELETE | `/api/subtitles/:id` | only downloaded/uploaded; or `?revert=1` removes edits |
| GET | `/api/items/:id/subtitles/search?language=nor,eng` | online providers: `{ provider, id, language, release, downloads, rating, hearingImpaired, fileName }[]` |
| POST | `/api/items/:id/subtitles/download` | `{ provider, id }` → `SubtitleTrack` |
| POST | `/api/items/:id/subtitles` | upload: `{ fileName, language, content /* srt/vtt/ass text */ }` → `SubtitleTrack` |

## Offline downloads

| Method | Path | Notes |
|---|---|---|
| POST | `/api/downloads` | `{ itemId, quality: QualityId, audioIndex? }` → `DownloadJob`. `original` = no conversion. Item may be season/show → one job per episode (`DownloadJob[]`) |
| GET | `/api/downloads` | jobs of current user |
| GET | `/api/downloads/:id` | `DownloadJob = { id, itemId, quality, status: "queued"\|"processing"\|"ready"\|"failed", progress: 0..1, size: number\|null, fileUrl: string\|null, item: ItemSummary, subtitles: SubtitleTrack[] }` |
| GET | `/api/downloads/:id/file` | MP4 (H.264/AAC, faststart), Range supported |
| DELETE | `/api/downloads/:id` | |

Client stores file + `.srt`/`.vtt` subtitles + item JSON + images locally, and reports progress
with `/api/playback/progress` when back online (queue offline progress events).

## Images

`GET /api/images/items/:id/:kind?w=` with kind `poster | backdrop | logo | thumb` and
`GET /api/images/people/:id?w=`. Cached on the server. `w` is a width hint (e.g. 300, 780, 1280).

## Admin

| Method | Path | |
|---|---|---|
| POST | `/api/libraries` | `{ name, type, paths }` |
| PATCH/DELETE | `/api/libraries/:id` | |
| POST | `/api/libraries/:id/scan` | `?full=1` re-probes everything |
| GET | `/api/fs?path=` | browse server folders `{ path, parent, dirs: string[] }` |
| GET/PATCH | `/api/settings` | `{ serverName, tmdbApiKey, openSubtitlesApiKey, openSubtitlesUsername, openSubtitlesPassword, metadataLanguage, remoteUrl, hwAccel: "none"\|"vaapi"\|"qsv"\|"nvenc"\|"videotoolbox", transcodeThreads, segmentDetection: bool }` (secrets returned masked). Admin options: see «Administrasjon» below – PATCH is validated (400 with a Norwegian message) |
| GET/POST/DELETE | `/api/users`, `/api/users/:id` | `{ username, password, isAdmin }` |
| GET | `/api/tasks` | `{ id, type, title, progress, status, startedAt }[]` running/recent background tasks |
| GET | `/api/sessions` | active playback sessions |

---

## Innlogging uten passord (v2)

`GET /api/system/info` gets `auth: { passkeys: boolean, deviceLogin: boolean, skjoldId: { enabled: boolean, label: string } }`
and `engine: { mode: "builtin" | "jellyfin", version: string | null }`. `skjoldId.enabled` is true only when the admin has set
client ID and secret (the issuer defaults to Skjold-hjem) – clients hide «Logg inn med Skjold» otherwise.
Public (no token): `device/start`, `device/poll`, `device/qr.svg`, `passkey/login/*`, `skjold/start`, `skjold/callback`, `exchange`,
`skjold/token-exchange` (see «Skjold Cloud»).
Abuse limits (in memory, per IP unless noted): 20 code starts / 10 min and max 5 pending codes per IP; 20 wrong codes / 10 min per
approving user; 10 failed passkey verifications / 5 min; 20 failed exchanges / 5 min. Over the limit → `429 { error }`.

### Logg inn med kode / QR (TV, ny telefon, nettleser)
Like Jellyfin Quick Connect / Netflix TV sign-in. The *new* device shows a code + QR, an already signed-in device approves.

| Method | Path | Auth | Body / response |
|---|---|---|---|
| POST | `/api/auth/device/start` | public | `{ deviceName, deviceType }` → `{ code: "K7Q4MX", displayCode: "K7Q-4MX", qrUrl: "<base>/link?code=K7Q4MX", pollToken, interval: 2, expiresAt }` (code: 6 chars from `ABCDEFGHJKMNPQRSTUVWXYZ23456789`, valid 10 min) |
| GET | `/api/auth/device/poll?pollToken=` | public | `{ status: "pending" \| "approved" \| "denied" \| "expired", token?, user? }` – `approved` carries `token` + `user` **once**; later polls (and unknown tokens) say `expired` |
| GET | `/api/auth/device/qr.svg?code=` | public | SVG QR code of `qrUrl` for clients that can't draw QR codes themselves |
| GET | `/api/auth/device/:code` | user | `{ code, displayCode, deviceName, deviceType, createdAt, expiresAt, ip, status }` – shown on the approving device (`:code` accepts `K7Q-4MX`, any case) |
| POST | `/api/auth/device/:code/approve` · `/deny` | user | `{ ok: true }` – the new device signs in as the approving user. 404 = unknown/expired, 409 = already handled |

Web route `/link` (optionally `/link?code=…`): enter/confirm a code (also in the avatar menu and under Konto). Apps: «Koble til en enhet» (scan QR or type code).
`qrUrl` uses `remoteUrl` when set, else the request origin (`X-Forwarded-Proto`/`X-Forwarded-Host`/`CF-Visitor` respected).

### Passkeys (WebAuthn)
RP ID = hostname the web client is served from (needs HTTPS, or `localhost`); expected origin `https://<host>` (plus any
`http://localhost:<port>` when the RP ID is `localhost`, for dev servers). Discoverable credentials (resident keys), so no username
is needed. Challenges are stored server-side for 5 min and are single use. Native apps use passkeys through the browser flow below
(ASWebAuthenticationSession / Custom Tabs), so no associated-domains entitlement is needed per server.

| Method | Path | Auth | |
|---|---|---|---|
| POST | `/api/auth/passkey/register/options` | user | → `PublicKeyCredentialCreationOptionsJSON` |
| POST | `/api/auth/passkey/register/verify` | user | `{ response, name }` → `Passkey` (empty `name` → provider name from the AAGUID, else «Passkey») |
| GET | `/api/auth/passkeys` | user | → `Passkey[]` |
| PATCH | `/api/auth/passkeys/:id` | user | `{ name }` → `Passkey` (rename) |
| DELETE | `/api/auth/passkeys/:id` | user | |
| POST | `/api/auth/passkey/login/options` | public | `{ username? }` → `{ challengeId, options: PublicKeyCredentialRequestOptionsJSON }` |
| POST | `/api/auth/passkey/login/verify` | public | `{ challengeId, response, deviceName, deviceType }` → `AuthResponse` |

`Passkey = { id, name, createdAt, lastUsedAt, backedUp: boolean /* synced passkey */, provider: string | null /* e.g. "iCloud-nøkkelring" */ }`

### Logg inn med Skjold (Skjold-ID, OIDC mot Skjold-hjem)
Server-side OIDC client (authorization code + PKCE S256 + `state` + `nonce`, `openid-client` v6) against Skjold-hjem
(`https://hjem.skjold-lab.com`, the default issuer) – or any OIDC issuer the admin configures. Settings (admin, `GET/PATCH /api/settings`):
`skjoldIdIssuer` (default `https://hjem.skjold-lab.com`), `skjoldIdClientId` (`skjold_…`), `skjoldIdClientSecret` (`skh_…`, **write-only**:
GET never returns it, only `skjoldIdHasSecret: boolean`), `skjoldIdAutoCreateUsers` (default false), `skjoldIdLabel`
(default «Logg inn med Skjold»), `skjoldIdScopes` (default `openid profile email`). Env defaults: `SKJOLD_ID_ISSUER`, `SKJOLD_ID_CLIENT_ID`,
`SKJOLD_ID_CLIENT_SECRET`. `auth.skjoldId.enabled` is true only when client ID **and** secret are set.
Users link their Skjold account under Konto; a link is `(issuer, sub) → user` (`sub` is stable; one Skjold account per user per issuer).

| Method | Path | Auth | |
|---|---|---|---|
| GET | `/api/auth/skjold/start?redirect=<target>&link=0\|1&format=json` | public (link=1 needs `token`) | 302 → `<issuer>/oauth/authorize`; `format=json` returns `{ url }` instead (so errors can be shown inline) |
| GET | `/api/auth/skjold/callback` | public | 302 → `<target>?code=<one-time>` (or `?error=<Norwegian message>`); link mode → `<target>?linked=1` |
| GET | `/api/auth/skjold/link` | user | `{ linked: false }` or `{ linked: true, issuer, sub, email, name, picture, createdAt, lastLoginAt }` |
| DELETE | `/api/auth/skjold/link` | user | unlink |
| GET | `/api/auth/skjold/config` | admin | `{ redirectUri, redirectUriAllowed, defaultIssuer, enabled, label }` – the redirect URI to register |
| POST | `/api/auth/skjold/test` | admin | discovery + JWKS → `{ ok, issuer, authorizationEndpoint, tokenEndpoint, keys }` or `502 { error }` (Norwegian) |

Sign-in: an existing link → that user; no link and `skjoldIdAutoCreateUsers` → a new non-admin user (username from
`preferred_username` / e-mail / `name`, made unique) is created and linked; otherwise the error is
«Kontoen er ikke koblet til en bruker – logg inn og koble den under Konto». Default targets: `/` (sign-in), `/settings?tab=account` (link).
Same-origin path targets return to the origin the flow *started* on, even when the callback runs on `remoteUrl`.

**Contract with Skjold-hjem (what the server does)**
* Discovery `<issuer>/.well-known/openid-configuration` (cached 1 h); JWKS `<issuer>/.well-known/jwks.json`.
* `/oauth/authorize`: `response_type=code`, `scope=openid profile email`, `state`, `nonce`, `code_challenge` + `code_challenge_method=S256`.
  The redirect back carries `code`, `state`, `iss`; `iss` must equal the issuer (RFC 9207), `state` must match a stored, unexpired (10 min) flow.
* `/oauth/token`: `grant_type=authorization_code`, `code`, `redirect_uri` (same as in authorize), `code_verifier`; client auth
  `client_secret_post` (Skjold-hjem also accepts basic). Codes are single use and valid 2 min (`invalid_grant` → «prøv igjen»).
  Response `{ access_token, id_token, token_type, expires_in, scope }` – no refresh token is used or stored.
* `id_token`: signature verified against the JWKS with **ES256** (the algorithm is taken from
  `id_token_signing_alg_values_supported`, ES256 preferred); `iss`, `aud` = client ID, `exp`, `iat`, `nonce` validated.
  Claims used: `sub` (link key), `email`, `name`, `picture` (https only). `/oauth/userinfo` is called only if `email`/`name` are missing.
* No `end_session_endpoint`: signing out of Skjold Media doesn't sign out of Skjold-hjem.
* Every server-to-server response (discovery, JWKS, token, userinfo) must be JSON. Cloudflare Access may answer with an HTML login page
  until the owner adds a bypass; that fails with «Skjold-hjem svarte ikke med JSON på <path> … – Cloudflare Access må slippe gjennom
  /oauth/token og /.well-known/».
* **Redirect URI to register** at hjem.skjold-lab.com/konto → «Tilkoblede apper» → «Dine apper»:
  **`<server>/api/auth/skjold/callback`**, e.g. `https://media.example.no/api/auth/skjold/callback`, where `<server>` is the
  «Ekstern adresse» (`remoteUrl`) when set, else the address the browser used. Skjold-hjem only accepts https, or http to a local
  address (private IP, `*.local`, `*.lan`, `localhost`, dot-less host), and no fragment – the admin page shows the exact value with a
  copy button and warns when it wouldn't be accepted.
* `?error=access_denied` from the issuer is shown as «Innloggingen ble avbrutt».

### One-time exchange codes
| Method | Path | Auth | |
|---|---|---|---|
| POST | `/api/auth/exchange` | public | `{ code, deviceName, deviceType }` → `AuthResponse` (codes live 60 s and are single use; trying an expired code also deletes it) |
| POST | `/api/auth/exchange/new` | user | → `{ code, expiresAt }` – mints a code for the signed-in user (used by the web for the app flow) |

### App sign-in through the browser (passkey or Skjold-ID)
Apps open `<server>/auth/app?redirect=skjold://auth&deviceName=…` in ASWebAuthenticationSession (Apple) or a Custom Tab
(Android). The web page offers passkey / Skjold-ID / password (or «Fortsett som <bruker>» when the browser is already signed in),
then redirects to `skjold://auth?code=<one-time>`; the app calls `POST /api/auth/exchange`. The temporary browser session is
revoked again. Cancel (back button) → `skjold://auth?error=cancelled`. Allowed redirect targets: `skjold://…` and same-origin
paths (or absolute URLs on the request origin / `remoteUrl`). The web's own Skjold-ID return page is `/auth/callback?code=…&next=/`.

### Tables (created at startup by `server/src/passwordless/core.ts`)
`device_logins`, `exchange_codes` (sha256 of the code, `via`), `passkeys`, `webauthn_challenges`, `oidc_states`, `skjold_id_links`.

## Skjold Cloud (kobling, fjerntilgang, brukere)

Pairs the server with Skjold-hjem (`https://hjem.skjold-lab.com`) without copying client IDs, secrets or addresses – contract
with hjem in `docs/SKJOLD-CLOUD.md` (A, B3, D, F). Code: `server/src/cloud/` (`pairing.ts`, `tunnel.ts`, `members.ts`,
`tokenExchange.ts`), routes in `server/src/routes/cloud.ts` and `server/src/routes/avatars.ts`.
Env: `SKJOLD_CLOUD_URL` (default `https://hjem.skjold-lab.com`), `SKJOLD_LOCAL_URLS` (comma list of LAN addresses sent to hjem,
overrides interface detection – useful in Docker), `CLOUDFLARED_PATH`.
`GET /api/system/info` → `auth.skjoldId.appClientId: "skjold-media-app"` and `auth.cloud: { paired: boolean }`.

### Pairing (QR + code)
`PairStart = { pairingId, userCode: "WDJB-MJHT", verificationUri, verificationUriComplete, qrSvg: "<svg…>" /* QR of verificationUriComplete */, expiresAt, interval }`
`PairStatus = { status: "pending" | "approved" | "denied" | "expired" | "error", message?, account?: { sub, email, name, picture }, expiresAt, token?, user? }`

| Method | Path | Auth | |
|---|---|---|---|
| POST | `/api/cloud/pair/start` | admin | → `PairStart`. The server calls hjem A1 (name, version, port, `urls.remote` = remoteUrl, `urls.local` = LAN addresses + the address the admin used, `redirect_uris` = `<url>/api/auth/skjold/callback` for each allowed URL) and polls A3 in the background (interval, `slow_down` +5 s, `expired_token`, `access_denied`) |
| GET | `/api/cloud/pair/:pairingId` | admin | → `PairStatus` |
| DELETE | `/api/cloud/pair/:pairingId` | admin | stop polling |
| POST | `/api/setup/cloud/start` | public, only while no users exist (409 after) | `{ serverName? }` → `PairStart` (10 / 10 min per IP) |
| GET | `/api/setup/cloud/:pairingId` | public (the pairing id is 256 random bits) | → `PairStatus`; `approved` carries `token` + `user` (the new admin) **once** |
| DELETE | `/api/setup/cloud/:pairingId` | public | stop polling |

On approval the server stores `cloudServerId`, `cloudServerSecret` (**never returned** by any GET, not settable through
`PATCH /api/settings`), `cloudAccount`, `cloudPairedAt`, fills `skjoldIdIssuer` / `skjoldIdClientId` / `skjoldIdClientSecret`
(unless hjem sent `oidc: null`) and links the admin who paired to the Skjold account (`skjold_id_links`, issuer + sub).
Setup mode creates the first admin from the Skjold account (username from e-mail/name, unique; no password – `hasPassword: false`,
password sign-in off until one is chosen under Konto, where no current password is needed), sets `serverName` if given.
Re-pairing always creates a new server at hjem: everything is replaced and the old entry is deleted (best effort).
Several codes may be open at once (max 5 per mode); when one is approved the others expire.

### Status, sync, unpair
`CloudStatus = { paired, account, serverId, pairedAt, lastSyncAt, lastError, cloudUrl, remote: CloudRemote }`

| Method | Path | Auth | |
|---|---|---|---|
| GET | `/api/cloud/status` | admin | → `CloudStatus` |
| POST | `/api/cloud/sync` | admin | heartbeat now (A4 PUT) + member sync → `CloudStatus`; hjem 401 → `lastError` «Koblingen er ugyldig – koble til på nytt» |
| DELETE | `/api/cloud` | admin | A4 DELETE, then clears `cloud*`, the auto-filled `skjoldId*`, the Skjold-domain `remoteUrl`, stops cloudflared → `{ ok, warning? }` (warning when hjem couldn't be reached) |

Heartbeat: ~10 s after start, when `remoteUrl` or `serverName` changes, and every 6 h.

### Fjerntilgang via Skjold-domene (D)
`CloudRemote = { available: boolean /* hjem has sent a remote object */, enabled, url, hostname, status: "disabled" | "connecting" | "connected" | "error", lastError }`

| Method | Path | Auth | |
|---|---|---|---|
| PUT | `/api/cloud/remote` | admin | `{ enabled: boolean, name?: string }` → hjem `PUT /api/cloud/servers/{id}/remote` → `CloudStatus`. `name`: 3–30 of a–z 0–9 -, not first/last, no `--` (else 400). hjem 403 → 403 «Bare administratorer kan slå på fjerntilgang», 503 → 503 «Fjerntilgang er ikke satt opp i Skjold Cloud ennå», 400 `remote_failed` → 400 with hjem's message, 404 → 501 «Fjerntilgang er ikke tilgjengelig ennå i Skjold Cloud» |

While remote access is on, the server runs `cloudflared tunnel --no-autoupdate run` with `TUNNEL_TOKEN` in the environment
(never in argv; `cloudTunnelToken` is never returned), restarts it with backoff (2 s → 5 min) and reports `connected` after
«Registered tunnel connection». `remoteUrl` follows `remote.url` unless the admin typed another address (`remoteUrlManual`);
clearing «Ekstern adresse» hands it back to the Skjold domain. `{ enabled: false, error }` from hjem →
`lastError: "Fjerntilgang ble ikke slått på: <error>"`.

### Brukere fra Skjold Cloud (F)
`CloudMember = { sub, name, email, role: "owner" | "admin" | "member", addedAt, userId, username, avatarUrl, isAdmin, active }`

| Method | Path | Auth | |
|---|---|---|---|
| GET | `/api/cloud/members` | admin | → `{ syncedAt, error, members: CloudMember[] }` (last list from hjem + disabled Skjold users) |
| POST | `/api/cloud/members/sync` | admin | sync now → same + `result: { created, updated, disabled, reactivated, avatarErrors, skipped? }` (`skipped: "unsupported"` when hjem answers 404) |

Each member gets a local user linked to its `sub` (`source: "skjold"`, no password); owner/admin → administrator, member →
normal user (only for Skjold users; the admin who paired is never demoted). Removed members are disabled (`active: false`,
tokens revoked, history kept) and re-enabled when added again. Runs after pairing, with every heartbeat, on «Synkroniser nå»
and on Skjold sign-ins.

### Users: profile fields and avatars
`User` (`/api/me`, `AuthResponse.user`, `/api/users`) also has `hasPassword`, `displayName` (from Skjold, else null),
`avatarUrl` (`/api/users/:id/avatar?v=<etag>` or null), `source` (`"skjold"` or null) and `active`. `GET /api/users` (admin) adds
`skjoldLinked: boolean` («Skjold» badge). Disabled users can't sign in (`403`) and their tokens stop working.

### Skjold session (the Skjold ring)
The signed-in user (`/api/me`, `PATCH /api/me/preferences`, `AuthResponse.user`) also has `skjoldSession: boolean` –
`true` only when this token was issued through the Skjold account: «Logg inn med Skjold» (OIDC callback → exchange code →
`/api/auth/exchange`), `/api/auth/skjold/token-exchange` (B3) or setup with Skjold Cloud. Password, passkey, code/QR and
profile switching give `false`. Stored as `tokens.via` (`'skjold'` or null); one-time exchange codes keep it in
`exchange_codes.via`, and `POST /api/auth/exchange/new` hands the current session's value on to the app. Clients show the
Skjold ring around the profile picture when it is `true`. In user lists (`/api/users`) the ring is shown for users with
`source: "skjold"` or `skjoldLinked: true`.

Ring: five arcs `#f0c46a`, `#e0705a`, `#b04a9a`, `#7a8cff`, `#5fb3a1`, 72° each with 7° gaps, the first centred at the top.
Thickness `max(2, round(px/18))`, then a gap of `max(1.5, round(px/28))` in the background colour before the picture
(web: `web/src/components/SkjoldRing.tsx`, a `conic-gradient` on a wrapper with padding = thickness + gap).

| Method | Path | Auth | |
|---|---|---|---|
| GET | `/api/users/:id/avatar` | public (like `/api/images`) | 256×256 JPEG, `ETag` + `If-None-Match` → 304, `Cache-Control: public, max-age=86400` |
| PUT | `/api/me/avatar` | user | raw `image/*` body or `multipart/form-data` (first file) → `{ avatarUrl }`; max 2 MB (413), not an image → 415. An uploaded avatar is not overwritten by Skjold |
| DELETE | `/api/me/avatar` | user | remove |

Pictures from Skjold (member list, id_token/userinfo on every Skjold sign-in, pairing `account`) are fetched only over https,
only `image/*`, max 2 MB, resized with ffmpeg and cached in `<dataDir>/avatars/<userId>.jpg`; re-fetched when the URL changes
(hjem's `?v=` changes with the picture) or after 24 h; `picture: null` removes the cached avatar.

### App sign-in without a server address (B3)
| Method | Path | Auth | |
|---|---|---|---|
| POST | `/api/auth/skjold/token-exchange` | public | `{ id_token, deviceName, deviceType }` → `AuthResponse` |

The id_token (from Skjold-hjem for the public app client `skjold-media-app`) is verified against the issuer's JWKS: `alg` ES256
only, signature, `iss` = discovered issuer, `aud` ∋ `skjold-media-app` or the server's own `skjoldIdClientId`, `exp` (60 s skew),
`iat` not older than 10 min. The user is found by the linked `sub`; unknown `sub` → (after one member sync when paired)
`403 { error: "not_linked", message }`, or a new user when `skjoldIdAutoCreateUsers` is on. Invalid token → `401 { error }`;
neither Skjold-ID nor Skjold Cloud set up → `400`. 20 failures / 5 min per IP.

## Medie-motor og plugins (admin)

Skjold can run **Jellyfin as its engine** (bundled in the Docker image, listening on 127.0.0.1 only, or an existing external
Jellyfin). Jellyfin then does library scanning, metadata (TMDB/OMDb/TVDB…), artwork, matching, transcoding and plugins;
Skjold keeps its own API, users, login, design and extras (subtitle editor, downloads, recommendations).
Item ids are Jellyfin ids in engine mode. Clients don't change.

| Method | Path | |
|---|---|---|
| GET | `/api/engine/status` | `{ mode, running, version, url, managed: boolean }` + `ready, starting, error, restartRequired, managedAvailable, externalUrl, hasExternalApiKey, serverName, startedAt, migratedAt` |
| POST | `/api/engine/restart` | managed: restarts the child process; external: `/System/Restart` → status |
| POST | `/api/engine/configure` | `{ mode?: "builtin"\|"jellyfin", managed?: boolean, url?, apiKey? }` – saves the engine settings and applies them → status |
| POST | `/api/engine/test` | `{ url, apiKey? }` → `{ ok, version?, serverName?, error? }` (external Jellyfin) |
| POST | `/api/engine/migrate` | `{ libraries?: bool, watchState?: bool }` – builtin libraries (same paths) and watch state / favourites → Jellyfin, as a task → `{ taskId }` |
| GET | `/api/engine/log` | `{ lines: string[] }` – last lines from the managed Jellyfin process |
| GET | `/api/engine/debug/item/:id` | Diagnostics (engine mode): raw Jellyfin JSON for the item plus its children / seasons / episodes / next up, each with the API key alone and with the user's Jellyfin user, the library-wide seasons/episodes with that `SeriesId`, the user's policy and the library options. No keys or tokens |
| GET | `/api/plugins/repositories/suggested` | `{ name, url, description }[]` – official repository + Intro Skipper (`https://intro-skipper.org/manifest.json`) |
| GET | `/api/plugins` | installed: `{ id, name, version, description, status, canUninstall, hasConfiguration, imageUrl }[]` |
| GET | `/api/plugins/catalog` | `{ guid, name, category, description, overview, imageUrl, installed, versions: { version, targetAbi, repositoryUrl }[] }[]` |
| POST | `/api/plugins/install` | `{ guid, name, version?, repositoryUrl? }` |
| POST | `/api/plugins/:id/:version/enable` · `/disable` | |
| DELETE | `/api/plugins/:id/:version` | uninstall |
| GET / PUT | `/api/plugins/:id/configuration` | plugin configuration JSON |
| GET / PUT | `/api/plugins/repositories` | `{ name, url, enabled }[]` |

Settings (`/api/settings`): `engineMode: "builtin"|"jellyfin"`, `jellyfinManaged: bool`, `jellyfinUrl`, `jellyfinApiKey` (secret, masked).
Env defaults: `SKJOLD_ENGINE=jellyfin`, `SKJOLD_JELLYFIN_BIN` (default `/jellyfin/jellyfin`), `SKJOLD_JELLYFIN_URL`,
`SKJOLD_JELLYFIN_API_KEY`, `SKJOLD_JELLYFIN_PORT` (managed, default 8096), `SKJOLD_JELLYFIN_FFMPEG`; values saved from the admin UI win.

Engine-mode notes: every Skjold user gets a hidden Jellyfin user (watch state / favourites live in Jellyfin). HLS from Jellyfin is
proxied under the capability path `/api/engine/s/<sessionId>/videos/…` (public like `/api/hls/*`; the Jellyfin API key never reaches
clients). Media segment requests of one session go to Jellyfin one at a time, and a request the player has already
cancelled (AVPlayer does on every seek) is dropped before it reaches Jellyfin – Jellyfin restarts ffmpeg for a far segment
under a lock, so abandoned seeks would otherwise queue up restarts. A paused session (last progress report `paused`) is
kept 4 h instead of 10 min. `SubtitleTrack.id` is `js_<mediaSourceId>_<key>`; cue edits and offsets are stored in Skjold.
Segments: Jellyfin's media segments (Intro→intro, Outro→credits, Recap, Preview – needs a provider plugin such as Intro
Skipper) + Skjold's own detection for episodes (same detector as builtin, run per season by the server; builtin results for
the same files are reused) for the kinds Jellyfin has none of; manual segments (`PUT /segments`) are Skjold overrides on top.
Identify accepts pasted TMDB/IMDb links or ids in `q`; results also carry `providerIds`, `imdbId`, `tvdbId`, `provider`.

## Trickplay (forhåndsvisning i tidslinjen)
Thumbnail sheets (JPEG grids) for scrubbing previews. Thumbnail `i` is in sheet `floor(i / (columns*rows))`, at column
`i % columns` and row `floor(i / columns) % rows`; it covers `[i * interval, (i + 1) * interval)` (Jellyfin takes the frame in the
middle), so a client shows thumbnail `floor(t / interval)` for time `t`. Scale a sheet from its real pixel size (`width` px per
thumbnail) – a last sheet may hold fewer rows. Generated in the background after a scan
(builtin engine: ffmpeg, 320 px wide every 10 s, 10×10 per sheet) or taken from Jellyfin's trickplay (engine mode).
`GET /api/trickplay/:itemId/:width/:index.jpg` – no token needed (like images). `null` in PlaybackInfo until generated.

## Administrasjon (web `/admin`, innstillinger `/settings`)

The web client has two areas: `/settings/<seksjon>/<side>` for the user (Konto, Enheter, «Skjold Web» per browser) and
`/admin/...` for admins (Silo layout: OVERVÅK / ADMINISTRER / KONFIGURER). Old `/settings?tab=<x>` links redirect
(`tab=account` → `/settings/konto/konto`, keeping other query parameters such as `linked=1`).

### Server settings (`GET/PATCH /api/settings`, admin)
PATCH is validated before saving (types, ranges, enums, writable absolute folders, CIDRs); errors are `400 { error }` in Norwegian.
Unknown keys are ignored. In Jellyfin mode the marked (J) settings are also written to Jellyfin after saving
(`server/src/engine/jellyfin/settingsSync.ts`).

| key | type (default) | effect |
|---|---|---|
| `libraryAutoScan` | bool (`SKJOLD_WATCH_FS`, true) | builtin: fs.watch per library folder (network file systems are reported as unsupported); J: `EnableRealtimeMonitor` per library |
| `libraryMonitorDelaySec` | 5–3600 (30) | delay after the last change before scanning; J: `LibraryMonitorDelay` |
| `libraryScanIntervalHours` | 0–168 (`SKJOLD_SCAN_INTERVAL_HOURS`, 6) | periodic scan, 0 = off; J: `RefreshLibrary` IntervalTrigger |
| `libraryEmptyTrash` | bool (true) | builtin: missing files are deleted after a scan; off = kept in the trash. Files under an offline/empty library folder are never deleted. Not available in Jellyfin mode |
| `allowMediaDeletion` | bool (false) | enables `DELETE /api/admin/items/:id/media` |
| `cwWeeks` / `cwMaxItems` / `cwSeasonPremieres` | 1–520 (16) / 1–100 (20) / bool (true) | «Fortsett å se» window, max (continue + next up together), next-up season premieres (episode 1 of season ≥ 2). Both engines (`/api/home`) |
| `playedThresholdPct` | 50–100 (90) | played threshold; J: `MaxResumePct` |
| `playCompletion` | `threshold` \| `credits` \| `earliest` (earliest) | when progress marks an item played (builtin); credits = first credits marker in the second half, threshold without marker |
| `trickplayMode` / `introMarkersMode` / `creditsMarkersMode` | `never` \| `scheduled` \| `scheduledAndAdded` | builtin: generated in the maintenance window and/or after scans/playback; J: trickplay = `EnableTrickplayImageExtraction` / `ExtractTrickplayImagesDuringLibraryScan` + task triggers («Generate Trickplay Images» is also started once for existing libraries); markers = Skjold's own detection (chapter names + audio fingerprints, per season, new/changed seasons found every minute; `scheduled` = «Analyser media») stored as Skjold segments – Jellyfin media segments (e.g. Intro Skipper) win per kind, manual Skjold markers win over both |
| `dbCacheSizeMB` | 2–2048 (16) | `PRAGMA cache_size` of the Skjold database |
| `libraryOrder` | string[] | order of `GET /api/libraries` (both engines) |
| `autoCollections` | bool (false) | J only: `AutomaticallyAddToCollection` |
| `homeSections` | `{ id, enabled }[]` | ids `continueWatching, nextUp, recentMovies, recentShows, because, genre, toprated, favorites, unwatched`; `/api/home` empties disabled lists, drops/reorders `rows` and adds `sectionOrder: string[]` |
| `maintenanceStartHour` / `maintenanceEndHour` | 0–23 (2 / 5), not equal | maintenance window (may wrap midnight); J: daily/weekly triggers of trickplay, chapter images, media segments, cache/transcode cleanup, database optimisation |
| `backupEnabled` / `backupDir` / `backupKeep` | bool (true) / path (`<data>/backups`) / 1–100 (5) | every 3 days `VACUUM INTO <dir>/skjold-YYYYMMDD-HHMMSS.db`, newest N kept |
| `optimizeDbWeekly` | bool (true) | weekly `ANALYZE` + `VACUUM` + `PRAGMA optimize` |
| `cleanCacheWeekly` / `imageCacheMaxAgeDays` | bool (true) / 1–3650 (60) | weekly: orphan HLS session dirs, image cache older than N days, orphan trickplay (builtin), ffmpeg logs beyond the last 200 |
| `refreshMetadataEnabled` | bool (true) | every 3 days: builtin TMDB refresh of items not refreshed for 3 days (stops at window end); J: `POST /Library/Refresh` |
| `analyzeMediaEnabled` | bool (true) | daily: builtin probes files with missing info, detects markers for unanalysed seasons, creates missing trickplay; J: starts trickplay/segment/keyframe tasks |
| `transcodeQuality` | `auto` \| `speed` \| `quality` | libx264 preset/CRF for HLS: veryfast/21, superfast/23, medium/19; J: `EncoderPreset`, `H264Crf`/`H265Crf` |
| `transcodeTempDir` | path (`<data>/transcode`) | HLS session folders; J (bundled Jellyfin only): `TranscodingTempPath` = `<dir>/jellyfin` |
| `downloadsDir` | path (`<data>/downloads`) | converted offline files (both engines); existing files are moved when changed |
| `throttleBufferSec` | 0–3600 (60) | builtin: the ffmpeg HLS encoder gets SIGSTOP when it is more than N s ahead of the last requested segment and SIGCONT when within N/2 or a missing segment is requested; 0 = off; J: not used – Jellyfin's `EnableThrottling` is always off (a paused transcoder stalls seeking) |
| `backgroundPreset` | x264 preset (veryfast) | download conversions (both engines) |
| `hdrToneMapping` / `toneMapAlgorithm` | bool (true) / `hable` \| `reinhard` \| `mobius` \| `bt2390` | builtin: zscale+tonemap (bt2390 needs jellyfin-ffmpeg `tonemapx`, else hable); J: `EnableTonemapping` / `TonemappingAlgorithm` |
| `disableVideoTranscoding` | bool (false) | builtin: playback that needs video transcoding fails with 409; J: user policy `EnableVideoPlaybackTranscoding=false` |
| `hwAccel` / `vaapiDevice` / `hwEncoding` / `transcodeThreads` | existing + bool (true) | `hwEncoding=false` = hardware decoding with libx264 encoding; J: `HardwareAccelerationType`, `VaapiDevice`/`QsvDevice`, `EnableHardwareEncoding`, `EncodingThreadCount` |
| `maxTranscodes` | 0–8 (0 = unlimited) | builtin: new transcodes beyond the limit get 503 (not available in Jellyfin mode) |
| `maxBackgroundTranscodes` | 1–8 (1) | concurrent download conversions (task queue `downloads`, both engines) |
| `localNetworks` | CIDR list | addresses always treated as home (`isRemote=false`), also for `CF-Connecting-IP` |
| `remoteStreamLimitMbps` | 0–200 (0) | remote playback requests get the best quality under the limit (both engines) |

`segmentDetection` is kept in sync (true when intro or credits markers are not `never`).
Quality ids `1080p-20`, `1080p-2` and `720p-2` were added.

### Endpoints
| Method | Path | Auth | |
|---|---|---|---|
| GET | `/api/me/devices?all=1` | user (`all=1` admin) | `{ id, userId, username, name, type, createdAt, lastSeenAt, ip, userAgent, current }[]` – `id` is a hash of the token; IP/user agent of the last request |
| DELETE | `/api/me/devices/:id` | user (admins: any) | revokes the token → `{ ok, current }` |
| GET | `/api/admin/overview` | admin | dashboard: `{ updatedAt, attention: { id, level, title, text, href, action }[], stats: { activeStreams, transcodes, outMbps, profiles24h, users, movies, movieFiles, shows, episodes, files, storage: { totalBytes, freeBytes, mediaBytes, volumes[] } }, system: { version, sha, uptimeSec, db: { ok, pingMs }, engine, hardware, hwEncoding, errors24h, warnings24h, load }, sessions: LiveSession[] }` |
| GET | `/api/admin/metrics?range=1h\|24h\|7d\|30d` | admin | `{ range, bucketSeconds, points: { t, sessions, transcodes, hls, direct, download /* bytes */ }[] }` (per-minute samples kept 31 days) |
| GET | `/api/admin/sessions` | admin | `LiveSession[] = { id, userId, user, device, itemId, title, method, quality, position, duration, progress, paused, bitrate, hw: "hw"\|"hw-decode"\|"sw"\|null, encoder, throttled, remote, ip, reasons, startedAt, lastSeenAt, engine }` – tracked from the playback API in both engines |
| DELETE | `/api/admin/sessions/:id` | admin | stops a session (HLS encoder killed / Jellyfin session ended; direct streams of that user+file get 410 for 2 min). The player's next `POST /api/playback/progress` answer carries `stopped: true, message` |
| GET | `/api/admin/logs?level=&q=&after=` | admin | `{ lines: { seq, time, level, source, msg }[], lastSeq }` – ring buffer (2000 lines) of the server log and console |
| GET / DELETE | `/api/admin/alerts?level=&source=` | admin | `{ alerts: { id, at, lastAt, level, source: scan\|task\|ffmpeg\|cloud\|jellyfin\|maintenance\|metadata, message, count }[], errors, warnings /* 24 h */ }` (last 500 kept) |
| GET / DELETE | `/api/admin/history?userId=&device=&status=&method=&limit=&offset=` | admin | `{ total, completed, partial, rows: HistoryRow[], devices, users, limit, offset }`; table `playback_history` |
| GET | `/api/admin/history/:id` | admin | `HistoryRow & { ffmpegLog: string \| null }` (builtin HLS sessions log to `<data>/logs/ffmpeg/<session>.log`) |
| GET | `/api/admin/maintenance` | admin | `{ tasks: { id, title, intervalDays, enabled, lastRunAt, lastStatus, lastError, durationMs, detail, running, nextWindow }[], backups: { name, size, createdAt }[], windowOpen }` |
| POST | `/api/admin/maintenance/:task/run` | admin | `backup \| optimize \| cleanCache \| refreshMetadata \| analyze` now (ignores the window) → `{ taskId }` |
| GET | `/api/admin/system` | admin | version, git sha, node, ffmpeg capabilities (`toneMap.bt2390`, encoders, render devices), engine, `jellyfinSync: { at, ok, error, applied }`, db size |
| POST | `/api/admin/system/check-update` | admin | GitHub releases check (only when the admin presses the button) |
| POST | `/api/admin/jellyfin/sync` | admin | write the settings to Jellyfin now |
| GET | `/api/admin/libraries` | admin | libraries + `monitors: { path, status: active\|unsupported\|error\|off, fsType, message }[]`, `files`, `sizeBytes`, `trash` |
| GET | `/api/admin/library-health` | admin | `{ unmatched: { count, items }, pending: { count, tmdb }, troubleshooting: { count, items } }` |
| POST | `/api/admin/libraries/:id/refresh-metadata` · `/analyze` | admin | full metadata refresh / markers + trickplay for one library |
| POST | `/api/admin/libraries/maintenance` | admin | «Katalogvedlikehold»: empty trash, clean cache, optimise database → `{ taskId }` |
| GET · POST | `/api/admin/trash` · `/api/admin/trash/empty?libraryId=` | admin | trash list / delete missing files now |
| GET | `/api/admin/collections` | admin | Jellyfin BoxSets (`supported: false` with the builtin engine) |
| GET | `/api/admin/subtitle-files` | admin | downloaded / uploaded / edited / offset subtitles |
| GET | `/api/admin/markers` | admin | marker coverage per show (builtin; Jellyfin mode: Skjold's detection + manual markers) |
| GET / DELETE | `/api/admin/downloads` · `/:id` | admin | all users' prepared downloads |
| GET | `/api/admin/providers` | admin | subtitle / marker / metadata providers with `status: connected\|needsSetup\|disconnected` |
| POST | `/api/admin/providers/opensubtitles/test` | admin | `{ ok, detail?, error? }` |
| DELETE | `/api/admin/items/:id/media` | admin | deletes the files from disk (requires `allowMediaDeletion`) → `{ ok, deleted }` |

## Sonarr / Radarr – kalender, søk og nedlasting (docs/ARR.md)

Code: `server/src/arr/` (`client.ts` v3 client, `catalog.ts`, `calendar.ts` merge, `search.ts`, `requests.ts`, `queue.ts` + watcher,
`images.ts` proxy, `library.ts` linking for both engines), routes `server/src/routes/arr.ts`. Same handlers in both engine modes; the
calendar handlers of both engines (`routes/calendar.ts`, `engine/jellyfin/browse.ts`) call the shared `mergeArrCalendar()`.
`GET /api/system/info` → `arr: { sonarr: boolean, radarr: boolean, requests: boolean }` (requests = set up and `requestsEnabled`).

Settings (`GET/PATCH /api/settings`, admin; validated, Norwegian 400s): `sonarrUrl`, `sonarrApiKey` (**write-only** – GET returns only
`sonarrHasKey`), `sonarrQualityProfileId` (0 = first), `sonarrRootFolder` ('' = first), `sonarrLanguageProfileId` (Sonarr v3 only, 0 = first),
`radarrUrl`, `radarrApiKey` (write-only, `radarrHasKey`), `radarrQualityProfileId`, `radarrRootFolder`,
`radarrMinimumAvailability: "announced" | "inCinemas" | "released"` (default `released`), `requestsEnabled` (default true),
`requestsAutoApprove: "admins" | "everyone"` (default `admins`). A trailing `/api` or `/api/v3` on the URL is stripped. Env defaults:
`SKJOLD_SONARR_URL`, `SKJOLD_SONARR_API_KEY`, `SKJOLD_RADARR_URL`, `SKJOLD_RADARR_API_KEY`.

| Method | Path | Auth | |
|---|---|---|---|
| POST | `/api/admin/arr/test` | admin | `{ kind: "sonarr"\|"radarr", url, apiKey }` (empty/masked key = the stored one) → `{ ok, version, appName, qualityProfiles: {id,name}[], rootFolders: {path,freeSpace}[], languageProfiles?: {id,name}[] }` or `{ ok: false, error }` |
| GET | `/api/arr/search?q=&type=movie\|show\|all` | user (not kids) | `{ movies: ArrMovie[], shows: ArrShow[], errors?: {kind,error}[] }` – 409 when neither is set up |
| GET | `/api/arr/show/:tvdbId` (or `tmdb:<id>`) | user (not kids) | `ArrShowDetail` – seasons with episodes and per-episode status |
| GET | `/api/arr/requests?mine=1&status=pending,approved` | user | `ArrRequest[]`; non-admins always get their own |
| POST | `/api/arr/requests` | user (not kids) | `{ kind: "movie", tmdbId }` · `{ kind: "show", tvdbId, seasons: number[] \| "all" \| "future" }` · `{ kind: "episodes", tvdbId, episodes: {season, episode}[] }` → `ArrRequest`. Admins (or everyone with `requestsAutoApprove: "everyone"`) are approved and sent at once; others get `pending`. `requestsEnabled: false` → 403 for non-admins |
| POST | `/api/arr/requests/:id/approve` · `/decline` | admin | decline takes `{ message? }` → `ArrRequest` (approve also retries `failed`) |
| DELETE | `/api/arr/requests/:id` | owner (pending only) / admin | |
| GET | `/api/arr/queue` | user (not kids) | `{ items: QueueItem[], errors: {kind,error}[] }` |
| DELETE | `/api/arr/queue/:kind/:id?blocklist=1` | admin | removes from the download client (+ blocklists the release) |
| GET | `/api/arr/image/:kind/:id/:type.jpg` | public | Sonarr/Radarr artwork (`poster`, `fanart`, `banner`), cached 7 days in `<data>/arr-images` |
| GET | `/api/arr/image/remote/:b64url.jpg` | public | posters of lookup results not in Sonarr/Radarr yet; only `image.tmdb.org`, `artworks.thetvdb.com`, `thetvdb.com`, `assets.fanart.tv`, `m.media-amazon.com` |

```ts
SearchStatus = "available" | "requested" | "downloading" | "missing" | "notRequested"
ArrMovie = { tmdbId, imdbId, title, year, overview, runtime /* s */, officialRating, posterUrl, fanartUrl, inCinemas, digitalRelease,
  status: SearchStatus, libraryItemId: string | null, radarrId: number | null, requestId: string | null }
ArrShow = { tvdbId, tmdbId, imdbId, title, year, overview, network, officialRating, seasonCount, showStatus, posterUrl, fanartUrl,
  status: SearchStatus, libraryItemId, sonarrId, requestId, episodeFileCount, episodeCount }
ArrShowDetail = { tvdbId, tmdbId, title, year, overview, network, officialRating, showStatus, posterUrl, fanartUrl, sonarrId, monitored,
  libraryItemId, requestId, episodesSource: "sonarr" | "tmdb" | "none", missingCount,
  seasons: { seasonNumber, title, monitored, episodeCount, availableCount, missingCount, episodes: ArrEpisode[] }[] }
ArrEpisode = { season, episode, title, overview, airDateUtc, libraryItemId, inLibrary, episodeId /* Sonarr */, monitored, hasFile,
  progress: number | null, status: "available" | "downloading" | "queued" | "missing" | "upcoming" | "unmonitored" }
ArrRequest = { id, kind: "movie" | "show" | "episodes", userId, username, tmdbId, tvdbId, seasons, episodes, title, year, posterUrl,
  status: "pending" | "approved" | "declined" | "done" | "failed", createdAt, decidedBy, decidedAt, message, summary /* "Sesong 1", "2 episoder" … */ }
QueueItem = { id, kind: "sonarr" | "radarr", title, subtitle /* "S2 · E3 – Tittel" */, posterUrl, progress /* 0–1 */, size, sizeLeft,
  timeLeft /* s */, eta, status: "downloading" | "queued" | "paused" | "importing" | "completed" | "warning" | "failed", statusText,
  quality /* "WEBDL-1080p" */, requestedBy, releaseTitle, downloadClient }
```

**Calendar items from Sonarr/Radarr** (same `days` as before; ItemSummary-shaped defaults such as `userData` are filled in so older clients
keep working): `{ id: "sonarr:ep:<id>" | "radarr:movie:<id>:<releaseKind>", source, type: "episode" | "movie", title, showTitle, showId
/* library show */, seasonNumber, episodeNumber, airDateUtc, premiereDate, posterUrl, officialRating /* certification */, hasFile, monitored,
libraryItemId, premiere /* episode 1 / cinema release */, downloadState: "queued" | "downloading" | "missing" | "available" | "upcoming",
progress, tvdbId | tmdbId, releaseKind?: "cinema" | "digital" | "physical" }`. Items already in the library are linked by tvdb/tmdb/imdb id
+ season/episode number and are **not duplicated**: the library item gets `airDateUtc`, `downloadState`, `sonarrId`, `libraryItemId`
instead. Episodes are grouped by Sonarr's `airDate`, Radarr releases by the date of each release. `scope=mine` keeps shows the user has
watched / marked as favourite / requested, and movies the user requested. Sonarr/Radarr calendars are cached 60 s; errors are ignored
(the library days are returned).

Queue watcher: while the queue is non-empty it is polled every 60 s; an entry that leaves the queue (or turns `completed`) starts a library
scan of the matching builtin libraries (shows for Sonarr, movies for Radarr) or `POST /Library/Refresh` in Jellyfin mode, and marks
approved requests for that title `done`. Removing an item with `DELETE /api/arr/queue/…` does not count as finished.

Sonarr/Radarr v3 endpoints used (`X-Api-Key` header, 10 s timeout): `GET /api/v3/system/status`, `/qualityprofile`, `/rootfolder`,
`/languageprofile` (Sonarr v3; skipped when 404), `GET /api/v3/calendar?start&end&unmonitored=true[&includeSeries=true&includeEpisodeFile=true]`,
`GET /api/v3/series`, `GET /api/v3/series/{id}`, `PUT /api/v3/series/{id}`, `POST /api/v3/series`, `GET /api/v3/series/lookup?term=`
(`tvdb:<id>` / `tmdb:<id>`), `GET /api/v3/episode?seriesId=`, `PUT /api/v3/episode/monitor`, `GET /api/v3/movie`, `PUT /api/v3/movie/{id}`,
`POST /api/v3/movie`, `GET /api/v3/movie/lookup?term=` (`tmdb:<id>`), `POST /api/v3/command` (`MoviesSearch {movieIds}`, `SeriesSearch
{seriesId}`, `SeasonSearch {seriesId, seasonNumber}`, `EpisodeSearch {episodeIds}`), `GET /api/v3/queue?page=1&pageSize=250&includeSeries=true&includeEpisode=true`
/ `&includeMovie=true`, `DELETE /api/v3/queue/{id}?removeFromClient=true&blocklist=`, `GET /api/v3/mediacover/{id}/{file}`.
Table `arr_requests (id, user_id, kind, payload JSON, status, created, decided_by, decided_at, message)`.

## Profiler – «Hvem ser på?» (docs/PROFILES.md)

`users` gets `profile_avatar` (JSON), `is_kid`, `max_rating`, `pin_hash` (scrypt), `in_household` (default 1); `tokens` gets
`household_device` (NULL = default: on for `tvos`/`androidtv`/`tv`/`googletv`/`firetv` tokens of an administrator). Columns are added at
start (`server/src/profiles/schema.ts`). `User` (`/api/me`, `/api/users`, `AuthResponse.user`) also has
`avatar: { kind: "emoji", value, bg } | null`, `isKid`, `maxRating` (kids default `"7"`), `hasPin`, `inHousehold`.
`GET /api/system/info` → `profiles: { enabled: true }`.

| Method | Path | Auth | |
|---|---|---|---|
| GET | `/api/profiles` | token on a household device (else 403) | `{ id, name, avatarUrl, avatar, isKid, hasPin, isAdmin, active }[]` (active household users) |
| POST | `/api/profiles/:id/switch` | household device | `{ pin? }` → `AuthResponse` – a new token for the same device (name/type, `household_device=1`), the old token stops working. Wrong PIN → `401 { error: "pin", message, attemptsLeft }`; the 5th failure also carries `retryAfter: 60`; while locked (60 s, per profile and device) → `429 { error: "locked", message, retryAfter }`. Switching to the current profile needs no PIN |
| POST | `/api/profiles` | admin | `{ name, avatar?, isKid?, maxRating?, pin? }` → `User` (household profile without password) |
| PATCH | `/api/profiles/:id` | admin; the user self for `avatar` / `pin` | `{ name?, avatar?, isKid?, maxRating?, pin? /* null removes */, inHousehold? }` → `User` |
| DELETE | `/api/profiles/:id` | admin (not self) | |
| GET | `/api/me/device` | user | `{ householdDevice, canChange /* admin */, explicit, deviceName, deviceType }` |
| PATCH | `/api/me/device` | admin | `{ householdDevice: boolean }` («Del enheten med husstanden») |

**Kids filter** (`server/src/profiles/hooks.ts`, both engines): every JSON response to a kid profile drops items rated above `maxRating`
(lists, home, search, calendar incl. Sonarr/Radarr items, people, similar, children, nested `nextUp` …; `total` of `/api/items` is
adjusted); unknown ratings are hidden; episodes/seasons without their own rating use the show's. `GET /api/items/:id` (+ `/children`,
`/similar`), `POST /api/items/:id/playback`, `/played`, `/favorite` and `POST /api/downloads` for such an item → `403 { error: "Ikke
tilgjengelig for denne profilen" }`. Rating ages: A/G/TV-Y/TV-G = 0, TV-Y7 = 7, 9/PG/TV-PG = 9, 12/PG-13/TV-14 = 12, 15, 16/R = 16,
18/NC-17/TV-MA = 18 (country prefixes like `NO-12`, `US:PG-13`, `FSK 12` are understood). Kids get 403 on `/api/arr/*` (except images)
and can't create requests. Jellyfin mode: the profile's hidden Jellyfin user gets `Policy.MaxParentalRating = <age>` and
`BlockUnratedItems` (Movie, Trailer, Series, Other, ChannelContent, LiveTvProgram) on create/edit/switch and the kid's first request.

