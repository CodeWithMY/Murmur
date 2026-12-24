#!/bin/bash
# Builds Murmur and (re)launches it.
set -euo pipefail
cd "$(dirname "$0")"

uv sync --quiet --project ../brain
xcodegen generate --quiet
xcodebuild -project Murmur.xcodeproj -scheme Murmur -configuration Release \
  -derivedDataPath build -quiet build

pkill -x Murmur || true
while pgrep -xq Murmur; do sleep 0.1; done
open build/Build/Products/Release/Murmur.app
