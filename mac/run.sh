#!/bin/bash
# Builds Murmur and (re)launches it.
set -euo pipefail
cd "$(dirname "$0")"

xcodegen generate --quiet
xcodebuild -project Murmur.xcodeproj -scheme Murmur -configuration Release \
  -derivedDataPath build -quiet build

pkill -x Murmur || true
while pgrep -xq Murmur; do sleep 0.1; done
# A clean environment, so Murmur gets nothing from this shell, such as an API key.
env -i HOME="$HOME" PATH=/usr/bin:/bin open build/Build/Products/Release/Murmur.app
