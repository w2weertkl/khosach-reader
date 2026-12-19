#!/usr/bin/env bash
# Ký APK bằng keystore DỰ ÁN — thay cho keystore debug mặc định của Gradle.
#
# VÌ SAO CÓ SCRIPT NÀY: bản ký "CN=Android Debug" bị Trung tâm bảo mật ZUI của
# Lenovo (engine Tencent TMSDK) quét sau khi cài và cảnh báo "risky" → người
# dùng cuối hoài nghi. Bằng chứng (2026-11-12, tablet TB331FC):
#   - cài bản debug  → AV quét +2s → cảnh báo sau ~3 phút
#   - cài bản "CN=Kho Sach" → AV quét +2s → KHÔNG cảnh báo sau 4+ phút
# Keystore: deploy/keystore/khosach.keystore (password: khosach.pass, chmod 600).
#
# Dùng (chạy sau `make update`, trước khi xuất APK):
#   bash deploy/sign-apk.sh <file.apk>          # ký đè tại chỗ
#   bash deploy/sign-apk.sh <file.apk> <ra.apk> # ký ra file khác
set -euo pipefail
cd "$(dirname "$0")"

APK_IN="${1:?dùng: sign-apk.sh <apk_vao> [apk_ra]}"
KS="$PWD/keystore/khosach.keystore"
PASS_FILE="$PWD/keystore/khosach.pass"
ALIAS="khosach"
IMG="khosach-android:0.1"

[ -f "$APK_IN" ] || { echo "ERROR: không thấy APK: $APK_IN" >&2; exit 1; }
[ -f "$KS" ] || { echo "ERROR: thiếu keystore: $KS" >&2; exit 1; }
[ -f "$PASS_FILE" ] || { echo "ERROR: thiếu password file: $PASS_FILE" >&2; exit 1; }

APK_IN="$(realpath "$APK_IN")"
APK_OUT="$(realpath -m "${2:-$APK_IN}")"
[ "$APK_IN" = "$APK_OUT" ] || cp -f "$APK_IN" "$APK_OUT"
DIR_OUT="$(dirname "$APK_OUT")"
NAME_OUT="$(basename "$APK_OUT")"

# 1) zipalign (trước khi ký — ký v2 phủ toàn file) rồi apksigner (thay chữ ký cũ)
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$DIR_OUT":/o -v "$PWD/keystore":/k \
    "$IMG" bash -c '
        set -e
        export PATH=/opt/android-sdk-linux/build-tools/34.0.0:$PATH
        P=$(cat /k/khosach.pass)
        zipalign -f -p 4 /o/'"$NAME_OUT"' /tmp/aligned.apk
        apksigner sign --ks /k/khosach.keystore --ks-key-alias '"$ALIAS"' \
            --ks-pass pass:"$P" --key-pass pass:"$P" \
            --out /o/'"$NAME_OUT"' /tmp/aligned.apk
        echo "--- verify ---"
        apksigner verify --print-certs /o/'"$NAME_OUT"'
    ' || { echo "ERROR: ký thất bại" >&2; exit 1; }

# 2) BẮT BUỘC: chữ ký phải là keystore dự án, không được là Android Debug
CERTS="$(docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$DIR_OUT":/o "$IMG" bash -c \
    'export PATH=/opt/android-sdk-linux/build-tools/34.0.0:$PATH; apksigner verify --print-certs /o/'"$NAME_OUT"' 2>&1')"

echo "$CERTS" | grep -q "CN=Kho Sach" || {
    echo "ERROR: chữ ký KHÔNG phải keystore dự án:" >&2
    echo "$CERTS" | head -3 >&2
    exit 1
}
if echo "$CERTS" | grep -q "CN=Android Debug"; then
    echo "ERROR: APK vẫn còn chữ ký Android Debug!" >&2
    exit 1
fi

echo "SIGNED_OK → $APK_OUT"
echo "$CERTS" | grep -E "DN:|SHA-256 digest" | sed 's/^/  /'
