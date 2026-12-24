#!/bin/bash
# Builds Murmur and installs it in /Applications.
set -euo pipefail
cd "$(dirname "$0")"

id=com.codewithmy.murmur
if [ -e /Applications/Murmur.app ] &&
  [ "$(defaults read /Applications/Murmur.app/Contents/Info CFBundleIdentifier)" != $id ]; then
  echo "/Applications/Murmur.app is a different app, so nothing was changed." >&2
  exit 1
fi

xcodegen generate --quiet
# Without the entitlement that lets other programs inspect Murmur, which only debugging needs.
xcodebuild -project Murmur.xcodeproj -scheme Murmur -configuration Release \
  -derivedDataPath build -quiet CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build
app=build/Build/Products/Release/Murmur.app

codesign --verify --deep --strict "$app"
if ! codesign -d --entitlements - --xml "$app" 2>/dev/null | grep device.audio-input > /dev/null; then
  echo "This build couldn't use the microphone, so nothing was installed." >&2
  exit 1
fi

pkill -x Murmur || true
while pgrep -xq Murmur; do sleep 0.1; done
rm -rf /Applications/Murmur.app
ditto "$app" /Applications/Murmur.app
# A clean environment, so Murmur gets nothing from this shell, such as an API key.
env -i HOME="$HOME" PATH=/usr/bin:/bin open /Applications/Murmur.app
