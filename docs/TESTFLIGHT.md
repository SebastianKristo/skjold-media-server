# Skjold på TestFlight

Du trenger et betalt Apple Developer-medlemskap (developer.apple.com, 1190 kr/år).

## Steg 1 – Opprett appen i App Store Connect (én gang)
1. Gå til <https://developer.apple.com/account/resources/identifiers> → **+** → **App IDs** → **App**.
   Bundle ID (Explicit): `no.kristo.skjold.media.app` (tvOS: `no.kristo.skjold.media.tv`, Mac: `no.kristo.skjold.media.mac`).
   Ingen ekstra capabilities trengs (passkey/Skjold-innlogging går via nettleserflyten, ikke Associated Domains).
2. Gå til <https://appstoreconnect.apple.com> → **Apper** → **+** → **Ny app**:
   plattform iOS, navn «Skjold» (eller et ledig navn), språk norsk bokmål, velg bundle-ID-en fra steg 1, SKU `skjold-ios`.

## Steg 2 – Velg en av to måter

### A) Fra din egen Mac med Xcode 26 (enklest første gang)
```bash
git clone -b claude/pensive-gates-lyq6tn https://github.com/SebastianKristo/skjold-media-server.git
```
```bash
cd skjold-media-server/apps/apple && brew install xcodegen && xcodegen
```
```bash
open Skjold.xcodeproj
```
1. Velg prosjektet **Skjold** → fanen **Build Settings** → søk «SKJOLD_BUNDLE_PREFIX» og sett den til
   prefikset ditt (`no.kristo.skjold.media`, allerede satt i `project.yml` sammen med team-ID `23A28PYU2U`).
   Eller rediger linjene øverst i `project.yml` og kjør `xcodegen` på nytt.
2. Målet **SkjoldiOS** → **Signing & Capabilities** → huk av «Automatically manage signing» og velg teamet ditt.
3. Velg «Any iOS Device (arm64)» øverst, så **Product → Archive**.
4. I Organizer: **Distribute App → TestFlight & App Store → Distribute**.
5. Etter 5–30 minutter dukker bygget opp under **TestFlight** i App Store Connect. Legg deg selv til som intern tester
   og installer via TestFlight-appen på iPhone/iPad.

Husk å øke **Build** (CURRENT_PROJECT_VERSION) for hver nye opplasting.

### B) Automatisk fra GitHub (uten å åpne Xcode)
1. App Store Connect → **Brukere og tilgang → Integrasjoner → App Store Connect API → Team-nøkler → +**.
   Navn «GitHub», tilgang **App Manager**. Last ned `.p8`-filen (kan bare lastes ned én gang) og noter **Key ID** og **Issuer ID**.
2. GitHub-repoet → **Settings → Secrets and variables → Actions**:
   | Type | Navn | Verdi |
   |---|---|---|
   | Secret | `APPLE_TEAM_ID` | Team-ID `23A28PYU2U` (developer.apple.com → Membership) |
   | Secret | `ASC_KEY_ID` | Key ID fra steg 1 |
   | Secret | `ASC_ISSUER_ID` | Issuer ID fra steg 1 |
   | Secret | `ASC_PRIVATE_KEY` | hele innholdet i `.p8`-filen |
   | Variable | `SKJOLD_BUNDLE_PREFIX` | `no.kristo.skjold.media` |
3. **Actions → Apple apps → Run workflow**, huk av **«Last opp iOS-appen til TestFlight»** → **Run**.
   Byggnummeret settes automatisk, signering skjer automatisk med API-nøkkelen.

Hver push som endrer `apps/apple/` bygger også iOS-, tvOS- og Mac-appen (uten signering) for å fange kompileringsfeil.

## Godt å vite
* Appen krever **iOS 17** eller nyere; Liquid Glass vises på iOS 26.
* Appen bruker vanlig HTTP til lokale servere (`NSAllowsArbitraryLoads`). Det er greit for intern testing;
  for ekstern TestFlight-testing kan Apple be om en begrunnelse («koble til brukerens egen medieserver på hjemmenettet»).
* Eksportsamsvar er besvart i appen (`ITSAppUsesNonExemptEncryption = NO`), så du slipper spørsmålet ved hver opplasting.
* Personvernmanifest (`Resources/PrivacyInfo.xcprivacy`) er med: ingen sporing, ingen datainnsamling.
