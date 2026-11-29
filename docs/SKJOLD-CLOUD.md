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
{ "kind": "skjold-media", "name": "Hjemme", "version": "0.3.0", "port": 7979,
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
* `user_code`: 8 tegn uten forvekslbare tegn (ingen 0/O/1/I), vises som `XXXX-XXXX`. /koble godtar koden med eller
  uten bindestrek og med små bokstaver.
* `port` (1–65535, standard 7979) brukes av D2 som tunnelens origin-port.
* `server_id` **ignoreres** av Skjold-hjem (implementert i pult-forsterker #564): ny kobling lager alltid en ny server.
  Medieserveren sender den likevel, erstatter alle `cloud*`-verdier ved ny kobling og sletter den gamle oppføringen
  (A4 DELETE med den gamle nøkkelen, best effort).
* Rate limit: maks 20/time per IP → `429 { "error": "slow_down" }`.
* Til eieren har lagt `api/cloud/` i Access-bypass kan start/poll svare med Access-HTML-siden – medieserveren viser
  «Skjold-hjem svarte ikke med JSON på … – Cloudflare Access må slippe gjennom /api/cloud/».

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
* `429 { "error": "slow_down" }` – øk intervallet med 5 s (gis også hvis det er under ~2,5 s siden forrige kall)
* `400 { "error": "expired_token" | "access_denied" }`
* `200` (én gang – deretter `expired_token`):
```json
{ "server_id": "srv_…", "server_secret": "sks_…",
  "oidc": { "issuer": "https://hjem.skjold-lab.com", "client_id": "skjold_…", "client_secret": "skh_…" },
  "account": { "sub": "…", "email": "…", "name": "…", "picture": "…" | null },
  "remote": { … } }
```
* `oidc` er `null` når start-kallet ikke hadde noen `redirect_uris`. Koblingen lykkes likevel; medieserveren fyller da
  ikke inn Skjold-ID og ber eieren velge et passord. OIDC-klienten er forhåndssamtykket (ingen samtykkeside første gang).
* `remote` – se D2 (alltid med fra #565; mangler den, viser serveren «Ikke tilgjengelig ennå i Skjold Cloud»).

### A4. Oppdatering og frakobling (server → Skjold-hjem)
`Authorization: Basic base64(server_id:server_secret)`
* `PUT /api/cloud/servers/{server_id}` – samme body som A1 (uten `server_id`) → `{ ok, server_id }`. Oppdaterer navn,
  versjon, adresser og OIDC-klientens redirect-URI-er. Sendes ~10 s etter oppstart, når ekstern adresse eller
  servernavn endres, ved «Synkroniser nå» og hver 6. time (gir «sist sett» i dashbordet).
* `DELETE /api/cloud/servers/{server_id}` – fjerner tjenesten, OIDC-klienten, flisen og (D) tunnel + DNS.
* `401 { "error": "invalid_client" }` → serveren markerer koblingen som ugyldig («Koblingen er ugyldig – koble til på
  nytt») og admin kobler på nytt.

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
  «Koblet til <e-post>», «Sist synkronisert», «Synkroniser nå», «Koble fra». Manuell klient-ID/hemmelighet ligger under
  «Avansert (manuelt oppsett)».
* Lagrer `cloudServerId`, `cloudServerSecret` (aldri returnert), og fyller `skjoldId*` automatisk. Admin som koblet til
  kobles til Skjold-kontoen (`skjold_id_links` på issuer + sub).
* Heartbeat (A4) ved oppstart, ved endret ekstern adresse/servernavn og hver 6. time.
* Implementert i `server/src/cloud/` – endepunktene står i docs/API.md «Skjold Cloud».

## D. Automatisk fjerntilgang via Skjold-domene (bestemt 29.11.2026)

Ingen Cloudflare-oppsett hos eieren. Skjold Cloud lager tunnel + DNS, medieserveren kjører cloudflared selv.

### D1. Adresse
* `https://media-<navn>.skjold-lab.com` – **første nivå** under sonen, slik at Cloudflare Universal SSL dekker det
  gratis (to nivåer, f.eks. `x.media.skjold-lab.com`, krever Advanced Certificate Manager).
* `<navn>` foreslås fra servernavnet (a–z, 0–9, bindestrek, 3–30 tegn) og kan endres på godkjenningssiden.
  Unikt per sone; reserverte navn (hjem, api, www, cloud, admin …) avvises.
* Sonen er konfigurerbar hos Skjold-hjem (`MEDIA_TUNNEL_ZONE`, standard `skjold-lab.com`).

### D2. Skjold-hjem ved godkjenning (avkrysning «Slå på fjerntilgang», på som standard)
Med en Cloudflare API-nøkkel (Account › Cloudflare Tunnel: Edit, Zone › DNS: Edit for sonen):
1. `POST /accounts/{account_id}/cfd_tunnel` `{ "name": "skjold-media-<server_id>", "config_src": "cloudflare" }`
2. `PUT /accounts/{account_id}/cfd_tunnel/{tunnel_id}/configurations`
   `{ "config": { "ingress": [ { "hostname": "media-<navn>.skjold-lab.com", "service": "http://127.0.0.1:7979",
   "originRequest": { "noTLSVerify": true } }, { "service": "http_status:404" } ] } }`
   (port fra serverens `urls.local`/start-kallet, felt `port`)
3. DNS: `CNAME media-<navn>` → `<tunnel_id>.cfargotunnel.com`, proxied.
4. Hentes: `GET /accounts/{account_id}/cfd_tunnel/{tunnel_id}/token`.
5. Vertsnavnet må **ikke** ligge bak Cloudflare Access (appene og Skjold-innloggingen håndterer tilgang). Finnes
   det en wildcard-Access-app på sonen, lag en Bypass for `media-*`.
6. `https://media-<navn>.skjold-lab.com/api/auth/skjold/callback` legges til OIDC-klientens redirect-URI-er og
   som `urls.remote` på tjenesten i /cloud.

Poll-svaret (A3) får i tillegg:
```json
"remote": { "enabled": true, "hostname": "media-hjemme.skjold-lab.com", "url": "https://media-hjemme.skjold-lab.com",
            "tunnel_id": "…", "tunnel_token": "eyJ…" }
```
* `PUT /api/cloud/servers/{id}/remote` (Basic) `{ "enabled": true|false, "name"?: "…" }` → slår på/av eller bytter
  navn; svar som `remote` over (nytt token hvis tunnelen ble laget på nytt).
* `DELETE /api/cloud/servers/{id}` sletter også tunnel og DNS-post.

### D3. Medieserveren
* Docker-imaget inneholder `cloudflared` (amd64/arm64).
* Når `remote.tunnel_token` finnes og fjerntilgang er på: serveren starter `cloudflared tunnel --no-autoupdate
  run --token …` som barneprosess (token via miljøvariabelen `TUNNEL_TOKEN`, ikke på kommandolinjen), restarter
  med backoff, og leser loggen for «Registered tunnel connection» → status «Tilkoblet».
* `remoteUrl` settes automatisk til `remote.url` (med mindre admin har satt en egen adresse – flagget
  `remoteUrlManual`; tømmer admin feltet, tar Skjold-domenet over igjen).
* Poll-svaret (A3) har alltid `remote`: `{ enabled: true, hostname, url, tunnel_id, tunnel_token }` eller
  `{ enabled: false, error? }` (f.eks. godkjent av en ikke-admin, eller CF-nøkkel mangler). Feilen vises som
  «Fjerntilgang ble ikke slått på: <error>».
* `PUT …/remote` gir `tunnel_token` når `enabled`; nytt navn = ny tunnel (gammel slettes), samme navn = samme tunnel
  med nytt token → serveren restarter cloudflared når tokenet endres. Feil: `403` «Bare administratorer kan slå på
  fjerntilgang», `503` «Fjerntilgang er ikke satt opp i Skjold Cloud ennå», `400 { error: "remote_failed", message }`.
* Navn valideres likt på begge sider: 3–30 tegn a–z 0–9 og bindestrek, ikke først/sist, ikke `--`.
* Binær: `CLOUDFLARED_PATH`, ellers `cloudflared` i PATH, ellers `/usr/local/bin/cloudflared`; mangler den →
  status «Feil – cloudflared finnes ikke i imaget». Backoff 2 s → maks 5 min. Stoppes ved avslutning, når
  fjerntilgang slås av og ved frakobling.
* Innstillinger → Server → Skjold Cloud: «Fjerntilgang» av/på, adresse med kopiknapp, status (Tilkoblet /
  Kobler til / Feil), «Bytt adresse».
* Egen Cloudflare-tunnel (docs/CLOUDFLARE.md) virker fortsatt for de som vil bruke eget domene.

### D4. Merk
Video gjennom Cloudflares proxy på gratisplanen er en gråsone i Cloudflares vilkår. Siden sonen også bærer
Skjold-hjem, bør `MEDIA_TUNNEL_ZONE` på sikt være et eget domene (f.eks. et rimelig `skjold-media.net`), så et
eventuelt problem ikke rammer resten av Skjold Lab.

## E. Senere
* Deling av servere med familie via Skjold-konto – se F.

## F. Brukere og profilbilder fra Skjold Cloud (bestemt 29.11.2026, hjem: pult-forsterker #566)

### F1. Skjold-hjem
`GET /api/cloud/servers/{id}/members` (Basic `server_id:server_secret`) →
```json
[{ "sub": "…", "name": "Kari", "email": "kari@eksempel.no",
   "picture": "https://hjem.skjold-lab.com/oauth/bilde/<sub>?v=<12 hex>" | null,
   "role": "owner" | "admin" | "member", "added_at": "2026-11-29T10:00:00Z" }]
```
* Personene eieren har delt serveren med i /cloud; eieren er alltid med (først).
* `?since=` ignoreres – alltid hele listen; fjernede er utelatt, så medieserveren finner dem ved å sammenligne.
* `sub` er den samme som i id_token. `name` faller tilbake til e-postens del før @.
* `picture` er offentlig; `v` endres når bildet endres. `null` = ingen bilde. id_token/userinfo bruker samme format.
* Medlemmer logger inn med «Logg inn med Skjold» (samtykkeside første gang).
* Eldre hjem-versjoner svarer `404` – medieserveren hopper da stille over synkroniseringen.

### F2. Medieserveren
* Synk etter kobling, ved hver heartbeat (6 t), «Synkroniser nå»/«Oppdater», og ved Skjold-innlogging (maks 1/min;
  token-exchange med ukjent `sub` synker én gang før `not_linked`).
* Hvert medlem får en lokal bruker (brukernavn fra e-post/navn, unikt), koblet på `sub`, `source = 'skjold'`, uten
  brukbart passord. Eieren er admin som koblet til. `owner`/`admin` → administrator, `member` → vanlig bruker – bare for
  brukere med `source = 'skjold'`, og admin som koblet til degraderes aldri.
* Navn (`display_name`) og bilde oppdateres ved hver synk og ved hver Skjold-innlogging (id_token/userinfo).
* Fjernet i Skjold Cloud → brukeren **deaktiveres** (`active = 0`, tokens slettes, historikk beholdes); legges den til
  igjen, aktiveres den igjen.
* Profilbilder: bare https, bare `image/*`, maks 2 MB; skaleres til 256×256 JPEG med ffmpeg og lagres i
  `<dataDir>/avatars/<userId>.jpg`. Hentes på nytt når URL-en endres (ellers etter 24 t). `picture: null` → bildet
  fjernes (initialer). Et opplastet bilde (`PUT /api/me/avatar`) overskrives ikke av Skjold.
* Web: «Brukere fra Skjold Cloud» i Skjold Cloud-panelet; avatar i kontomenyen.
