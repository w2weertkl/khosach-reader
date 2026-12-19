#!/usr/bin/env bash
# Chạy toàn bộ test server syncbox trong docker (host không cần Node).
#   bash test/run.sh
set -euo pipefail
cd "$(dirname "$0")/.."

docker run --rm -v "$PWD":/w -w /w node:22-alpine sh -c '
  set -e
  apk add --no-cache bash curl >/dev/null
  echo "--- unit + api (node --test) ---"
  node --test test/*.test.mjs
  echo "--- smoke (HTTP + mock D1/R2) ---"
  bash test/smoke.sh
'
