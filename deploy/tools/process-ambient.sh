#!/usr/bin/env bash
# Gia công bản thu thật → data/ambient/*.ogg (ffmpeg + numpy trong container).
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p /tmp/opencode
docker run --rm -v "$PWD":/w -v /tmp/opencode:/tmp/opencode -w /w alpine:latest sh -c \
    'apk add --no-cache ffmpeg python3 py3-numpy >/dev/null 2>&1 && python3 tools/process-ambient.py'
