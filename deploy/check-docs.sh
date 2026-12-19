#!/usr/bin/env bash
# Kiểm tính nhất quán tài liệu (chạy trong verify --full, hoặc gọi riêng).
#   bash deploy/check-docs.sh            # nhanh: tham chiếu + manifest + marker + registry (không hash APK)
#   bash deploy/check-docs.sh --hash     # thêm: hash toàn bộ APK trong deploy/apk (chậm ~1 phút)
set -o pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT"

HASH=0
[ "${1:-}" = "--hash" ] && HASH=1
fail=0
ok()   { echo "  OK   $*"; }
bad()  { echo "  FAIL $*"; fail=1; }

echo "check-docs:"

# 1) Tham chiếu .md phải tồn tại (root / docs / docs/reference / docs/archive / toàn project / plan ngoài)
#    Chỉ kiểm tên "giống tài liệu dự án" để tránh bắt nhầm path trên thiết bị (vd /sdcard/.../pub-test.md)
refs=$(grep -ohE '[A-Za-z0-9_.-]+\.md' AGENTS.md STATE.md ADB-TEST.md docs/INDEX.md docs/kinh-nghiem-*.md 2>/dev/null \
    | grep -E '^(HANDOVER|KEHOACH|KHAOSAT|TIETHUAT|BAOCAO|AUDIT|HUONG-DAN|plan|STATE|AGENTS|ADB-TEST|README|INDEX|kinh-nghiem|apk-registry|NHAT-KY)' \
    | sort -u)
missing=0
for f in $refs; do
    if [ -e "$f" ] || [ -e "docs/$f" ] || [ -e "docs/reference/$f" ] || [ -e "docs/archive-20261121/$f" ]; then
        :
    elif [ -n "$(find . -maxdepth 4 -name "$f" -not -path './koreader/*' 2>/dev/null | head -1)" ]; then
        :
    elif [ -e "/home/ad/.opencode/plan/$f" ]; then
        :
    else
        echo "  FAIL tham chiếu không tồn tại: $f"; missing=$((missing + 1)); fail=1
    fi
done
[ "$missing" -eq 0 ] && ok "tham chiếu .md ($(echo "$refs" | wc -w) tên, đều tồn tại)"

# 2) MANIFEST archive: sha256 + size khớp
MAN="docs/archive-20261121/MANIFEST.sha256"
if [ -f "$MAN" ]; then
    mok=0; mbad=0
    while IFS='|' read -r h s p; do
        [ -z "${p:-}" ] && continue
        p=$(echo "$p" | sed 's/^ *//;s/ *$//')
        if [ -f "$p" ] && [ "$(sha256sum "$p" | cut -d' ' -f1)" = "$(echo "$h" | tr -d ' ')" ] \
           && [ "$(stat -c%s "$p")" = "$(echo "$s" | tr -d ' ')" ]; then
            mok=$((mok + 1))
        else
            echo "  FAIL manifest: $p"; mbad=$((mbad + 1)); fail=1
        fi
    done < <(awk -F' \\| ' '!/^#/ && NF>=3 {split($3, a, " -> "); print $1 "|" $2 "|" a[2]}' "$MAN")
    [ "$mbad" -eq 0 ] && ok "manifest archive ($mok file khớp sha256+size)"
else
    bad "thiếu $MAN"
fi

# 3) Marker: stage-apk.sh ↔ deploy-bundle ↔ STATE.md
FULL_VER=$(grep -m1 'VERSION="V1\.' deploy/stage-apk.sh | sed 's/.*VERSION="//;s/".*//')
LITE_VER=$(grep -m1 'VERSION="V2\.' deploy/stage-apk.sh | sed 's/.*VERSION="//;s/".*//')
ELITE_VER=$(grep -m1 'VERSION="V3\.' deploy/stage-apk.sh | sed 's/.*VERSION="//;s/".*//')
STAGED=$(tr -d '\n' < koreader/platform/android/deploy-bundle/deploy-version.txt 2>/dev/null || echo "")
[ -n "$FULL_VER" ] && ok "marker FULL trong stage-apk.sh: $FULL_VER" || bad "không đọc được VERSION FULL trong stage-apk.sh"
[ -n "$LITE_VER" ] && ok "marker LITE trong stage-apk.sh: $LITE_VER" || bad "không đọc được VERSION LITE trong stage-apk.sh"
[ -n "$ELITE_VER" ] && ok "marker ELITE trong stage-apk.sh: $ELITE_VER" || bad "không đọc được VERSION ELITE trong stage-apk.sh"
case "$STAGED" in
    "$FULL_VER") ok "bundle đang stage = FULL ($STAGED)" ;;
    "$LITE_VER") ok "bundle đang stage = LITE ($STAGED)" ;;
    "$ELITE_VER") ok "bundle đang stage = ELITE ($STAGED)" ;;
    *) bad "marker bundle ($STAGED) không khớp stage-apk.sh" ;;
esac
for v in "$FULL_VER" "$LITE_VER" "$ELITE_VER"; do
    [ -n "$v" ] || continue
    grep -q -- "$v" STATE.md || bad "STATE.md không nhắc marker $v"
done
[ "$fail" -eq 0 ] && ok "marker trong STATE.md khớp stage-apk.sh"

# 4) APK registry: file trong docs/apk-registry.md phải tồn tại (+ .sha256 khớp)
REG="docs/apk-registry.md"
if [ -f "$REG" ]; then
    apks=$(grep -oE '`[A-Za-z0-9_.-]+\.apk`' "$REG" | tr -d '`' | sort -u)
    amiss=0
    for a in $apks; do
        [ -f "deploy/apk/$a" ] || { echo "  FAIL registry: thiếu deploy/apk/$a"; amiss=$((amiss + 1)); fail=1; }
        [ -f "deploy/apk/$a.sha256" ] || { echo "  FAIL registry: thiếu $a.sha256"; amiss=$((amiss + 1)); fail=1; }
    done
    [ "$amiss" -eq 0 ] && ok "registry APK ($(echo "$apks" | wc -w) file có mặt + .sha256)"
    if [ "$HASH" -eq 1 ]; then
        for a in $apks; do
            want=$(awk '{print $1}' "deploy/apk/$a.sha256" 2>/dev/null)
            got=$(sha256sum "deploy/apk/$a" 2>/dev/null | cut -d' ' -f1)
            [ -n "$want" ] && [ "$want" = "$got" ] && ok "sha256 $a" || bad "sha256 lệch: $a"
        done
    fi
else
    bad "thiếu $REG"
fi

if [ "$fail" -ne 0 ]; then echo "CHECK_DOCS=FAIL"; exit 1; fi
echo "CHECK_DOCS_OK"
