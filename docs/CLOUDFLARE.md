# Se Skjold utenfor hjemmet med Cloudflare Tunnel

Cloudflare Tunnel lager en kryptert, utgående forbindelse fra serveren din til Cloudflare.
Du trenger **ikke** åpne porter i ruteren, ikke fast IP-adresse, og du får gyldig HTTPS automatisk.

```
iPhone / Android / nettleser ──HTTPS──▶ Cloudflare ◀──tunnel── cloudflared ──▶ skjold:7979
```

## Forutsetninger
* Et domene som bruker Cloudflare som DNS (gratisplanen holder).
* Skjold kjører med `docker compose` (se README).

## 1. Opprett tunnelen
1. Gå til <https://one.dash.cloudflare.com> → **Networks → Tunnels → Create a tunnel**.
2. Velg **Cloudflared**, gi den et navn (f.eks. `skjold`).
3. Under «Install and run a connector» velger du **Docker** og kopierer *tokenet* (den lange strengen etter `--token`).
4. Lim tokenet inn i `.env`:
   ```
   CLOUDFLARE_TUNNEL_TOKEN=eyJhIjoi...
   SKJOLD_REMOTE_URL=https://media.dittdomene.no
   ```
5. Under **Public Hostname** legger du til:
   | Felt | Verdi |
   |---|---|
   | Subdomain | `media` |
   | Domain | `dittdomene.no` |
   | Type | `HTTP` |
   | URL | `skjold:7979` |

## 2. Start
```bash
docker compose --profile remote up -d
```
Åpne `https://media.dittdomene.no` – du skal se innloggingssiden. I appene skriver du inn samme adresse
som server (den virker både hjemme og ute). Hjemme kan du i stedet bruke den lokale adressen
(`http://192.168.x.x:7979`) for full hastighet. Serveren forteller klientene om de kommer inn utenfra
(`isRemote` i `/api/system/info`), slik at de kan velge lavere standardkvalitet.

## 3. Anbefalte innstillinger i Cloudflare
* **Caching → Cache Rules**: lag en regel `URI Path starts with /api/` → **Bypass cache**.
  (Skjold sender allerede `Cache-Control: private, no-store`, dette er ekstra sikkerhet.)
* **Speed → Optimization**: slå av *Rocket Loader* for domenet (kan ødelegge webappen).
* **Network**: la *WebSockets* og *HTTP/2* være på.
* **SSL/TLS**: «Full» er ikke nødvendig – tunnelen er allerede kryptert ende-til-ende mot Cloudflare.

## 4. Sikkerhet
* Bruk sterke passord – Skjold-kontoene er det som beskytter biblioteket ditt. Innlogging blokkeres i 60 s etter 5 feil.
* Vil du ha et ekstra lag for **nettleseren**, kan du sette opp **Cloudflare Access** (Zero Trust → Access → Applications)
  med e-post-PIN. Merk at de native appene (iOS/Android/TV) ikke kan logge inn gjennom Access sin nettside;
  lag da en *Bypass*-policy for stiene `/api/*` eller bruk Access kun for en egen admin-hostname.
* Begrens gjerne admin-funksjoner til hjemmenettet ved å bruke en egen bruker uten administratorrettigheter når du er ute.

## 5. Båndbredde og vilkår
Cloudflare sine vilkår er laget for nettsider, ikke for store mengder video. Til personlig bruk med
noen få brukere fungerer det fint i praksis, men:
* Sett **Kvalitet på mobildata** (Innstillinger → Avspilling) til f.eks. *720p (3 Mbps)* eller lavere.
* Bruk **Last ned** for lange reiser – filen konverteres på serveren og spilles av lokalt uten nett.
* Trenger du mye ekstern strømming i original kvalitet, er WireGuard/Tailscale til hjemmenettet et godt alternativ
  (pek appen mot den lokale adressen).
