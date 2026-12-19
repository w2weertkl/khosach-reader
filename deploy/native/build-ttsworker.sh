#!/usr/bin/env bash
# Build libttsworker.so (shim thread TTS Piper) cho Android — CÙNG 1 NGUỒN cho mọi ABI.
#
#   bash deploy/native/build-ttsworker.sh                 # armeabi-v7a → deploy/native/armeabi-v7a/
#   bash deploy/native/build-ttsworker.sh arm64-v8a       # → /tmp/opencode/… (KHÔNG đè bản đang chạy)
#   bash deploy/native/build-ttsworker.sh arm64-v8a --inplace   # ghi đè deploy/native/arm64-v8a/
#   bash deploy/native/build-ttsworker.sh host-test       # gcc mock-sherpa + chạy harness trên host
#
# Vì sao tách script: bản cũ chỉ còn .so (source thất lạc) → CREDITS.md ghi "nguồn trong dự án"
# nhưng không có file. Từ 2026-12-02: nguồn = deploy/native/src/ttsworker.c, build bằng script này.
#
# Quy tắc an toàn: mặc định KHÔNG đụng binary arm64 đang phục vụ (chỉ ghi /tmp) — dùng --inplace
# khi chủ dự án đã duyệt thay binary.
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/../.." && pwd)"
SRC="$PROJECT/deploy/native/src/ttsworker.c"
TEST="$PROJECT/deploy/native/src/ttsworker-test.c"
IMAGE="khosach-android:0.1"
NDK="/opt/android-ndk-r23c/toolchains/llvm/prebuilt/linux-x86_64/bin"

ABI="${1:-armeabi-v7a}"
INPLACE=0
[ "${2:-}" = "--inplace" ] && INPLACE=1

[ -f "$SRC" ] || { echo "ERROR: thiếu $SRC" >&2; exit 2; }

case "$ABI" in
    host-test)
        mkdir -p /tmp/opencode/ttsprobe
        echo "host-test: gcc (mock sherpa) → /tmp/opencode/ttsprobe/ttsworker-test"
        gcc -std=c11 -Wall -Wextra -Werror -O2 -pthread \
            "$SRC" "$TEST" -o /tmp/opencode/ttsprobe/ttsworker-test
        /tmp/opencode/ttsprobe/ttsworker-test
        exit 0
        ;;
    armeabi-v7a)
        TRIPLE="armv7a-linux-androideabi18"
        OUT="$PROJECT/deploy/native/armeabi-v7a/libttsworker.so"
        OUT_CONT="/src/deploy/native/armeabi-v7a/libttsworker.so"
        ;;
    arm64-v8a)
        TRIPLE="aarch64-linux-android21"
        if [ "$INPLACE" = "1" ]; then
            OUT="$PROJECT/deploy/native/arm64-v8a/libttsworker.so"
            OUT_CONT="/src/deploy/native/arm64-v8a/libttsworker.so"
        else
            mkdir -p /tmp/opencode
            OUT="/tmp/opencode/libttsworker-arm64-v8a.so"
            OUT_CONT="/out/libttsworker-arm64-v8a.so"
        fi
        ;;
    *)
        echo "dùng: $0 [armeabi-v7a|arm64-v8a|host-test] [--inplace]" >&2
        exit 2
        ;;
esac

mkdir -p "$(dirname "$OUT")"
echo "build: abi=$ABI triple=$TRIPLE out=$OUT"
docker run --rm --user "$(id -u):$(id -g)" \
    -v "$PROJECT":/src -v /tmp/opencode:/out -w /src \
    "$IMAGE" bash -c "
        set -e
        export PATH=$NDK:\$PATH
        ${TRIPLE}-clang -std=c11 -Wall -Wextra -Werror -O2 -fPIC -shared \
            -I/src/deploy/native/armeabi-v7a \
            /src/deploy/native/src/ttsworker.c \
            -L$( [ "$ABI" = "armeabi-v7a" ] && echo /src/deploy/native/armeabi-v7a || echo /src/deploy/native/arm64-v8a ) \
            -lsherpa-onnx-c-api -pthread \
            -Wl,-soname,libttsworker.so -Wl,--no-undefined \
            -Wl,-z,max-page-size=16384 \
            -o $OUT_CONT
    "

# Kiểm output (không đoán)
echo "--- verify $OUT"
file "$OUT"
echo "NEEDED:"; readelf -d "$OUT" | grep NEEDED
echo "EXPORTS (tts_worker_*):"
nm -D --defined-only "$OUT" | grep " T tts_worker_" | awk '{print "  " $3}' | sort
n=$(nm -D --defined-only "$OUT" | grep -c " T tts_worker_")
[ "$n" -eq 7 ] || { echo "FAIL: chỉ có $n/7 export tts_worker_*" >&2; exit 1; }
readelf -d "$OUT" | grep -q "libsherpa-onnx-c-api.so" || { echo "FAIL: thiếu NEEDED sherpa" >&2; exit 1; }
echo "BUILD_TTSWORKER_OK $ABI"
