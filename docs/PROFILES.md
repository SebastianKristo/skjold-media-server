# Profiler – «Hvem ser på?» (husstand, barneprofiler, PIN)

Mål (eieren, 29.11.2026, Silo-inspirert Apple TV-design): én enhet (TV, nettbrett, nettleser) kan bytte mellom
brukerne i husstanden uten passord. Hver profil har egen historikk, «Fortsett å se», favoritter og innstillinger.
Barneprofiler ser bare innhold innenfor en aldersgrense.

## Modell
`users` får: `profile_avatar` (emoji/farge-avatar når det ikke finnes bilde: `{ "kind": "emoji", "value": "😎",
"bg": "#F0C46A" }`), `is_kid` (bool), `max_rating` (f.eks. `"9"`, `"12"`, `"A"` – norske aldersgrenser + TV-
klassifisering mappes), `pin_hash` (valgfri 4-sifret PIN, scrypt), `in_household` (bool, standard true for
brukere fra Skjold Cloud og brukere opprettet av admin).

Enheter (`tokens`) får `household_device` (bool): en enhet som er logget inn av en administrator (eller eieren
via Skjold Cloud) og har slått på «Del enheten med husstanden» (standard på for TV/tvOS/Android TV).

## API
* `GET /api/profiles` (krever token på en husstandsenhet) →
  `[{ id, name, avatarUrl, avatar, isKid, hasPin, isAdmin, active: boolean (denne enheten bruker profilen) }]`
* `POST /api/profiles/:id/switch { pin? }` → `{ token, user }` – nytt token for samme enhet (samme deviceId/navn),
  det gamle blir ugyldig. Feil PIN: `401 { error: "pin" }`, 5 feil → 60 s sperre.
* `POST /api/profiles` (admin) `{ name, avatar?, isKid?, maxRating?, pin? }` → oppretter husstandsprofil uten passord.
* `PATCH /api/profiles/:id` (admin, eller brukeren selv for avatar/PIN) · `DELETE /api/profiles/:id` (admin).
* `PATCH /api/me/device { householdDevice: boolean }` (admin-token).
* `/api/system/info` får `profiles: { enabled: true }`.

## Barnefilter
Alle lister, søk, hjem, kalender, detaljer og avspilling filtrerer bort elementer med høyere `officialRating`
enn profilens `max_rating` (ukjent aldersgrense = skjult for barneprofiler). Mapping: A/G/TV-Y/TV-G = 0, 6/7/TV-Y7 = 6–7,
9/PG/TV-PG = 9, 12/PG-13/TV-14 = 12, 15 = 15, 16/R = 16, 18/NC-17/TV-MA = 18. I Jellyfin-modus settes i tillegg
`MaxParentalRating` på profilens Jellyfin-bruker.

## Klienter
* **Apple TV / tvOS** (Silo-design): «Hvem ser på?» etter innlogging og fra avataren øverst til høyre – store runde
  avatarer i rad, valgt profil med lys ring, «BARN»-merke, «Legg til profil» (+), og nederst «Bytt server» /
  «Logg ut». PIN-tastatur på skjermen.
* **iPhone/iPad, Android, web**: samme velger fra profilmenyen («Bytt profil»), og som oppstartsskjerm når enheten
  er en husstandsenhet.
