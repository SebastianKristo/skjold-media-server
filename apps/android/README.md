# Skjold for Android & Android TV

Native clients for the Skjold media server: a phone/tablet app (Jetpack Compose,
Material 3 building blocks with the Skjold "glass" design) and an Android TV app (Compose for TV).
Both talk to the REST API in [`docs/API.md`](../../docs/API.md) and follow
[`docs/DESIGN.md`](../../docs/DESIGN.md). The UI is in Norwegian (bokmål).

## Modules

| Module | What it contains |
|---|---|
| `:core` | kotlinx.serialization models (mirror API.md, `ignoreUnknownKeys` + defaults everywhere), Retrofit/OkHttp client, session (server URL + token) in DataStore, `MediaUrls` (absolute URLs with `token=`), `SkjoldRepository`, offline downloads (WorkManager), offline progress queue, connectivity (metered/cellular detection), shared `AsyncViewModel`, base `SkjoldApplication` (Coil image loader on the shared OkHttp client). |
| `:player` | Media3 ExoPlayer wrapper `PlayerController` + `PlayerViewModel`: `/playback` negotiation with a `DeviceProfile` built from `MediaCodecList`, HLS, side-loaded WebVTT subtitles, audio / subtitle / quality switching, subtitle offset, burned-in image subtitles, progress reporting every 10 s, intro/recap skip, next-episode countdown during credits, auto-skip / autoplay prefs, direct-play → transcode fallback on decoder errors. `PlayerSurface` = Compose wrapper around `PlayerView` (controller disabled). |
| `:app` | Phone & tablet app (`no.skjold.app`). |
| `:tv` | Android TV app (`no.skjold.tv`), leanback launcher + banner. |

Toolchain: AGP 8.7.3, Kotlin 2.1.0 (+ Compose compiler plugin), Gradle wrapper 8.14, compileSdk/targetSdk 35,
minSdk 26, Compose BOM 2024.12.01, Media3 1.5.1, tv-material 1.0.0, Coil 3.0.4, Retrofit 2.11 + OkHttp 4.12.
Versions live in `gradle/libs.versions.toml`.

## Open / build

1. Android Studio Ladybug (2024.2) or newer → *Open* → select `apps/android`.
   Studio writes `local.properties` with `sdk.dir` and offers to install SDK Platform 35 / Build-Tools.
2. Command line (JDK 17+ and an Android SDK with `platforms;android-35` + `build-tools;35.0.0`):

```bash
cd apps/android
echo "sdk.dir=$HOME/Android/Sdk" > local.properties   # or export ANDROID_HOME
./gradlew :app:assembleDebug :tv:assembleDebug
# APKs:
#   app/build/outputs/apk/debug/app-debug.apk
#   tv/build/outputs/apk/debug/tv-debug.apk
```

Release builds (`assembleRelease`) are signed with the debug key so they install directly; configure your
own `signingConfig` before publishing anywhere.

## Install

**Phone / tablet** (USB debugging or wireless debugging on):
```bash
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

**Android TV / Google TV**: enable *Developer options* (Settings → System → About → press *Android TV OS build*
7×) and *Network/USB debugging*, then:
```bash
adb connect <tv-ip>:5555
adb install -r tv/build/outputs/apk/debug/tv-debug.apk
```
The app appears in the launcher with the Skjold banner (`LEANBACK_LAUNCHER`). Sideloading the APK with a file
manager also works.

On first start enter the server address – `192.168.1.10`, `nas.local:7979` or `https://media.example.com`
(without scheme the app tries `http://host:7979`, then https). If the server reports `setupRequired`, the app
shows the first-run setup (admin account, server name, optional TMDB key). Cleartext HTTP is allowed because
most self-hosted servers run plain HTTP on the LAN.

## What is implemented

### Phone / tablet (`:app`)
* Connect → login, first-run setup, logout, change server, switch to the server's remote address; 401 → login.
* Adaptive navigation: `NavigationSuiteScaffold` (bottom bar on phones, navigation rail on tablets),
  tabs Hjem / Filmer / Serier / Søk / Nedlastinger, settings from the header. 24 dp gutters on tablets.
* **Home**: auto-advancing hero pager (backdrop, logo or title, rating/year/genre pills, *Spill av* / *Mer info*),
  shelves *Fortsett å se* (16:9 with progress, tap = resume, long press = detail), *Neste episode*,
  *Nylig lagt til – Filmer/Serier*, server recommendation rows; quietly refreshes when returning from the player.
* **Movies / Shows**: poster grid with paging, sort menu (title, added, year, rating, last watched, random),
  chips for unwatched / favourites / genres. Genre tiles in Search open a filtered grid.
* **Detail**: backdrop fading into a blurred backdrop background (blur on API 31+), logo/title, metadata line with
  4K/HD/HDR/Dolby Vision/Dolby/5.1/CC badges, Play/Resume (with progress, show → next-up episode), watched,
  favourite, download (quality chooser, progress ring, delete), trailer (opens YouTube), overview/tagline/director,
  season chips + episode list (thumb, number, runtime, overview, progress, watched toggle, offline badge),
  cast & crew row → person screen, info table, *Mer som dette*.
  Overflow menu: mark watched, download season, and for admins *Korriger treff* (TMDB search dialog → identify),
  *Oppdater metadata*, *Rediger intro/rulletekst* (edit/add/remove segments, PUT), *Finn intro og rulletekst*.
* **Person**: portrait, facts, biography, filmography grid (with role).
* **Search**: debounced instant search, sections Filmer / Serier / Episoder / Personer; genre browser when empty.
* **Downloads**: grouped (movies, then per show), storage used, status (queued / server preparing x % /
  downloading x of y / ready / failed + retry), delete, plays offline (local file + local subtitles).
* **Settings**: quality on Wi-Fi / mobile data, subtitle language & mode, audio language, auto-skip intro,
  autoplay next (all synced via `PATCH /api/me/preferences`), theme (dark default / light / system),
  storage + delete all downloads, account (change password, devices, logout), server info/version, admin hint +
  open web UI.
* **Player**: landscape + immersive, screen kept on, custom Compose controls over `PlayerView`
  (tap to show/hide, double-tap ±10 s, scrubber, ±10 s, play/pause), side panels for audio, subtitles (incl.
  *Søk etter undertekster…* via the server's providers, offset ±0,1 s / ±1 s) and quality (Auto/Original/1080p/…,
  shows direct/remux/transcode + server transcode reasons). *Hopp over intro* pill, next-episode card with
  10 s countdown during credits (*Spill nå* / *Se rulletekst*), pauses when the app goes to the background.
* **Chromecast** (`app/…/cast/`): Media3 `CastPlayer` (`media3-cast`) + Play Services Cast framework, Default Media
  Receiver (`SkjoldCastOptionsProvider`). `MediaRouteButton` in Home, Detail and the player; picking a TV while playing
  hands over at the current position. HLS MediaItems (`application/x-mpegURL`, the server's absolute `castUrl`) with
  MediaMetadata (title, series, season, episode, artwork) and WebVTT `SubtitleConfiguration`s (sent as Cast text
  tracks); a series is queued (rest of the season + next season). Mini-controller above the navigation bar and an
  expanded controller sheet (scrubber, ±10 s, subtitles/audio, *Neste episode*, volume, *Stopp casting*); progress is
  reported for the receiver every 10 s; *Fortsett på telefonen* when casting ends. Android TV has no sender.

* **Kalender** (Home header / profile menu, `GET /api/calendar`): week strip, *Følger / Alle*, day sections with
  time pill, *PREMIERE* and download status (Sonarr/Radarr entries, docs/ARR.md).
* **Søk og last ned** (Search header, profile menu; only when `/api/system/info` has `arr`): Sonarr/Radarr lookup
  with status pills, *Last ned* for movies, request sheet for shows (*Alle / Kun nye / Velg sesonger*, per-episode
  *Last ned*). Show detail lists *Manglende episoder*. Downloads gets the tabs *På denne enheten / På serveren*
  (queue with progress every 5 s, own requests). Admin: *Forespørsler* (approve/decline) under Settings › Administrasjon.
* **Hvem ser på?** (docs/PROFILES.md, only with `profiles.enabled`): start screen on household devices and
  *Bytt profil* from the avatar menu / settings – round avatars, *BARN* badge, *Legg til profil* (admin), PIN pad.
  Switching replaces the stored token. Admins can toggle *Del enheten med husstanden*.
* Skjold brand: gold `#D9A441`, background `#0B0B0C`, Sora + IBM Plex Mono (`res/font`, copied from `brand/`).

### Android TV (`:tv`)
* Connect / login / setup with D-pad friendly text fields.
* *Hvem ser på?* after sign-in / at start (household devices) and from the avatar in the top bar: focus-scaled
  round avatars with a light ring, *BARN* badge, *Legg til profil*, on-screen PIN pad (D-pad or number keys).
* *Kalender* tab: one row of release cards per day, *Følger / Alle*, week switcher.
* Top navigation (Hjem, Filmer, Serier, Kalender, Søk, Innstillinger).
* Home: full-screen backdrop of the focused item, rotating hero with *Spill av* (initial focus) / *Mer info*,
  rows of focusable cards (scale 1.08, amber focus ring, glow).
* Library grids (sort cycling, unwatched filter, paging), search, person page, settings (playback prefs cycle on
  select, logout, change server).
* Detail: backdrop, logo/title, pills, Play/Resume/From start, watched, favourite, season buttons, episode row,
  cast row, similar.
* Player: D-pad controls (◀/▶ seek 10 s when controls are hidden or the scrubber is focused, OK shows controls,
  media keys play/pause/ff/rw/next, Back closes panels → hides controls → exits), track & quality panels, subtitle
  offset. **"Hopp over intro" takes focus automatically when an intro starts**; the next-episode card takes focus
  during credits.

### Offline & networking (`:core`)
* `DownloadManager.download(item, quality)` → `POST /api/downloads` (movie/episode → 1 job; season/show → one
  job per episode). Each job runs a `DownloadWorker` (WorkManager, network constraint, foreground notification
  with progress, `dataSync` FGS type): polls `GET /api/downloads/:id` until `ready`, then saves `item.json`,
  poster/thumb, every text subtitle as `.vtt` and `.srt`, and finally the MP4 with HTTP Range resume.
  Files live in the app's external files dir (`Android/data/no.skjold.app/files/downloads/<itemId>/`).
* Progress reports that fail (offline / 5xx) are queued in `pending_progress.json` and flushed by a WorkManager job
  with a network constraint, when connectivity returns, and on app start. Offline playback also stores the resume
  position locally.
* Default quality = `qualityCellular` when the active network is cellular/metered **or** the server says the
  request came via the internet (`isRemote` from `/api/system/info`), else `qualityWifi`.
* `token=` is appended to media / subtitle / stream URLs (not to `/api/images/*` and `/api/hls/*`, which are public);
  OkHttp additionally sends `Authorization: Bearer` to the server host for every request.

## Not implemented / known limitations
* No MediaSession / background audio / picture-in-picture, no Chromecast.
* Glass surfaces are translucent colours; real backdrop blur (behind bars/sheets) isn't implemented – only the
  detail page uses a blurred artwork background (API 31+).
* Library A–Z fast scroller, trickplay thumbnails and the subtitle cue editor are not implemented.
* Admin features beyond fix match / refresh / segment editing (libraries, users, settings) are left to the web UI.
* The TV app has no offline downloads.
* Built against the API contract only – not yet verified end-to-end against a running server
  (see "Build status" below).

## Build status
The project could not be compiled in the environment it was written in (no Android SDK and no access to
Google's Maven repository). The Gradle wrapper is included; the first build in Android Studio / CI may surface
small compile errors – please report or fix them.
