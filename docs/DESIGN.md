# Skjold design language

Shared by every client (web, Apple, Android). Inspired by Apple's Human Interface Guidelines and
the browsing patterns of modern media servers – original artwork and layout, nothing copied.

## Principles
1. **Content first** – artwork fills the screen; chrome is translucent and recedes.
2. **Depth through material** – blurred "glass" surfaces (Apple: system materials / Liquid Glass on
   iOS 26+, web: `backdrop-filter`, Android: translucent surfaces + blur on API 31+).
3. **One accent colour** – Skjold amber `#FFB340` (dark) / `#E08A00` (light). Used for primary
   buttons, progress bars, focus rings, selected states. Never for large areas.
4. **Dark by default**, light mode supported on phone/web.
5. **Focus is the UI on TV** – focused card scales to 1.08 with soft shadow and lifted parallax;
   everything is reachable with D-pad / Siri Remote.

## Tokens
| token | dark | light |
|---|---|---|
| background | `#0B0B0F` | `#F5F5F7` |
| surface (elevated) | `rgba(28,28,32,0.72)` + blur 30 | `rgba(255,255,255,0.72)` + blur 30 |
| separator | `rgba(255,255,255,0.10)` | `rgba(0,0,0,0.10)` |
| label | `#FFFFFF` | `#1D1D1F` |
| secondary label | `rgba(235,235,245,0.62)` | `rgba(60,60,67,0.62)` |
| accent | `#FFB340` | `#E08A00` |
| played badge / success | `#32D74B` | `#28A745` |

Typography: system font (SF Pro / Roboto Flex / system-ui). Large title 34/700, title 22/700,
headline 17/600, body 17/400, footnote 13/400, caption 12/500 uppercase tracking +0.04em for
metadata pills. Corner radius: cards 12, buttons 12 (capsule for pill buttons), sheets 20.
Spacing scale: 4, 8, 12, 16, 20, 24, 32, 48. Screen side gutter: 16 phone, 24 tablet, 48 desktop, 80 TV.

## Screens (all clients)
* **Home** – full-bleed hero carousel (backdrop + title logo + rating/year/genre pills + "Spill av"
  and "Mer info"), then horizontal shelves: *Fortsett å se* (16:9 thumbs with progress bar),
  *Neste episode*, *Nylig lagt til – Filmer*, *Nylig lagt til – Serier*, recommendation rows
  (*Fordi du så …*, genre rows, *Høyest rangert*).
* **Library** – poster grid (2:3), filter chips (genre, unwatched, favourites), sort menu, A–Z.
* **Detail** – backdrop with gradient fade into background, logo/title, metadata line
  (year · rating · runtime · age rating · 4K/HDR/Dolby badges), Play/Resume (with progress),
  Trailer, Watched toggle, Favourite, Download, "…" menu (Fix match, Edit metadata, Refresh,
  Edit intro/credits, Subtitles). Overview, cast & crew row (circle portraits) → person page,
  seasons segmented picker + episode list (thumb, number, title, runtime, overview, progress), "More like this".
* **Player** – native player where possible (AVPlayerViewController / Media3). Overlays: **"Hopp over intro"**
  pill bottom-right while inside an intro segment (auto-skip optional), **"Neste episode"** card with
  countdown during credits, audio/subtitle picker (language list + "Søk etter undertekster…"), subtitle
  offset ±0.1 s/±1 s, quality picker (Auto/Original/1080p/720p/480p/360p) – defaults from preferences
  depending on Wi-Fi vs. cellular.
* **Search** – instant search with sections Filmer / Serier / Episoder / Personer.
* **Downloads** – list grouped by show, storage used, quality chooser when downloading.
* **Settings** – server, account, playback (quality Wi-Fi / mobile data, subtitle language & mode,
  audio language, auto-skip intro, autoplay next), admin (libraries, users, metadata keys, remote access).

UI language: Norwegian (bokmål) first.
