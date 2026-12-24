#!/bin/bash
# Runs the unit tests.
set -euo pipefail
cd "$(dirname "$0")"

xcodegen generate --quiet
xcodebuild -project Murmur.xcodeproj -scheme Murmur -derivedDataPath build -quiet test
