# Installere Skjold på Unraid

Skjold publiseres som et ferdig Docker-image på GitHub Container Registry:
`ghcr.io/sebastiankristo/skjold-media-server:latest` (bygges automatisk av GitHub Actions ved hver push).

## 1. Legg inn malen (én gang)
Åpne **Terminal** i Unraid (ikonet `>_` øverst til høyre) og kjør:
```bash
wget -O /boot/config/plugins/dockerMan/templates-user/my-Skjold.xml https://raw.githubusercontent.com/SebastianKristo/skjold-media-server/claude/pensive-gates-lyq6tn/unraid/skjold.xml
```

## 2. Opprett containeren
1. Gå til **Docker → Add Container**.
2. Velg **Skjold** i nedtrekkslisten *Template* (under «User templates»).
3. Fyll inn:
   | Felt | Eksempel |
   |---|---|
   | Appdata | `/mnt/user/appdata/skjold` |
   | Filmer | `/mnt/user/Media/Filmer` (din egen share) |
   | Serier | `/mnt/user/Media/Serier` |
   | TMDB API-nøkkel | fra <https://www.themoviedb.org/settings/api> |
   | Maskinvarekoding | `vaapi` hvis du har Intel-iGPU eller AMD, ellers `none` |
4. Trykk **Apply**. Unraid laster ned imaget og starter Skjold.

## 3. Første oppstart
Åpne `http://<unraid-ip>:7979` (eller klikk Skjold-ikonet → **WebUI**), opprett administratorkonto, og
bibliotekene Filmer og Serier skannes automatisk. Følg fremdriften under **Innstillinger → Oppgaver**.

## Maskinvaretranskoding
* **Intel iGPU (Quick Sync) / AMD:** sett *Maskinvarekoding* = `vaapi`, og behold enheten `/dev/dri`
  (vis «Show more settings»). Sjekk først at `/dev/dri` finnes: `ls /dev/dri` i terminalen.
  Med eldre Intel-CPU-er kan pluginen *Intel GPU TOP* hjelpe å aktivere driveren.
* **NVIDIA:** installer pluginen *Nvidia-Driver*, sett *Maskinvarekoding* = `nvenc`, fjern `/dev/dri`, og legg til i
  *Extra Parameters*: `--runtime=nvidia`, og variablene `NVIDIA_VISIBLE_DEVICES=all` og `NVIDIA_DRIVER_CAPABILITIES=all`.

## Transkoding i RAM (valgfritt, sparer diskslitasje)
Sett *Transkodingsmappe* til `/tmp/skjold-transcode`. Unraid har `/tmp` i RAM; Skjold rydder mappen selv.

## Tilgang utenfra (Cloudflare Tunnel)
Enklest på Unraid: installer **cloudflared** fra *Apps* (Community Applications), lim inn tunnel-tokenet, og i
Cloudflare peker du public hostname til `http://<unraid-ip>:7979`. Sett *Ekstern adresse* i Skjold-malen til
`https://media.dittdomene.no`. Detaljer og anbefalte innstillinger: [CLOUDFLARE.md](CLOUDFLARE.md).

## Oppdatere
**Docker → Skjold → Check for updates** (eller «Force update» i avansert visning). Data i appdata beholdes.
`:latest` er alltid en testet utgivelse; `:next` er siste byggede utviklingsversjon (kan være uferdig).

### Oppdatering til 0.5 (Jellyfin-motor som standard, Sonarr/Radarr, profiler)
1. Lag en kopi av appdata-mappa til Skjold, og trykk **Force update**.
2. **Første oppstart tar noen minutter ekstra:** Skjold starter den innebygde Jellyfin-motoren, setter den opp, flytter
   bibliotekene og hva du har sett, og Jellyfin matcher filmer og serier og henter omslag/metadata – **uten nøkler**.
   Følg med i **Logs** («Medie-motor: Jellyfin … klar»). Store bibliotek fyller seg inn de neste minuttene.
   (Servere med TMDB-nøkkel beholder Skjolds egen motor – bytt under **Admin › Integrasjoner › Motor**.)
3. Sonarr/Radarr: **Admin › Integrasjoner › Nedlastere** – adresse + API-nøkkel, «Test tilkobling».
4. Profiler: **Admin › Brukere** (barneprofil, aldersgrense, PIN) og **Konto › Enheter** («Del enheten med husstanden»).
5. Tilbake: repository `ghcr.io/sebastiankristo/skjold-media-server:sha-5472057` (0.4.0).

### Oppdatering til 0.4 (ny web, admin, Skjold Cloud, casting)
1. **Rediger containeren** og legg inn **Lokal adresse** (`SKJOLD_LOCAL_URLS`) = `http://<unraid-ip>:7979`
   (mangler feltet: «Add another Path, Port, Variable…» → Variable, key `SKJOLD_LOCAL_URLS`). Brukes av casting
   (Chromecast/AirPlay) og Skjold Cloud – i Docker ser Skjold ellers bare containerens egen IP.
2. Lag gjerne en kopi av appdata-mappa til Skjold først, og trykk så **Apply / Force update**.
3. Åpne Skjold → avatar → **Administrer server**: Dashbordet viser «Trenger oppmerksomhet» hvis noe mangler.
   Under **Konfigurer › Server › Skjold Cloud** kan du koble til med kode (fjerntilgang, «Logg inn med Skjold»,
   brukere med profilbilder).
4. Skjold bruker fortsatt sin egen motor. **Jellyfin-motoren er beta** og slås på under
   **Admin › Integrasjoner › Motor** (eller `SKJOLD_ENGINE=jellyfin`) – ikke anbefalt ennå: serier vises foreløpig
   uten sesonger i Jellyfin-modus.
5. Noe galt? Sett repository til `ghcr.io/sebastiankristo/skjold-media-server:sha-c5a6977` for å gå tilbake.

## Feilsøking
* **Får ikke lastet ned imaget («denied» / «unauthorized»):** pakken på GitHub kan være privat. Gå til
  GitHub → profil → **Packages → skjold-media-server → Package settings → Change visibility → Public**.
* **Logger:** klikk Skjold-ikonet → **Logs**.
* **Biblioteket er tomt:** sjekk at mappene er riktige og at filene følger navneformatet i README
  (`Film (2019)/Film (2019).mkv`, `Serie/Season 01/Serie - S01E01.mkv`).
