# Skjold for Apple-plattformer

Native SwiftUI-klient for Skjold på **iPhone, iPad, Mac og Apple TV**. Én felles kodebase i
`Shared/`, tre app-targets generert med [XcodeGen](https://github.com/yonaskolb/XcodeGen).

| Target | Plattform | Minimum | Bundle id |
|---|---|---|---|
| `SkjoldiOS` | iPhone + iPad | iOS/iPadOS 17 | `no.kristo.skjold.media.app` |
| `SkjoldTV` | Apple TV | tvOS 17 | `no.kristo.skjold.media.app` (samme som iOS – universelt kjøp) |
| `SkjoldMac` | Mac (native, ikke Catalyst) | macOS 14 | `no.kristo.skjold.media.mac` |

Liquid Glass (`glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass/.glassProminent)`) brukes på
iOS/macOS/tvOS 26 når prosjektet bygges med Xcode 26 (`#if compiler(>=6.2)` + `#available`); ellers faller
alt tilbake til systemmaterialer (`.ultraThinMaterial`) og `bordered`-knapper via `View.skjoldGlass()`.

### Liquid Glass – hvor det brukes
Bygg med **Xcode 26** for å få Liquid Glass på iOS/iPadOS/macOS/tvOS 26 (eldre OS får materialer som reserve).

| Område | Hva som skjer |
|---|---|
| **Tab bar (iPhone)** | Flytende glass-tabbar med egen glass-søkeknapp (`role: .search`), krymper når du scroller (`tabBarMinimizeBehavior`) |
| **Sidepanel (iPad)** | `sidebarAdaptable` med seksjonen «Bibliotek», Innstillinger kun i sidepanelet, logo og servernavn i toppen |
| **Sidepanel (Mac)** | Flytende glass-sidepanel med samme topptekst; verktøylinjen er gjennomsiktig over plakatbildene |
| **Plakatbilder** | Hero og bakgrunnsbilder fortsetter speilet og uskarpt under sidepanel og verktøylinjer (`backgroundExtensionEffect`) |
| **Scrolling** | Mykt glass-fall under navigasjonslinjen (`scrollEdgeEffectStyle(.soft)`) |
| **Knapper** | Spill av = `glassProminent` i gult; sett/favoritt/last ned/mer = runde glassknapper som smelter sammen (`GlassEffectContainer`) |
| **Filtre** | Sjangerbrikker er interaktivt glass, valgt brikke er gul-tonet glass |
| **Merker** | Alder/4K/HDR-merker og «usett»-tall er glasskapsler |
| **Spiller** | Systemkontroller er glass; alternativ-arket er et glass-ark; på Mac morfer «Hopp over intro» til «Neste episode»-kortet |

## Kom i gang

```sh
brew install xcodegen
cd apps/apple
xcodegen            # lager Skjold.xcodeproj + Generated/*.plist
open Skjold.xcodeproj
```

* **Krav:** Xcode 16 eller nyere (Xcode 26 for Liquid Glass). Swift 5-språkmodus med
  `SWIFT_STRICT_CONCURRENCY = minimal` (se `project.yml`) – koden er skrevet MainActor-korrekt, så du kan
  slå på Swift 6 / `complete` når du vil ha de strenge diagnosene.
* **Signering:** velg ditt team under *Signing & Capabilities* for hvert target (eller sett
  `DEVELOPMENT_TEAM` i `project.yml` og kjør `xcodegen` på nytt). Simulatorer krever ingen signering.
  macOS-appen er sandkasset med `network.client`.
* **Kjør:**
  * iPhone/iPad: velg skjemaet `SkjoldiOS` og en simulator eller enhet.
  * Apple TV: skjemaet `SkjoldTV` og en Apple TV-simulator / enhet.
  * Mac: skjemaet `SkjoldMac` → *My Mac*.
* **Ikoner:** `Resources/Assets.xcassets/AppIcon` (iOS 1024 + macOS-størrelser) og
  `Resources/TVAssets.xcassets/App Icon & Top Shelf Image` (lagdelt tvOS-ikon med parallakse + Top Shelf, bare i
  `SkjoldTV`). Alt lages fra Skjold-merket med `python3 tools/make_icons.py` (Pillow + numpy), som også sjekker mål,
  alfa og `Contents.json`. Endre skriptet, ikke PNG-ene.
* Serveren nås over `http://` på LAN (`NSAllowsArbitraryLoads` + `NSAllowsLocalNetworking`).
  Første gang ber iOS om tilgang til lokalt nettverk (`NSLocalNetworkUsageDescription`).
  Bonjour-søk etter `_skjold._tcp` er valgfritt – adressen kan alltid skrives inn manuelt
  (`192.168.1.10` → `http://192.168.1.10:7979`; et vertsnavn uten skjema → `https://`).

## Struktur

```
Shared/
  App/          SkjoldApp (@main, scener), AppModel (@Observable), RootView, MainView (faner/sidepanel)
  Models/       Codable-modeller som speiler docs/API.md (tolerant dekoding), formatering, språkkoder
  Networking/   APIClient (async/await, Bearer, token-URLer), endepunkter, Keychain, NetworkMonitor,
                Bonjour (ServerBrowser), ProgressQueue (offline fremdrift)
  Design/       Tema/tokens, glass-modifikatorer, ImagePipeline (minne + disk), kort, hyller
  Screens/      Koble til, logg inn/oppsett, Hjem, Bibliotek, Detalj (+ admin-ark), Person, Søk,
                Nedlastinger, Innstillinger
  Player/       PlayerController (felles logikk), AVPlayerViewController (iOS/tvOS), AVPlayerView (macOS),
                WebVTT-parser, undertekst-overlay, lyd/undertekst/kvalitet-valg, undertekstsøk
  Downloads/    DownloadManager (bakgrunns-URLSession), offline-modeller
```

## Hva er implementert

* **Tilkobling:** serveradresse (normalisering, standardport 7979), Bonjour-funn, `GET /api/system/info`,
  innlogging og førstegangsoppsett (`/api/setup`), token i Keychain per server, bufret bruker for
  offline-oppstart, automatisk utlogging ved 401.
* **Navigasjon:** iOS 18+ `TabView` med `Tab`-API og `.sidebarAdaptable` (sidepanel på iPad), fallback til
  `tabItem` på iOS 17; tvOS topp-fanelinje; macOS `NavigationSplitView` med sidepanel + egen
  Innstillinger-scene (⌘,). Én `NavigationStack` per fane med typede ruter.
* **Hjem:** hero-karusell (bakgrunn, logo, vurdering/år/sjanger-piller, «Spill av»/«Mer info», paging,
  auto-bytte på iOS/macOS), hyller: Fortsett å se (16:9 + fremdrift), Neste episode, Nylig lagt til –
  Filmer/Serier og anbefalingsrader. Kontekstmeny på kort (spill av, fra start, sett/usett, favoritt).
* **Bibliotek:** adaptivt `LazyVGrid` med plakater, sjangerfilter, Usett, Favoritter, sortering
  (tittel/år/lagt til/vurdering/sist sett/tilfeldig, stigende/synkende), uendelig scrolling.
* **Detalj:** bakgrunn med parallakse/stretch, logo, metadata-linje med 4K/HD/HDR10/Dolby Vision/5.1/Atmos,
  Spill av/Fortsett (med fremdrift), sett, favoritt, nedlasting, trailer, «…»-meny.
  Sesongvelger + episodeliste (iOS/macOS) eller episodehylle (tvOS), rollebesetning → personside,
  «Mer som dette», informasjon (fil, lyd, undertekster, studio …).
  **Admin:** Rett treff (TMDB-søk → `POST identify`), Rediger metadata (`PATCH`, låste felt),
  Oppdater metadata, Rediger intro/rulletekst (`PUT segments`), Finn intro automatisk.
* **Søk:** `.searchable` med debounce, seksjoner Filmer/Serier/Episoder/Personer, sjangerfliser.
* **Apple TV (Silo-inspirert, `Screens/TVScreens.swift`):** eget toppfelt (merke + ordmerke, sentrert glasskapsel
  Hjem / Filmer / Serier / For deg / Kalender med lys pille, søk og avatar), helskjerms hero som følger kortet i
  fokus (logo, metalinje med TMDB-chip og «igjen», handling, «Medvirkende», kvalitetspiller), detaljside med
  VERSJON / LYD / UNDERTEKSTER-linje, hvit «Spill av»-kapsel og runde glassknapper, sesongpiller, episodehylle
  og «Manglende episoder», egen kalender. Menu-knappen på en faneside flytter fokus til toppfeltet.
* **Sonarr/Radarr (docs/ARR.md, `Screens/ArrViews.swift`):** vises bare når `/api/system/info` har `arr`.
  Kalenderen viser klokkeslett-pille, PREMIERE og status («Kommer», «Lastes ned 42 %»); oppføringer utenfor
  biblioteket åpner «Last ned» / «Be om». Søket får «Ikke i biblioteket» (film → forespørsel, serie → ark med
  sesonger og «Alle / Kun nye»), seriesider «Manglende episoder», Nedlastinger «På denne enheten / På serveren»
  (kø med fremdrift + «Mine forespørsler»).
* **Profiler – «Hvem ser på?» (docs/PROFILES.md, `Screens/ProfilePickerView.swift`):** vises etter innlogging
  på husstandsenheter og fra avataren / «Bytt profil». Runde avatarer (bilde eller emoji på farge), «BARN»,
  PIN-tastatur, «Legg til profil» for admin, «Bytt server» / «Logg ut». Bytte gir nytt token i Keychain og
  laster alt på nytt.
* **Avspilling:** `POST /api/items/:id/playback` med enhetsprofil (`ios`/`tvos`/`macos`, mp4/m4v/mov,
  h264/hevc + av1 ved maskinvarestøtte, aac/ac3/eac3/mp3/flac/alac, HDR via
  `AVPlayer.eligibleForHDRPlayback`). Kvalitet fra preferansene: `qualityCellular` på mobilnett
  (`NWPath.isExpensive`) eller når serveren melder `isRemote`, ellers `qualityWifi`.
  * iOS/tvOS: modal `AVPlayerViewController` (PiP, AirPlay, Siri Remote). **«Hopp over intro»** /
    «Hopp over sammendrag» og **«Neste episode (10)»** + «Se rulletekst» som `contextualActions`, styrt av
    en periodisk tidsobservatør. Automatisk hopp hvis `autoSkipIntro`. Nedtelling og autoavspilling hvis
    `autoPlayNext`.
  * Menyene **Undertekster** (inkl. forskyvning ±0,1/±1 s, nullstill, lagre på serveren), **Lyd** og
    **Kvalitet** via `transportBarCustomMenuItems` på tvOS. På iOS brukes samme egenskap hvis
    systemet eksponerer den (sjekkes med `responds(to:)`), ellers vises en kontekstknapp
    «Lyd og undertekster» når avspillingen er pauset som åpner et SwiftUI-ark (med «Søk etter undertekster»).
  * macOS: eget vindu (`WindowGroup(for: PlayRequest.self)`) med `AVPlayerView` og SwiftUI-overlegg:
    hopp-over-pille, neste-episode-kort med nedtelling, popover for lyd/undertekster/kvalitet.
  * **Undertekster:** side-lastet WebVTT lastes ned, parses (`WebVTTParser`) og tegnes i et eget overlegg
    (`contentOverlayView` på iOS/tvOS) i systemteksting-stil. Bildebaserte undertekster ber serveren
    brenne inn (`burnSubtitles`), og `subtitleBurnedIn` respekteres. Automatisk valg følger
    `subtitleMode` (av/auto/alltid/kun tvungne) og språkpreferansene.
  * Bytte av lyd/kvalitet/innbrent undertekst ber om ny avspilling fra gjeldende posisjon.
    `DELETE /api/hls/:sessionId` ved lukking/bytte.
  * Fremdrift: `start`, hvert 10. sekund, ved pause og `stop`. Feilede rapporter (offline) lagres og sendes
    når nettet er tilbake.
* **Nedlastinger (iOS/iPadOS/macOS):** kvalitetsvalg, `POST /api/downloads` (film, episode, sesong eller hel
  serie), polling av jobben til `ready`, bakgrunns-`URLSession` for `/api/downloads/:id/file`
  (fortsetter når appen er i bakgrunnen; iOS vekker appen via `handleEventsForBackgroundURLSession`).
  Lagres i *Application Support/Skjold/Downloads/<jobb>* med `item.json`, bilder og `.vtt`-undertekster
  (ekskludert fra iCloud-backup). Lokal fil spilles alltid når den finnes (også neste nedlastede episode).
  Liste gruppert per serie med lagringsbruk og ledig plass, sletting, ny prøve ved feil.
* **Innstillinger:** kvalitet Wi‑Fi/mobildata (hjemme/internett på Mac/TV), lydspråk, undertekstmodus og
  -språk, hopp over intro, autoavspilling, nedlasting over mobildata, utseende (mørkt/lyst/system),
  konto (endre passord, påloggede enheter, logg ut), server (bytt, admin i nettleser), bildebuffer.
* **AirPlay (iPhone/iPad/Mac):** ekstern avspilling er på; mens AirPlay er aktiv hentes strømmen som HLS med
  undertekstene inne i strømmen (`castTarget: "airplay"`, `subtitleDelivery: "hls"`) og vårt eget undertekstlag skjules.
  Spilleren viser «Spilles på …» (bilde, stort AirPlay-symbol, kontrollene virker), neste episode fortsetter på TV-en.
  Låseskjerm/Kontrollsenter via `MPNowPlayingInfoCenter`/`MPRemoteCommandCenter` (spill/pause, ±10/30 s, neste
  episode, tidslinje).
* **Chromecast (iPhone/iPad):** Google Cast iOS Sender SDK via Swift Package Manager
  (`https://github.com/SRGSSR/google-cast-sdk` 4.8.6 – Googles offisielle dynamiske xcframework som binærmål, kun
  iOS-målet). Default Media Receiver (CC1AD845). Cast-knapp i spilleren, i toppfeltet og på detaljsiden. En serie legges
  i kø (resten av sesongen + neste sesong) så TV-en fortsetter selv; WebVTT som sidecar-spor; mini-kontroller over
  fanelinjen og utvidet kontroller (tidslinje, ±10 s, undertekst/lyd, «Neste episode», volum, «Stopp casting»).
  Telefonen rapporterer fremdrift hvert 10. sekund; spiller telefonen når casting starter, tar TV-en over på samme sted,
  og når casting slutter tilbys «Fortsett på telefonen». All Cast-kode ligger bak `#if os(iOS)` / `#if canImport(GoogleCast)`.

## Kjente begrensninger / ikke implementert

* Serveradministrasjon (biblioteker, brukere, nøkler, fjerntilgang) gjøres i webklienten – appen lenker dit.
* Ingen A–Å-indeks i biblioteket, ingen trickplay-forhåndsvisning (`trickplayUrl` er reservert).
* Undertekstsøk på nett finnes ikke på tvOS (krever tastatur), kun på iOS/macOS.
* På iOS og tvOS brukes `AVPlayerViewController` som underklasse kun for `viewDidLoad`/`viewDidDisappear`
  (Apple fraråder underklassing, men det er utbredt praksis); bytt til en container om det skaper problemer.
* macOS gjenoppretter åpne spillervinduer ved relansering (state restoration for `WindowGroup(for:)`).
