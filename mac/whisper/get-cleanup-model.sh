#!/bin/bash
# Downloads the model for smarter cleanup: Google's Gemma 4 E4B, 5.15 GB, free under the Apache 2.0
# license. Murmur finds it the next time it starts. Run it again to carry on after an interruption.
set -euo pipefail
folder="$HOME/Library/Application Support/Murmur/Models"
file="$folder/gemma-4-E4B_q4_0-it.gguf"
sum=676c35070db6dbe52f93e9c864ee0fba4eddea94b9c875d9cb10daff453fbaee

if [ -f "$file" ]; then echo "The model is already there."; exit 0; fi
mkdir -p "$folder"
if [ "$(stat -f %z "$file.part" 2>/dev/null || echo 0)" -lt 5154941280 ]; then
  curl -fL --retry 5 -C - -o "$file.part" \
    https://huggingface.co/google/gemma-4-E4B-it-qat-q4_0-gguf/resolve/main/gemma-4-E4B_q4_0-it.gguf
fi
echo "Checking it"
if [ "$(shasum -a 256 "$file.part" | cut -d ' ' -f 1)" != $sum ]; then
  echo "The download is damaged. Delete $file.part and try again." >&2
  exit 1
fi
mv "$file.part" "$file"
echo "Ready. Quit Murmur and open it again."
