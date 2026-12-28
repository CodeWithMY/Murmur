#!/bin/bash
# Xcode runs this to put Whisper in the app, if whisper/prepare.sh has been run. Without it, Murmur
# uses Apple's speech engine alone.
set -euo pipefail
from="$SRCROOT/whisper/build"
libraries="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
resources="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"

rm -rf "${libraries:?}" "${resources:?}"/whisper*
if [ ! -d "$from" ]; then
  echo "Building without Whisper"
  exit 0
fi
# Notarization requires a secure timestamp on every signed file. Ad hoc signing (identity "-") has none.
identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
timestamp=--timestamp=none
if [ "$identity" != "-" ]; then timestamp=--timestamp; fi
mkdir -p "$libraries"
for file in "$from"/lib/*; do
  cp "$file" "$libraries"
  codesign --force --options runtime "$timestamp" --sign "$identity" "$libraries/$(basename "$file")"
done
cp -c "$from/whisper.bin" "$from/whisper-license.txt" "$resources"
