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

## Kommandoer
- Server: `cd server && npm test` og `npm run typecheck`
- Web: `cd web && npm run build`
- Docker-image bygges av `.github/workflows/docker.yml` → `ghcr.io/sebastiankristo/skjold-media-server`
