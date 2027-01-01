#!/bin/bash
# Collects what Murmur needs to use Whisper into whisper/build. The next build puts it in the app.
# Needs `brew install whisper-cpp`, and the speech model as whisper/model.bin. With `brew install
# llama.cpp` too, Murmur can also use the cleanup model, which whisper/get-cleanup-model.sh downloads.
set -euo pipefail
cd "$(dirname "$0")"

if [ ! -f model.bin ]; then
  cat >&2 <<'END'
The speech model is missing. It's a free 574 MB download:
curl -L -o mac/whisper/model.bin https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin
END
  exit 1
fi
whisper=$(brew --prefix whisper-cpp) ggml=$(brew --prefix ggml) omp=$(brew --prefix libomp)

rm -rf build
mkdir -p build/lib
cp "$whisper/lib/libwhisper.1.dylib" "$ggml"/lib/libggml{,-base}.1.dylib "$ggml"/libexec/libggml-*.so \
  "$omp/lib/libomp.dylib" build/lib
cleanup=()
if llama=$(brew --prefix --installed llama.cpp 2>/dev/null); then
  cp "$llama/lib/libllama.1.dylib" build/lib
  cleanup=(cleanup.c -I"$llama/include" -L"$llama/lib" -lllama)
fi
chmod u+w build/lib/*
clang -O2 -dynamiclib -arch arm64 -o build/lib/libmurmurwhisper.dylib bridge.c ${cleanup[@]+"${cleanup[@]}"} \
  -I"$whisper/include" -I"$ggml/include" -L"$whisper/lib" -L"$ggml/lib" -lwhisper -lggml -lggml-base

# Make them look for each other in the app instead of in Homebrew's folders.
for file in build/lib/*; do
  install_name_tool -id "@loader_path/$(basename "$file")" "$file" 2>/dev/null
  otool -L "$file" | awk '/homebrew|@rpath/ {print $1}' | while read -r path; do
    install_name_tool -change "$path" "@loader_path/$(basename "$path")" "$file" 2>/dev/null
  done
  otool -l "$file" | awk '/LC_RPATH/ {found = 1} found && $1 == "path" {print $2; found = 0}' |
    while read -r path; do install_name_tool -delete_rpath "$path" "$file" 2>/dev/null; done
  codesign --force --sign - "$file" 2>/dev/null
  if otool -L "$file" | grep -qE "homebrew|@rpath"; then echo "$file still needs Homebrew" >&2; exit 1; fi
done
otool -L build/lib/* | awk '/@loader_path/ {print $1}' | sort -u | while read -r path; do
  if [ ! -f "build/lib/$(basename "$path")" ]; then echo "$(basename "$path") is missing" >&2; exit 1; fi
done
cp -c model.bin build/whisper.bin
{
  cat "$whisper/LICENSE"
  printf '\n\nlibomp, from the LLVM Project (Apache License 2.0 with LLVM Exceptions):\n\n'
  cat "$omp"/LICENSE* 2>/dev/null || echo "https://llvm.org/LICENSE.txt"
  if [ -n "${llama:-}" ]; then
    printf '\n\nllama.cpp (MIT License):\n\n'
    cat "$llama/LICENSE"
  fi
} > build/whisper-license.txt
echo "Ready. Whisper${llama:+ and smarter cleanup} will be part of the next build."
