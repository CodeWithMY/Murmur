#!/bin/bash
# Makes the Murmur zip for people outside your Mac. It signs the app with your Developer ID
# certificate, has Apple notarize it, staples the approval to it and writes dist/Murmur-<version>.zip.
#
# Run from the mac folder:   ./release.sh <notary-profile>
#
# One-time setup, which only you can do (it asks for an app-specific password from appleid.apple.com):
#   xcrun notarytool store-credentials <notary-profile> --apple-id <your Apple ID> --team-id EYLAL26BDZ
set -euo pipefail
cd "$(dirname "$0")"

profile="${1:?Usage: ./release.sh <notary-profile>}"
team=EYLAL26BDZ
version=$(sed -n 's/.*MARKETING_VERSION: "\([^"]*\)".*/\1/p' project.yml)
out=../dist/release
archive="$out/Murmur.xcarchive"
export_dir="$out/export"
app="$export_dir/Murmur.app"
zip="../dist/Murmur-$version.zip"

rm -rf "${out:?}" && mkdir -p "$out"
cat > "$out/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$team</string>
  <key>signingStyle</key><string>automatic</string>
</dict></plist>
PLIST

echo "== Building the release archive"
xcodebuild archive -project Murmur.xcodeproj -scheme Murmur -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$archive" -quiet

echo "== Signing with Developer ID"
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$export_dir" \
  -exportOptionsPlist "$out/export.plist" -quiet

echo "== Checking every signature"
codesign --verify --deep --strict --verbose=2 "$app"
shopt -s nullglob
for file in "$app"/Contents/Frameworks/* "$app"; do
  info=$(codesign -dvv "$file" 2>&1 || true)
  if ! grep -q "Authority=Developer ID Application" <<<"$info" || ! grep -q "^Timestamp=" <<<"$info"; then
    echo "Not signed with Developer ID and a timestamp: $file"
    exit 1
  fi
  if ! grep -q "flags=0x10000(runtime)" <<<"$info"; then
    echo "Hardened runtime is off: $file"
    exit 1
  fi
done

echo "== Sending to Apple for notarization (usually a few minutes)"
upload="$out/Murmur-upload.zip"
ditto -c -k --keepParent "$app" "$upload"
submit="$out/notary-submit.txt"
xcrun notarytool submit "$upload" --keychain-profile "$profile" --wait > "$submit" 2>&1 || true
cat "$submit"
if ! grep -q "status: Accepted" "$submit"; then
  id=$(sed -n 's/^ *id: //p' "$submit" | head -1)
  [ -n "$id" ] && xcrun notarytool log "$id" --keychain-profile "$profile"
  echo "Notarization was not accepted. The log above says why."
  exit 1
fi

echo "== Attaching the approval and checking it"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=4 "$app"

echo "== Writing $zip"
rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"
ls -lh "$zip"
