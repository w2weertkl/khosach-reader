#!/usr/bin/env bash
# Verify gate cho dự án koreader — chạy trên host, không cần thiết bị.
#
#   bash deploy/verify.sh --full     # syntax + 8 bộ verify + verify-lite + check-docs (mặc định)
#   bash deploy/verify.sh --quick    # syntax + verify-my-ai + verify-lite (dùng khi chỉ sửa docs)
#
# YÊU CẦU: đã stage bundle trước (verify-lite đọc deploy-bundle):
#   bash deploy/stage-apk.sh          (FULL)
#   LITE=1 bash deploy/stage-apk.sh   (LITE)
set -o pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT"

MODE="${1:---full}"
case "$MODE" in
    --quick|--full) ;;
    *) echo "dùng: bash deploy/verify.sh [--quick|--full]" >&2; exit 2 ;;
esac

# JSON host cho verify-my-ai = LuaJSON cùng runtime APK (lấy từ build/common)
if [ ! -f /tmp/opencode/json.lua ]; then
    mkdir -p /tmp/opencode
    cp koreader/build/common/json.lua /tmp/opencode/json.lua
    cp -r koreader/build/common/json /tmp/opencode/ 2>/dev/null || true
fi

if [ ! -f koreader/platform/android/deploy-bundle/deploy-version.txt ]; then
    echo "ERROR: chưa stage bundle — chạy 'bash deploy/stage-apk.sh' hoặc 'LITE=1 bash deploy/stage-apk.sh'" >&2
    exit 2
fi

# 2026-11-27: plugin nào stage thì PHẢI có trong SYNTAX (bẫy thật: viettrang thiếu
# → verify báo V1_SYNTAX_OK dù file lỗi '<eof>' trên máy).
SYNTAX='luac5.1 -p patches/*.lua patches-elite/*.lua settings.reader.lua settings/*.lua \
panels/*/*.lua \
plugins/my_ai.koplugin/*.lua plugins/my_ai.koplugin/settings.lua.example \
plugins/vlcplayer.koplugin/*.lua plugins/ambientsound.koplugin/*.lua \
plugins/tts.koplugin/*.lua plugins/writenote.koplugin/*.lua \
$KO_STAGE/plugins/viettrang.koplugin/*.lua \
plugins/voiceinput.koplugin/*.lua plugins/syncbox.koplugin/*.lua'

if [ "$MODE" = "--quick" ]; then
    TESTS='lua5.1 /w/verify/verify-my-ai.lua | tail -1 && lua5.1 /w/verify/verify-lite.lua | tail -3'
else
    TESTS='lua5.1 /w/verify/verify-my-ai.lua | tail -1 \
 && lua5.1 /w/verify/verify-vlcplayer.lua | tail -1 \
 && lua5.1 /w/verify/verify-v1defaults.lua | tail -1 \
 && lua5.1 /w/verify/verify-ambientsound.lua | tail -1 \
 && lua5.1 /w/verify/verify-tts.lua | tail -1 \
 && lua5.1 /w/verify/verify-writenote.lua | tail -1 \
 && lua5.1 /w/verify/verify-lite.lua | tail -3 \
 && lua5.1 /w/verify/verify-qsl-panels.lua | tail -1 \
 && lua5.1 /w/verify/verify-voiceinput.lua | tail -1 \
 && lua5.1 /w/verify/verify-syncbox.lua | tail -1 \
 && lua5.1 /repo/proto-viettrang/verify-viettrang.lua | tail -1'
fi

echo "verify: mode=$MODE marker=$(tr -d '\n' < koreader/platform/android/deploy-bundle/deploy-version.txt)"
# C1 (2026-12-05): image có sẵn lua → bỏ `apk add` ~5–10s mỗi lần gate.
# Build 1 lần: docker build -t khosach-verify:1 deploy/verify/
# Fallback: image build/inspect fail (mất mạng, docker hỏng) → dùng alpine + apk add như cũ.
VERIFY_IMG="${VERIFY_IMG:-khosach-verify:1}"
DOCKER_IMG="alpine:latest"
APK_ADD="apk add --no-cache lua5.1 lua5.1-lpeg lua-json4 >/dev/null && "
if docker image inspect "$VERIFY_IMG" >/dev/null 2>&1; then
    DOCKER_IMG="$VERIFY_IMG"
    APK_ADD=""
elif docker build -q -t "$VERIFY_IMG" "$PROJECT/deploy/verify" >/dev/null 2>&1; then
    DOCKER_IMG="$VERIFY_IMG"
    APK_ADD=""
fi

docker run --rm -v "$PWD":/repo -v "$PWD/deploy":/w -v /tmp/opencode:/t -w /w \
    -e KO_STAGE=/repo/koreader/platform/android/deploy-bundle "$DOCKER_IMG" sh -c \
    "set -o pipefail; $APK_ADD$SYNTAX && echo V1_SYNTAX_OK && $TESTS"
rc=$?

if [ "$rc" -eq 0 ] && [ "$MODE" = "--full" ]; then
    bash deploy/check-docs.sh || rc=$?
fi

echo "VERIFY_${MODE#--}_EXIT=$rc"
exit "$rc"
