# Skjold Cloud – kobling uten manuelt oppsett

Mål: ingen kopiering av klient-ID, hemmeligheter eller adresser. Eieren skanner én QR-kode med Skjold-appen
(eller godkjenner i nettleseren), og resten fyller seg inn.

```
Skjold Media-server ──(1) pair/start──▶ Skjold-hjem      viser QR + kode i oppsett/innstillinger
Skjold-appen (iPhone) ──(2) skann QR──▶ Skjold-hjem      «Koble Skjold Media «Hjemme» til kontoen din?» → Koble til
Skjold Media-server ◀─(3) pair/poll── Skjold-hjem       får server_id/hemmelighet + OIDC-klient automatisk
Skjold Media-apper ──(4) Logg inn med Skjold──▶ Skjold-hjem → liste over dine servere → velg → ferdig
```

## A. Server ↔ Skjold Cloud (OAuth 2.0 Device Authorization, RFC 8628-stil)

Leverandør: `https://hjem.skjold-lab.com` (Skjold-hjem). Alle svar er JSON. Endepunktene under `/api/cloud/`
må slippes gjennom Cloudflare Access (som `/oauth/token`).

### A1. `POST /api/cloud/pair/start` (ingen autentisering)
```json
{ "kind": "skjold-media", "name": "Hjemme", "version": "0.3.0",
  "urls": { "remote": "https://media.eksempel.no", "local": ["http://192.168.1.50:7979"] },
  "redirect_uris": ["https://media.eksempel.no/api/auth/skjold/callback", "http://192.168.1.50:7979/api/auth/skjold/callback"],
  "server_id": null }
```
Svar `200`:
```json
{ "device_code": "<lang hemmelig>", "user_code": "WDJB-MJHT",
  "verification_uri": "https://hjem.skjold-lab.com/koble",
  "verification_uri_complete": "https://hjem.skjold-lab.com/koble?kode=WDJB-MJHT",
  "expires_in": 600, "interval": 3 }
```
* `user_code`: 8 tegn uten forvekslbare tegn (ingen 0/O/1/I), vises som `XXXX-XXXX`.
* `server_id` settes ved ny kobling av en server som allerede er kjent (beholder samme oppføring).
* Rate limit per IP.

### A2. Godkjenning hos Skjold-hjem
* `https://hjem.skjold-lab.com/koble?kode=…` – krever innlogging (passkey). Viser servernavn, type, versjon,
  adresser og IP som startet koblingen. Knapper «Koble til» / «Avvis».
* **Skjold-appen (iOS):** QR-koden er universal-lenken over. Skanning i appen (eller kamera-appen) åpner et
  godkjenningsark direkte i appen, siden brukeren allerede er innlogget der. Samme info + «Koble til».
* **/cloud → «Legg til en tjeneste» → Skjold Media:** i stedet for adresse-feltet vises «Koble til med kode»
  (feltet tar `XXXX-XXXX` fra serverens skjerm) + «Skann QR med Skjold-appen». Navn, adresse, type (Medier) og
  sted fylles inn fra serveren; manuell utfylling ligger bak «Legg inn manuelt».
* Ved godkjenning oppretter Skjold-hjem automatisk:
  1. en **konfidensiell OIDC-klient** med `redirect_uris` fra start-kallet (samme regler som i dag: https,
     eller http til lokal adresse), navn = servernavnet, eier = brukeren;
  2. en **tjeneste i /cloud-dashbordet** (type Skjold Media, adresser, merket «Logg inn med Skjold»);
  3. et **server-legitimasjonspar** (`server_id` + `server_secret`) for senere oppdateringer.

### A3. `POST /api/cloud/pair/poll`
Body `{ "device_code": "…" }`. Svar:
* `428 { "error": "authorization_pending" }` – vent `interval` sekunder
* `429 { "error": "slow_down" }` – øk intervallet med 5 s
* `400 { "error": "expired_token" | "access_denied" }`
* `200` (én gang – deretter `expired_token`):
```json
{ "server_id": "srv_…", "server_secret": "sks_…",
  "oidc": { "issuer": "https://hjem.skjold-lab.com", "client_id": "skjold_…", "client_secret": "skh_…" },
  "account": { "sub": "…", "email": "…", "name": "…", "picture": "…" } }
```

### A4. Oppdatering og frakobling (server → Skjold-hjem)
`Authorization: Basic base64(server_id:server_secret)`
* `PUT /api/cloud/servers/{server_id}` – samme body som A1 (uten `server_id`). Oppdaterer navn, versjon,
  adresser og OIDC-klientens redirect-URI-er. Sendes ved oppstart, når ekstern adresse endres, og hver 6. time
  (gir «sist sett» i dashbordet).
* `DELETE /api/cloud/servers/{server_id}` – fjerner tjenesten og OIDC-klienten.
* `401` → serveren markerer koblingen som ugyldig og ber admin koble på nytt.

## B. Apper: «Logg inn med Skjold» uten serveradresse

### B1. App-klient hos Skjold-hjem
Én **offentlig, forhåndsregistrert** OIDC-klient for alle Skjold Media-apper:
* `client_id`: `skjold-media-app` (offentlig, PKCE S256 påkrevd, ingen hemmelighet)
* redirect-URI-er: `skjold://auth/cloud` (iOS/macOS/Android) – Skjold-hjem må tillate dette egne skjemaet for
  akkurat denne førstepartsklienten.
* scope: `openid profile email skjold.servers`
* TV: **Device Authorization** for samme klient (`POST /oauth/device_authorization` → `user_code` +
  `verification_uri_complete` som QR; token-endepunktet godtar
  `grant_type=urn:ietf:params:oauth:grant-type:device_code`). TV-en viser QR → skann med Skjold-appen → ferdig.

### B2. `GET /api/cloud/servers` (Bearer access_token med `skjold.servers`)
```json
[{ "server_id": "srv_…", "kind": "skjold-media", "name": "Hjemme", "owner": true,
   "urls": { "remote": "https://media.eksempel.no", "local": ["http://192.168.1.50:7979"] },
   "version": "0.3.0", "last_seen": "2026-11-29T20:40:00Z" }]
```
Senere: servere som er delt med kontoen (`owner: false`).

### B3. Innlogging på valgt medieserver
Appen sender id_token-et (aud = `skjold-media-app`) til medieserveren:
`POST /api/auth/skjold/token-exchange { "id_token": "…", "deviceName": "…", "deviceType": "ios" }`
Medieserveren verifiserer signatur (ES256 via JWKS), `iss`, `aud ∈ {skjold-media-app, egen client_id}`, `exp`
(maks 10 min gammelt) og finner brukeren via koblet `sub` → utsteder vanlig Skjold-token. Ukjent `sub` gir
`403 { "error": "not_linked" }` (eller oppretter bruker hvis «Opprett brukere automatisk» er på).

Appen prøver lokal adresse først (rask hjemme), så ekstern.

## C. Medieserveren (denne repoen)

* **Førstegangsoppsett:** «Sett opp med Skjold» – viser QR/kode (A1). Når den er godkjent: serveren får navn,
  OIDC-oppsett og **administratorkontoen opprettes fra Skjold-kontoen** (brukernavn fra navn/e-post, koblet
  `sub`, ingen passord nødvendig). Vanlig oppsett med brukernavn/passord finnes fortsatt.
* **Innstillinger → Server → Skjold Cloud:** «Koble til Skjold Cloud» (QR + kode + nedtelling), status
  «Koblet til <e-post>», «Sist synkronisert», «Koble fra». Manuell klient-ID/hemmelighet ligger under
  «Avansert».
* Lagrer `cloudServerId`, `cloudServerSecret` (aldri returnert), og fyller `skjoldId*` automatisk.
* Heartbeat (A4) ved oppstart, ved endret ekstern adresse og hver 6. time.

## D. Senere (krever beslutning)
* **Fjerntilgang uten Cloudflare-oppsett:** Skjold Cloud lager en Cloudflare-tunnel under et Skjold-domene
  (f.eks. `hjemme-sebastian.media.skjold-lab.com`) og leverer tunnel-tokenet i A3. Serveren kjører cloudflared
  selv. Krever at Skjold-hjem har en Cloudflare API-nøkkel og et eget domene for medieservere.
* Deling av servere med familie via Skjold-konto.
