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
| **Fanelinje (iPhone)** | Som Plex på iPhone: systemets flytende Liquid Glass-fanelinje nederst med Hjem, Filmer, Serier, For deg og Kalender, valgt fane gul (`CompactTabs` i `MainView.swift`). Søk, Cast, favoritter og profilen står oppe til høyre (`Shared/Screens/PhonePlex.swift`) |
| **Fanekapsel (iPad)** | Som Plex på iPad: ingen sidepanel og ingen fanelinje øverst. Hjem, Filmer, Serier, For deg og Kalender i en flytende kapsel nederst (`Shared/App/PadTabs.swift`); Se sammen, Nedlastinger og Innstillinger under profilbildet. Kapselen er borte på detaljsidene |
| **Mac (kopi av web)** | Fanekapselen og «Bland» på biblioteksidene, sorteringsvalgene, de runde knappene på detaljsiden, verktøyene på kortene, søkelisten og menyene er glass |
| **Plakatbilder** | Hero og bakgrunnsbilder fortsetter speilet og uskarpt under sidepanel og verktøylinjer (`backgroundExtensionEffect`) |
| **Scrolling** | Mykt glass-fall under navigasjonslinjen (`scrollEdgeEffectStyle(.soft)`) |
| **Knapper** | Spill av = `glassProminent` i gult; sett/favoritt/last ned/mer = runde glassknapper som smelter sammen (`GlassEffectContainer`) |
| **Filtre** | Sjangerbrikker er interaktivt glass, valgt brikke er gul-tonet glass |
| **Merker** | Alder/4K/HDR-merker og «usett»-tall er glasskapsler |
| **Spiller** | Systemkontroller er glass; alternativ-arket er et glass-ark; på Mac morfer «Hopp over intro» til «Neste episode»-kortet |

### Mac = webklienten i appform

Mac-appen er bygget som en kopi av webklienten (`web/`) i SwiftUI, ikke som en nettvisning (eierens ønske 01.12.2026:
«Mac-appen skal være en kopi av web siden, bare laget i app format og kode»). Alt ligger i `Shared/Mac/`:

| Fil | Hva | På web |
|---|---|---|
| `MacTheme.swift` | Tokens (koksgrå `#1f1f1f`, flatene, tekst, aksent, hjørner, skriftskala), `.btn`-stilene, merker, filtre | `styles/tokens.css`, `components.css` |
| `MacShell.swift` | Skallet: toppfeltet med trafikklysene inne i feltet, sidepanelet (fullt / ikonskinne / skjult), sidene, varsler | `AppShell.tsx`, `layout.css` |
| `MacTopBarItems.swift` | Søkekapselen med ⌘K og «Topp treff», aktivitet, «Spill av på», Skjold-tjenestene, kontomenyen | `AppShell.tsx`, `SearchDropdown.tsx` |
| `MacRouter.swift` | Adressene (sidene) med tilbake og frem (⌘[ / ⌘]) | `App.tsx` |
| `MacCards.swift` | Kortene, hyllene med ‹ ›, rutenettet, sidehodet, kortmenyen | `MediaCard.tsx`, `Shelf.tsx`, `PageHeader.tsx` |
| `MacHomePage.swift`, `MacLibraryPage.swift` | Hjem og biblioteksidene (Silo-hodet, Anbefalt / Bibliotek / Samlinger, A–Å) | `HomePage.tsx`, `LibraryPage.tsx` |
| `MacDetailPage.swift`, `MacDetailExtras.swift` | Detaljsiden, temamusikk, vurdering, undertekster, «Legg til i samling» | `pages/detail/*` |
| `MacBrowsePages.swift`, `MacOtherPages.swift` | Person, søk, samlinger, For deg, Favoritter, Nedlastinger, Kalender, Søk og last ned, Se sammen, Direkte-TV | `pages/*` |
| `MacSettings.swift` | Innstillingene i hovedvinduet med eget sidepanel; serveradministrasjonen åpnes på web | `pages/settings/*` |
| `MacAPI.swift` | Endepunktene bare Mac og web bruker (anbefalt, bokstaver, ekstra, tema, samlinger, oppgaver …) | `api/*.ts` |

Spilleren er den native `MacPlayerView.swift`, med samme oppsett som spilleren på web, og den ligger inne i hovedvinduet
som på web (eierens ønske 4.12.2026, `PlayerHost.tsx`): stor over toppfeltet, sidepanelet og innholdet, med trafikklysene
i spillerens toppfelt. ⌄, Esc og lenkene i tittelen krymper den til en minispiller nede i hjørnet (samme avspilling,
klikk åpner den igjen, ✕ stopper og lagrer posisjonen). Fullskjerm setter hovedvinduet i fullskjerm, og vinduet går ut
igjen når spilleren krymper eller lukkes.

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
* **Ikoner:** `Resources/Assets.xcassets/AppIcon` (iOS 1024 + macOS-størrelser), de alternative ikonene
  `AppIcon-StorOgLiten` og `AppIcon-Skjermstabel` (bare iOS/iPadOS), forhåndsvisningene `Appikon-*` og Dock-ikonene
  `Dokkikon-*` for Mac, og `Resources/TVAssets.xcassets/App Icon & Top Shelf Image` (tvOS-ikon i tre lag med
  parallakse + Top Shelf, bare i `SkjoldTV`). Alt lages med `node media/brand/lag-ikoner.mjs` (Playwright + Chromium).
  Endre skriptet, ikke PNG-ene.
* **Appikon:** Innstillinger → Appikon lar brukeren velge «Vifte» (standard), «Stor og liten» eller «Skjermstabel»
  (`Shared/App/AppIconChoice.swift`). iOS/iPadOS bruker `setAlternateIconName`; Mac bytter Dock-ikonet mens appen
  kjører; Apple TV har bare standardikonet.
* Serveren nås over `http://` på LAN (`NSAllowsArbitraryLoads` + `NSAllowsLocalNetworking`).
  Første gang ber iOS om tilgang til lokalt nettverk (`NSLocalNetworkUsageDescription`).
  Bonjour-søk etter `_skjold._tcp` er valgfritt – adressen kan alltid skrives inn manuelt
  (`192.168.1.10` → `http://192.168.1.10:7979`; et vertsnavn uten skjema → `https://`).

### Skjermbilder fra iPad-simulatoren (CI)

Arbeidsflyten `.github/workflows/apple-skjermbilder.yml` ligger i repoet `skjold-media-server` (der Apple-byggene kjører på
`macos-26`). Den bygger `SkjoldiOS` for simulatoren, starter en iPad Pro/Air i liggende format og tar skjermbilder av
Hjem, en serie, en sesong, en film, en episode, «Se alle» og søk. Bildene lastes opp som artifact `ipad-skjermbilder`,
og skrives også i jobbloggen som JPEG i base64 (linjer `BILDE:<navn>:<data>`) for den som ikke når artifact-lagringen
(for eksempel en sky-økt bak en proxy). Pakk dem ut med `gh api repos/<eier>/skjold-media-server/actions/jobs/<jobb>/logs`
og en liten base64-dekoder.
Kjør den med «Run workflow» (valgfritt: familien `ipad` / `iphone` og navnet på en simulator), eller push til grenen
`claude/ipad-skjermbilder` (iPad) eller `claude/iphone-skjermbilder` (iPhone 17 Pro i stående format: Hjem, en episode og en
serie – også rullet –, en film og en sesong).

Appen åpnes med en testkrok (`Shared/Demo/LaunchHook.swift`) som ikke gjør noe uten startargumentene:

| Argument | Hva |
|---|---|
| `-SkjoldDemo YES` | Starter demomodus med en gang (eksempelinnholdet i `Shared/Demo/`) |
| `-SkjoldOpen <rute>` | Åpner en side etter oppstart: `home`, `search`, `seeAll:shows`, `seeAll:movies`, `library:shows` / `library:movies` med fanen `:anbefalt`, `:bla` eller `:kategorier` og eventuelt en rad å rulle til (`library:shows:anbefalt:start`, nøklene fra `GET /api/recommended?layout=extended`), `item:<id>` (id-ene i `DemoServer.swift`, f.eks. `demo-open-movies`, `demo-open-movies-s1`, `demo-sintel`, `demo-open-movies-s1e1`) eller `person:<id>` (`demo-p1` har en hel personside) |
| `-SkjoldScrollY <pt>` | Personsiden: ruller så langt ned når den åpnes (for å sammenligne med Plex-skjermbilder) |
| `-SkjoldPersonTab <navn>` | Personsiden: velger en fane i «Filmografi», f.eks. `Opptredener` |
| `-SkjoldScroll <merke>` | iPhone-detaljsiden ruller etter oppstart: `play` (avspillingsknappen festet øverst), `seasons`, `cast` eller `related`; `episodes` åpner episodelisten |
| `-SkjoldLandscape YES` | Ber om liggende format (iPadOS med vinduer lar ikke appen bestemme, så arbeidsflyten dreier simulatoren med ⌘← i Simulator-appen) |
| `-SkjoldPlay <id>` | Spiller av en tittel 2 sekunder etter at demoen har startet (Mac: spilleren inne i hovedvinduet) |
| `-SkjoldMinimize YES` | Sammen med `-SkjoldPlay`: krymper spilleren til minispilleren etter 9 sekunder (iPhone, iPad og Mac) |
| `-SkjoldTestToken <token>` | Bare Debug: logger inn uten nøkkelringen (oppstartstesten av Mac-appen) |

Lokalt: `xcrun simctl launch <udid> no.kristo.skjold.media.app -SkjoldDemo YES -SkjoldOpen item:demo-sintel`.

### Oppstartstest av Mac-appen (CI) og oppstartsloggen

Arbeidsflyten `.github/workflows/mac-oppstart.yml` (grenen `claude/mac-oppstart` i `skjold-media-server`, skriptene i
`.github/mac-oppstart/`) bygger `SkjoldMac` (Debug, ad hoc-signert med sandkassen) og starter appen på en `macos-26`-runner:
helt fersk, i demo, innlogget mot en falsk server, med gjenoppretting av vinduer etter `kill -9`, med spillervinduet åpent,
med `open`, etter et simulert krasj og med ugyldige lagrede verdier. Krasjrapportene (`.ips`, med tråd, funksjon og linje),
stdout/stderr, systemloggen, oppstartsloggen og skjermbilder skrives til jobbloggen (`BILDE:`/`FIL:`-linjer i base64).

Appen logger hvert trinn i oppstarten (`Shared/App/StartupLog.swift`):

* **Fil på Mac:** `~/Library/Containers/no.kristo.skjold.media.mac/Data/Library/Application Support/Skjold/oppstart.log`
  (Finder: Gå → Gå til mappe …). Siste linje før et krasj viser hvor det stoppet. Ufangede unntak skrives også dit.
* **Systemloggen:** `log show --last 10m --info --predicate 'subsystem == "no.kristo.skjold.media"'` i Terminal, eller
  Konsoll-appen med filteret `subsystem:no.kristo.skjold.media`.
* **Vakt mot krasjløkker:** krasjet forrige oppstart før første skjerm hadde stått i 5 sekunder, nullstilles lagret
  vindustilstand og visningsvalg ved neste start (andre gang også bufret bruker). Serveradressen og innloggingen beholdes.
* **Spilleren** ligger inne i hovedvinduet (som på web). Gamle spillervinduer som macOS prøver å gjenopprette fra en
  tidligere versjon, lukkes i stedet for å starte avspilling.

## Struktur

```
Shared/
  App/          SkjoldApp (@main, scener), AppModel (@Observable), RootView, MainView (faner/sidepanel)
  Models/       Codable-modeller som speiler docs/API.md (tolerant dekoding), formatering, språkkoder
  Networking/   APIClient (async/await, Bearer, token-URLer), endepunkter, Keychain, NetworkMonitor,
                Bonjour (ServerBrowser), ProgressQueue (offline fremdrift)
  Design/       Tema/tokens, glass-modifikatorer, ImagePipeline (minne + disk, dekoding i bakgrunnen,
                forhåndslasting), kort, hyller
  Screens/      Koble til, logg inn/oppsett, Hjem, Bibliotek, Detalj (+ admin-ark), Person, Søk,
                Nedlastinger, Innstillinger
  Mac/          Mac-appen som en kopi av webklienten (eierens ønske 01.12.2026): skallet (MacShell), toppfeltet,
                webens tokens (MacTheme), kortene og hyllene, og alle sidene. Bare macOS (`#if os(macOS)`).
  Player/       PlayerController (felles logikk), AVPlayerViewController (iOS/tvOS), AVPlayerView (macOS),
                WebVTT-parser, undertekst-overlay, lyd/undertekst/kvalitet-valg, undertekstsøk
  Downloads/    DownloadManager (bakgrunns-URLSession), offline-modeller
```

## Hva er implementert

* **Tilkobling:** serveradresse (normalisering, standardport 7979), Bonjour-funn, `GET /api/system/info`,
  innlogging og førstegangsoppsett (`/api/setup`), token i Keychain per server, bufret bruker for
  offline-oppstart, automatisk utlogging ved 401.
* **Navigasjon:** iPhone: iOS 18+ `TabView` med `Tab`-API, fallback til `tabItem` på iOS 17; iPad: systemets flytende
  fanelinje øverst (`TabView` med `.tabBarOnly`, ingen sidepanel) på samme rad som logoen og ikonene; Se sammen,
  Nedlastinger og Innstillinger under profilbildet (`Shared/App/PadTabs.swift`); tvOS 18+ systemets sidemeny (`.sidebarAdaptable`), egen glassmeny på tvOS 17; macOS en kopi av webklienten (`Shared/Mac/`, se under) + egen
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
* **Apple TV (eget TV-design i Skjold-merkevaren):**
  * Navigasjon (`Screens/TVNavigation.swift`): på tvOS 18+ systemets sidemeny (`TabView` med `Tab`/`TabSection` og
    `.sidebarAdaptable`, Liquid Glass på tvOS 26): profilen øverst («Bytt profil»), Søk, Hjem, «Bibliotek» (Filmer,
    Serier, Favoritter), «Mer» (For deg, Kalender, Se sammen) og Innstillinger. Systemet styrer fokus inn og ut av
    menyen og Menu-knappen. På tvOS 17 brukes den egenlagde, sammenleggbare glassmenyen som reserve.
    Én `NavigationStack` per menyvalg.
  * Hjem og bibliotek (`Screens/TVHome.swift`): «Anbefalt / Bla gjennom / Kategorier». Anbefalt har helskjerms
    bakgrunn av kortet i fokus med tittelkunst, én metalinje (S · E, dato, lengde, alder), omtale (3 linjer) og
    medvirkende; radene «Fortsett å se» (plakater med fremdrift), «Nylig utgitte episoder» (kalenderen, siste
    14 dager), populært og nylig lagt til. Går fokus forbi første rad, glir radene opp og bakgrunnen dempes.
    Bla gjennom er et plakatrutenett med sortering; Kategorier er sjangerfliser.
  * Serie / sesong (`Screens/TVDetail.swift`, `TVShowPage`): sesongpiller øverst, tittelkunst og omtale for kortet i
    fokus, episoderad med 16:9-bilder («Sesong 1»-merke på første kort, «✓ E1» for sette, fremdrift), runde
    handlinger under (spill av/fortsett, start på nytt, favoritt, merk som sett, mer) og «Aktivitet fra deg».
    Filmer og episoder har VERSJON / LYD / UNDERTEKSTER-linje, hvit «Spill av»-kapsel og runde glassknapper.
  * Søk (`Screens/TVSearchView.swift`): systemets søkefelt og tastatur (`.searchable`), så du kan snakke inn søket
    med mikrofonen på fjernkontrollen; nylige søk som brikker (hold inne for å fjerne, «Tøm søkehistorikk»), «Populære søk», resultater mens du skriver.
  * «Hvem ser på?»: store runde avatarer og en liten «Administrer»-pille (legg til profil, innstillinger, bytt
    server, logg ut). Felles byggeklosser (kort, rader, bakgrunn, knappestiler) i `Screens/TVScreens.swift`.
* **Apple TV – oppsett og innlogging (`Screens/TVOnboardingViews.swift`):** egne skjermer i full størrelse med
  samme glød og logo. Innloggingen viser først et stort hvitt kort med QR-kode og kode («Skann med mobilen for å
  logge inn»): QR-en peker til serverens `/link?code=…`, mobilen godkjenner, og TV-en logger inn selv
  (`DeviceCodeLoginSession` spør `/api/auth/device/poll`; utløpt kode byttes automatisk). «Logg inn med passord»
  åpner en egen skjerm med store felt (også «Opprett administrator»). Serverskjermen viser sist brukte server og
  servere funnet med Bonjour (`_skjold._tcp`) som store fliser, og adressefelt med «Avanserte valg».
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
  h264 + hevc/av1 ved maskinvarestøtte, aac/ac3/eac3/mp3/flac/alac, `directPlay` og `hlsVideoCodecs`/`hlsAudioCodecs`,
  HDR via `AVPlayer.eligibleForHDRPlayback` og `videoRangeTypes` fra `AVPlayer.availableHDRModes`, så en remux beholder
  Dolby Vision der skjermen tar det; Apple TV HD ber om høyst 1080p). Kvalitet fra preferansene: `qualityCellular` på
  mobilnett (`NWPath.isExpensive`) eller når serveren melder `isRemote`, ellers `qualityWifi`.
  * **Reserveplan og ny tilkobling:** starter ikke strømmen, prøver spilleren HLS (`noDirectPlay`) og så full omkoding
    (`forceTranscode`); faller en strøm som har spilt ut, ber den om ny økt fra samme sted (etter 1, 3 og 8 s).
    Frist på 45 s for oppstart.
  * **Apple TV – «Tilpass innhold»** (`Player/DisplayModeMatcher.swift`): TV-en bytter til filmens bildefrekvens og
    HDR-format før første bilde, og tilbake når spilleren lukkes.
  * iOS/tvOS: modal `AVPlayerViewController` (PiP, AirPlay, Siri Remote). **«Hopp over intro»** /
    «Hopp over sammendrag» og **«Neste episode (10)»** + «Se rulletekst» som `contextualActions`, styrt av
    en periodisk tidsobservatør. Automatisk hopp hvis `autoSkipIntro`. Nedtelling og autoavspilling hvis
    `autoPlayNext`.
  * Menyene **Undertekster** (inkl. forskyvning ±0,1/±1 s, nullstill, lagre på serveren), **Lyd** og
    **Kvalitet** via `transportBarCustomMenuItems`. På tvOS (`Player/TVPlayerChrome.swift`): «Undertekster»
    (radioliste «Engelsk (SRT)» med detaljer, «Av») og «Innstillinger» (Kvalitet, Undertekster, Lyd,
    Avspillingsalternativer med gjeldende verdi), tittel + «S1 · E1 · Serie · 41 minutter» øverst til venstre
    (metadata på `AVPlayerItem`) og et «Neste episode»-kort øverst til høyre under rulleteksten. På iOS brukes samme egenskap hvis
    systemet eksponerer den (sjekkes med `responds(to:)`), ellers vises en kontekstknapp
    «Lyd og undertekster» når avspillingen er pauset som åpner et SwiftUI-ark (med «Søk etter undertekster»).
  * macOS: inne i hovedvinduet (`MacPlayerOverlay` over skallet) med et eget `AVPlayerLayer` og SwiftUI-overlegg:
    hopp-over-pille, neste-episode-kort med nedtelling, avspillingsinnstillinger og minispiller nede i hjørnet.
  * **Undertekster:** side-lastet WebVTT lastes ned, parses (`WebVTTParser`) og tegnes i et eget overlegg
    (`contentOverlayView` på iOS/tvOS) i systemteksting-stil. Bildebaserte undertekster ber serveren
    brenne inn (`burnSubtitles`), og `subtitleBurnedIn` respekteres. Automatisk valg følger
    `subtitleMode` (av/auto/alltid/kun tvungne) og språkpreferansene.
  * Bytte av lyd/kvalitet/innbrent undertekst ber om ny avspilling fra gjeldende posisjon.
    `DELETE /api/hls/:sessionId` ved lukking/bytte.
  * Fremdrift: `start`, hvert 10. sekund, ved pause og `stop`, og straks appen går i bakgrunnen (Apple TV pauser da
    filmen). Feilede rapporter (offline) lagres og sendes når nettet er tilbake.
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

Se også [docs/LAERING-APPLE-TV.md](docs/LAERING-APPLE-TV.md): hva vi lærte av en annen åpen Apple-klient og hva som
står igjen (Top Shelf, tapsfri lyd ved omkoding, fokus per rad).

* Serveradministrasjon (biblioteker, brukere, nøkler, fjerntilgang) gjøres i webklienten – appen lenker dit.
* Ingen A–Å-indeks i biblioteket, ingen trickplay-forhåndsvisning (`trickplayUrl` er reservert).
* Undertekstsøk på nett finnes ikke på tvOS (krever tastatur), kun på iOS/macOS.
* På iOS og tvOS brukes `AVPlayerViewController` som underklasse kun for `viewDidLoad`/`viewDidDisappear`
  (Apple fraråder underklassing, men det er utbredt praksis); bytt til en container om det skaper problemer.
* Mac: spilleren ligger inne i hovedvinduet (`MacPlayerHost`/`MacPlayerOverlay` i `Shared/Player/MacPlayerView.swift`):
  stor over hele skallet, eller som minispiller nede i hjørnet. Den tomme scenen `WindowGroup("Avspiller", id: "player")`
  står igjen bare for å lukke spillervinduer macOS gjenoppretter fra eldre versjoner.
