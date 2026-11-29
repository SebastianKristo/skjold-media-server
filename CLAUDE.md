# Skjold – arbeidsregler

Prosjektet: selvhostet medieserver (`server/`), webklient (`web/`), Apple-app (`apps/apple/`),
Android-app (`apps/android/`). API-kontrakt i `docs/API.md`, designspråk i `docs/DESIGN.md`.
Brukeren skriver norsk – svar og UI-tekster på norsk (bokmål).

## Faste regler (bestemt av eieren)

1. **Interaktiv modell skal alltid oppdateres.** Når UI eller funksjoner i en klient endres, oppdater
   `docs/showcase/skjold-apper.html` tilsvarende og publiser den på nytt til samme artifact:
   <https://claude.ai/artifact/Rib9q7aii4MFF32amtfp4i> (publiser med `url` fra en ny samtale).
2. **Apple-klientene bruker alltid Liquid Glass** (iOS/iPadOS/macOS/tvOS 26, bygget med Xcode 26):
   bruk hjelperne i `apps/apple/Shared/Design/Theme.swift` (`skjoldGlass`, `GlassGroup`,
   `skjoldGlassID`, `skjoldBackgroundExtension`, `skjoldSoftScrollEdge`, `GlassIconButton`) for alle nye
   kontroller, med materialer som reserve på eldre OS. Modellen viser Apple-enhetene med Liquid Glass.
3. **Oppsett/innlogging følger samme mal på alle klienter:** svart bakgrunn med pustende glød øverst
   (indigo venstre, Skjold-gul høyre; varmere på innlogging), Skjold-logo øverst til venstre, stor tung
   tittel og skjema nederst, felt med ikon foran, rød ramme + rød feillinje med ⓘ-ikon, «Avanserte valg»
   (protokoll Auto/HTTPS/HTTP + port, Auto = HTTPS → HTTP → port 7979), hvit kapselknapp, rund
   tilbakeknapp og serverbrikke på innlogging, «Glemt passordet? Spør administratoren av serveren.»
   Komponentene ligger i `apps/apple/Shared/Screens/OnboardingComponents.swift`.
4. Ta inspirasjon fra Plex, Jellyfin og Silo, men aldri kopier logoer, navn eller grafikk.
5. **Felles Skjold-merkevare** (bestemt 29.11.2026): bruk merket, fargene og skriftene i `brand/` (Sora + IBM Plex Mono,
   Skjold-gull `#D9A441`/`#F0C46A`, bakgrunn `#0B0B0C`). Produktnavn «Skjold Media» (ordmerke SKJOLD i Sora SemiBold).
6. **Web = Plex-oppsett med Silo-stil:** struktur og oppsett som Plex Web (toppfelt med meny, logo, tilbake, bred søkekapsel
   og ikoner til høyre; enkelt sidepanel Hjem/Filmer/Serier/Nedlastinger/Mer; biblioteksider med «Anbefalt / Bibliotek /
   Kategorier»; plakatrader med piler), men visuell stil fra Silo (mørkere flater, avrundede kort, kvalitetsmerker som piller,
   myk typografi) i Skjold-merkevaren.
7. **Jellyfin er motoren** (bestemt 29.11.2026): bruk Jellyfin under panseret for skanning, metadata, omslag, matching,
   transkoding, trickplay og plugins. Skjold eier API-et, brukere, innlogging, design og ekstrafunksjoner.
8. **Innlogging:** passord, passkey, kode/QR («Koble til en enhet») og «Logg inn med Skjold» (OIDC mot Skjold-hjem,
   https://hjem.skjold-lab.com – bestilt hos Skjold-app-økten i pult-forsterker; knappen er skjult til OIDC finnes).
9. **Felles repo:** medieserveren skal inn i det private `skjold`-repoet som `media/` når eieren har laget det.
   Apple: team `23A28PYU2U`, bundle-ID-er `no.kristo.skjold.media.*` (no.kristo.skjold er Skjold-appen).

## Kommandoer
- Server: `cd server && npm test` og `npm run typecheck`
- Web: `cd web && npm run build`
- Docker-image bygges av `.github/workflows/docker.yml` → `ghcr.io/sebastiankristo/skjold-media-server`
