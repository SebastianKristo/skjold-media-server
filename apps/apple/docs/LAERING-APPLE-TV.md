# Læring for Apple TV-appen

Vi studerte en annen åpen Apple-klient for selvhostede medieservere (iOS/tvOS, AGPL-3.0) for å se hvilke
problemer de har løst og hvordan. Ingen kode, filstruktur, tekst eller grafikk er hentet derfra: dette dokumentet
beskriver ideene med egne ord, og alt vi bygger skrives fra bunnen i vår egen kodebase og vårt eget designspråk.
Appen vår er MIT-lisensiert og ligger i App Store, så det skillet er viktig.

Rekkefølgen under er etter hvor mye det betyr for den som ser film på Apple TV.

## 1. Avspilling: riktig format rett til TV-en

**Slik var det hos oss.** Appen sendte en enkel enhetsprofil (`mp4/m4v/mov`, `h264/hevc`, lydkodeker og
`supportsHdr`). Serveren (Jellyfin under panseret) fikk ikke vite *hvilke* HDR-formater skjermen tar. Uten den listen
remuxer Jellyfin Dolby Vision som vanlig HEVC (`hvc1`): DV profil 8 ble spilt som HDR10, og DV profil 5 (som ikke
har noe HDR10-grunnlag) kunne gi feil farger. HEVC ble lovet også på Apple TV HD, som ikke har maskinvaredekoding
for det.

**Hva den andre klienten gjør bedre.** Den behandler Dolby Vision-profilene hver for seg: profil 5 og 8 går til
Apples egen DV-dekoding (riktig `dvh1`-merking), profil 7 (Blu-ray med forsterkningslag) gjøres om til et
HDR10-kompatibelt grunnlag, og TrueHD gjøres om til tapsfri FLAC i stedet for tapsbeheftet lyd. De bruker egen
avspillingsmotor (FFmpeg + lokal HLS) for å få det til.

**Hva vi bygger (gjort i denne runden).** Vi trenger ikke egen motor: Jellyfin kan alt dette når klienten sier fra.
* Enhetsprofilen sender nå `videoRangeTypes` fra `AVPlayer.availableHDRModes` (Jellyfins navn: `HDR10`, `HLG`,
  `DOVI`, `DOVIWithHDR10` …), nøyaktige `directPlay`-kombinasjoner og `hlsVideoCodecs` / `hlsAudioCodecs`.
* Serveren legger listen i en `VideoRangeType`-betingelse per kodek. Da beholder en remux Dolby Vision (`dvh1`) på
  skjermer som tar DV, og profil 7 remuxes som HDR10 («Dolby Vision → HDR10», ikke «HDR → SDR»).
* HEVC og HDR meldes bare når maskinvaren dekoder HEVC; uten det ber Apple TV om høyst 1080p.

**Senere.** TrueHD/DTS-HD → FLAC eller ALAC (tapsfri 7.1) i HLS i stedet for AAC 5.1, og `MaxAudioChannels` 8 for
Apple TV. Krever endring i serverens omkodingsprofil og testing med forsterker.

## 2. Skjermmodus: bildefrekvens og dynamisk område

**Slik var det hos oss.** Ingenting. Med «Tilpass innhold» på i Apple TV-innstillingene skjedde ingen bytte, så en
23,976-film gikk i 60 Hz (hakking i panoreringer) og HDR ble vist i menyens modus.

**Hva den andre klienten gjør bedre.** Den sjekker om brukeren har slått på tilpasning, ber om riktig modus før første
bilde, og venter noen sekunder til TV-en har byttet. Ren Dolby Vision (profil 5) spilles ikke uten at TV-en kan gå i
DV-modus.

**Hva vi bygger (gjort).** `Player/DisplayModeMatcher.swift`: setter `AVDisplayManager.preferredDisplayCriteria` før
avspillingen starter. Ved direkte/remux bygges kriteriet fra API-et (bildefrekvens `video.fps` og HDR-format); ved
omkoding leses det fra HLS-spillelisten (serveren kan ha gjort HDR om til SDR). Avspillingen venter til byttet er
ferdig (høyst 6 s), samme modus to ganger gir ingen ny venting, og modusen nullstilles når spilleren lukkes.

## 3. Pålitelig avspilling: reserveplan og ny tilkobling

**Slik var det hos oss.** Feilet en strøm, viste appen feilen. Webklienten hadde allerede en reserveplan
(`noDirectPlay` → `forceTranscode`), men Apple-appen brukte den ikke. En strøm som falt ut midt i filmen (nett,
serveren startet på nytt, økten ryddet bort mens Apple TV sov) endte også med feilmelding.

**Hva den andre klienten gjør bedre.** Den skiller to tilfeller: *en strøm som aldri startet* passet ikke enheten
(prøv en tryggere måte), mens *en strøm som har spilt og så mistet forbindelsen* ikke er en formatfeil – da spør den
om samme avspillingsmåte på nytt fra samme sted, med økende pauser, i stedet for å gå ned til omkoding. Den har også
en frist for oppstart, så spinneren aldri går for evig.

**Hva vi bygger (gjort).** I `PlayerController`: direkte fil → HLS (`noDirectPlay`) → full omkoding
(`forceTranscode`) når strømmen ikke startet; ny økt fra samme posisjon etter 1, 3 og 8 s når den har spilt; frist på
45 s for at strømmen skal bli klar. Gjelder iPhone, iPad, Mac og Apple TV.

## 4. Fremdrift og «Fortsett å se»

**Slik var det hos oss.** Rapport hvert 10. sekund, ved pause og ved stopp; feilede rapporter lagres og sendes senere.
Men trykket man på TV-knappen, gikk appen i bakgrunnen uten rapport, og opptil ti sekunder (eller hele stoppet) gikk tapt.

**Hva den andre klienten gjør bedre.** Den lagrer posisjonen med en gang appen forlater skjermen, under en kort
bakgrunnsfrist fra systemet, og på Apple TV lukker/pauser den spilleren (tvOS har verken bakgrunnsavspilling for
video eller bilde-i-bilde). Sidene laster «Fortsett å se» på nytt først når spillerens siste rapport er lagret.

**Hva vi bygger (gjort).** Rapport straks appen går i bakgrunnen (med `beginBackgroundTask`, ellers i køen); Apple TV
pauser filmen (ikke i «Se sammen»). Når man kommer tilbake og serverøkten er ryddet bort, tar ny tilkobling (punkt 3)
over fra samme sted. Hjem lastes allerede på nytt når stopp-rapporten er levert (`libraryVersion`).

## 5. Fart i menyene: bilder og fokus

**Slik var det hos oss.** Bildebufferen (minne + disk) dekodet JPEG først når bildet ble tegnet (på hovedtråden),
regnet minnegrensen i komprimerte byte (reelt mange ganger mer minne), og samme bilde kunne lastes flere ganger
samtidig. Ingen forhåndslasting.

**Hva den andre klienten gjør bedre.** Bildene dekodes i bakgrunnen til størrelsen de vises i, minnet regnes i dekodede
byte, og kortene rett utenfor skjermen (rundt ti på Apple TV) og et par rader nedover varmes, så bildet er der i første
bilde når fokus flyttes. Midlertidige nettfeil prøves igjen. Fokusreglene deres er gode: én eier per fokussone, husk
kortet man forlot når man kommer tilbake til en rad, aldri flytt fokus uten at brukeren gjorde noe.

**Hva vi bygger (gjort).** `ImagePipeline`: ferdig dekodet i bakgrunnen (`preparingForDisplay`), kostnad i dekodede
byte, én lasting per adresse, `prefetch`. `TVArtworkLookahead`: varmer de neste åtte kortene i raden og bakgrunnene til
naboene når fokus flytter seg, og de første kortene i de øverste radene når Hjem lastes.

**Senere.** Ny prøve etter midlertidige feil (2/5/15 s); minnet trimmes når avspillingen starter (Apple TV har 3–4 GB);
huske fokus per rad med `defaultFocus(… priority: .userInitiated)`.

## 6. Top Shelf

**Slik er det hos oss.** Bare det statiske Top Shelf-bildet.

**Hva den andre klienten gjør.** En egen utvidelse viser «Fortsett å se» og «Neste episode» som plakater når appikonet
har fokus, sortert etter sist sett. Den deler innlogging med appen gjennom en app-gruppe og delt nøkkelring, har kort
tidsfrist, og viser aldri én profils hylle etter at profilen er byttet. Trykk åpner detaljsiden, Spill av starter filmen.

**Neste steg (ikke gjort nå).** Krever nytt mål i `project.yml` (`no.kristo.skjold.media.app.topshelf`, team
`23A28PYU2U`), app-gruppe eller delt nøkkelringgruppe for server og token, nye profiler i App Store Connect og
`skjold://item/<id>` / `skjold://play/<id>` i appen. Signering og TestFlight-opplasting må testes for seg, så det tas i
en egen runde. Plan: `TVTopShelfContentProvider` → `GET /api/home` (`continueWatching` + `nextUp`) med token fra delt
nøkkelring, `TVTopShelfSectionedContent` med 16:9-bilder og fremdrift, tom hylle når profil eller token mangler.

## Testes på ekte Apple TV

* 4K HDR10-, Dolby Vision profil 5-, profil 8- og profil 7-filer i MKV (remux) og MP4 (direkte): riktig modus på TV-en,
  riktige farger, «Dolby Vision → HDR10» for profil 7.
* «Tilpass innhold» av og på; 23,976 / 25 / 50 fps; at TV-en går tilbake til menymodus når spilleren lukkes.
* E-AC-3 Atmos til forsterker/soundbar (passthrough), TrueHD (omkodes i dag).
* Trekk ut nettverkskabelen midt i en film og sett den inn igjen; trykk TV-knappen, vent over ett minutt, kom tilbake.
* En fil Apple TV ikke åpner direkte: at den går over til HLS og så omkoding uten feilmelding.
* Rask bla gjennom radene på Hjem: bilder skal være på plass uten grå plassholdere.
