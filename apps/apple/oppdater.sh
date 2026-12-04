#!/bin/bash
# Henter siste kode fra main, lager Xcode-prosjektet på nytt og åpner det i Xcode.
# Bruk: ./media/apps/apple/oppdater.sh   (fra hvor som helst i repoet)
set -euo pipefail
cd "$(dirname "$0")"

# Alltid main: står du på en annen gren, får du ikke det som er flettet.
gren="$(git rev-parse --abbrev-ref HEAD)"
if [ "$gren" != "main" ]; then
  if [ -n "$(git status --porcelain)" ]; then
    echo "Du står på grenen «$gren» og har endringer som ikke er lagret i git."
    echo "Lagre dem først (git stash), og kjør skriptet igjen."
    exit 1
  fi
  echo "Bytter fra «$gren» til main …"
  git checkout main
fi
git pull --ff-only origin main
echo "Bygger fra: $(git log -1 --format='%h %s (%cr)')"

command -v xcodegen >/dev/null || brew install xcodegen
xcodegen

# Gamle byggfiler kan gi gammelt innhold (for eksempel appikonet). Slett bare Skjold sine.
rm -rf "$HOME/Library/Developer/Xcode/DerivedData"/Skjold-* 2>/dev/null || true

open Skjold.xcodeproj
echo "Åpnet $(pwd)/Skjold.xcodeproj"
echo "I Xcode: Product › Clean Build Folder (⇧⌘K), så ⌘R. Slett appen på telefonen først hvis ikonet ikke endrer seg."
