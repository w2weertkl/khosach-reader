# HANDOVER — Đợt "Viết" (M1 chữ + M2 canvas) — 2026-11-14

> **TRẠNG THÁI: M0+M1+M2 HOST XONG (gate `exit=0`) · M3 CHỜ KẾT NỐI WIRELESS · M4 CHƯA LÀM.**
>
> Kế hoạch chuẩn chủ dự án đã chốt: **`/home/ad/.opencode/plan/koreader-viet-chu-ve.md`** —
> ĐỌC TRƯỚC khi làm gì (file này chỉ bổ sung: đã làm / còn làm / contract / bẫy — không lặp plan).
> Đọc thêm: `AGENTS.md` (gate/build — gate ĐÃ nâng **6 verify + lua5.1-lpeg**) · `STATE.md`
> (header `2026-11-14 (2)`) · `ADB-TEST.md` (TRƯỚC khi test máy).
>
> **QUY TẮC ĐỎ (vi phạm = hỏng bàn giao):**
> 1. KHÔNG sửa file core KOReader — nếu M3 chứng minh cần core/native → **DỪNG, báo phạm vi, xin duyệt**.
> 2. KHÔNG push/đè `notes/`, `settings.reader.lua`, file secret. KHÔNG tự xoá dữ liệu ghi chú/bản vẽ.
> 3. KHÔNG log nội dung sách/ghi chú/đoạn trích (chỉ log mã lỗi + đếm — verify có test chặn).
> 4. ~~Cờ canvas `writenote_canvas_enabled` **mặc định TẮT**~~ → **mặc định BẬT từ 2026-11-15** (nilOrTrue, xem STATE header 12); không đưa flashcard trở lại.
> 5. Báo xong PHẢI dán **output gate thật + exit code**; không báo xong khi chưa chạy gate.
> 6. APK xuất → backup SFTP (AGENTS mục Docker).

---

## 0. LÀM NGAY khi nhận phiên (thứ tự ưu tiên)

### 0.1. M3 — kết nối BOOX Tab 8C (đANG KẸT Ở ĐÂY)

- **USB là đường cụt, đừng thử lại:** serial `9E0C3DC4` thấy nhưng `no permissions`;
  node `/dev/bus/usb/003/004` = `root:root 664` (udev rule không apply); user `ad` có group
  `plugdev` nhưng không ghi node được; **mọi cách sửa (udev/chmod) đều cần `sudo` = BỊ CẤM**;
  `adb kill-server` không giúp. → Dùng **Wireless debugging** (chuẩn ADB-TEST §1).
- PC = `192.168.1.16/24` — máy phải ở WiFi `192.168.1.x`.
- **Cần user thao tác trên máy** (máy đang trắng, chưa có KOReader):
  1. Cài đặt → Tùy chọn nhà phát triển → **Gỡ lỗi không dây / Wireless debugging** → Bật.
  2. Bấm **"Cặp thiết bị với mã ghép nối"** → gửi **IP:PORT + mã 6 số**.
- Khi có thông tin, chạy:
  ```bash
  ADB=~/bin/platform-tools/adb
  $ADB pair <IP>:<PORT_PAIRING> <mã6số>
  $ADB connect <IP:<PORT_KET_NOI>>   # port kết nối KHÁC port pairing — xem ngay trong
                                      # chính tab "Gỡ lỗi không dây" (dòng "Xem IP & PORT")
  $ADB devices                       # phải thấy <ip:port>    device
  ```
- Nếu user cắm lại USB và `adb devices` đổi sang `device` → dùng USB, bỏ wireless.

### 0.2. M3 — chạy checklist (chi tiết §2 dưới)

### 0.3. TRƯỚC M4 build — kiểm 2 thứ dễ quên

- [ ] `deploy/patches/1-01-plugin-dedupe.lua` PHẢI còn `"writenote"` trong `PLUGINS`
      (**ĐÃ làm trong phiên này** — verify-v1defaults nâng ngưỡng 5 bắt phải giữ;
      nếu ai đó revert là build ra lỗi plugin trùng kiểu V3.3.2).
- [ ] `deploy/stage-apk.sh` đã có 8 file writenote trong file-list (**ĐÃ làm**).

### 0.4. M4 (sau khi M3 PASS + chủ dự án đồng ý) — §3 dưới

---

## 1. ĐÃ LÀM — đừng làm lại

### 1.1. File mới (10) và file sửa (6)

| File | Trạng thái | Vai trò (1 dòng) |
|---|---|---|
| `deploy/plugins/writenote.koplugin/_meta.lua` | MỚI | metadata plugin |
| `…/main.lua` | MỚI | nút `12_1_write_note` + chooser flag + open_canvas + menu toggle |
| `…/note_actions.lua` | MỚI | M1: mở dialog note gốc (editNote/addNote — không nối, không gán trực tiếp) |
| `…/strokes.lua` | MỚI | logic thuần: route input, clip, sampling, undo/redo gộp erase, marker, schema validate, layout letterbox, `set_ref` |
| `…/draw_store.lua` | MỚI | JSON sidecar: atomic tmp→verify→rename, `corrupt_exists`/`id_mismatch`, `backup_corrupt`, `list_ids` (fallback `ls` khi không lfs) |
| `…/stylus.lua` | MỚI | `register/unregister` sở hữu callback, `snapshot_active_slots`, `handle_slot`, `handle_gesture` (fallback ngón tay) |
| `…/canvas.lua` | MỚI | dialog fullscreen: paint stroke, toolbar, stylus bọc pcall, `onGesture` consume hết, Back=Hủy confirm, SAVE_ERRORS map VN |
| `…/save_actions.lua` | MỚI | hợp đồng 2 nơi: JSON → annotation event contract → flush → **verify đọc lại cả 2 (fail-closed)** |
| `deploy/verify/verify-writenote.lua` | MỚI | **192 test** (M1 40 + M2: strokes/draw_store/stylus/save_actions/main-flow) |
| `deploy/patches/1-01-plugin-dedupe.lua` | SỬA | `PLUGINS` += `"writenote"` |
| `deploy/verify/verify-v1defaults.lua` | SỬA | dedupe check list 4→**5**, ngưỡng `>=5` (rollback = sửa lại list) |
| `deploy/push.sh` | SỬA | bước push 8 file writenote |
| `deploy/stage-apk.sh` | SỬA | mkdir + file-list 8 file writenote |
| `AGENTS.md` | SỬA | gate **6 verify**; thêm `lua5.1-lpeg`; ghi chú JSON parity |
| `STATE.md` | SỬA | header `2026-11-14 (2)` + nhật ký |

Baseline trước sửa (5 file): `/tmp/opencode/viet-baseline-20261114/`
(2 file verify+patch sửa sau không có trong baseline → rollback bằng diff ở trên).

### 1.2. Output gate thật (chạy cuối phiên — chạy lại trước khi báo xong bất cứ lần nào)

```
V1_SYNTAX_OK
MY_AI_VERIFY_OK
VLCPLAYER_VERIFY_OK
V1DEFAULTS_VERIFY_OK
AMBIENT_VERIFY_OK
RESULT: 156 passed, 0 failed
WRITENOTE_VERIFY_OK (192 passed, 0 failed)
exit=0
```

Lệnh = y hệt trong `AGENTS.md` (đã gồm `lua5.1-lpeg` + `plugins/writenote.koplugin/*.lua`).

### 1.3. Contract M0 đã chốt (điều tra lại = tốn thời gian vô ích)

| # | Sự thật | Hệ quả thiết kế |
|---|---|---|
| 1 | `Input:registerStylusCallback` — **1 slot toàn cục** (`input.lua:473-525`) | `Stylus.register/unregister(token)` save/restore; nếu callback hiện tại ≠ của mình → **không đụng** |
| 2 | `routeStylusEvents` gọi callback cho tool PEN(1)/ERASER(2)/HIGHLIGHTER(3) **hoặc** `slot==pen_slot` (=main_finger_slot+4) → **ngón tay lọt được** | `stylus.lua` lọc lại `tool==0` → trả false, để gesture fallback lo |
| 3 | Dominance phải **chốt tại DOWN, giữ đến UP** — nếu dominate giữa chừng → `GestureDetector` kẹt contact | `strokes.route` record `dominated` ở down; move/outside vẫn trả theo rec |
| 4 | Android `ACTION_CANCEL` → `genAndroidCancelEvent` → `resetState()` — **KHÔNG gửi `up` cho callback** (`slot.id=-1` không tới) | 3 lớp tự cắt: id đổi giữa chừng · nhảy toạ độ >30% đường chéo (`restart_gap_ratio`) · `route_flush` khi đóng |
| 5 | Android KHÔNG sinh hover (motion handler không xử lý `ACTION_HOVER_*`) → không lo hover giả up | trên Kobo-style có pressure=0 → id=-1 → route trả `ignore, false` (pass an toàn) |
| 6 | Note **chỉ** đổi trong nút Save của `setBookmarkNote` (`readerbookmark.lua:1411-1441`); `new_note` = **NỐI**; Cancel (is_new_note) mới xoá highlight vừa tạo | `save_actions` bắt chước **nguyên** nhánh Save: type-change → `AnnotationsModified` counters ±1, PDF `writePdfAnnotation("content")`, không đổi → `annotation:onAnnotationsModified` (datetime) |
| 7 | `.sdr` bền khi `ReaderUI:saveSettings()` → `DocSettings:flush()` → `util.writeToFile(..., force_flush=true)` = **fsync** | save flow: JSON → marker → `hl.ui:saveSettings()` → **verify đọc lại cả 2 từ disk** (`DocSettings:open` + `DrawStore.load`) — fail-closed |
| 8 | `document_id` nằm trong `.sdr` → theo sách khi rename/move (`DocSettings.updateLocation`) | KHÔNG dựa tên file/hash; `doc.file` trong JSON chỉ là **info**; `id_mismatch` → dừng, không force |
| 9 | Selection chết khi menu đóng → capture TRƯỚC (`deep_copy` local — container KHÔNG có `frontend/util`) | `open_canvas` capture anchor/selection → `hl:onClose()` → mở dialog; annotation chỉ tạo lúc **Lưu** (`ensure_index`) |
| 10 | Lifecycle dialog chuẩn: `UIManager:close` → `FlushSettings` + **`CloseWidget`** → `onCloseWidget` | stylus unregister đặt ở `onShow`/`onCloseWidget` = mọi đường đóng |
| 11 | `CanvasDialog` fullscreen → `onGesture` **luôn return true** (children — buttons — consume trước) | không lật trang reader phía sau dialog |
| 12 | `ButtonDialog`/`InputContainer`/`ButtonTable:getSize()` tính được trước paint | layout dialog tính được rect canvas từ init |

### 1.4. Quyết định thiết kế đã chốt (không mở lại)

- **Data**: `/sdcard/koreader/notes/<document_id>.json` — KHÔNG đóng gói APK, KHÔNG push.
- **Marker**: note chứa dòng riêng `[KHO-VE:<drawing_id>]` — idempotent, tách khỏi text người
  dùng; **user xoá marker → orphan → ĐẾM + báo, không bao giờ tự xoá/gộp**.
- **Lưu 2 nơi**: JSON **TRƯỚC** (tmp→verify→rename) → marker qua event contract → flush →
  verify cả 2. Thất bại giữa chừng → retry **idempotent** (JSON put lại, marker nối lại).
- **File hỏng**: có marker → **dừng, không mở**; không marker → ConfirmBox (OK mới force +
  `backup_corrupt`); `id_mismatch` → dừng kể cả force.
- **Annotation chỉ tạo lúc Lưu** (`ensure_index`: index hiện có → created_index →
  `getItemIndex` probe → `saveHighlight(true)+clear`); **Hủy dọn annotation chưa có marker**
  (`deleteHighlight`) — không để highlight mới ngoài ý muốn.
- **Cờ**: `G_reader_settings:writenote_canvas_enabled` — menu
  "Viết: cho phép vẽ canvas" (sorting_hint `more_tools`).
  ~~**TẮT** mặc định~~ → **mặc định BẬT từ 2026-11-15** (nilOrTrue); **tắt** → "Viết" = y hệt
  M1 (40 test cũ là bảo chứng regression).

### 1.5. Phục hồi môi trường host (nếu bị mất)

`/tmp/opencode/json.lua` **TỪNG BỊ MẤT** (dọn /tmp theo tuổi file). Phục hồi:
```bash
cp /home/ad/reader/koreader/build/common/json.lua /tmp/opencode/json.lua
cp -r /home/ad/reader/koreader/build/common/json /tmp/opencode/json
```
= **LuaJSON 1.3.5 — CÙNG runtime APK**, nên gate cần `lua5.1-lpeg`
(Alpine có sẵn `lua5.1-lpeg-1.1.0-r1`). Thiếu → `verify-my-ai` exit=2.

---

## 2. CHƯA LÀM — M3 TEST MÁY (checklist copy-paste)

**Máy**: BOOX Tab 8C · serial USB `9E0C3DC4` · **trắng, chưa cài KOReader** · plan M3.
Mỗi bước: chụp ảnh màn (`$ADB exec-out screencap -p > /tmp/opencode/m3-N.png`) + ghi kết quả.

1. **Kết nối** — §0.1 (wireless pairing, chờ user gửi IP:PORT + mã).
2. **Pre-flight** (ADB-TEST §1):
   ```bash
   $ADB shell getprop ro.product.model          # ghi model THẬT
   $ADB shell svc power stayon usb
   $ADB shell input keyevent KEYCODE_WAKEUP && $ADB shell input swipe 540 2200 540 700
   $ADB shell wm dismiss-keyguard
   $ADB shell dumpsys window | grep mCurrentFocus   # biết đang ở màn nào
   ```
3. **LOG NỀN TRƯỚC MỌI THAO TÁC** (crashReport tự `logcat -c` → mất log):
   ```bash
   $ADB shell "rm -f /sdcard/keep.log; nohup logcat -v time -f /sdcard/keep.log -r 2048 -n 3 >/dev/null 2>&1 &"
   ```
4. **Cài APK** (bản bàn giao, đã sha256 khớp):
   ```bash
   sha256sum deploy/apk/KhoSach-V3.3.5-noflashcard-20261113.apk   # kỳ vọng 98c67680…f434a1
   $ADB install -r deploy/apk/KhoSach-V3.3.5-noflashcard-20261113.apk   # ~275MB, kiên nhẫn
   ```
   (muốn chắc chữ ký: `apksigner verify --print-certs <apk>` → `CN=Kho Sach`.)
5. **Push test** (`deploy/push.sh`) — **chỉ để test**, APK chưa chứa writenote:
   - kỳ vọng dòng `writenote plugin pushed (8 file)` + `PUSH_DONE`;
   - kiểm: `$ADB shell ls /sdcard/koreader/plugins/writenote.koplugin/` → 8 file;
   - `$ADB shell cat /sdcard/koreader/deploy-version.txt` → `V1.3.14-noflashcard-20261113`.
6. **Boot sạch**:
   ```bash
   $ADB shell am start -n org.koreader.launcher/.MainActivity
   # mở 1 sách (ADB-TEST [V3.3.2]: am start -a android.intent.action.VIEW -d file:///sdcard/Download/<book>.epub -t application/epub+zip -n org.koreader.launcher/.MainActivity)
   $ADB shell "grep -v adbd /sdcard/keep.log | grep -c 'Patching failed'"   # 0
   $ADB shell "grep -v adbd /sdcard/keep.log | grep -c 'FATAL EXCEPTION'"    # 0
   $ADB shell "grep 'RD loaded plugin writenote' /sdcard/keep.log"           # đúng 1 dòng
   ```
7. **Case test** (mỗi case = ảnh + kết quả; ghi mục `## [V3.4]` vào ADB-TEST.md):

   | # | Case | Kỳ vọng |
   |---|---|---|
   | T1 | **M1 chữ** (bật cờ hay không — "Gõ chữ" luôn có): bôi đen → "Viết" → dialog gõ (bàn phím ảo ADB-TEST §5) → Lưu | note vào Sổ tay/Bookmark; mở lại thấy text; **Cancel giữ nguyên** |
   | T2 | (optional) ☰ menu → mục `Viết: cho phép vẽ canvas` (tab có mục `more_tools` — chỗ "Công cụ khác") | checkmark đổi trạng thái — **mặc định đã BẬT (2026-11-15)** |
   | T3 | Bôi đen → "Viết" | hiện chooser **[Gõ chữ | Vẽ] + [Hủy]**; "Gõ chữ" = y hệt T1 |
   | T4 | **Canvas ngón**: chọn Vẽ → vẽ ngón | toolbar (Màu/Nét/Tẩy/Hoàn tác/Trở lại/Lưu/Hủy); nét hiện; undo/redo/tẩy đúng; **Lưu** → Notification "Đã lưu bản vẽ." |
   | T5 | **JSON + reopen**: `$ADB shell ls -l /sdcard/koreader/notes/` + `grep -r "KHO-VE" /sdcard/koreader/*.sdr/` | file `<document_id>.json` có drawing; marker trong `.sdr`; **reopen**: tap highlight → Viết → Vẽ → nét cũ hiện (test cả xoay màn nếu được) |
   | T6 | **Hủy**: vẽ thêm 2 nét → Hủy → ConfirmBox "Thoát mà chưa lưu?" → OK → mở lại | nét cũ giữ nguyên, nét mới KHÔNG vào file |
   | T7 | **Bút** (nếu Tab 8C có bút/pen thử được): chấm/nét bút trong canvas | nét hiện → stylus OK. **Không thấy gì → ghi nhận "chưa nhận diện được bút", KHÔNG phán đoán** (plan §2.2: nếu cần, thêm probe tạm ghi raw `AMotionEvent_getToolType` — hỏi chủ dự án trước khi sửa code) |
   | T8 | **File hỏng**: `cp notes/<id>.json{,.bak-m3}` rồi `echo '{ hong' > notes/<id>.json` → mở canvas (đã có marker) | Notification "không đọc được — giữ nguyên", **file không bị ghi đè**; restore `.bak-m3` sau test |
   | T9 | **Orphan**: tap highlight → Edit note → xoá dòng `[KHO-VE:…]` → Save → mở canvas | Notification "N bản vẽ chưa gắn… file được giữ nguyên" (KHÔNG xoá JSON) |
   | T10 | **Persistence**: sau T5, `force-stop org.koreader.launcher` → mở lại | note + marker + nét vẽ vẫn đủ (verify 2 nơi bền sau reload) |
   | T11 | **Regression** (mọi thứ khác giữ vững): ▶ TTS · AI tóm tắt · ✎ Ghi chú/Sổ tay · từ điển bôi đen · VLC tab · Âm thanh V2 | không đổi hành vi |
   | T12 | (nếu thời gian) id_mismatch: `mv notes/<id>.json notes/<id2>.json` rồi sửa document_id trong file → mở | Notification "định danh khác", không mở, file giữ nguyên |

8. **Kết thúc M3**: cập nhật `ADB-TEST.md` mục `## [V3.4] — <ngày>` (đúc kết mới, ví dụ:
   wireless pairing cho Boox, stylus behavior thật) + `STATE.md`. **Không báo PASS khi thiếu
   ảnh/log.** Nếu phát hiện cần sửa **core** → dừng, xin duyệt.

---

## 3. CHƯA LÀM — M4 PHÁT HÀNH (chỉ sau M3 PASS + chủ dự án đồng ý)

1. **Stage**: `ls` `/home/ad/reader/koreader/platform/android/deploy-bundle/` (stage bị
   `rm -rf` khi chạy — chỉ chứa bundle tạm, KHÔNG có dữ liệu người dùng — kiểm cho chắc rồi
   chạy): `cd /home/ad/reader && bash deploy/stage-apk.sh` → kiểm `STAGED` · `SAFETY_OK` ×3 ·
   `files` (442 cũ + 8 writenote ≈ 450).
2. **Bump VERSION** trong `stage-apk.sh`: `V1.3.15-viet-<yyyymmdd>` → chạy stage lại →
   kiểm `deploy-version.txt` mới trong stage.
3. **Build** — lệnh chuẩn `AGENTS.md` (**`cd koreader/` TRƯỚC**, không `BASH_ENV`):
   `BUILD_EXIT=0` + `grep -c '^e: '` = 0 Kotlin errors. Log → `/tmp/opencode/<ten>.log`.
4. **V-PACK**: python zipfile kiểm APK có `assets/module/deploy-version.txt` (= VERSION mới) +
   `assets/module/koreader-deploy.7z`; soi 7z chứa đủ 8 file writenote + KHÔNG có
   `settings.lua`/`prompts_user`/`.sqlite3`/`.wav`.
5. **Ký release**: `bash deploy/sign-apk.sh <apk>` → `apksigner verify --print-certs` →
   `CN=Kho Sach` (KHÔNG bao giờ phát hành `CN=Android Debug`).
6. **Test cài thật (2 hướng, theo plan M4)**:
   - **Cài mới** trên Tab 8C (hoặc máy khác): gỡ → cài → **KHÔNG push** → mở app là đủ
     (bundle chứa writenote) — kiểm marker version + nút "Viết" + canvas chạy.
   - **Nâng cấp**: cài đè APK mới → `notes/` + `.sdr` + API key **giữ nguyên** (kiểm lại T5/T10).
7. **Bàn giao**: APK + `.sha256` (sha256sum khớp cả 2 nơi) → `deploy/apk/` +
   `docker cp … sftp:/home/admin/backup/koreader/` → cập nhật `AGENTS.md` mục "Bàn giao APK"
   + `STATE.md` header/nhật ký.
8. **Còn 2 câu plan §6 chờ chủ dự án trước khi phát hành**:
   - xuất `.md` cho ghi chú? (mặc định hiện tại = **KHÔNG**, chỉ Sổ tay gốc);
   - chính sách bản sao sách / bản vẽ mồ côi (hiện tại = **chỉ báo, không xoá, không gộp**).
   Chưa có câu trả lời → giữ nguyên hành vi hiện tại, ghi rõ trong phần bàn giao.

---

## 4. BẪY HOST ĐÃ GẶP TRONG PHIÊN NÀY — đừng lặp

| # | Bẫy | Cách tránh |
|---|---|---|
| 1 | Stub `G_reader_settings:isTrue(k)` viết `function(k)` → **colon call nuốt self**, key thành table → false mù | stub luôn `function(_, k)` |
| 2 | Viết lại verify → **quên block JSON setup** (`json_candidates`) → `no_json` | giữ nguyên block từ M1 |
| 3 | Test truyền `doc` của id "doc-1" vào path "doc-hong" → save verify bắt (`verify_failed`) — **code ĐÚNG, test sai** | mỗi doc đúng id path |
| 4 | Test `max_points` bị nhánh **restart-gap nuốt** (move quá xa trước) | move ngắn, tọa độ cùng hàng |
| 5 | Đếm `undo_stack`: 3 add + 1 erase = **4** không phải 3 | |
| 6 | Canvas stub `new()` không đóng → `inst._canvas` kẹt → guard "đang mở" nuốt mọi case sau | `inst._canvas = nil` đầu mỗi case |
| 7 | Stub `UIManager.show` ghi đè `LAST_NOTIFICATION` cả khi show canvas | chỉ ghi nếu `w.text` là string |
| 8 | `list_ids` cần `lfs` (container không có) → trả rỗng | fallback `io.popen("ls -a")` (device luôn có lfs) |
| 9 | Comment chứa chữ "ai_actions" làm check guard quá rộng | pattern `require%("ai[_%)]` |
| 10 | Python patch cắt giữa **dòng comment** → code lạ UTF-8 | patch cả dòng, không cắt comment |
| 11 | `/tmp/opencode/json.lua` **bị dọn theo tuổi** → gate exit=2 | phục hồi §1.5, ghi trong gate comment |
| 12 | `gate | tail -1` **không pipefail = luôn xanh giả** (đã từng chứng minh) | luôn `set -o pipefail` |
| 13 | `set_ref` chỉ trước khi có nét; **clip() chạy TRƯỚC dist check** trong `pen_move` (test phải tránh restart) | |
| 14 | Undo erase phải chèn **NGƯỢC thứ tự gỡ** (không sort index — case [A,B,C,D] gỡ D rồi B từng FAIL host) | test này đã có, đừng gỡ |

---

## 5. CẤU TRÚC CODE (cho agent sau — khỏi đọc hết)

```
writenote.koplugin/
  main.lua         callback nút → [flag OFF: NoteActions.open] / [flag ON: chooser]
                   open_canvas: capture(anchor/selection) → document_id(.sdr, gen+flush 1 lần)
                     → DrawStore.load → corrupt/id_mismatch/orphan handling
                     → hl:onClose() → CanvasDialog:new{on_save/on_cancel/on_closed}
  note_actions.lua M1 thuần: hl:editNote(index) | hl:addNote()  (không truyền text)
  canvas.lua       init: layout fullscreen → set_ref (drawing mới) / canvas_from_drawing (cũ+letterbox)
                   onShow: Stylus.register(pcalled cb) · onCloseWidget: unregister+route_flush
                   onGesture: handle_gesture → route → on_draw_action → setDirty partial/ui
                   do_save: route_flush → drawing_from_canvas → on_save (KHÔNG đóng nếu lỗi)
  strokes.lua      route(c,st,ev)→action,dominate · pen_down/move/up · erase_begin/at/end
                   undo/redo · add/find_marker · validate · layout/to_ref · set_ref · gen_id
  draw_store.lua   load/save(+force+backup_corrupt)/path_for(traversal guard)/list_ids
  stylus.lua       register/unregister(token) · snapshot_active_slots · handle_slot · handle_gesture
  save_actions.lua save(p,drawing): JSON→marker(event contract)→saveSettings→verify(2 đọc lại)
                   mã lỗi: no_ui|no_document_id|json_load|json_save|put|missing_annotation|
                   marker|verify|flush|exception  → canvas.lua map tiếng Việt
```

**Mã lỗi nhanh**: open = `no_ui|no_selection|missing_annotation|id_mismatch|corrupt_keep|no_module|already_open`;
save = bảng ở trên. Notification = mọi trường hợp user cần biết; `logger.warn/err` chỉ mã, `dbg` chỉ id/mode.

---

## 6. DEFINITION OF DONE (đợt "Viết")

1. M3: đủ T1–T11 PASS với **ảnh màn + logcat (keep.log) + file JSON/.sdr thật đọc lại được**;
   ghi `## [V3.4]` vào `ADB-TEST.md`.
2. M4: gate 6 verify `exit=0` (dán output thật) · stage SAFETY · `BUILD_EXIT=0` · V-PACK ·
   `CN=Kho Sach` · sha256 khớp host↔SFTP · cài mới KHÔNG push chạy đủ · nâng cấp giữ ghi chú.
3. `STATE.md` cập nhật (header + nhật ký) · `AGENTS.md` "Bàn giao APK" · SFTP xong.
4. 2 câu plan §6.2–6.3 đã có câu trả lời của chủ dự án (hoặc ghi rõ "giữ hành vi hiện tại").
