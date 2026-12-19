#!/usr/bin/env bash
# Build AAB cho ELITE (Google Play) — 1 bundle chứa CẢ arm64-v8a + armeabi-v7a.
#
#   bash deploy/build-aab.sh                 # stage ELITE → build native 2 arch → bundle → ký
#   LOG=/tmp/opencode/x.log bash deploy/build-aab.sh
#
# Vì sao 2 ABI: máy e-ink cũ 32-bit (Moaan InkPalm 5) phải cài được từ Play.
# Cơ chế: flavor `universal` (app/build.gradle, E3.2) = abiFilters 2 loại;
#         libs 2 arch do script này gộp vào $(INSTALL_DIR)/luajit-launcher/libs/.
# Ký: jarsigner (JAR signing — apksigner KHÔNG ký được AAB) bằng
#     deploy/keystore/elite.keystore (alias elite, CN=Kho Sach Elite).
# KHÔNG in password / không ghi password ra log.
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT"

KS="$PROJECT/deploy/keystore/elite.keystore"
PASS_FILE="$PROJECT/deploy/keystore/elite.pass"
ALIAS="elite"
IMG="khosach-android:0.1"
DATE="$(date +%Y%m%d)"
# Cho phép đổi tag/phase khi gọi: AAB_NAME=koreader-…-e6-….aab bash deploy/build-aab.sh
AAB_NAME="${AAB_NAME:-koreader-android-universal-e4-elite-$DATE.aab}"

[ -f "$KS" ]        || { echo "ERROR: thiếu keystore $KS" >&2; exit 1; }
[ -f "$PASS_FILE" ] || { echo "ERROR: thiếu password file $PASS_FILE" >&2; exit 1; }

# Ổ đầy → AAB hỏng/cắt (bẫy 2026-11-21)
avail_k=$(df --output=avail -k / | tail -1 | tr -d ' ')
if [ "${avail_k:-0}" -lt 3145728 ]; then
    echo "ERROR: / cần ≥3GB trống, hiện còn $((avail_k / 1024))MB" >&2
    exit 2
fi

LOG="${LOG:-/tmp/opencode/build-aab-$(date +%Y%m%d-%H%M%S).log}"
echo "build-aab: log=$LOG"
: > "$LOG"

# 0) Stage bundle ELITE (marker V3.0.16-elite-20261203)
ELITE=1 bash deploy/stage-apk.sh >> "$LOG" 2>&1

run_make() { # $1=arch $2=outdir $3=installdir
    docker run --rm --user "$(id -u):$(id -g)" \
        -v "$PROJECT/koreader":/src -v "$PROJECT/deploy":/deploy \
        -v /data/reader-cache/gradle-home:/home/kobuild \
        -w /src -e HOME=/home/kobuild -e GRADLE_USER_HOME=/home/kobuild/.gradle \
        -e JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64 \
        -e ANDROID_NDK_HOME=/opt/android-ndk-r23c \
        -e ANDROID_HOME=/opt/android-sdk-linux -e ANDROID_SDK_ROOT=/opt/android-sdk-linux \
        -e "ANDROID_FLAVOR=Elite" \
        -e "ARCH=$1" -e "BUILD_DIR=$2" -e "INSTALL_DIR=$3" \
        "$IMG" bash -c '
            export PATH=$ANDROID_HOME/build-tools/34.0.0:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_NDK_HOME:$PATH
            git config --global --add safe.directory "*"
            make TARGET=android ANDROID_ARCH='"$1"' OUTPUT_DIR='"$2"' INSTALL_DIR='"$3"' update
        ' >> "$LOG" 2>&1
}

# 1) Native + assets cho arm64 (install/) và arm (install-arm/)
echo "build-aab: native arm64…"
run_make arm64 build install
echo "build-aab: native arm…"
run_make arm build-arm install-arm

# 2) Gộp libs 2 ABI vào thư mục libs của bản bundle (install/)
LIBS="$PWD/koreader/install/luajit-launcher/libs"
[ -d "$LIBS/arm64-v8a" ] || { echo "ERROR: thiếu $LIBS/arm64-v8a" >&2; exit 1; }
[ -d "$PWD/koreader/install-arm/luajit-launcher/libs/armeabi-v7a" ] || { echo "ERROR: thiếu libs arm32" >&2; exit 1; }
rm -rf "$LIBS/armeabi-v7a"
cp -a "$PWD/koreader/install-arm/luajit-launcher/libs/armeabi-v7a" "$LIBS/armeabi-v7a"
echo "build-aab: libs gộp: $(ls "$LIBS")"

# 3) Bundle (KHÔNG rm/copy libs — target bundle-aab chỉ gọi gradle)
echo "build-aab: gradle bundleUniversalEliteRelease…"
docker run --rm --user "$(id -u):$(id -g)" \
    -v "$PWD/koreader":/src -v "$PWD/deploy":/deploy \
    -v /data/reader-cache/gradle-home:/home/kobuild \
    -w /src -e HOME=/home/kobuild -e GRADLE_USER_HOME=/home/kobuild/.gradle \
    -e JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64 \
    -e ANDROID_NDK_HOME=/opt/android-ndk-r23c \
    -e ANDROID_HOME=/opt/android-sdk-linux -e ANDROID_SDK_ROOT=/opt/android-sdk-linux \
    -e "ANDROID_FLAVOR=Elite" -e "ARCH=arm64" -e "INSTALL_DIR=install" \
    -e "BUILD_DIR=build" \
    "$IMG" bash -c '
        export PATH=$ANDROID_HOME/build-tools/34.0.0:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_NDK_HOME:$PATH
        git config --global --add safe.directory "*"
        make TARGET=android ANDROID_ARCH=arm64 ANDROID_FLAVOR=Elite \
             OUTPUT_DIR=build INSTALL_DIR=install bundle-aab
    ' >> "$LOG" 2>&1

# 4) Tìm AAB vừa sinh
AAB_SRC=$(find koreader/install/luajit-launcher/outputs/bundle -name '*.aab' -newermt '-30 minutes' 2>/dev/null | sort | tail -1)
[ -n "$AAB_SRC" ] || AAB_SRC=$(find koreader/install/luajit-launcher/outputs/bundle -name '*.aab' 2>/dev/null | sort | tail -1)
[ -n "$AAB_SRC" ] || { echo "ERROR: không thấy .aab trong outputs/bundle" >&2; exit 1; }
AAB_OUT="$PROJECT/koreader/$AAB_NAME"
cp -f "$AAB_SRC" "$AAB_OUT"
echo "build-aab: AAB=$AAB_OUT ($(stat -c%s "$AAB_OUT") bytes)"

# 5) Ký jarsigner + verify + keytool (password đọc từ file, không echo)
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$PROJECT/koreader":/o -v "$PROJECT/deploy/keystore":/k \
    "$IMG" bash -c '
        set -e
        P=$(cat /k/elite.pass)
        jarsigner -keystore /k/elite.keystore -storepass "$P" -keypass "$P" \
            -sigalg SHA256withRSA -digestalg SHA-256 \
            /o/'"$AAB_NAME"' '"$ALIAS"'
        echo "--- jarsigner verify ---"
        jarsigner -verify /o/'"$AAB_NAME"'
        echo "--- cert ---"
        keytool -printcert -jarfile /o/'"$AAB_NAME"' | grep -E "Owner:|SHA256:|Valid"
    ' >> "$LOG" 2>&1

grep -q "jar verified" "$LOG" || { echo "FAIL: jarsigner -verify không PASS (xem $LOG)" >&2; exit 1; }
grep -q "CN=Kho Sach Elite" "$LOG" || { echo "FAIL: cert không phải CN=Kho Sach Elite" >&2; exit 1; }

# 6) Gate ABI trong AAB (G3)
N64=$(unzip -l "$AAB_OUT" | grep -c 'lib/arm64-v8a/.*\.so' || true)
N32=$(unzip -l "$AAB_OUT" | grep -c 'lib/armeabi-v7a/.*\.so' || true)
echo "ABI_IN_AAB: arm64=$N64 arm32=$N32"
[ "${N64:-0}" -gt 0 ] && [ "${N32:-0}" -gt 0 ] || { echo "FAIL: AAB thiếu 1 trong 2 ABI" >&2; exit 1; }

sha256sum "$AAB_OUT" > "$AAB_OUT.sha256"
echo "AAB_RESULT=PASS"
echo "AAB: $AAB_OUT"
cat "$AAB_OUT.sha256"
