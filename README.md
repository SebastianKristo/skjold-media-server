# Skjold – din egen medieserver

Skjold er en selvhostet medieserver for filmer og serier, med klienter for **web, iPhone, iPad, Mac,
Apple TV, Android-mobil/nettbrett og Android TV**. Designet tar inspirasjon fra Apples Human Interface
Guidelines og nettleseropplevelsen i Plex, Jellyfin og Silo – med eget, originalt uttrykk.

| | |
|---|---|
| `server/` | Medieserveren (Node.js/TypeScript, Fastify, SQLite, ffmpeg) |
| `web/` | Webklienten (React + Vite) – serveres av serveren på `/` |
| `apps/apple/` | SwiftUI-app for iOS, iPadOS, macOS og tvOS |
| `apps/android/` | Kotlin/Compose-app for mobil, nettbrett og Android TV |
| `docs/API.md` | REST-API-et alle klientene bruker |
| `docs/DESIGN.md` | Felles designspråk |
| `docs/CLOUDFLARE.md` | Tilgang utenfor hjemmet via Cloudflare Tunnel |

## Funksjoner

**Bibliotek og metadata**
* Skanner mapper for filmer og serier (Plex/Jellyfin-navngiving: `Film (2019)/Film (2019).mkv`,
  `Serie/Season 01/Serie - S01E02.mkv`, scene-navn som `Serie.S01E02.1080p.WEB-DL.mkv`, `1x02`, flere episoder per fil, spesialepisoder).
* ID-tagger i mappenavn gir 100 % treff: `Kon-Tiki (2012) [tmdbid-87818]`, `{imdb-tt0133093}`, `[tvdbid-121361]`.
* Metadata fra TMDB på norsk (med engelsk reserve): beskrivelse, sjangere, aldersgrense, rating, studio,
  logo, plakat, bakgrunn, episodebilder, skuespillere og crew med bilder og biografi, trailer.
* **Fiks treff**: søk på tittel/år, lim inn TMDB-/IMDb-lenke eller ID og velg riktig film/serie.
* **Rediger metadata** manuelt – endrede felt låses og overskrives ikke ved neste oppdatering.
* Lokale bilder (`poster.jpg`, `fanart.jpg`, `logo.png`, `season01-poster.jpg`) brukes automatisk.
* Filsystemovervåking og periodisk skanning.

**Oppdagelse**
* *Fortsett å se*, *Neste episode*, *Nylig lagt til*, *Fordi du så …*, sjangerrader, *Høyest rangert*, favoritter.
* Sett/ikke sett, favoritter, filtrering (sjanger, usett, favoritter), sortering, A–Å, søk (filmer, serier, episoder, personer).

**Avspilling**
* Direkteavspilling når enheten støtter formatet, ellers remux eller transkoding til HLS – med søking hvor som helst
  i filmen (koderen startes på nytt ved riktig segment).
* Støtter i praksis alle kodeker ffmpeg kan lese (H.264, HEVC, AV1, VP9, MPEG-2, VC-1 … / AAC, AC3, E-AC3, DTS, TrueHD, FLAC, Opus …).
* HDR → SDR tonemapping, maskinvarekoding (VAAPI, Intel QSV, NVIDIA NVENC, VideoToolbox).
* Kvalitetsvalg 1080p/720p/480p/360p for å spare data – egne standarder for **Wi-Fi** og **mobildata**.
* **Hopp over intro** og **rulletekst / neste episode**: finnes automatisk ved å sammenligne lyd-fingeravtrykk
  (Chromaprint) mellom episodene i en sesong – samme teknikk som Jellyfins intro-skipper – pluss kapittelnavn.
  Kan korrigeres manuelt.
* Valg av lydspor etter foretrukket språk.

**Undertekster**
* Innebygde (SRT/ASS/PGS …) og eksterne filer (`Film.no.srt`, `Film.en.forced.srt`, `Subs/`-mappe), automatisk tegnsett (UTF-8 / Windows-1252).
* Automatisk valg etter foretrukket språk og modus (av / auto / alltid / kun tvungne).
* Søk og last ned fra **OpenSubtitles** (med filhash for eksakt treff), eller last opp egne.
* **Juster forsinkelse** (±0,1 s / ±1 s) og **rediger tekst og tider** i en innebygd editor for å rette feil – originalen beholdes.
* Bildebaserte undertekster (PGS/VobSub) brennes inn ved behov.

**Offline og fjerntilgang**
* Last ned filmer, episoder, hele sesonger eller serier til mobil/nettbrett/Mac – konverteres på serveren til valgt kvalitet.
* Cloudflare Tunnel for sikker tilgang utenfor hjemmet uten åpne porter.
* Flere brukere med egne visningslogger og innstillinger.

## Kom i gang (Docker – anbefalt)

```bash
cp .env.example .env
```
Rediger `.env` (mapper til filmer/serier og TMDB-nøkkel), og start:
```bash
docker compose up -d --build
```
Åpne <http://serverens-ip:7979>, opprett administratorkonto, og biblioteket skannes automatisk.
Med Cloudflare Tunnel: se [docs/CLOUDFLARE.md](docs/CLOUDFLARE.md).

## Kom i gang (uten Docker)

Krever Node.js 22.13+ og ffmpeg (med chromaprint) i `PATH`.
```bash
cd web && npm install && npm run build && cd ..
```
```bash
cd server && npm install && npm run build && npm start
```

Miljøvariabler (valgfrie): `SKJOLD_PORT` (7979), `SKJOLD_DATA_DIR` (`./data`), `TMDB_API_KEY`,
`OPENSUBTITLES_API_KEY`, `SKJOLD_LIBRARIES="movies:Filmer:/sti;shows:Serier:/sti"`, `SKJOLD_HWACCEL`,
`SKJOLD_FFMPEG`, `SKJOLD_FFPROBE`, `SKJOLD_SCAN_INTERVAL_HOURS` (6), `SKJOLD_WATCH_FS` (1).

## Utvikling
```bash
cd server && npm run dev
```
```bash
cd web && npm run dev
```
Webklienten på <http://localhost:5173> proxyer `/api` til serveren. Tester: `cd server && npm test`.

Apper: se [apps/apple/README.md](apps/apple/README.md) og [apps/android/README.md](apps/android/README.md).

## Status / veikart
Dette er første versjon. Kjente begrensninger og neste steg:
* Remux (videokopi) bruker like lange segmenter i spillelisten; filer med svært lange keyframe-intervaller kan gi
  litt unøyaktig søking. Neste steg: les keyframe-posisjoner og lag eksakte spillelister.
* Trickplay (forhåndsvisningsbilder i tidslinjen), SyncPlay, musikk og live-TV er ikke laget ennå.
* Flere undertekstleverandører (Podnapisi, Subdl) kan legges til i `server/src/subtitles/`.
