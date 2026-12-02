#!/bin/bash
# Starter Mac-appen på flere måter og samler det som trengs for å finne et krasj ved oppstart
# (.github/workflows/mac-oppstart.yml). Bruk: kjor.sh <Skjold.app> <mappe for resultater>
#
# Hvert forsøk:
#   1. starter appen (stdout/stderr til fil), venter VENT sekunder
#   2. sjekker om prosessen lever, lister vinduene og tar skjermbilde
#   3. skriver nye krasjrapporter (.ips) og loggen fra appen til jobbloggen
set -u
APP="$1"
OUT="$2"
VENT="${VENT:-25}"
BID=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Contents/Info.plist")
EXE="$APP/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$APP/Contents/Info.plist")"
CONTAINER="$HOME/Library/Containers/$BID"
RAPPORTER="$HOME/Library/Logs/DiagnosticReports"
HER="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$OUT" "$RAPPORTER"
touch "$OUT/.kjente-rapporter"

echo "Appen: $APP ($BID)"
codesign -dvv --entitlements - "$APP" 2>&1 | head -30 || true

stopp() {
  pkill -9 -x Skjold 2>/dev/null || true
  sleep 2
}

nullstill() {
  stopp
  rm -rf "$CONTAINER" "$HOME/Library/Saved Application State/$BID.savedState"
  defaults delete "$BID" 2>/dev/null || true
}

lagret_tilstand() {
  echo "--- Lagret vinduestilstand:"
  find "$CONTAINER/Data/Library/Saved Application State" "$HOME/Library/Saved Application State/$BID.savedState" \
    -maxdepth 2 2>/dev/null | head -20 || true
}

# Skriver en fil til jobbloggen: som tekst hvis den er liten, ellers gzip + base64 i linjer «FIL:<navn>:<base64>».
vis_fil() {
  local fil="$1" navn="$2"
  [ -s "$fil" ] || { echo "($navn er tom)"; return; }
  local str
  str=$(wc -c < "$fil" | tr -d ' ')
  if [ "$str" -lt 12000 ]; then
    echo "----- $navn ($str byte) -----"
    cat "$fil"
    echo "----- slutt på $navn -----"
  else
    echo "----- $navn ($str byte): siste 80 linjer, hele filen som FIL:$navn -----"
    tail -80 "$fil"
    gzip -9 -c "$fil" | base64 | tr -d '\n' | fold -w 8000 | sed "s/^/FIL:$navn:/"
    echo
  fi
}

# Krasjrapportene: et kort sammendrag (tråd, unntak, rammene i appen med fil og linje) og hele rapporten som FIL:.
vis_krasj() {
  local navn="$1" n=0
  sleep 5 # ReportCrash bruker litt tid
  for f in "$RAPPORTER"/Skjold*.ips "$RAPPORTER"/Skjold*.crash; do
    [ -f "$f" ] || continue
    grep -qxF "$f" "$OUT/.kjente-rapporter" && continue
    echo "$f" >> "$OUT/.kjente-rapporter"
    n=$((n + 1))
    echo "===== KRASJRAPPORT ($navn): $(basename "$f") ====="
    python3 -I "$HER/krasj.py" "$f" "${DSYM_DIR:-}" || true
    vis_fil "$f" "krasj-$navn-$n.ips"
  done
  [ "$n" -eq 0 ] && echo "Ingen ny krasjrapport etter $navn."
}

forsok() {
  local navn="$1"; shift
  echo
  echo "################ FORSØK: $navn ################"
  local start
  start=$(date "+%Y-%m-%d %H:%M:%S")
  "$EXE" "$@" > "$OUT/$navn.stdout" 2> "$OUT/$navn.stderr" &
  local pid=$!
  local levde=0
  for _ in $(seq 1 "$VENT"); do
    sleep 1
    if kill -0 "$pid" 2>/dev/null; then levde=$((levde + 1)); else break; fi
  done
  if kill -0 "$pid" 2>/dev/null; then
    echo "RESULTAT $navn: appen kjører fortsatt etter $VENT s (pid $pid)"
  else
    wait "$pid"; local kode=$?
    echo "RESULTAT $navn: appen STOPPET etter ca. $levde s, avslutningskode $kode"
  fi
  swift "$HER/vinduer.swift" 2>&1 | tail -20 || true
  screencapture -x "$OUT/$navn.png" 2>&1 || echo "screencapture feilet"
  vis_fil "$OUT/$navn.stdout" "$navn.stdout"
  vis_fil "$OUT/$navn.stderr" "$navn.stderr"
  log show --start "$start" --style compact \
    --predicate 'process == "Skjold" OR subsystem == "no.kristo.skjold.media"' > "$OUT/$navn.logg" 2>&1 || true
  vis_fil "$OUT/$navn.logg" "$navn.logg"
  vis_krasj "$navn"
}

# Gamle rapporter fra før testen teller ikke.
ls "$RAPPORTER" >/dev/null 2>&1 && for f in "$RAPPORTER"/Skjold*; do [ -f "$f" ] && echo "$f" >> "$OUT/.kjente-rapporter"; done

# Lagrede vinduer skal gjenopprettes også etter vanlig avslutning (som når «Lukk vinduer ved avslutning» er av).
defaults write -g NSQuitAlwaysKeepsWindows -bool true

# 1. Helt fersk: ingen innstillinger, ingen lagret tilstand → oppsettet («Koble til server»).
nullstill
forsok 1-fersk -ApplePersistenceIgnoreState NO
stopp

# 2. Demo.
forsok 2-demo -SkjoldDemo YES -ApplePersistenceIgnoreState NO
stopp

# 3. Innlogget mot en falsk server: adressen i innstillingene og token i nøkkelringen.
python3 -I "$HER/falsk-server.py" 7979 > "$OUT/falsk-server.txt" 2>&1 &
SERVER_PID=$!
sleep 1
security add-generic-password -U -A -a "http://127.0.0.1:7979" -s no.skjold.token -w falsk-token 2>&1 || true
defaults write "$CONTAINER/Data/Library/Preferences/$BID" serverURL "http://127.0.0.1:7979" 2>&1 || true
forsok 3-innlogget -serverURL "http://127.0.0.1:7979" -ApplePersistenceIgnoreState NO
echo "--- Det appen spurte den falske serveren om:"
cat "$OUT/falsk-server.txt" | head -60
stopp

# 4. Gjenoppretting av vinduer: start (innlogget), drep med kill -9 mens vinduet er åpent, start igjen.
#    macOS prøver da å gjenopprette vinduene fra forrige gang.
forsok 4a-for-drap -serverURL "http://127.0.0.1:7979" -ApplePersistenceIgnoreState NO
pkill -9 -x Skjold || true
sleep 2
lagret_tilstand
forsok 4b-gjenopprett -serverURL "http://127.0.0.1:7979" -ApplePersistenceIgnoreState NO
stopp

# 5. Samme med demoen.
forsok 5a-demo-for-drap -SkjoldDemo YES -ApplePersistenceIgnoreState NO
pkill -9 -x Skjold || true
sleep 2
lagret_tilstand
forsok 5b-demo-gjenopprett -SkjoldDemo YES -ApplePersistenceIgnoreState NO
stopp

# 6. Spillervinduet gjenopprettes (krever testkroken -SkjoldPlay; uten den er dette bare en ny demostart).
forsok 6a-spiller -SkjoldDemo YES -SkjoldPlay demo-sintel -ApplePersistenceIgnoreState NO
pkill -9 -x Skjold || true
sleep 2
lagret_tilstand
forsok 6b-spiller-gjenopprett -ApplePersistenceIgnoreState NO
stopp

# 7. Åpnet med «open» (LaunchServices), slik eieren starter appen fra Finder/Dock.
echo
echo "################ FORSØK: 7-open ################"
START7=$(date "+%Y-%m-%d %H:%M:%S")
open -a "$APP" --args -serverURL "http://127.0.0.1:7979" || true
sleep "$VENT"
pgrep -x Skjold >/dev/null && echo "RESULTAT 7-open: appen kjører fortsatt" || echo "RESULTAT 7-open: appen STOPPET"
swift "$HER/vinduer.swift" 2>&1 | tail -20 || true
screencapture -x "$OUT/7-open.png" 2>&1 || true
log show --start "$START7" --style compact \
  --predicate 'process == "Skjold" OR subsystem == "no.kristo.skjold.media"' > "$OUT/7-open.logg" 2>&1 || true
vis_fil "$OUT/7-open.logg" "7-open.logg"
vis_krasj 7-open
stopp

kill "$SERVER_PID" 2>/dev/null || true
echo
echo "Ferdig. Krasjrapporter totalt:"
ls -la "$RAPPORTER" | grep -i skjold || echo "(ingen)"
