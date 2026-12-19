# HANDOVER — SYNCBOX v2 (Owner Sync) · 2026-11-21

> Đợt: biến SYNC từ "gửi mã tay" → **hộp thư theo UUID** → **gửi cả SÁCH + VỊ TRÍ** →
> **sync tự động nhiều máy cùng 1 chủ (Owner Sync)**. Kèm 2 đợt fix ANR trên máy Lenovo.
> Trạng thái tổng: **code xong, gate xanh, APK FULL đã đóng gói; còn thiếu test 2 máy + Lite build
> cuối + vài kiểm chứng liệt kê ở §4.**

---

## 1. ĐÃ LÀM ĐƯỢC

### 1.1 Server (`deploy/syncbox-worker/` — Cloudflare Worker + D1 + R2)
- **v2 (nền)**: bỏ hẳn luồng "mã dán"; API `register/send/publish/mailbox/shelf` +
  `/v1/pkg/{id}` (ack cần token); **trang tổng công khai 48h**; `device_token` (sha256) để đọc hộp thư.
- **v2.1**: kind **`book`** (file sách, cap **80MB**, integrity `book_md5`/partial_md5,
  **không cần sha256**) + kind **`position`** (vị trí đọc `{xpointer,page}`).
- **v2.2 Owner Sync**: bảng `owners(owner_id, secret_hash)` + `owner_acks(pkg_id, device_id)`;
  `devices.owner_id/last_used`; `inbox.to_owner`. API:
  `owner/create` (server sinh `owner_id`+`owner_secret` 64 hex) · `owner/register` (join nhóm,
  sai secret → 403) · `owner/push` · `owner/mailbox` (lọc theo ack **riêng từng máy**) ·
  `owner/devices` (kèm `last_used`) · `pkg/{id}/owner-ack`.
- Chuẩn hoá **UUID/token lowercase** (`normHex`) vì KOReader `random.uuid()` viết HOA.
- Version hiện tại: **`2.2.0`**; bundle `dist/worker.js` sha
  `03a1ed83b0bebd85bf1c7afb709f8c5ec40bb3b9892745dde3ccff376b81d51c`
  (đã copy `sftp:/home/admin/backup/syncbox-worker/worker-v2.js`).
- Tests: `node --test` **69/69**; `smoke.sh` (dev + **production**) phủ create/register/push/
  mailbox/ack/devices + book + position. **Production `2.2.0` đã deploy và `SMOKE_OK`.**

### 1.2 Client (`deploy/plugins/syncbox.koplugin/` — 7 file, không thêm file để khỏi đổi verify-lite)
- Menu SYNC **10 mục**: Gửi · Nhận · Trang tổng · Địa chỉ của tôi · Sổ địa chỉ · Gói chờ ·
  Cài đặt · Nhật ký · Hướng dẫn + **Sync đồng bộ (nhiều máy)** (6 mục con: Thiết lập nhóm ·
  Bắt đầu sync ngay · Máy trong nhóm · Cài đặt tự sync · Lịch sử sync · Rời nhóm).
- **Gửi**: chọn đích (UUID cụ thể từ sổ địa chỉ/dán, hoặc **Đăng Trang tổng** + tên sách);
  scope dialog **6 dòng** (Sách · Vị trí · Ghi chú AI · Nét vẽ ghi chú · Nét vẽ trang · Note/highlight).
- **Nhận**: hộp thư (token) → preview → Chấp nhận (tải+áp+ack) / Từ chối; **Trang tổng** → Tải về (không ack).
- **Sách**: `scan_book` lấy `ui.document.file`; whitelist **epub/pdf/mobi/prc/pdb/azw3/azw/fb2/djvu/
  cbz/cbr/cb7/txt/rtf/html/htm/xhtml/md/zip**; lưu khi nhận vào **`koreader/books-inbox/`**
  (không ghi đè, kiểm `book_md5`).
- **Vị trí**: `scan_position` (last_xpointer/last_page) → `Merge.apply_position`
  (ghi `.sdr` + `GotoXPointer`/`GotoPage` → mở sách đúng trang; sách đang mở thì nhảy ngay).
- **Owner Sync tự động**: mã nhóm `uuid:secret` (QR/Copy) · join · **10 phút** khi app mở:
  **pull** (sách thiếu → `ebooks/`; sách đã có → chỉ áp ghi chú/AI/vị trí) + **push**
  (chú ý: **auto KHÔNG tự chuyển file sách** — xem §2) + ack.
- **Menu "Thành phần đồng bộ"** (tick): Sách · Ghi chú/nét vẽ/highlight · Ghi chú AI ·
  Vị trí đang đọc · Tự động sync.
- **Gợi ý đồng bộ sách**: khi có sách chờ → hộp thoại *"Có N sách cần đồng bộ — Đồng bộ ngay?"*
  (1 chạm, chạy sync tay; throttle 1 giờ).

### 1.3 Fix ANR (2 đợt, trên Lenovo TB331FC)
- ① **Retry mạng** cũ 3 lần × timeout 8s ≈ **24s chặn UI** → nay **1 lần thử + 3–4s**
  (auto/poll **và cả sync tay**).
- ② **Timer nhân đôi** khi mở/đóng sách (mỗi lần plugin init lại) → chỉ **instance hiện hành**
  (`CURRENT`) chạy timer; timer instance cũ tự bỏ.
- ③ **Auto không tải/đẩy file sách** (dễ chặn UI >5s trên máy yếu/mạng yếu) → sách qua prompt/manual.
- ④ **Lenovo sau cài lại mất quyền "All files access"** → KOReader không ghi được
  `/sdcard/koreader` → bootstrap không chạy → app treo/ANR: cấp
  `adb shell appops set org.koreader.launcher MANAGE_EXTERNAL_STORAGE allow`.

### 1.4 Bug khác đã fix trong đợt
- **luajson `null` = function** → `strip_nulls` trong `sb_util.json_decode` + `Util.str()`.
- **`device_id` legacy 32-hex** (không phải UUID) → fallback `syncbox_uuid` riêng của syncbox.
- **Annotations đẩy lặp mỗi lượt** (payload dùng `datetime=now`) → dùng mốc annotation mới nhất.
- `qr`/`_()`/`for _i`… đã theo đúng bẫy trong AGENTS.

### 1.5 Tài liệu/kinh nghiệm
- `ADB-TEST.md`: **[V3.19]** (test SYNC v2 1 máy), **[V3.20]** (ANR do file sách + đẩy lặp),
  **[V3.21]** (Lenovo ANR do thiếu quyền All-files; + retry/timer).
- `STATE.md`, `AGENTS.md` đã cập nhật (đang được compact lại trong phiên này).
- README server (API v2.2 + migration) và README plugin (luồng v2.2) đã cập nhật.

---

## 2. QUYẾT ĐỊNH THIẾT KẾ QUAN TRỌNG (đừng đảo lại mà không có lý do)
1. **Chỉ sync sách trong `ebooks/`** (mặc định `koreader/ebooks`, đổi được) — ngoài thư mục này
   không bao giờ gửi; chỉ đuôi hợp lệ.
2. **Sách không auto-transfer** (file 3–80MB). Chuyển khi: người dùng bấm *Đồng bộ ngay* trong
   prompt, hoặc *Bắt đầu sync ngay*. Auto chỉ ghi chú/AI/vị trí (KB).
3. **Xoá sau sync**: gói **trên server** bị xoá theo ack/48h; **sách local giữ nguyên**.
4. **Ack riêng từng máy** → một gói phục vụ nhiều máy tới khi hết hạn.
5. **Timeout ngắn** cho mọi request để bảo vệ UI (ANR 5s). Hệ quả: upload file lớn trên mạng yếu
   sẽ **báo lỗi** thay vì treo → bấm lại khi mạng tốt.
6. **Không cần upload theo khối** nếu Wi-Fi tốt (người dùng xác nhận lỗi cũ do Wi-Fi xa router).

---

## 3. ĐÃ KIỂM CHỨNG (bằng chứng thật)
| Hạng mục | Kết quả |
|---|---|
| Server unit | `# tests 69 · # pass 69 · # fail 0` |
| Smoke dev + **production** | `SMOKE_OK` (`health version 2.2.0`) — gồm owner create/register/push/mailbox/ack/devices, kind book + position |
| Plugin gate | `verify-syncbox` **292 passed / 0 failed**; `verify-lite` FULL 46/46, LITE 53/53; 8 verify `GATE_EXIT=0` |
| APK FULL `V3.3.37-anrsafe` | V-PACK OK (478 file), **sign `CN=Kho Sach`** (2ac4328f…), trên `deploy/apk/` + SFTP |
| Test máy (Tab8C, production) | Gửi riêng / Nhận+ack / Trang tổng / poll 10' — PASS (log `autosync OK`, `recv OK ack=true`) |
| Lenovo sau cấp quyền | marker `V2.0.10-…` + `deploy bundle installed (copied=463)`; **0 ANR** trong ~30' sau đó |
| Luồng owner (production) | Tab8C tạo nhóm, push notes (`push(pkg=1 books=0)`), pull notes+pos (`[reading]`) — chạy |

---

## 4. CHƯA KIỂM CHỨNG / CHƯA LÀM
1. **FULL `V3.3.37` chưa cài** lên Samsung/Tab8C (đã ký + V-PACK + SFTP).
   Lite `V2.0.12` đã cài Lenovo (marker đúng, auto sync `err=0`).
2. **Chưa test 2 máy thật với Wi-Fi mới**: Samsung nhận `ebooks` từ Lenovo (file `Mat Ma Tay Tang - Ha Ma.mobi` 3.6MB),
   mở sách đúng trang, highlight 2 chiều.
3. **Chưa kiểm chứng ANR đã hết hẳn** trên Lenovo với bản `V2.0.12` (mới chỉ chứng minh: bản cũ ANR
   do thiếu quyền + retry; sau khi cấp quyền 0 ANR ~30').
4. **Chưa test prompt "Có sách cần đồng bộ — Đồng bộ ngay"** end-to-end (bấm OK → sách lên server).
5. **Chưa test** auto pull sách sang máy 2 (đang đọc → defer; về FileManager → prompt).
6. **Chưa test** AI-notes > 1MB (auto defer) và nhiều sách trong `ebooks/` (>5).
7. **Chưa đối chiếu `wrangler.toml`** với binding dashboard (chỉ cần nếu deploy bằng wrangler).
8. **Chưa dọn dữ liệu test**: Lenovo còn sách test trong `ebooks/`; Tab8C còn `books-inbox`/`ai-notes` test.
9. **Chưa làm**: foreground service/wake lock (TTS) — đợt cũ, không thuộc syncbox.
10. Nhóm owner trên Lenovo tạo lúc settings bị xoá: **cần join lại** nhóm của Samsung (hoặc ngược lại)
    để 2 máy cùng `owner_id` trước khi test.

---

## 5. TRẠNG THÁI MÁY & APK
| Máy | Đang cài | Ghi chú |
|---|---|---|
| Tab8C (BOOX, `9E0C3DC4`) | `V3.3.35-ownersyncfix2` (marker `V1.3.35`) | FULL; chưa cập nhật `updown` |
| Lenovo TB331FC (`HA20LHAV`) | `KhoSachLite-V2.0.13` (marker `V2.0.13`) | `sync_minutes=60`, All-files OK |
| Samsung A54 (`R5CW30KHHRH`) | `KhoSachLite-V2.0.13` (marker `V2.0.13`) | cùng owner nhóm với Lenovo |

| APK | Trạng thái | sha256 |
|---|---|---|
| `KhoSach-V3.3.38-updown-20261121.apk` (369,354,118 B) | **build+ký+V-PACK OK**, đã SFTP | `c41f8fd44a35bf6c8d19ff1028285e174977517ea90c204d5c3225c8e26cd6e3` |
| `KhoSachLite-V2.0.13-20261121.apk` (159,425,709 B) | **build+ký+V-PACK OK**, đã SFTP, **ĐÃ CÀI Lenovo + Samsung** | `19c9ed2eafc19ab779d239377cc1b63ec379b4c95403df8f537f6f4a8bd8cc9f` |
| `KhoSach-V3.3.35` / `Lite V2.0.10` | bản đang cài trên máy | xem `deploy/apk/*.sha256` |

---

## 6. BƯỚC TIẾP THEO (thứ tự)
1. Nhận Lite `V2.0.12`: sign → V-PACK → SFTP → cài Lenovo; cài FULL `V3.3.37` lên Samsung.
2. **Join lại nhóm** trên Lenovo/Samsung (cùng `owner_id`): máy A *Thiết lập nhóm → hiện mã* →
   máy B *Nhập mã nhóm*.
3. Đặt Wi-Fi gần router → trên Lenovo (FileManager) bấm **Bắt đầu sync ngay** → kiểm
   log `push(... books=1)` và Samsung nhận sách vào `koreader/ebooks/`.
4. Mở sách trên Samsung → **đúng trang**; tạo highlight → Lenovo nhận (menu Thành phần đồng bộ
   đảm bảo *Ghi chú* đang bật).
5. Đọc 10' trên cả 2 máy → `adb shell logcat -d -b events | grep -c am_anr` phải **0**.
6. Nếu Wi-Fi yếu lại (upload >4s): làm **chunked upload** (`PUT …/f/{i}/part/{n}` + `finish`
   ghép R2) — thiết kế đã có trong ghi chú, **chưa code**.

---

## 7. FILE THAY ĐỔI CHÍNH (đợt này)
- `deploy/syncbox-worker/src/{index,store,validate,manifest}.js` · `schema.sql` (khối v2.2) ·
  `test/{api,validate,mocks,smoke}` · `dist/worker.js`.
- `deploy/plugins/syncbox.koplugin/{main,api,scan,merge,ui,sb_util}.lua`.
- `deploy/verify/verify-syncbox.lua` (292 check), `verify-lite.lua` (markers v2.0.12/v1.3.37).
- `deploy/stage-apk.sh` (markers), `STATE.md`, `AGENTS.md`, `ADB-TEST.md`, README server/plugin.

## 8. LỆNH VẬN HÀNH NHANH
```bash
# Build/kiểm (host, không cần node/lua):
docker run --rm -v "$PWD":/repo -v "$PWD/deploy":/w -w /w -e KO_STAGE=/repo/koreader/platform/android/deploy-bundle \
  alpine:latest sh -c 'set -o pipefail; apk add --no-cache lua5.1 lua5.1-lpeg lua-json4 >/dev/null && lua5.1 /w/verify/verify-syncbox.lua | tail -1'
# Smoke server (thật):
cd deploy/syncbox-worker && BASE=https://synccbox.w2weertkl.workers.dev bash test/smoke.sh
# Cấp quyền thẻ nhớ sau cài lại (BẮT BUỘC):
adb shell appops set org.koreader.launcher MANAGE_EXTERNAL_STORAGE allow
# Xem log sync trên máy:
adb shell tail -20 /sdcard/koreader/syncbox/log.txt
adb shell logcat -d -b events | grep am_anr
```

---

## 9. CẬP NHẬT v2.3 — 2026-11-21 (test 2 máy: tách Sync LÊN/XUỐNG + fix lỗi 429)

### 9.1 Nguyên nhân "Có 3 lỗi" trên Samsung (đã chứng minh bằng logcat)
- Log plugin chỉ ghi **số** lỗi (`autosync … err=3`) → không biết lỗi gì; **lặp y hệt mỗi lượt**
  kể cả khi `pkg=0` ⇒ lỗi ở phía **gửi lên** (push), không phải gói tải về.
- `adb logcat` trên Samsung: `syncbox api: POST /v1/owner/push -> 429 rate_limited` lặp lại
  (11:59, 12:00, 12:01, 12:07). Server v2.2 giới hạn **30 gói/ngày theo hash IP công cộng**;
  2 máy cùng Wi‑Fi cộng dồn (Lenovo 27 + Samsung 13 gói) → cạn hạn mức; auto 10 phút làm nặng thêm.
- `pushed_index` không được cập nhật khi push fail → mỗi lượt thử lại 3 lần (2 sách + AI) → `err=3`.

### 9.2 Client — đã làm + đã test trên máy
- **2 nút rõ ràng**: `Sync LÊN (gửi dữ liệu đi)` · `Sync XUỐNG (tải dữ liệu về)` ·
  `Bắt đầu sync ngay (cả hai chiều)`. Sync tay cho phép **file sách** theo mục đã tick.
- **Auto giảm tần suất**: mặc định **60 phút** (thay 10), sync khi **mở app** (20s),
  **đóng sách** (push sau 2s) và **thoát app** (push, nếu >2 phút từ lượt trước);
  hộp thư bạn bè (poll) mặc định **30 phút**.
- **Rate limit → nghỉ 30 phút**: gặp `rate_limited` ghi `rate_until`, auto log
  `autosync SKIP rate_limited` (không spam lỗi mỗi lượt); hết hạn mức thì tự chạy lại.
- **Log chi tiết**: `autosync OK <both|up|down> pull(pkg= books= notes= ai= pos= defer= own=)
  push(pkg= books= defer=) err=N [push:rate_limited,…]` (tối đa 200 ký tự).
- **Không tải lại gói của chính máy**: manifest ghi `from.device_id` = **UUID syncbox**
  (trước đây là device_id legacy của KOReader); pull so `from.device_id8` (uuid8 hoặc legacy8)
  → chỉ **ack** để dọn hộp thư, không tải/áp lại (tránh echo + giảm request).
- **Verify**: `verify-syncbox` **302/0** (thêm I51–I52 gói-của-mình, J19–J26 hướng sync/auto/hook/log);
  gate FULL `GATE=0` (478 file).

### 9.3 Server v2.3.0 — ĐÃ CODE + TEST, **CHỜ DEPLOY**
- Owner push rate limit **theo từng máy**: key `hashIp + "|dev:<device_id>"` (creates) và
  `…|put` (số file) — 2 máy cùng nhà không còn cộng dồn.
- **Check trước – bump sau**: request lỗi (400/413/…) **không ăn** hạn mức.
- Biến mới: `MAX_OWNER_CREATES_PER_DAY=120`, `MAX_OWNER_PUTS_PER_DAY=800` (mỗi máy).
- `VERSION = 2.3.0`; `node --test` **71/71**; smoke dev `SMOKE_OK`.
- `dist/worker.js` **đã deploy** (2026-11-21): `GET /v1/health` → `version 2.3.0`;
  kiểm thêm: push liên tiếp trả 201 (không 429) + `owner/devices` có `received` tăng
  (v2.2 không bao giờ tăng) → chứng minh bundle mới đang chạy. Không cần chạy schema.
  (sha bundle cuối: `fff8519e…`, SFTP `syncbox-worker/worker-v2.3.js`.)

### 9.4 APK phát hành (đã build + ký + V-PACK + SFTP + cài máy)
| APK | Size | sha256 | Marker | Máy |
|---|---|---|---|---|
| `KhoSach-V3.3.38-updown-20261121.apk` | 369,354,118 B | `c41f8fd44a35bf6c8d19ff1028285e174977517ea90c204d5c3225c8e26cd6e3` | `V1.3.38-updown-20261121` (478 file) | chưa cài |
| `KhoSachLite-V2.0.13-20261121.apk` | 159,425,709 B | `19c9ed2eafc19ab779d239377cc1b63ec379b4c95403df8f537f6f4a8bd8cc9f` | `V2.0.13-lite-updown-20261121` (463 file) | **Lenovo + Samsung** |

- Cài xong: marker đúng cả 2 máy; `sync_minutes = 60`; auto sync `err=0` trên Lenovo,
  Samsung vẫn `err=2 [push:rate_limited,…]` **cho tới khi deploy server v2.3** (cooldown 30' hoạt động).

### 9.5 Còn lại
1. **Deploy server 2.3.0** (dán `dist/worker.js` vào dashboard) + kiểm
   `https://synccbox.w2weertkl.workers.dev/v1/health` trả `version: "2.3.0"`.
   Sau deploy: trên Samsung bấm **Sync LÊN** (tay) 1 lần → xoá cooldown, 3 ghi chú AI lên server.
2. Test 2 máy: **Sync XUỐNG** trên Lenovo thấy 3 ghi chú AI; sách
   `Mat Ma Tay Tang - Ha Ma.mobi` (3.6MB) đi qua **Sync LÊN**, máy kia nhận trong `ebooks/`
   và mở **đúng trang**; highlight 2 chiều.
3. Sách rất lớn (PDF 38MB) vẫn có thể quá timeout 4s → chỉ làm **chunked upload** nếu thực tế cần.
4. ANR: chưa có ANR mới sau khi cài `updown` (ANR cũ 11:32/11:45/11:55 trước đó); cần theo dõi khi đọc 10'.

---

## 10. CẬP NHẬT v2.4 — 2026-11-21 (sync NỀN chống ANR + bỏ hộp thoại "Đồng bộ ngay?")

### 10.1 ANR còn lại (Lenovo 12:39) — nguyên nhân cấu trúc
- ANR xảy ra khi bấm **Sync XUỐNG**: log `pull(pkg=31 …)` → 31 gói × (manifest + file + ack)
  ≈ 90–100 request **liên tiếp trong MỘT callback UI** → chặn >5s dù mỗi request đã ≤4s.
- `run_blocking` chỉ `pcall`, không nhường UI ⇒ cộng dồn thời gian.

### 10.2 Fix: sync "nền" hợp tác (cooperative coroutine)
- `run_co()` + `co_yield()`: chạy flow trong **coroutine**, **yield sau mỗi request**;
  scheduler `UIManager:scheduleIn(0.05, step)` → UI nhận input giữa các request.
  `co_yield` chỉ yield khi `coroutine.running() == SYNC_CO` (an toàn với poll/timer khác).
- Giới hạn auto: **8 gói + 1 sách/lượt**, sách >8MB để tải tay; **≤4 lần gửi/lượt**.
- Mạng lỗi khi mở app → **retry 90s** (tối đa 3 lần).
- Áp dụng cho cả **sync tay** (InfoMessage vẫn hiện, UI vẫn phản hồi).

### 10.3 UX: bỏ hộp thoại "Có N sách cần đồng bộ — Đồng bộ ngay?"
- **Auto tải sách khi KHÔNG đang đọc** (FileManager) — tối đa 1 sách ≤8MB/lượt.
- **Đang đọc → hoãn im lặng** (không hỏi/không chặn); tải ở lượt sau khi đóng sách/mở app/1 giờ.
- **Đẩy sách** chỉ khi bấm **Sync LÊN** (auto không upload file sách → tránh `put:network` do timeout).
- Đóng sách → sync **2 chiều** (tải sách đang chờ) thay vì chỉ push.

### 10.4 Đã kiểm (bằng chứng thật)
- Gate FULL `GATE=0`: syncbox **310/0**, các verify khác OK, verify-lite FULL 46/46 / LITE 53/53.
- **Stress test tải nhiều gói**: tạo 8 gói AI trên server (từ "máy khác"), Lenovo pull 1 lượt:
  `autosync OK both pull(pkg=8 books=0 notes=0 ai=8 pos=0 defer=0 own=0) … err=0` → **KHÔNG ANR**
  (ANR cuối vẫn là 12:39 — trước khi sửa); 8 file `_bgtest_*.md` được áp đủ; đã xoá sau test.
- Nhiều lượt sau: `err=0`, `own=2` (bỏ gói của chính máy), không lỗi `attempt to yield`.
- Mạng chập chờn lúc mở app: có retry 90s (log `autosync FAIL network` rồi tự chạy lại).

### 10.5 APK phát hành
| APK | Size | sha256 | Marker | Máy |
|---|---|---|---|---|
| `KhoSach-V3.3.39-syncbg-20261121.apk` | 369,354,118 B | `e1a728d94b766cc2f6a25e37f3a300ea9e116fb651042d779bb4ecc7f45580a4` | `V1.3.39-syncbg-20261121` (478) | chưa cài |
| `KhoSachLite-V2.0.14-20261121.apk` | 159,429,805 B | `86c8452aa8a6b9a39fa3687fd1e1ef49bcd8b8192bdb619e7db814aaaff84660` | `V2.0.14-lite-syncbg-20261121` (463) | **Lenovo** (Samsung chờ) |

### 10.6 Còn lại
1. **Deploy server v2.3** (rate limit theo máy) — vẫn là việc của admin (dashboard).
2. Cài APK `syncbg` (FULL/LITE) lên Lenovo + Samsung; đặt `sync_minutes = 60`.
3. Test: 2 máy cùng đọc → máy kia **không còn hỏi**; đóng sách → sách tự về; Sync LÊN để gửi sách lớn.
4. Sách >8MB (PDF 38MB) chỉ tải được bằng **Sync XUỐNG** và vẫn phụ thuộc 4s/request → nếu cần,
   làm **chunked download/upload** (chưa code).

---

## 11. RA SOÁT THIẾT KẾ + SỬA LOGIC (v2.5 — 2026-11-21)

Sau khi test 2 máy, rà soát toàn bộ logic theo tiêu chuẩn "trải nghiệm cao cấp" → tìm 8 lỗi logic
+ 11 điểm từ ngữ/UX. **Đã sửa hết trong 1 đợt** (client + server), gate xanh, APK mới.

### 11.1 Lỗi logic đã sửa
| # | Lỗi (trước) | Sửa |
|---|---|---|
| L1 | Áp dữ liệu LỖI vẫn `owner-ack` → **mất dữ liệu** | `classify_pkg_errors` + chỉ ack khi không lỗi tạm thời; thử lại tối đa 5 lần rồi bỏ (`giveup`); lỗi vĩnh viễn (md5 mismatch) bỏ ngay |
| L2 | **Nhảy trang khi đang đọc** (2 máy cùng đọc) | đang mở sách → `apply_pending(skip={position})`; vị trí chỉ áp khi **mở lại sách** |
| L3 | Không có luật xung đột vị trí | `datetime` trong payload + so `.sdr` mtime → remote cũ hơn 60s = `stale` (bỏ, không lỗi) |
| L4 | Tick "Thành phần đồng bộ" chỉ áp khi GỬI | `_owner_pull` lọc theo `enabled[kind]` — tắt thì **không tải/không áp**, chỉ ack (`drop=`) |
| L5 | `rate_limited` chặn cả TẢI VỀ 30 phút | `push_blocked` — chỉ tạm nghỉ GỬI; tải về vẫn chạy |
| L6 | Echo: đẩy lại dữ liệu vừa nhận | `_refresh_sigs_after_apply` cập nhật `pushed_index/pushed_ai` theo nội dung local sau khi áp |
| L7 | Gói có SÁCH → hoãn cả ghi chú | chỉ hoãn **phần file sách**; ghi chú/vị trí áp ngay (highlight mới hiện khi đang đọc) |
| L8 | `defer` gộp 3 nguyên nhân; `devices.received` luôn 0 | log `defer=N(reading:a big:b quota:c retry:d) own= drop= stale=`; server `owner-ack` tăng `received` |
| L9 | **Vị trí không nhảy đúng** (phát hiện khi test máy: sách mở trang 1 dù `last_page=99`) — `GotoXPointer` từ máy khác rendering có thể không tìm thấy | `apply_position` **ưu tiên `percent`** (`GotoPercent`) → xpointer → page; lưu `last_xpointer/last_page` **thực** sau khi nhảy (`document:getXPointer()` + `rolling.current_page`) |

### 11.2 UX / từ ngữ đã sửa
- Menu: `Đồng bộ nhiều máy (nhóm)…` → **↑ Gửi lên nhóm** · **↓ Tải về từ nhóm** · **↑↓ Gửi + Tải ngay**;
  bỏ mục "Nhật ký gần đây" trùng; "Nhận dữ liệu…" → "Hộp thư đến…"; "Gửi dữ liệu đi…" → "Gửi cho máy khác…";
  "Cài đặt đồng bộ" → "Máy chủ & tên máy…"; "Trợ giúp".
- Nhãn tick ghi rõ 2 chiều ("Gửi & nhận …"), nhãn tự động đúng hành vi (mở app · mỗi giờ · đóng sách · khi thoát).
- **Nhật ký có GIỜ** (`HH:MM:SS`) cho mọi dòng; thiết bị hiện "dùng lần cuối: …".
- Lỗi hiện **lý do dễ hiểu** thay vì "Có N lỗi": `friendly_error()` (mạng, giới hạn lượt, md5, ghi file…).
- Đồng bộ tay hiện **tiến độ** ("Đang tải gói 5/8…", "Đang gửi gói 2…").
- **Không popup hộp thư khi đang đọc** (chỉ badge; hiện khi về FileManager).
- HELP_TEXT viết lại theo hành vi mới.

### 11.3 Bằng chứng kiểm chứng
- Gate FULL: `syncbox 325/0`, verify khác OK, verify-lite FULL 46/46 / LITE 53/53 — **GATE=0**
  (`/tmp/opencode/evidence-gate-syncbg2.log` + `vs23.log`).
- Test chức năng mới trong `verify-syncbox`: I55 (áp lỗi → không ack), I56 (tắt Vị trí → drop+ack),
  I57 (đang đọc → không áp vị trí), I58 (vị trí cũ → stale), I59 (chống echo), J33–J41 (luật + từ ngữ).
- Server: `node --test` **71/71** (thêm test `owner-ack` tăng `received`), smoke `SMOKE_OK`,
  `dist/worker.js` sha `fff8519eb94af1b18f41598b46720310c26b9d9359f5b9de34448eaaabd6617b` (**chờ deploy**).
- **Test trên máy Lenovo (V2.0.16 — bằng chứng thật):**
  - Tắt "Vị trí" → gói vị trí bị bỏ: `pull(pkg=1 … pos=0 … drop=1)`, **không** tạo pending.
  - Bật "Vị trí", ở FileManager → `pos=1`, pending `position.json` được tạo (chưa áp).
  - **Mở sách** → `apply pending OK`, `.sdr last_page=99` (áp đúng khi mở).
  - **Đang đọc** → đẩy gói vị trí trang 150: log `[reading] … pos=1`, pending **vẫn còn**,
    `.sdr last_page` **vẫn 99** (KHÔNG nhảy trang khi đang đọc) — ảnh màn hình lưu ở
    `/tmp/opencode/reader_after2.png`.
  - Nhật ký có giờ (`13:36:48 …`) và `defer=0(reading:0 big:0 quota:0 retry:0) … drop= stale=`.
- **Bẫy gặp khi làm**: Lua pattern `-` phải viết `%-`; shim `lfs` verify phải hỗ trợ `modification`;
  **Lua 5.1: `local a, b = {}, { f = function() a.x = 1 end }`** — closure trong initializer bắt
  **global** `a` (không phải local) → test I60 lần đầu fail oan.

### 11.4 Phát hành (đã ký + V-PACK + SFTP + cài Lenovo)
| APK | Size | sha256 | Marker |
|---|---|---|---|
| `KhoSach-V3.3.41-syncpos-20261121.apk` | 369,362,310 B | `e2100f216295db181ea1ab7fdc79270d0b04d8f2ba49c46182d8f9f318fd4d01` | `V1.3.41-syncpos-20261121` (478) |
| `KhoSachLite-V2.0.16-20261121.apk` | 159,429,805 B | `842a653571dc42ebbfcf534916b41264d234bddfa708ebd8032324405616b4dc` | `V2.0.16-lite-syncpos-20261121` (463) |

- Gate FULL `GATE=0`: syncbox **327/0** · verify khác OK · verify-lite FULL 46/46 / LITE 53/53
  (`/tmp/opencode/evidence-gate-syncpos.log`).
- Server: `node --test` **71/71**, smoke OK, bundle `fff8519e…` (**chờ deploy**) — không cần đổi schema.
- Lenovo `HA20LHAV`: marker `V2.0.16-lite-syncpos`, `sync_minutes=60`, **0 ANR mới** (ANR cuối 12:39
  trước khi sửa). Bundle trong APK **== source** (cmp 6 file syncbox OK).
- **Test percent (bằng chứng):** gói vị trí `percent=0.25`, mở sách → **466/1865 = 25%**
  (`/tmp/opencode/pos_pct2.png`) — trước fix là trang 1.

### 11.5 Còn lại
1. Deploy server (dashboard) → `/v1/health` = `2.3.0`.
2. Cài `V2.0.16` lên Samsung (chờ cắm adb) + dọn 8 file `_bgtest_*.md` nếu Samsung đã nhận gói test.
3. Test 2 máy đầy đủ: 2 máy cùng đọc (không nhảy trang, không popup) · tắt/bật từng thành phần ·
   sách lớn (>8MB) qua "↓ Tải về từ nhóm".

---

## 12. FIX "ghi chú mới không được gửi" (v2.6 — 2026-11-21)

### 12.1 Hai nguyên nhân (đã xác định từ code, đúng triệu chứng "chờ 5–10 phút")
1. **Highlight chưa flush ra `.sdr` khi đang đọc**
   `readerannotation.lua:252` chỉ ghi vào **bộ nhớ** DocSettings (`saveSetting`); file `.sdr` chỉ
   được ghi khi `ui:saveSettings()` (đóng sách / event). Plugin lại quét **file** (`scan.lua`:
   `DocSettings:open(...)`), nên bấm sync ngay → quét bản cũ → "không có gì mới"; 5–10 phút sau
   (flush/đóng sách) mới thấy.
2. **`_refresh_sigs_after_apply` đánh dấu "đã gửi" cho cả nội dung CHƯA gửi**
   (lỗi của đợt chống-echo trước) → vừa nhận gói từ máy khác là ghi chú/highlight mới của mình bị
   coi như đã gửi → không bao giờ đẩy lên.

### 12.2 Đã sửa
- **Quét đúng thời điểm**: `_owner_push` gọi `_flush_open_doc()` (flush `.sdr` sách đang mở) **trước khi quét**;
  `Scan.for_book(..., { ui = ui })` đọc **annotations từ bộ nhớ LIVE** khi sách đang mở (không phụ
  thuộc file đã flush).
- **Refresh an toàn**: trước khi áp gói, chụp `before` (sig AI/notes/pos). Chỉ cập nhật
  `pushed_*` nếu `before == pushed` (tức **không có thay đổi chưa gửi**). Có thay đổi chưa gửi →
  giữ nguyên → lượt sau vẫn gửi.
- **Chữ ký dùng chung**: `_sig_ai`, `_sig_notes`, `_sig_pos` cho cả push và refresh (không lệch logic).
- **Log chẩn đoán**: mỗi lượt push có `check(ai:same|diff notes:N pos:N book:N)`.
- **Gửi nhanh sau khi lưu** (theo yêu cầu): `onAnnotationsModified` + `SyncboxDirty` (my_ai phát khi
  lưu Sổ tay) → push sau 2s, **tối đa 1 lần/5 phút** (`quick_push_at`).
- **R4 – không chặn đọc**: InfoMessage tiến độ **đóng được** (`dismissable=true`), sync vẫn chạy nền;
  kết quả báo bằng **toast** (`Đồng bộ xong: nhận X · gửi Y`), không còn hộp thoại tổng kết.
  Nếu **có thay đổi nhưng không gửi được** → toast cảnh báo "có thay đổi nhưng chưa gửi được — xem Nhật ký".
- **R1 – sách đã sync không sync lại**: giữ nguyên `pushed_index[md5].book` + `have[md5]`;
  **bổ sung**: sách vừa **nhận từ nhóm** cũng được đánh dấu `book=true` → máy nhận KHÔNG đẩy ngược
  lại file sách (trước đây máy nhận sẽ upload lại ở lần "Gửi lên" tay đầu tiên).
  Sách **md5 khác** (file khác) vẫn được đẩy — đúng yêu cầu.
- **R3 – chỉ thêm không xoá**: merge là union (AI: dedupe theo block; highlight: union + mới hơn thắng).

### 12.3 Kiểm chứng
- `verify-syncbox` **335/0** (thêm I61 không nuốt ghi chú chưa gửi · I62 chống echo · I63 đọc LIVE ·
  J43 flush · J44 quick push 5' · J45 toast · J46 log check · J47 chữ ký dùng chung);
  gate FULL `GATE=0` → `/tmp/opencode/evidence-gate-syncfix.log`.
- **Trên máy (khi cắm cáp)**: tạo highlight → bấm Sync ngay → log phải có `check(notes:1)` và
  `push(pkg≥1)`; lưu Sổ tay AI → sau 2s log `quick-push (ai)` + push (throttle 5').

### 12.4 Phát hành v2.6 (đã ký + V-PACK + SFTP)
| APK | Size | sha256 | Marker |
|---|---|---|---|
| `KhoSach-V3.3.43-syncfix2-20261121.apk` | 369,362,310 B | `9b2bba17d8b2ca7242af42299807ef2d64c2dfa4041f0fa8220bd6301e526ad9` | `V1.3.43-syncfix2-20261121` (478) |
| `KhoSachLite-V2.0.18-20261121.apk` | 159,429,805 B | `4ae341032b8aa7a2eb06aa77a7de65e1c89095bbdde37275cc6753454979d05e` | `V2.0.18-lite-syncfix2-20261121` (463) |

- Gate FULL `GATE=0`: **syncbox 337/0** · my_ai 390 · verify khác OK · verify-lite FULL 46/46 / LITE 53/53
  (`/tmp/opencode/evidence-gate-syncfix2.log`). Bundle == source (cmp 6 file syncbox + my_ai).
- ⚠️ `V3.3.42-syncfix` / `V2.0.17` = bản trung gian (thiếu mốc `book=true` khi nhận sách) — **bỏ qua**,
  dùng `V3.3.43` / `V2.0.18`.
- Server bundle `fff8519e…` vẫn **chờ deploy** (dashboard) — độc lập với đợt này.

### 12.5 Test trên máy (cần chạy khi cắm cáp)
1. Mở sách → tạo highlight → **↑ Gửi lên nhóm** ngay: log `check(ai:same notes:1 …)` + `push(pkg=1)`.
2. Lưu Sổ tay AI → không bấm gì: sau ~2s log `quick-push (ai) sau 2s` + tự `push`.
3. Lưu thêm ghi chú trong 5' → không quick-push (bấm tay vẫn gửi).
4. Máy nhận bấm **↑ Gửi** → `check(… book:0)` (không đẩy lại sách); highlight cũ vẫn còn (chỉ thêm).

---

## 13. FIX "ô Sách bị tắt khi sách đã có highlight" (v2.7 — 2026-11-21)

### 13.1 Nguyên nhân (đã chứng minh — kế hoạch `/home/ad/.opencode/plan/koreader-syncbox-book-send-fix.md`)
`scan.lua → add_item` dùng **cùng một key** cho 2 việc:
- dedupe: `seen[kind .. "|" .. book_md5]`
- đếm sách: `seen["book|" .. book_md5] = true`

`Scan.collect` quét `notes → pagestrokes → annotations → book`, nên khi sách **đã có highlight/nét vẽ**,
key `book|<md5>` đã bị set → file sách bị coi là **duplicate** → `stats.book = 0` →
`ui.scope_dialog` tắt ô "Sách" và hiện "— không có". Test C15 cũ chỉ quét `scope={book}` riêng lẻ
nên **không chạm đường thật** → gate vẫn xanh.

### 13.2 Đã sửa (đúng kế hoạch)
1. `scan.lua`: thêm bảng **`counted`** riêng để đếm sách (không dùng `seen`); `add_item` có
   `res.counted = res.counted or {}` (an toàn); `Scan.collect` thay `pcall` im lặng bằng
   `safe()` có **log lỗi**; log thêm `skipped dup=/too_big=/missing=/corrupt=/no_book=/limit=`.
2. `ui.lua`: `UI.skip_reason(key, skipped)` + `scope_dialog(..., skipped)` → ô bị tắt hiện **lý do**
   ("bỏ qua: file quá lớn (>80MB)", "đuôi file chưa hỗ trợ", "chưa nhớ vị trí"…).
3. `main.lua`: truyền `scan.skipped` vào dialog; **flush `.sdr` ngay trước khi quét/gửi**
   (`_begin_send` gọi `_flush_open_doc()` — bài học của chủ dự án: "sdr cần lưu ngay khi gửi lên").
4. Giữ `DEFAULT_SCOPE.book = true`, cap 80MB, whitelist đuôi, server không đổi.

### 13.3 Test ngăn tái phát (bằng chứng trước/sau)
- **Trước fix** (`/tmp/opencode/vs-before-bookfix.log`): `RESULT: 339 passed, 3 failed`
  - `FAIL C3x: SÁCH vẫn quét được dù sách đã có highlight/nét vẽ`
  - `FAIL C3x: ghi chú/highlight vẫn quét song song`
  - `FAIL I25: ô Sách hiện lý do 'file quá lớn (>80MB)'`
- **Sau fix**: `RESULT: 342 passed, 0 failed` (`SYNCBOX_VERIFY_OK`).
- Gate FULL `GATE=0` → `/tmp/opencode/evidence-gate-bookscan.log` (verify-lite FULL 46/46, các verify khác OK).

### 13.4 APK
- FULL `KhoSach-V3.3.44-bookscan-20261121.apk` (369,362,310 B, sha `54f22f53c089…6bb95e`) —
  marker `V1.3.44-bookscan-20261121` (478 file) — ký + V-PACK + SFTP.
- LITE `KhoSachLite-V2.0.19-20261121.apk` (159,429,805 B, sha `906bd14f7478f0b2e942c71655995b4c720c5ab2b6bf71baf0500e718973208b`) —
  marker `V2.0.19-lite-bookscan-20261121` (463 file) — ký + V-PACK + SFTP.

### 13.5 Sự cố build (quan trọng cho phiên sau)
Ổ `/` đầy **100%** → 2 lần build đầu cho APK **39MB** + `could not execute zipalign` +
`uber-apk-signer not found` (KHÔNG phải lỗi code). Xử lý: xoá APK trung gian trong `deploy/apk`
(giữ `V3.3.43`, rollback `V3.3.24`, `Lite V2.0.18`, `Lite V2.0.0`) → giải phóng **7.5GB** →
build lại OK (369MB). Đã thêm cảnh báo `df -h /` vào `AGENTS.md`.

---

## 14. FIX "Gửi lên nhóm báo không có gì mới" + upload sách lớn theo KHỐI (v2.8 — 2026-11-21)

### 14.1 Nguyên nhân thật (bằng chứng trên Samsung `R5CW30KHHRH`, V2.0.19)
- Log: `autosync OK up … push(pkg=0 …) check(ai:same notes:0 pos:0 book:0)` + `ebooks_dir=""`.
- `ls /sdcard/koreader/ebooks` → **rỗng**. Lịch sử đọc cho thấy sách nằm ở **`/sdcard/ebooks/`**
  (người dùng tạo thư mục ở gốc thẻ), không phải `koreader/ebooks`.
- Trỏ `ebooks_dir=/sdcard/ebooks` → log `check(... notes:2 pos:3 book:3)`; bấm ↑ → **1 sách gửi thành công**
  (máy kia nhận "The Land Of Mist").
- 2 sách còn lại: `put:1:network` → **upload quá timeout 4s** (file 14.6MB / 1MB trên Wi‑Fi yếu).

### 14.2 Đã sửa (client)
1. **Tạo sẵn `koreader/ebooks`** trong `init()` → máy mới cài thấy ngay thư mục.
2. **Gợi ý đổi thư mục**: `↑ Gửi lên nhóm` khi thư mục đang rỗng → tự tìm `/sdcard/ebooks`,
   `/sdcard/Books`, `/sdcard/Download` → hỏi *"Tìm thấy N sách ở … Dùng thư mục này?"* (1 chạm).
3. **Nói rõ lý do** thay vì "không có gì mới": *"không có sách trong <đường dẫn>"* ·
   *"sách đã gửi trước đó (dùng 'Đẩy lại sách' nếu máy kia thiếu)"* · *"bỏ qua N sách (>80MB/đuôi lạ)"*.
4. **Menu mới**: `Đẩy lại sách lên nhóm…` (bỏ cờ `book=true` → gửi lại toàn bộ — bù lỗ hổng máy nhận mất sách).
5. **Upload theo KHỐI 1MB**: file >1MB → `PUT …/f/{i}/part/{n}` (mỗi khối 1 request ≤4s, có `co_yield`)
   → `POST …/f/{i}/finish`. Không còn request dài → sách lớn không fail timeout, không ANR.
   Server cũ chưa có `/part` → tự lùi về PUT 1 lần (tương thích ngược).

### 14.3 Server v2.4.0 (đã code + test, **CHỜ DEPLOY**)
- Thêm route `PUT /v1/pkg/{id}/f/{i}/part/{n}` (≤2MB/khối) + `POST /v1/pkg/{id}/f/{i}/finish`
  (ghép khối, kiểm size/sha; sách dùng `book_md5` client-side như cũ; cap ghép 64MB).
- Phần lưu ở `inbox/{id}/p/{index}/` (ngoài `/f/` để commit không thấy) và **xoá sau khi ghép**;
  `deleteObjects` dọn luôn phần còn sót.
- `node --test` **73/73** (thêm 2 test khối + thiếu part), smoke local `SMOKE_OK`.
- `dist/worker.js` sha `b5c624a5019c2d5fc7d05b06b8ce2df4d639e2e2960c917b1efac40856022855`.

### 14.4 Kiểm chứng
- `verify-syncbox` **356/0**: I65 (skipped ext), I66 (clear book flags), I67 (gợi ý thư mục),
  I68 (ghép 3 khối = nội dung), J48–J55 (tạo thư mục, gợi ý, đẩy lại, toast lý do, khối, fallback).
- Gate FULL `GATE=0` → `/tmp/opencode/evidence-gate-bookdir.log`.

### 14.5 Việc còn lại
1. **Deploy server v2.4** (dán `dist/worker.js`) → `/v1/health` = `2.4.0`. **Cần trước khi test sách lớn**
   (chưa deploy thì client lùi về PUT 1 lần → sách >vài MB vẫn có thể timeout).
2. Cài APK mới (`bookdir`) lên máy test; bấm `↑ Gửi lên nhóm` → kỳ vọng `books=3`.

---

## 15. TÍNH NĂNG: sync vị trí theo "HIGHLIGHT CUỐI" (v2.9 — 2026-11-21)

### 15.1 Ý tưởng
% sách ổn định nhưng có thể lệch vài trang; **highlight cuối** là mốc **theo văn bản** (xpointer)
→ chính xác hơn khi 2 máy cùng sách. Nhưng nếu highlight cuối nằm **xa** chỗ đang đọc thì dùng nó
sẽ nhảy lùi → cần chế độ **Tự động**.

### 15.2 Cách làm
- **Payload vị trí** thêm: `highlight_xpointer`, `highlight_page`, `highlight_datetime`
  (highlight **mới nhất** theo `datetime_updated`/`datetime`; rolling → xpointer, paging → số trang).
- *(Dấu trang bookmark của KOReader: **để phiên sau** — đã khảo sát: cùng danh sách annotations,
  `drawer = nil`; chủ dự án chốt dừng ở % + highlight cho phiên bản này.)*
- **`M.apply_position(ui, payload, opts.mode)`**:
  - `percent` — luôn theo %; `highlight` — luôn theo highlight (nếu có);
  - **`auto` (mặc định)**: highlight **gần** chỗ đang đọc (`|hl_page − page| ≤ 2`) → dùng highlight;
    xa hơn → %; luôn fallback: percent → xpointer → page.
  - Luật `stale` (remote cũ hơn `.sdr`) giữ nguyên.
- **Menu**: `Thành phần đồng bộ → Cách nhận vị trí…` (Tự động / % sách / **Highlight cuối**),
  lưu `cfg.position_mode` (`load_cfg`/`save_cfg`).
- `apply_pending`/`onBookReady`/`apply_received` truyền `mode = self.cfg.position_mode`.

### 15.3 Kiểm chứng
- `verify-syncbox` **364/0**: C28/C29 (payload có highlight cuối), C30 (không dùng dấu trang),
  I70 (mode highlight → GotoXPointer), I71 (auto + xa → %), I72 (auto + gần → highlight),
  J56/J57 (menu + cfg).
- Gate FULL `GATE=0` → `/tmp/opencode/evidence-gate-poshl2.log`.

### 15.4 APK
- FULL `KhoSach-V3.3.48-poshl2-20261121.apk` · LITE `KhoSachLite-V2.0.23-20261121.apk`
  (marker `V1.3.48-poshl2-20261121` / `V2.0.23-lite-poshl2-20261121`).
