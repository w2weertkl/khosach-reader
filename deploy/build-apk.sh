#!/usr/bin/env bash
# Build APK cho dự án koreader (stage → build → kiểm điều kiện PASS → (tuỳ chọn) ký).
#
#   bash deploy/build-apk.sh full            # stage FULL rồi build
#   bash deploy/build-apk.sh lite            # stage LITE rồi build
#   bash deploy/build-apk.sh elite           # stage ELITE rồi build (flavor Elite — Google Play)
#   bash deploy/build-apk.sh lite --sign     # ký release (CN=Kho Sach) sau khi build
#   LOG=/tmp/opencode/x.log bash deploy/build-apk.sh full
#
# Điều kiện PASS (script tự kiểm và exit != 0 nếu sai):
#   BUILD_EXIT=0 · 0 dòng '^e: ' · không 'could not execute zipalign' · không 'uber-apk-signer not found'
#   · APK > 300MB (FULL) / > 100MB (LITE, ELITE)
# Ghi chú: build/ và install/ PHẢI là thư mục thật; GRADLE_USER_HOME bắt buộc (xem docs/kinh-nghiem-build-apk.md).
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT"

MODE="${1:-full}"
SIGN=0
[ "${2:-}" = "--sign" ] && SIGN=1
case "$MODE" in
    full|lite|elite) ;;
    *) echo "dùng: bash deploy/build-apk.sh [full|lite|elite] [--sign]" >&2; exit 2 ;;
esac
# Flavor Gradle tương ứng (make/android.mk: ANDROID_FLAVOR ?= Rocks — env truyền
# vào sẽ thắng do `?=`): full/lite → Rocks (giống hệt trước đây), elite → Elite
# (build task app:assemble<Arch>EliteRelease, output .../apk/<arch>Elite/release/).
FLAVOR="Rocks"
[ "$MODE" = "elite" ] && FLAVOR="Elite"

# ARCH: biến thể CPU. Mặc định arm64 = giữ NGUYÊN hành vi cũ (build/ + install/).
# arm = 32-bit cho máy e-ink cũ (vd Moaan InkPalm 5: Allwinner B300 Cortex-A7, Android 8.1).
# Dùng thư mục RIÊNG để không trộn cache CMake/ninja của arm64.
ARCH="${ARCH:-arm64}"
case "$ARCH" in
    arm64) BUILD_DIR=build;     INSTALL_DIR=install ;;
    arm)   BUILD_DIR=build-arm; INSTALL_DIR=install-arm ;;
    *) echo "ERROR: ARCH=$ARCH không hỗ trợ (arm64|arm)" >&2; exit 2 ;;
esac

# 1) Dung lượng: ổ đầy → APK bị cắt còn ~39MB (đã gặp 2026-11-21)
avail_k=$(df --output=avail -k / | tail -1 | tr -d ' ')
if [ "${avail_k:-0}" -lt 2097152 ]; then
    echo "ERROR: / cần ≥2GB trống, hiện còn $((avail_k / 1024))MB — dọn deploy/apk bản cũ trước" >&2
    exit 2
fi

LOG="${LOG:-/tmp/opencode/build-apk-$(date +%Y%m%d-%H%M%S).log}"
echo "build: mode=$MODE log=$LOG"

# 2) Stage bundle (bắt buộc: marker + .lite + nội dung deploy)
if [ "$MODE" = "lite" ]; then
    LITE=1 bash deploy/stage-apk.sh
elif [ "$MODE" = "elite" ]; then
    ELITE=1 bash deploy/stage-apk.sh
else
    bash deploy/stage-apk.sh
fi

# 3) Build trong container (cache gradle trên HDD)
cd koreader
{ echo "=== BUILD START $(date -Is) ==="; } > "$LOG"
set +e
docker run --rm --user "$(id -u):$(id -g)" \
    -v "$PWD":/src -v "$PWD/../deploy":/deploy \
    -v /data/reader-cache/gradle-home:/home/kobuild \
    -w /src -e HOME=/home/kobuild -e GRADLE_USER_HOME=/home/kobuild/.gradle \
    -e JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64 \
    -e ANDROID_NDK_HOME=/opt/android-ndk-r23c \
    -e ANDROID_HOME=/opt/android-sdk-linux -e ANDROID_SDK_ROOT=/opt/android-sdk-linux \
    -e "ANDROID_FLAVOR=$FLAVOR" \
    -e "ARCH=$ARCH" -e "BUILD_DIR=$BUILD_DIR" -e "INSTALL_DIR=$INSTALL_DIR" \
    khosach-android:0.1 bash -c '
        export PATH=$ANDROID_HOME/build-tools/34.0.0:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_NDK_HOME:$PATH
        git config --global --add safe.directory "*"
        make TARGET=android ANDROID_ARCH=$ARCH OUTPUT_DIR=$BUILD_DIR INSTALL_DIR=$INSTALL_DIR update' >> "$LOG" 2>&1
rc=$?
set -e
echo "BUILD_EXIT=$rc" >> "$LOG"
echo "=== BUILD END $(date -Is) ===" >> "$LOG"

# 4) Kiểm điều kiện PASS
apk=$(ls -t koreader-android-${ARCH}-*.apk 2>/dev/null | head -1 || true)
size=0
fail=0
[ "$rc" -ne 0 ] && { echo "FAIL: BUILD_EXIT=$rc"; fail=1; }
kerr=$(grep -c '^e: ' "$LOG" || true);         [ "${kerr:-0}" -ne 0 ] && { echo "FAIL: $kerr lỗi Kotlin (^e: )"; fail=1; }
grep -q 'could not execute zipalign' "$LOG" && { echo "FAIL: zipalign (thường do ổ đầy)"; fail=1; }
grep -q 'uber-apk-signer not found' "$LOG" && { echo "FAIL: thiếu uber-apk-signer (APK unsigned)"; fail=1; }
if [ -z "$apk" ]; then
    echo "FAIL: không thấy APK đầu ra"; fail=1
else
    size=$(stat -c%s "$apk")
    case "$MODE" in
        lite|elite) min=104857600 ;;   # >100MB
        *)          min=314572800 ;;   # >300MB (FULL)
    esac
    [ "$size" -lt "$min" ] && { echo "FAIL: APK chỉ $((size / 1048576))MB (< $((min / 1048576))MB) — nghi bị cắt"; fail=1; }

    # 4b) Kiểm ABI thật trong APK (chống nhầm biến thể 64/32-bit — 2026-12-02)
    if [ "$ARCH" = "arm" ]; then
        want_abi=armeabi-v7a; want_elf='ELF 32-bit.*ARM'
    else
        want_abi=arm64-v8a;   want_elf='ELF 64-bit.*aarch64'
    fi
    tmpd=$(mktemp -d)
    unzip -q "$apk" 'lib/*' -d "$tmpd" 2>/dev/null || true
    got_abis=$(ls "$tmpd/lib" 2>/dev/null | sort -u | tr '\n' ' ')
    if [ "$(echo "$got_abis" | xargs)" != "$want_abi" ]; then
        echo "FAIL: ABI trong APK = [$got_abis] ≠ [$want_abi]"; fail=1
    fi
    n_so=$(find "$tmpd/lib" -name '*.so' | wc -l)
    n_bad=$(find "$tmpd/lib" -name '*.so' -exec file -b {} \; | grep -vc "$want_elf" || true)
    [ "${n_bad:-0}" -ne 0 ] && { echo "FAIL: $n_bad/$n_so .so không phải $want_elf"; fail=1; }
    [ "$n_so" -eq 0 ] && { echo "FAIL: APK không có native .so"; fail=1; }
    rm -rf "$tmpd"
    echo "ABI_OK: $got_abis ($n_so .so, $want_elf)"
fi

if [ "$fail" -ne 0 ]; then
    echo "BUILD_RESULT=FAIL (log: $LOG)" >&2
    exit 1
fi
echo "APK: $PROJECT/koreader/$apk ($((size / 1048576))MB)"
echo "BUILD_RESULT=PASS"
# 3 build liên tiếp xuất CÙNG tên file → build sau đè build trước (đã vấp E1b):
# mv ngay sau mỗi build để giữ artifact + không lấy nhầm file cũ.
echo "next: mv koreader/$apk koreader/${apk%.apk}-$MODE-$(date +%Y%m%d).apk"

# 5) Ký release (tuỳ chọn)
if [ "$SIGN" -eq 1 ]; then
  # Sửa 2026-11-26: gọi đường TUYỆT ĐỐI (build chạy trong koreader/ → relative fail)
  bash "$PROJECT/deploy/sign-apk.sh" "$PROJECT/koreader/$apk"
fi
