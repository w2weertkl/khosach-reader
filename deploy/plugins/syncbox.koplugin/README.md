# syncbox.koplugin — SYNC dữ liệu ghi chú giữa các máy (v2)

Plugin Lua cho KOReader "Kho Sách": chia sẻ **FILE SÁCH đang đọc (kind `book`)** ·
**VỊ TRÍ đang đọc (kind `position` — máy nhận mở đúng trang)** · **AI-notes · nét vẽ ghi chú ·
nét vẽ trên trang (tuỳ chọn) · note/highlight** theo 2 cách: **gửi riêng vào HỘP THƯ** của 1 UUID máy nhận, hoặc **đăng lên
TRANG TỔNG** (công khai 48h, tên sách bắt buộc). Server: `deploy/syncbox-worker/`
(Cloudflare Worker + R2 + D1) — `https://synccbox.w2weertkl.workers.dev`.

## Cấu trúc

| File | Vai trò |
|---|---|
| `main.lua` | menu (tab ▶ → SYNC, 9 mục), cấu hình, luồng Gửi/Nhận/Trang tổng, **tự kiểm tra hộp thư mỗi 10' + hộp thoại "Có gói mới"**, áp pending khi mở sách |
| `api.lua` | HTTP(S) tới Worker: register/send/publish/mailbox/shelf/put/commit/get/ack + retry + map lỗi |
| `scan.lua` | thu thập dữ liệu để gửi (ai-notes, `notes/`, `pagestrokes/`, `.sdr` annotations) |
| `merge.lua` | 4 thuật toán merge (thuần) + stage/apply pending |
| `ui.lua` | dialog: chọn phạm vi, chọn đích gửi, nhập UUID, tên sách+ghi chú, địa chỉ (QR/Copy), danh sách, xem trước, cài đặt |
| `sb_util.lua` | IO nguyên tử, backup ngày, sha256/md5, JSON, **sinh device_token**, log (đặt tên `sb_` để **không trùng core `util`**) |
| `_meta.lua` | metadata plugin |

> Không đặt tên `util.lua` trong plugin: `require("util")` sẽ trả **core util** (package.loaded),
> không phải file của plugin — bẫy đã gặp khi làm.

## Định danh & bảo mật (v2)

- **`device_id`** — UUID do KOReader sinh **1 lần lúc cài** (`reader.lua`) → là **địa nhận** của máy.
  Menu **SYNC → "Địa chỉ của tôi"** hiện UUID + QR + Copy để đưa cho bạn bè (ai có UUID này GỬI được).
- **`device_token`** — 64 hex, plugin tự sinh 1 lần, **không bao giờ đổi**; server chỉ giữ
  `sha256(token)`. Là **quyền ĐỌC hộp thư**: không có token thì biết UUID cũng chỉ gửi được,
  không đọc được thư của máy khác. Đăng ký qua `POST /v1/register` (first-wins).
- Gói hộp thư: chỉ **chủ hộp thư** (đúng UUID + đúng token) mới `ack` (chấp nhận/từ chối → xoá).
- Gói Trang tổng: công khai, **không ack** — tự hết hạn 48h.
- Sổ địa chỉ: danh sách `{uuid, label}` lưu trong `<settings>/syncbox.lua` (cục bộ).

## Khoá sách & định danh

- Khoá = `partial_md5_checksum` (băm nội dung sách; path-independent).
- Fallback khi không đọc được file: `md5(basename)` + `book_key_kind = "filename"` (UI cảnh báo).
- **Không** dùng `document_id` của writenote/viettrang (random theo máy) làm khoá.
- Trong file JSON nét gửi đi vẫn có `document_id` của máy gửi; khi áp, plugin **ghi lại id local**
  (tạo + lưu `writenote_document_id` / `viettrang_document_id` vào `.sdr` nếu chưa có).

## Merge

| Loại | Quy tắc |
|---|---|
| AI-notes `.md` | nối block `## …` + dedupe theo nội dung (sha256); idempotent; không mất block local; giữ preamble |
| Note/highlight | khớp vị trí (rolling: `page`+`pos1`; paging: `page`+`pos0/pos1`+`drawer`); `datetime_updated` mới hơn thắng; **union — không xoá** |
| writenote | union theo `drawing.id` (duy nhất toàn cục); `updated` mới hơn thắng cả drawing |
| pagestrokes | union theo hash nội dung nét; bỏ `id` contact; chuẩn hoá point `{x,y}`/`{x=,y=}`; cap 500 nét/trang |

- Mọi ghi file: `.tmp` → đọc lại kiểm → `rename`; backup `.bak-YYYYMMDD` (1 lần/ngày).
- File nét vẽ local hỏng: không ghi đè (báo lỗi), tránh mất dữ liệu.

## Sync nhiều máy cùng 1 chủ (Owner Sync — v2.2)

Mục tiêu: dùng 2+ máy **không phải gửi tay** mỗi lần. Menu **SYNC → Sync đồng bộ (nhiều máy)**:

- **Thiết lập nhóm**: máy đầu chọn **Tạo nhóm mới** → server trả **mã nhóm** (`owner_id:secret`,
  QR/Copy). Máy khác **Nhập mã nhóm** (Dán) → join.
- **Tay (2 nút rõ ràng)**:
  **Sync LÊN (gửi dữ liệu đi)** — chỉ PUSH; **Sync XUỐNG (tải dữ liệu về)** — chỉ PULL;
  **Bắt đầu sync ngay (cả hai chiều)**. Sync tay **cho phép cả file sách** theo mục đã tick.
- **Tự động**: khi **mở app** (sau ~20s), **mỗi 60 phút** (đổi được), **khi đóng sách** (2 chiều)
  và **khi thoát app** (chỉ PUSH), nếu đã quá 2 phút từ lượt trước. Mạng lỗi lúc mở app →
  tự thử lại sau **90s** (tối đa 3 lần).
- **Sách trong auto**: **tải về** khi **không đang đọc** (ở FileManager), tối đa **1 sách ≤8MB/lượt**;
  **đang đọc → hoãn im lặng** (KHÔNG còn hộp thoại hỏi "Đồng bộ ngay?"); **đẩy sách lên** chỉ khi
  bấm **Sync LÊN** (auto không upload file sách để tránh timeout/ANR).
- **Sync nền hợp tác**: flow chạy trong coroutine, nhường UI sau **mỗi request** → dù lượt sync có
  hàng chục gói, UI vẫn phản hồi (mỗi request ≤3.5s, không chạm ngưỡng ANR 5s).
  Mỗi lượt: ① **PULL** gói nhóm → sách thiếu (theo `book_md5`) tải về **`ebooks`** (mặc định
  `koreader/ebooks`, đổi được), sách đã có thì **chỉ áp ghi chú/AI/vị trí**
  ② **PUSH** sách mới trong `ebooks` + ghi chú/AI/vị trí đã đổi.
  Gói đã nhận → **ack riêng từng máy** → server xoá khi hết hạn 48h.
- **Không tải lại gói của chính máy mình** (manifest ghi `from.device_id` = UUID syncbox;
  máy nhận thấy `device_id8` trùng thì chỉ ack, bỏ qua) — giảm request và tránh áp lại dữ liệu.
- **Rate limit server tính theo TỪNG MÁY** (không theo IP công cộng — nhiều máy cùng nhà dùng
  chung Wi‑Fi sẽ cộng dồn và bị 429 oan). Gặp `rate_limited` → plugin **nghỉ 30 phút** trong log
  (`autosync SKIP rate_limited`), không lỗi lặp mỗi lượt.
- **Chỉ sync trong thư mục `ebooks`**, đúng định dạng sách (epub/pdf/mobi/azw3/fb2/djvu/cbz/cbr/txt/html/md…).
- **Xung đột**: máy dùng sau cùng thắng (`last_used` server + so `xpointer`/`datetime`).
- **Máy trong nhóm…**: xem tên máy · UUID8 · **dùng lần cuối**. **Lịch sử sync** trong log plugin.

## Luồng v2 (thay cho "Nhớ mã" của v1)

- **Gửi**: `Gửi dữ liệu đi…` → chọn đích (*Gửi cho máy…* qua Sổ địa chỉ/dán UUID,
  hoặc *Đăng lên Trang tổng* + **tên sách bắt buộc** + ghi chú tuỳ ý) → quét → **chọn thành phần** (Sách đang đọc · Vị trí đang đọc · Ghi chú AI · Nét vẽ ·
  Note/highlight — tick từng loại, có dung lượng cạnh mỗi mục) → upload + commit → báo đã gửi
  (hết hạn 48h). **Không còn mã QR chia sẻ.**
- **Nhận**: `Nhận dữ liệu…` (badge hiện số gói chưa xem) → **bấm Sync** → danh sách hộp thư
  → chọn gói → xem trước → **Chấp nhận** (tải + áp + ack xoá) / **Từ chối** (ack xoá).
  **Sách** lưu vào `koreader/books-inbox/` (không ghi đè file cũ; kiểm `partial_md5` trước khi
  lưu). **Vị trí** vào `pending/<book_md5>/position.json` → mở sách là nhảy đúng trang
  (nếu sách đang mở thì nhảy ngay).
- **Trang tổng**: `Trang tổng…` → duyệt kệ công khai (20 gói/trang, không cần token)
  → **Tải về** (áp như nhận; kệ tự hết hạn, không ack).
- **Tự thông báo**: mỗi `poll_minutes` (mặc định **30 phút**, tắt trong Cài đặt) tự kiểm tra
  hộp thư **khi KOReader đang mở + có mạng** (không tự bật wifi, timeout ngắn để khỏi đóng băng UI);
  có gói mới → hộp thoại *"Có Gói mới… Xem ngay / Để sau"* — **chỉ báo 1 lần/gói**
  (xem rồi badge về0, không hiện lại).
- Lưu trong `<settings>/syncbox.lua` (cục bộ, không gửi lên server).

## Pending apply-on-open
```
<data>/syncbox/pending/<book_md5>/
    meta.json            {title, sender, received_at, kinds}
    annotations.json     {paging, annotations}
    notes.json           payload writenote
    pagestrokes.json     payload viettrang
```

Khi mở sách (`registerPostReaderReadyCallback`): nếu `partial_md5_checksum` khớp → áp → xoá pending.
Gói > 30 ngày bị dọn (menu "Gói đang chờ" cũng dọn tay được).

## Ghi chú kỹ thuật

- `annotations` truyền dạng **JSON** (không dùng `.lua` của core) để **không phải `dofile` dữ liệu
  nhận từ mạng** (tránh thực thi Lua lạ). Merge vẫn mirror semantics core `readerannotation.lua:293-335`.
- HTTPS: `socket.http` của KOReader tự dùng LuaSec cho scheme `https`.
- Timeout: `socketutil:set_timeout` + `reset_timeout` theo cặp; **auto/poll dùng block 2.5s / total 3.5s,
  retries=3** (FIX 14/12: trước là 3s/4s + retries=1 → upload sách to trên mạng thường bị timeout
  "mạng không ổn định" oan). Giữa các lần thử, `retry_hook` **co_yield nhường UI thay cho
  `socket.sleep`** (ngủ = chặn main thread → ANR). Upload chia **khối 256KB** (`PART_SIZE`) —
  mỗi request vừa sức trong 3.5s ở mạng chậm.
- Log mỗi lượt: `autosync OK <dir> pull(pkg= … own=) push(…) err=N [chi tiết lỗi]` — xem
  SYNC → Lịch sử sync.
- Upload từng file (≤ 5 MB) → không chạm giới hạn 100 MB/request của Cloudflare.
- Không sync: sách, `settings.reader.lua`, API key, sqlite, cache, file tạm.

## Test host

```bash
# trong gate AGENTS.md (8 verify)
lua5.1 deploy/verify/verify-syncbox.lua     # kỳ vọng SYNCBOX_VERIFY_OK, 167 check
```

Server: xem `deploy/syncbox-worker/README.md` (`node --test`, `bash test/smoke.sh`).
