#!/bin/bash
# Henter siste kode, lager Xcode-prosjektet på nytt og åpner det i Xcode.
# Bruk: ./apps/apple/oppdater.sh   (fra hvor som helst i repoet)
set -euo pipefail
cd "$(dirname "$0")"
git pull origin "$(git rev-parse --abbrev-ref HEAD)"
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen
open Skjold.xcodeproj
