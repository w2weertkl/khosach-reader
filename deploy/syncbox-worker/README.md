# Syncbox Worker — API "túi vận chuyển" dữ liệu ghi chú

Cloudflare Worker + D1 + R2. Cho phép 2 (hoặc nhiều) máy KOReader "Kho Sách" chia sẻ
**AI-notes · nét vẽ ghi chú · nét vẽ trên trang (tuỳ chọn) · note/highlight** qua một mã UUID.

> **Instance đang dùng (2026-11-20):** `https://synccbox.w2weertkl.workers.dev`
> (**3 chữ c `synccbox`** — `syncbox.w2weertkl.workers.dev` KHÔNG tồn tại, error 1042)
> · D1 `9344a9bc-e20b-4d53-9600-07b7f0cadf0d` · R2 `syncbox-inbox` (lifecycle 2 ngày).
> Deploy bằng dashboard: dán `dist/worker.js` (bundle 1 file) vào Edit code
> + bindings `DB` (D1) và `INBOX` (R2) — **thiếu binding → mọi endpoint D1 500**
> (`Cannot read properties of undefined (reading 'prepare')`) + chạy `schema.sql`.

- **Không tài khoản, không mật khẩu.** UUID v4 (122 bit) là chìa khoá — ai có mã thì tải được.
- **Chỉ đọc sau `commit`** — upload dở dang không ai tải được.
- **Tự xoá:** R2 lifecycle 48h + xoá ngay khi người nhận `accept`/`reject`.
- **Không phải kho dữ liệu:** không version history, không merge trên server, không lưu sách.

## API (v1) — **v2 (2026-11-20): Hộp thư theo UUID + Trang tổng**

| Method | Path | Ý nghĩa |
|---|---|---|
| `GET` | `/v1/health` | kiểm tra sống |
| `POST` | `/v1/register` | `{device_id, label?, token}` — máy nhận khai báo **token** để được quyền ĐỌC hộp thư (first-wins: đã có token thì phải đưa đúng token mới đổi) |
| `POST` | `/v1/send` | `{to_device, manifest}` — gửi **riêng** vào hộp thư của UUID người nhận |
| `POST` | `/v1/publish` | `{title, note?, manifest}` — đăng lên **Trang tổng** (công khai 48h; `title` = tên sách **bắt buộc**, `note` tuỳ ý) |
| `PUT` | `/v1/pkg/{id}/f/{index}` | upload 1 file (raw bytes + header `X-Sha256`) |
| `POST` | `/v1/pkg/{id}/commit` | khoá gói, kiểm đủ file/size/sha |
| `GET` | `/v1/pkg/{id}` | manifest công khai (không lộ `device_id` đầy đủ; kèm `title`/`note`/`is_public`) |
| `GET` | `/v1/pkg/{id}/f/{index}` | tải 1 file |
| `GET` | `/v1/mailbox?device=&token=` | **hộp thư của máy này** — verify `sha256(token)` với `devices.token_hash`, sai → 403 |
| `GET` | `/v1/shelf?offset=` | **kệ công khai** — không cần token, 20 gói/trang, `next_offset` khi còn trang |
| `POST` | `/v1/pkg/{id}/ack` | `{action:"accept"\|"reject", device_id, token}` — **chỉ gói hộp thư**, verify chủ hộp thư rồi xoá. Gói Trang tổng **không ack** (tự hết hạn 48h) |

### v2.5 — Tải sách STREAM + sẵn sàng WEB (2026-11-26)

| Method | Path | Ý nghĩa |
|---|---|---|
| `GET` | `/v1/pkg/{id}/book` | **tải sách 1 phát**: file đơn HOẶC **ghép các phần** (sách >64MB cắt 50MB/phần) theo đúng thứ tự — stream từ R2, KHÔNG nạp cả sách vào RAM. `?index=` để tải 1 file lẻ |
| `GET` | `/v1/pub/{id}/book` | như trên nhưng **công khai** (Trang tổng/web): chỉ gói `is_public`, rate-limit theo IP (`MAX_DL_PER_DAY`) |
| — | kind `cover` | ảnh bìa ≤200KB (jpg/png/webp), client gửi kèm khi publish; **không cần `book_md5`** |
| — | `/v1/shelf` | item có thêm `books[]` (gộp phần cắt thành 1 sách) + `cover` + `cache-control` |
| `GET` | `/chiase` · `/chiase/b/{id}` · `/chiase/d/{id}` · `/chiase/c/{id}` | **Web SSR** (bật bằng `WEB_ENABLED=1`): danh sách / chi tiết / chuyển sang tải / bìa |

**Metadata phần cắt** nằm trong `book_title` của từng phần (không đổi schema):
`S|<tên gốc>|<size toàn file>|<sha256 toàn file>|<partial_md5>|<i>|<n>` — server nối
theo `<i>`; từng phần đã verify sha riêng lúc `finish` → file ghép **byte-identical**.

**Deploy web (P1 sẵn sàng):**
1. Dashboard → Workers → `syncbox` → Edit code → dán `dist/worker.js` (v2.5.0).
2. Vars: `MAX_TOTAL_MB=250` · `MAX_BOOK_MB=80` · `MAX_COVER_KB=200` · `MAX_DL_PER_DAY=300`.
3. **Chỉ khi muốn bật web**: thêm Workers Route **`koreader.mdsboox.shop/chiase*`**
   (các path khác của domain giữ nguyên trang quảng bá/APK) rồi đổi `WEB_ENABLED=1`.
4. Kiểm: `/v1/health` → `2.5.0` · `/chiase` → trang danh sách.

### v2.2 — Owner Sync (nhiều máy cùng 1 chủ)

| Method | Path | Ý nghĩa |
|---|---|---|
| `POST` | `/v1/owner/create` | `{device_id, token, label}` → trả **`owner_id` + `owner_secret`** (64 hex, chỉ trả 1 lần; server giữ sha256) |
| `POST` | `/v1/owner/register` | `{owner_id, owner_secret, device_id, token, label}` — máy khác **join nhóm** (sai secret → 403 `secret_mismatch`) |
| `POST` | `/v1/owner/push` | `{owner_id, device_id, token, title, note, manifest}` — đẩy gói sync (sách/ghi chú/AI/vị trí) vào hộp thư nhóm |
| `GET` | `/v1/owner/mailbox?owner_id=&device_id=&token=` | gói nhóm **máy này chưa nhận** (owner_acks riêng từng máy) |
| `GET` | `/v1/owner/devices?owner_id=&device_id=&token=` | danh sách máy trong nhóm + **`last_used`** (log máy dùng sau cùng) |
| `POST` | `/v1/pkg/{id}/owner-ack` | `{owner_id, device_id, token}` — máy đánh dấu đã nhận; **gói giữ cho máy khác tới khi hết hạn 48h** |

**Đã gỡ (v2 bỏ hẳn luồng mã dán):** `POST/GET /v1/inbox…` — APK cũ gọi sẽ nhận 404 → phải cài APK v2.

Mã lỗi: `invalid` · `too_large` · `rate_limited` · `gone` (kèm `reason`: `unknown|expired|accepted|rejected|not_ready|missing`) ·
`already` · `incomplete` · `size_or_hash_mismatch` · `not_found` · `forbidden` (kèm `reason`: `forbidden|token_mismatch|not_mailbox`) · `server`.

**Rate limit:** 3 bucket riêng theo ngày/IP-hash — tạo gói (`send`/`publish`) · upload (`|put`) · đăng ký (`|reg`) → đăng ký không đụng hạn tạo gói.

### Manifest (phần `manifest` dùng chung cho `send` và `publish`)

```json
{
  "v": 1,
  "from": { "device_id": "…", "label": "BOOX Leaf 3 · Nam", "app": "KhoSach V3.3.30" },
  "scope": { "ai_notes": true, "notes": true, "pagestrokes": false, "annotations": true },
  "files": [
    { "name": "Sách A.md", "kind": "ai_notes", "size": 1234, "sha256": "…64 hex…" },
    { "name": "notes.json", "kind": "notes", "size": 4096, "sha256": "…",
      "book_md5": "…32 hex…", "book_key_kind": "content", "book_title": "Sách A" }
  ],
  "total_bytes": 5330
}
```

- **`POST /v1/send`** bọc ngoài: `{ "to_device": "<UUID máy nhận>", "manifest": {…} }`
- **`POST /v1/publish`** bọc ngoài: `{ "title": "Tên sách", "note": "tuỳ ý", "manifest": {…} }`
- `kind`: `ai_notes` · `notes` (writenote) · `pagestrokes` (viettrang, **app mặc định tắt**) ·
  `annotations` · **`book`** (file sách .epub/.pdf/… — cap riêng 80MB, **không cần sha256**,
  integrity = `book_md5`/partial_md5) · **`position`** (vị trí đang đọc: JSON nhỏ
  `{xpointer, page}` — dùng để máy nhận mở đúng trang).
- `book_md5` = `partial_md5_checksum` của sách (băm nội dung — ổn định giữa các máy).
  Bắt buộc với mọi kind trừ `ai_notes`.
- `book_key_kind`: `content` (mặc định) hoặc `filename` (fallback khi không đọc được file sách).

### Ghi chú tích hợp KOReader (bẫy đã gặp — 2026-11-21)

- **UUID/token gửi lên là CHỮ HOA**: `random.uuid()` của KOReader dùng `%02X` → server nhận
  cả hoa/thường và **chuẩn hoá lowercase** (`normHex`) tại `register/send/mailbox/ack`
  (so sánh trong D1 luôn lowercase). SHA/MD5 thì **strict lowercase** (băm phía client).
- **`null` trong JSON**: luajson của KOReader decode `null` thành **function** → client phải
  `strip_nulls` sau decode (đã làm trong plugin `sb_util.json_decode`). Server cứ trả `null`
  bình thường cho `title`/`note`/`book_md5`…

## Dữ liệu trên Cloudflare

| Nơi | Nội dung |
|---|---|
| D1 `inbox` | id, from, scope, manifest, status, created_at, expires_at, accepted_by |
| D1 `devices` | "hệ thống quản lý ID": máy nào gửi/nhận, lần cuối (không chứa nội dung) |
| D1 `rate` | đếm theo ngày + hash(IP+salt) — không lưu IP thô. Owner push: key thêm `|dev:<device_id>` để **tính riêng từng máy** (nhiều máy cùng nhà chung IP) |
| R2 `syncbox-inbox` | `inbox/<uuid>/f/<index>` — index số (không lộ tên sách trong URL) |

Giới hạn mặc định (đổi bằng `[vars]` trong `wrangler.toml`):

| Biến | Mặc định |
|---|---|
| `MAX_FILES` | 400 |
| `MAX_FILE_MB` | 20 (ghi chú/nét vẽ) |
| `MAX_BOOK_MB` | 80 (**file sách** — request body Workers ≤100MB) |
| `MAX_TOTAL_MB` | 250 |
| `MAX_CREATES_PER_DAY` | 30 / IP (gửi thường) |
| `MAX_PUTS_PER_DAY` | 500 / IP (gửi thường) |
| `MAX_OWNER_CREATES_PER_DAY` | 120 / **máy** (Owner Sync — v2.3) |
| `MAX_OWNER_PUTS_PER_DAY` | 800 / **máy** (Owner Sync — v2.3) |
| `INBOX_TTL_SECONDS` | 172800 (48h) |

## Deploy (1 lần)

```bash
cd deploy/syncbox-worker
npm i -D wrangler
npx wrangler login

npx wrangler d1 create syncbox          # → dán database_id vào wrangler.toml
npx wrangler r2 bucket create syncbox-inbox
npx wrangler d1 execute syncbox --remote --file schema.sql
npx wrangler deploy                     # → https://syncbox.<account>.workers.dev

# (khuyến nghị, không bắt buộc) đặt RATE_SALT riêng:
npx wrangler secret put RATE_SALT
```

**Nâng cấp DB:** chạy các khối cuối `schema.sql` trên D1 console theo thứ tự:
`--- Syncbox v2 ---` (6 `ALTER` + 2 `INDEX`, nếu chưa chạy) rồi
`--- Syncbox v2.2 ---` (bảng `owners` + `owner_acks`, `ALTER devices/inbox` 3 cột + 2 index).
`ALTER` chạy 1 lần — báo `duplicate column` = đã chạy rồi, bỏ qua. Xong mới dán
`dist/worker.js` mới (bundle: `npx esbuild src/index.js --bundle --format=esm --outfile=dist/worker.js`,
hoặc `npm i --no-save esbuild && npx esbuild …`).

**Bật lifecycle 48h cho R2** (bắt buộc — lưới an toàn nếu không ai nhận):

> Dashboard → R2 → `syncbox-inbox` → Settings → Object lifecycle →
> *Delete objects after 2 days* (hoặc S3 API `PutBucketLifecycleConfiguration`,
> `Rule.Filter.Prefix = "inbox/"`, `Expiration.Days = 2`).

Sau khi deploy, kiểm tra:

```bash
BASE=https://syncbox.<account>.workers.dev bash test/smoke.sh
```

## Test local (không cần tài khoản Cloudflare)

```bash
# Unit + API (mock D1/R2) — 84 test (v2.5)
docker run --rm -v "$PWD/deploy/syncbox-worker":/w -w /w node:22-alpine \
  sh -c 'node --test test/*.test.mjs'

# End-to-end HTTP (dev-server + mock) — cần bash + curl trong container
docker run --rm -v "$PWD/deploy/syncbox-worker":/w -w /w node:22-alpine \
  sh -c 'apk add --no-cache bash curl >/dev/null && bash test/smoke.sh'
```

Trên máy có Node: `npm test` và `npm run smoke` (hoặc `node test/dev-server.mjs` rồi
`BASE=http://127.0.0.1:18787 bash test/smoke.sh`).

> Mock D1/R2 nằm ở `test/mocks.mjs` — chỉ hỗ trợ đúng các câu SQL trong `src/store.js`.
> Thêm/bớt câu SQL phải cập nhật mock tương ứng (test sẽ báo "unsupported SQL").

## Vận hành

```bash
# Máy nào đang dùng (ID, lần cuối, số lần gửi/nhận)
npx wrangler d1 execute syncbox --remote --command \
  "SELECT device_id, label, sent, received, datetime(last_seen,'unixepoch') AS last
   FROM devices ORDER BY last_seen DESC LIMIT 20"

# Inbox đang chờ (không có nội dung, chỉ metadata)
npx wrangler d1 execute syncbox --remote --command \
  "SELECT id, from_label, file_count, total_bytes, datetime(expires_at,'unixepoch') AS exp
   FROM inbox WHERE status='pending' ORDER BY created_at DESC LIMIT 20"

# Log realtime
npx wrangler tail
```

- D1 tự dọn row hết hạn (mỗi request xoá tối đa 20 row); R2 do lifecycle dọn.
- Đổi `RATE_SALT` sẽ reset bộ đếm rate (dùng khi bị lạm dụng).
- Nâng cấp API: tăng `v` trong manifest; client cũ gửi `v:1` vẫn chạy.

## Bảo mật / riêng tư

- HTTPS mặc định; không auth vì UUID là capability (giống link chia sẻ).
- Manifest công khai **không** trả `device_id` đầy đủ (chỉ 8 ký tự) và **không** trả đường dẫn máy gửi.
- Server không log tên file/sách; chỉ log lỗi nội bộ (200 ký tự) và metadata.
- Dữ liệu tồn tại tối đa 48h; `accept`/`reject` xoá ngay.
- **Chưa mã hoá đầu-cuối** (GĐ2): người có UUID đọc được nội dung. Không gửi dữ liệu nhạy cảm
  nếu chưa tin kênh.
