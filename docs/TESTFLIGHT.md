# Skjold på TestFlight

Du trenger et betalt Apple Developer-medlemskap (developer.apple.com, 1190 kr/år).

## Steg 1 – Opprett appen i App Store Connect (én gang)
1. Gå til <https://developer.apple.com/account/resources/identifiers> → **+** → **App IDs** → **App**.
   Bundle ID (Explicit): `no.kristo.skjold.media.app` – brukes av **både iPhone/iPad og Apple TV** (universelt kjøp).
   Mac-appen har egen ID: `no.kristo.skjold.media.mac`.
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
3. **Actions → Apple apps → Run workflow**, huk av **«Last opp til TestFlight»**, velg **Plattform**
   (`ios`, `tvos` eller `begge`) → **Run**.
   Byggnummeret settes automatisk (kjørenummeret), signering skjer automatisk med API-nøkkelen.

Hver push som endrer `apps/apple/` bygger også iOS-, tvOS- og Mac-appen (uten signering) for å fange kompileringsfeil.

## Apple TV på TestFlight
Apple TV-appen (`SkjoldTV`) har **samme bundle-ID som iOS-appen** (`no.kristo.skjold.media.app`). Det gir universelt
kjøp: den blir en ekstra plattform på den samme appen i App Store Connect og TestFlight – du lager **ikke** en ny app.
Ikke bytt til en egen `.tv`-ID; da avviser App Store Connect opplastingen fordi ingen tvOS-app finnes med den ID-en.

### Én gang: legg til tvOS-plattformen
1. <https://appstoreconnect.apple.com> → **Apper** → **Skjold**.
2. I sidepanelet til venstre: **+** ved siden av «iOS-app» (**Legg til plattform**) → **tvOS**.
   Appen får da en «tvOS-app»-seksjon ved siden av iOS. Ingen ny bundle-ID eller SKU trengs.
3. Testerne og TestFlight-gruppene er felles for appen: interne testere ser tvOS-byggene i TestFlight på Apple TV
   på samme måte som iOS-byggene (huk av for tvOS-bygget i gruppen hvis den ikke legger til bygg automatisk).

### Lag og last opp et bygg
**Fra Xcode 26** (på Macen):
1. `cd apps/apple && xcodegen` (alltid etter `git pull`, så prosjektet får med nye filer og ikoner).
2. Øverst i Xcode: velg skjemaet **SkjoldTV** og målet **Any tvOS Device (arm64)**.
3. Øk **Build** hvis du allerede har lastet opp dette nummeret for tvOS (se nedenfor).
4. **Product → Archive** → i Organizer: **Distribute App → TestFlight & App Store → Distribute**.

**Eller fra GitHub:** **Actions → Apple apps → Run workflow**, huk av «Last opp til TestFlight» og velg plattform
**`tvos`** (eller **`begge`** for iPhone/iPad og Apple TV samtidig, med samme byggnummer).

### Installer på Apple TV
1. Installer **TestFlight** fra App Store på Apple TV og logg inn med samme Apple-konto som er testerkontoen din.
2. Etter 5–30 minutters behandling dukker «Skjold» opp i TestFlight-appen → **Installer**.
3. Er du ekstern tester, må bygget først legges til en ekstern gruppe (og gjennom beta-gjennomgang).

### Godt å vite om tvOS-bygget
* **Byggnummer:** hvert bygg må ha et nytt **Build** (`CURRENT_PROJECT_VERSION`) innenfor samme versjon og plattform.
  iOS og tvOS telles hver for seg, så samme nummer på begge er greit (GitHub-flyten bruker kjørenummeret for begge).
* **Bundle-ID:** tvOS-bygget **må** ha samme bundle-ID som iOS (`$(SKJOLD_BUNDLE_PREFIX).app` i `project.yml`).
* **Ikon og Top Shelf:** ligger i `apps/apple/Resources/TVAssets.xcassets` (lagdelt ikon med parallakse,
  App Store-ikon 1280×768 og Top Shelf-bilder). App Store Connect avviser tvOS-bygg uten disse. De lages på nytt med
  `python3 apps/apple/tools/make_icons.py`.
* Apple TV-appen krever **tvOS 17** eller nyere; Liquid Glass vises på tvOS 26.

## Oppdatere iOS-appen (og Apple TV-appen)
Når det er nye endringer du vil ha ut på TestFlight:
1. Hent siste kode og lag prosjektet på nytt (prosjektfilen genereres, så dette må gjøres etter hver `git pull`):
   ```bash
   cd skjold-media-server && git pull
   ```
   ```bash
   cd apps/apple && xcodegen
   ```
2. Øk byggnummeret: Xcode → prosjektet **Skjold** → **Build Settings** → «Current Project Version», eller endre
   `CURRENT_PROJECT_VERSION` i `project.yml` og kjør `xcodegen` igjen. Nummeret må være høyere enn forrige opplasting
   for samme versjon. Ny versjon for brukerne? Øk også `MARKETING_VERSION` (f.eks. `1.0.1`).
3. Velg skjemaet **SkjoldiOS** og **Any iOS Device (arm64)** → **Product → Archive** →
   **Distribute App → TestFlight & App Store → Distribute**. Gjenta med **SkjoldTV** / **Any tvOS Device** for Apple TV.
4. Eller bruk GitHub-flyten (B) med plattform `ios`, `tvos` eller `begge` – da settes byggnummeret automatisk.

Merk: byggnumre fra GitHub (kjørenummeret) og fra Xcode deles. Bytter du mellom dem, velg et nummer høyere enn det
siste som er lastet opp, ellers avviser App Store Connect bygget.

## Godt å vite
* Appen krever **iOS 17** / **tvOS 17** eller nyere; Liquid Glass vises på iOS og tvOS 26.
* Appen bruker vanlig HTTP til lokale servere (`NSAllowsArbitraryLoads`). Det er greit for intern testing;
  for ekstern TestFlight-testing kan Apple be om en begrunnelse («koble til brukerens egen medieserver på hjemmenettet»).
* Eksportsamsvar er besvart i appen (`ITSAppUsesNonExemptEncryption = NO`), så du slipper spørsmålet ved hver opplasting.
* Personvernmanifest (`Resources/PrivacyInfo.xcprivacy`) er med: ingen sporing, ingen datainnsamling.
