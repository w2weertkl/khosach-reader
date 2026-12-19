#!/usr/bin/env bash
# Encode data/ambient/*.wav → *.ogg (host KHÔNG có ffmpeg → dùng container alpine).
# OGG nhỏ hơn ~10×, MediaPlayer Android phát được OGG/Vorbis gốc.
set -euo pipefail
cd "$(dirname "$0")/.."

docker run --rm -v "$PWD/data/ambient":/a alpine:latest sh -c '
    apk add --no-cache ffmpeg >/dev/null 2>&1 || { echo "APK_ADD_FAIL"; exit 1; }
    for f in /a/*.wav; do
        [ -e "$f" ] || continue
        ffmpeg -nostdin -loglevel error -y -i "$f" \
            -c:a libvorbis -q:a 3 -ar 22050 -ac 1 "${f%.wav}.ogg" || exit 1
    done
    ls -la /a/*.ogg
' || { echo "ENCODE_FAIL"; exit 1; }
echo "OGG_DONE"
