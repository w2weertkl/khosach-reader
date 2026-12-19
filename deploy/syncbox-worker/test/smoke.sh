#!/usr/bin/env bash
# Smoke test end-to-end (curl) cho syncbox Worker v2 (hộp thư UUID + trang tổng).
#
#   bash test/smoke.sh                     # tự khởi động dev-server + mock (không cần Cloudflare)
#   BASE=https://synccbox.xxx.workers.dev bash test/smoke.sh   # test server thật
#
# Kỳ vọng: "SMOKE_OK" và exit 0.
set -euo pipefail

cd "$(dirname "$0")/.."

BASE="${BASE:-}"
SRV_PID=""
cleanup() { [ -n "$SRV_PID" ] && kill "$SRV_PID" 2>/dev/null || true; }
trap cleanup EXIT

if [ -z "$BASE" ]; then
  node test/dev-server.mjs >/dev/null 2>&1 &
  SRV_PID=$!
  BASE="http://127.0.0.1:18787"
  ok=""
  for _i in $(seq 1 60); do
    if curl -sf "$BASE/v1/health" >/dev/null 2>&1; then ok=1; break; fi
    sleep 0.1
  done
  [ -n "$ok" ] || { echo "FAIL: dev-server không lên"; exit 1; }
fi

fail() { echo "FAIL: $*"; exit 1; }
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }

TMP="$(mktemp -d)"
trap 'cleanup; rm -rf "$TMP"' EXIT

# UUID/token UPPERCASE cố ý — KOReader random.uuid() viết HOA (%02X) → server PHẢI
# chấp nhận + chuẩn hoá lowercase (bẫy bắt trên máy thật 2026-11-20).
DEV_A="AAAAAAAA-1111-4111-8111-111111111111"
DEV_B="BBBBBBBB-2222-4222-8222-222222222222"
TOK_A="$(printf '%064d' 0 | tr '0' 'A')"
TOK_B="$(printf '%064d' 0 | tr '0' 'B')"

printf 'Xin chào từ máy A\n' > "$TMP/a.md"
printf '{"version":1,"document_id":"x","drawings":{}}' > "$TMP/n.json"
printf 'EPUB-CONTENT-DATA-FOR-BOOK\n' > "$TMP/book.epub"
printf '{"v":1,"xpointer":"/body/DocFragment[5]/body/p[2]","page":null}' > "$TMP/pos.json"

S1=$(wc -c < "$TMP/a.md" | tr -d ' ')
H1=$(sha256sum "$TMP/a.md" | cut -d' ' -f1)
S2=$(wc -c < "$TMP/n.json" | tr -d ' ')
H2=$(sha256sum "$TMP/n.json" | cut -d' ' -f1)
S3=$(wc -c < "$TMP/book.epub" | tr -d ' ')
S4=$(wc -c < "$TMP/pos.json" | tr -d ' ')
H4=$(sha256sum "$TMP/pos.json" | cut -d' ' -f1)

# 1. health
[ "$(code "$BASE/v1/health")" = "200" ] || fail "health"

# 2. register 2 máy (nhận token để đọc hộp thư)
curl -s -X POST "$BASE/v1/register" -H 'content-type: application/json' \
  --data "{\"device_id\":\"$DEV_A\",\"token\":\"$TOK_A\",\"label\":\"May A\"}" | grep -q '"ok":true' \
  || fail "register A"
curl -s -X POST "$BASE/v1/register" -H 'content-type: application/json' \
  --data "{\"device_id\":\"$DEV_B\",\"token\":\"$TOK_B\",\"label\":\"May B\"}" | grep -q '"ok":true' \
  || fail "register B"

# 3. GỬI RIÊNG: send → B
BODY=$(cat <<JSON
{"to_device":"$DEV_B",
 "manifest":{"v":1,
  "from":{"device_id":"$DEV_A","label":"May A","app":"smoke"},
  "scope":{"ai_notes":true,"notes":true,"pagestrokes":false,"annotations":false,"book":true,"position":true},
  "files":[
   {"name":"a.md","kind":"ai_notes","size":$S1,"sha256":"$H1"},
   {"name":"n.json","kind":"notes","size":$S2,"sha256":"$H2","book_md5":"$(printf '1%.0s' $(seq 1 32))","book_key_kind":"content","book_title":"Sach A"},
   {"name":"book.epub","kind":"book","size":$S3,"book_md5":"$(printf '2%.0s' $(seq 1 32))","book_key_kind":"content","book_title":"Sach A"},
   {"name":"pos.json","kind":"position","size":$S4,"sha256":"$H4","book_md5":"$(printf '2%.0s' $(seq 1 32))","book_key_kind":"content"}
  ],
  "total_bytes":$((S1 + S2 + S3 + S4))}}
JSON
)
RESP=$(curl -s -X POST "$BASE/v1/send" -H 'content-type: application/json' --data "$BODY")
ID=$(printf '%s' "$RESP" | sed -n 's/.*"id":"\([0-9a-f-]\{36\}\)".*/\1/p')
[ -n "$ID" ] || fail "send: $RESP"

# 4. upload từng file
[ "$(code -X PUT "$BASE/v1/pkg/$ID/f/1" -H "x-sha256: $H1" -H 'content-type: application/octet-stream' --data-binary "@$TMP/a.md")" = "204" ] || fail "put 1"
[ "$(code -X PUT "$BASE/v1/pkg/$ID/f/2" -H "x-sha256: $H2" -H 'content-type: application/octet-stream' --data-binary "@$TMP/n.json")" = "204" ] || fail "put 2"
# sách: KHÔNG gửi x-sha256 (integrity = book_md5 partial_md5) — chỉ kiểm size
[ "$(code -X PUT "$BASE/v1/pkg/$ID/f/3" -H 'content-type: application/octet-stream' --data-binary "@$TMP/book.epub")" = "204" ] || fail "put book"
[ "$(code -X PUT "$BASE/v1/pkg/$ID/f/4" -H "x-sha256: $H4" -H 'content-type: application/octet-stream' --data-binary "@$TMP/pos.json")" = "204" ] || fail "put position"

# 5. commit
[ "$(code -X POST "$BASE/v1/pkg/$ID/commit" -H 'content-type: application/json' --data '{}')" = "200" ] || fail "commit"

# 6. hộp thư: sai token → 403; đúng token → 1 gói
[ "$(code "$BASE/v1/mailbox?device=$DEV_B&token=$TOK_A")" = "403" ] || fail "mailbox sai token phải 403"
MB=$(curl -s "$BASE/v1/mailbox?device=$DEV_B&token=$TOK_B")
printf '%s' "$MB" | grep -q "\"count\":1" || fail "mailbox count: $MB"
printf '%s' "$MB" | grep -q "$ID" || fail "mailbox thiếu id: $MB"

# 7. manifest: pending, counts, không lộ device_id đầy đủ
MAN=$(curl -s "$BASE/v1/pkg/$ID")
printf '%s' "$MAN" | grep -q '"status":"pending"' || fail "manifest status: $MAN"
printf '%s' "$MAN" | grep -q '"ai_notes":1' || fail "manifest counts: $MAN"
printf '%s' "$MAN" | grep -q '"book":1' || fail "manifest book count: $MAN"
printf '%s' "$MAN" | grep -q '"position":1' || fail "manifest position count: $MAN"
printf '%s' "$MAN" | grep -q 'AAAAAAAA' || fail "manifest device_id8: $MAN"
printf '%s' "$MAN" | grep -q '"device_id"' && fail "manifest KHÔNG được lộ device_id đầy đủ"

# 8. tải file + so byte
curl -s "$BASE/v1/pkg/$ID/f/1" -o "$TMP/got.md"
cmp -s "$TMP/a.md" "$TMP/got.md" || fail "file 1 không khớp byte"
curl -s "$BASE/v1/pkg/$ID/f/3" -o "$TMP/got.epub"
cmp -s "$TMP/book.epub" "$TMP/got.epub" || fail "file sách không khớp byte"

# 9. ack: sai token → 403; đúng token → 200 → xoá
[ "$(code -X POST "$BASE/v1/pkg/$ID/ack" -H 'content-type: application/json' \
  --data "{\"action\":\"accept\",\"device_id\":\"$DEV_B\",\"token\":\"$TOK_A\"}")" = "403" ] || fail "ack sai token"
[ "$(code -X POST "$BASE/v1/pkg/$ID/ack" -H 'content-type: application/json' \
  --data "{\"action\":\"accept\",\"device_id\":\"$DEV_B\",\"token\":\"$TOK_B\"}")" = "200" ] || fail "ack"
[ "$(code "$BASE/v1/pkg/$ID")" = "404" ] || fail "sau accept phải 404"
[ "$(code "$BASE/v1/pkg/$ID/f/1")" = "404" ] || fail "file sau accept phải 404"
MB2=$(curl -s "$BASE/v1/mailbox?device=$DEV_B&token=$TOK_B")
printf '%s' "$MB2" | grep -q '"count":0' || fail "hộp thư phải trống sau ack: $MB2"

# 10. TRANG TỔNG: publish → ai cũng thấy (không token)
PUB=$(curl -s -X POST "$BASE/v1/publish" -H 'content-type: application/json' --data "$(cat <<JSON
{"title":"Sach A","note":"ghi chú tuỳ ý",
 "manifest":{"v":1,
  "from":{"device_id":"$DEV_A","label":"May A","app":"smoke"},
  "scope":{"ai_notes":true,"notes":false,"pagestrokes":false,"annotations":false},
  "files":[{"name":"a.md","kind":"ai_notes","size":$S1,"sha256":"$H1"}],
  "total_bytes":$S1}}
JSON
)")
PID=$(printf '%s' "$PUB" | sed -n 's/.*"id":"\([0-9a-f-]\{36\}\)".*/\1/p')
[ -n "$PID" ] || fail "publish: $PUB"
[ "$(code -X PUT "$BASE/v1/pkg/$PID/f/1" -H "x-sha256: $H1" -H 'content-type: application/octet-stream' --data-binary "@$TMP/a.md")" = "204" ] || fail "publish put"
[ "$(code -X POST "$BASE/v1/pkg/$PID/commit" -H 'content-type: application/json' --data '{}')" = "200" ] || fail "publish commit"

SHELF=$(curl -s "$BASE/v1/shelf")
printf '%s' "$SHELF" | grep -qE '"count":[1-9]' || fail "shelf count: $SHELF"
printf '%s' "$SHELF" | grep -q "$PID" || fail "shelf thiếu id"
printf '%s' "$SHELF" | grep -q "Sach A" || fail "shelf thiếu title"
# shelf không cần token → tải file công khai OK
curl -s "$BASE/v1/pkg/$PID/f/1" -o "$TMP/got2.md"
cmp -s "$TMP/a.md" "$TMP/got2.md" || fail "shelf file không khớp byte"
# publish thiếu title → 400
[ "$(code -X POST "$BASE/v1/publish" -H 'content-type: application/json' \
  --data '{"manifest":{"v":1,"from":{"device_id":"'$DEV_A'","label":"x","app":"smoke"},"scope":{"ai_notes":true},"files":[{"name":"a.md","kind":"ai_notes","size":'$S1',"sha256":"'$H1'"}],"total_bytes":'$S1'}}')" = "400" ] \
  || fail "publish thiếu title phải 400"

# 11. send tới UUID sai → 400
[ "$(code -X POST "$BASE/v1/send" -H 'content-type: application/json' \
  --data '{"to_device":"nope","manifest":{"v":1,"from":{"device_id":"'$DEV_A'","label":"x","app":"smoke"},"scope":{"ai_notes":true},"files":[{"name":"a.md","kind":"ai_notes","size":'$S1',"sha256":"'$H1'"}],"total_bytes":'$S1'}}')" = "400" ] \
  || fail "send uuid sai phải 400"

# 12. OWNER SYNC (nhiều máy cùng 1 chủ)
OC=$(curl -s -X POST "$BASE/v1/owner/create" -H 'content-type: application/json' \
  --data "{\"device_id\":\"$DEV_A\",\"token\":\"$TOK_A\",\"label\":\"May A\"}")
OID=$(printf '%s' "$OC" | sed -n 's/.*"owner_id":"\([0-9a-f-]\{36\}\)".*/\1/p')
OSEC=$(printf '%s' "$OC" | sed -n 's/.*"owner_secret":"\([0-9a-f]\{64\}\)".*/\1/p')
[ -n "$OID" ] && [ -n "$OSEC" ] || fail "owner create: $OC"
[ "$(code -X POST "$BASE/v1/owner/register" -H 'content-type: application/json' \
  --data "{\"owner_id\":\"$OID\",\"owner_secret\":\"$OSEC\",\"device_id\":\"$DEV_B\",\"token\":\"$TOK_B\",\"label\":\"May B\"}")" = "200" ] || fail "owner register"

OJSON=$(cat <<JSON
{"owner_id":"$OID","device_id":"$DEV_A","token":"$TOK_A","title":"Sync A","note":"auto",
 "manifest":{"v":1,"from":{"device_id":"$DEV_A","label":"May A","app":"smoke"},
  "scope":{"ai_notes":true,"notes":false,"pagestrokes":false,"annotations":false,"book":false,"position":false},
  "files":[{"name":"a.md","kind":"ai_notes","size":$S1,"sha256":"$H1"}],"total_bytes":$S1}}
JSON
)
OP=$(curl -s -X POST "$BASE/v1/owner/push" -H 'content-type: application/json' --data "$OJSON")
OPID=$(printf '%s' "$OP" | sed -n 's/.*"id":"\([0-9a-f-]\{36\}\)".*/\1/p')
[ -n "$OPID" ] || fail "owner push: $OP"
[ "$(code -X PUT "$BASE/v1/pkg/$OPID/f/1" -H "x-sha256: $H1" -H 'content-type: application/octet-stream' --data-binary "@$TMP/a.md")" = "204" ] || fail "owner put"
[ "$(code -X POST "$BASE/v1/pkg/$OPID/commit" -H 'content-type: application/json' --data '{}')" = "200" ] || fail "owner commit"

OMB=$(curl -s "$BASE/v1/owner/mailbox?owner_id=$OID&device_id=$DEV_B&token=$TOK_B")
printf '%s' "$OMB" | grep -q '"count":1' || fail "owner mailbox B: $OMB"
[ "$(code -X POST "$BASE/v1/pkg/$OPID/owner-ack" -H 'content-type: application/json' \
  --data "{\"owner_id\":\"$OID\",\"device_id\":\"$DEV_B\",\"token\":\"$TOK_B\"}")" = "200" ] || fail "owner ack"
OMB2=$(curl -s "$BASE/v1/owner/mailbox?owner_id=$OID&device_id=$DEV_B&token=$TOK_B")
printf '%s' "$OMB2" | grep -q '"count":0' || fail "owner mailbox sau ack: $OMB2"
ODEV=$(curl -s "$BASE/v1/owner/devices?owner_id=$OID&device_id=$DEV_A&token=$TOK_A")
printf '%s' "$ODEV" | grep -q '"count":2' || fail "owner devices: $ODEV"

echo "SMOKE_OK ($BASE)"
