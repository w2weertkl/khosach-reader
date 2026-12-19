# HANDOVER — M3 Tab8C còn lại: fix lỗi nhỏ + test thiếu (viết 2026-11-14, sau test của chủ dự án)

> ✅ **ĐÃ LÀM (cập nhật 2026-11-14 (6)) — đọc `STATE.md` header mới trước khi làm tiếp.**
> Đợt này theo `KEHOACH-V35-CANVAS-20261114.md`: **B-1 (nút "Xem bản vẽ") · B-2 (nhãn màu) ·
> B-3 (undo/redo tắt lúc mở + "Trở lại"→"Làm lại") · 3a (5 độ dày, mặc định5) + P0** (fsync/close
> kiểm lỗi · cảnh báo marker thiếu dữ liệu · giới hạn 500nét/5000điểm báo rõ · fix UTF-8 excerpt)
> đã **code + verify FAIL→PASS + push Tab8C + test máy PASS** (T6 Hủy, T10 force-stop, nút hiện/ẩn
> theo marker, lưu width=3, undo/redo/tẩy0 crash). **3b màu ĐÃ HOãn** (chủ dự án) ·
> **debug VẪN BẬT** · T9/T11 chưa · **1 nét test** `6af8b58b-cd4a0a-1` được thêm vào sách test.
> Bẫy screencap stale + `keyevent 82` + vùng tap → **`ADB-TEST.md [V3.4]`** (đọc trước khi test tiếp).

> **Đọc kèm**: `HANDOVER-V35-M3-BUGS.md` (3 bug cũ đã fix) · `HANDOVER-V35-VIET.md`
> (contract M0–M2) · `HUONG-DAN-TEST-M3.md` · `ADB-TEST.md` · plan
> `/home/ad/.opencode/plan/koreader-v35-m3-debug.md` (kỷ luật + phân vai).
> File này nằm trong `plan/` do phiên đang ở Plan mode — **agent sau chuyển vào
> `reader/HANDOVER-V35-M3-TIEP.md`** khi được phép sửa file repo.

---

## 1. Trạng thái máy + code NGAY LÚC VIẾT

**BOOX Tab 8C** · Android 11 · 1404×1872 · serial USB `9E0C3DC4` · PID ~26745.

| Thành phần | Trạng thái |
|---|---|
| APK | `KhoSach-V3.3.5-noflashcard-20261113` · marker `V1.3.14-noflashcard-20261113` |
| writenote 8 file | md5 host == máy (đã đối chiếu từng file) |
| **fix #4 `canvas.lua`** | **ĐÃ PUSH** — md5 `8eb938920d20d59dc10c268a17e697dd` (host == máy). Backup máy: `/sdcard/koreader/canvas.lua.bak-20261114` · baseline host: `/tmp/opencode/viet-baseline-20261114-bug4/` |
| **debug** | 🔴 **VẪN BẬT**: `settings.reader.lua:227-228` `debug=true`, `debug_verbose=true` (backup cũ `settings.reader.lua.bak-20261114`) — **gỡ khi xong** (§6) |
| Cờ canvas | `writenote_canvas_enabled=true` (dòng 380, đã flush lên đĩa) |
| Sách thử | `/sdcard/Books/Tu Duy Nhanh Va Cham - Daniel Kehlmann.epub` (trang 13/971, highlight mẫu + JSON `notes/6af86c73-21c7ac-1.json` — md5 cuối `4d6d17790480ac7d7946ce1435263ef8`, **13 nét trong đó = nét vẽ THẬT của chủ dự án**) |
| log nền | `logcat -f /sdcard/keep.log -r 2048 -n 3` đang chạy — **xem §5** |

**Gate host cuối (output thật):** `V1_SYNTAX_OK` · `MY_AI_VERIFY_OK` ·
`VLCPLAYER_VERIFY_OK` · `V1DEFAULTS_VERIFY_OK` · `AMBIENT_VERIFY_OK` ·
`RESULT: 156 passed, 0 failed` · `WRITENOTE_VERIFY_OK (209 passed, 0 failed)` ·
`GATE_EXIT=0`.

---

## 2. ĐÃ CHỐT (không điều tra lại)

### 2.1 Bug #4 — crash undo/erase — ĐÃ FIX + PUSH + TEST MÁY PASS

- **Triệu chứng máy** (trước fix): bấm **Hoàn tác** → `E/NativeThread: Failed to
  run script: frontend/ui/uimanager.lua:1269: attempt to call method
  'openIntersectWith' (a nil value)` → màn "KOReader crashed". Đường **Tẩy
  (erase)** crash cùng nguyên nhân.
- **Root cause (đã chứng minh):** `canvas.lua` `self.canvas_rect` là **table thô**
  → `_mark_dirty` → `UIManager:setDirty(self,"partial", canvas_rect)` →
  `uimanager._refresh` gọi `region:openIntersectWith(...)` — table thiếu
  metatable Geom. Bàn đạp: **`flash_ui` mặc định ON** (`flash_ui.lua:6`
  `nilOrTrue` khi key vắng) → mỗi nút enqueue region unhighlight **chưa drain**
  trước khi chạy callback → stack luôn có pending khi callback chạy.
- **Test FAIL tái hiện:** section **J** trong `deploy/verify/verify-writenote.lua`
  — load `canvas.lua` THẬT qua `dofile` + stub `_init()/init()` không args đúng
  `widget.lua:40-47` + UIManager stub mô phỏng `_refresh` (stack pending →
  region thiếu method → ném đúng lỗi máy). Trước fix: **205 passed / 4 FAILED**
  (J3a/J3b/J3c/J4) → sửa `Geom:new{…}` → **209/209 PASS**.
- **Test máy sau push:** mở/đóng canvas nhiều lần · vẽ ngón · **undo/redo/tẩy
  không crash** (0 dòng `Failed to run script`, PID giữ nguyên) · Màu/Nét đổi
  nhãn + lưu đúng vào JSON (`"color":"dark","width":9`) · Lưu → **notification
  "Đã lưu bản vẽ." — chủ dự án XÁC NHẬN BẰNG MẮT** · log
  `show widget: table` → full refresh `0 0 1404 1872` → `close widget` sau đúng
  2,003s (timeout Notification).

### 2.2 Bảng test M3 hiện tại

| Case | Kết quả | Bằng chứng |
|---|---|---|
| T1 (chữ, cờ tắt) | ✅ PASS (phiên trước) | handover cũ |
| T2 (bật cờ) | ✅ PASS (phiên trước) + **key ĐÃ có trên đĩa** (dòng 380) — mâu thuẫn "chưa từng có key" trong handover cũ đã resolved | |
| T3 chooser | ✅ **PASS lượt B** (không restart) **+ lượt C** (restart bình thường → chooser vẫn hiện) | ảnh `p1-viet.png`, `t4r-chooser.png` |
| T4 canvas/ngón/toolbar/Lưu | ✅ **PASS** (kèm fix #4) | ảnh + JSON + log + mắt người |
| T5 JSON 2 nơi + reopen | ✅ **PASS** — JSON có strokes/anchor XPath/excerpt; marker `KHO-VE:6af8781a-3a377f-1` trong `.sdr`; reopen → nét cũ hiện lại | `cat notes/6af86c73-….json`, grep `.sdr`, ảnh `t5-reopen.png` |
| T6 Hủy | ⏳ **DỞ** — xem §3.1 | |
| T7 bút stylus | ✅ **PASS** — chủ dự án: *"có dùng bút và vẽ tay được"* | xác nhận mắt người 2026-11-14 |
| T8/T12 hỏng/id_mismatch | 🟡 **đã phủ HOST** (`verify-writenote` H4/I5/I7 PASS) — device **chỉ làm trên fixture riêng**, không phá file thật (plan §5) | |
| T9 orphan | ⏳ chưa | |
| T10 persistence (force-stop) | ⏳ chưa — **cần xin phép force-stop** | |
| T11 regression | ⏳ chưa — AI thiếu key → **BLOCKED** (không phải FAIL) | |

---

## 3. LỖI NHỎ CÒN LẠI (phạm vi fix tiếp theo)

### 3.1 【B-1 · MỚI · của chủ dự án】 Xem lại ghi chú chỉ thấy marker, KHÔNG thấy hình

- **Report** (2026-11-14, sau khi test): vẽ + lưu thành công (bút & ngón OK);
  nhưng *"vào xem lại bằng cách chọn vào vùng chữ quét chọn → chỉ hiện lên tên
  file ghi chú mà không có hình tôi vẽ"*.
- **Đã tái lập/kết luận được:**
  - Tap vào highlight → KOReader mở **dialog "Ghi chú" native** → nội dung =
    text note = **dòng marker `KHO-VE:<drawing_id>`** (hiện dạng link xanh) +
    4 nút `Xóa ghi chú · Chỉnh sửa ghi chú · Xóa highlight · Menu Highlight`.
    Dialog này **chỉ render text** — KOReader không có chỗ hiển thị hình trong
    note view. **Đúng theo contract hiện tại** (HANDOVER-V35-VIET T5: đường
    xem lại HÌNH = tap highlight → `…` → Viết → **Vẽ** → canvas load JSON).
  - Đường xem lại qua canvas **ĐÃ HOẠT ĐỘNG** (t5-reopen: nét cũ hiện; nhiều
    lần mở lại sau đó thấy đủ 13+2 nét).
  - UNKNOWN chưa thử: **tap vào chính dòng link xanh `KHO-VE:…`** làm gì
    (plan §3 đã cảnh báo "không cho rằng marker text có thể bấm") — PHẢI TEST
    trước khi kết luận.
- **Cần chủ dự án chốt hướng fix (hỏi trước khi sửa):**
  - **(A)** Chỉ tài liệu hóa: ghi vào `HUONG-DAN-TEST-M3`/menu hướng dẫn *"xem
    hình: chọn highlight → … → Viết → Vẽ"* — không sửa code.
  - **(B)** Thêm lối vào xem hình từ dialog ghi chú (ví dụ ghi chú chứa
    marker → khi bấm "Viết" trên highlight đã có marker, chooser/hoặc mở thẳng
    canvas). Phạm vi: `main.lua`/`note_actions.lua` (plugin — được sửa);
    **không** sửa note dialog core của KOReader khi chưa xin duyệt.
  - **(C)** Preview hình trong note view → **đụng core KOReader → cấm tự sửa**
    (plan §4: không sửa core khi chưa duyệt).
  - Test tái hiện mức thấp cho B-1: verify mới (section J/I) — bấm callback
    "Viết" trên highlight CÓ marker → kỳ vọng mở đúng canvas với drawing (hiện
    đã đúng qua đườngchooser) + (nếu làm B) nút/nhánh mới.

### 3.2 【B-2 · cosmetic】 Nhãn màu `Màu: Black` khi mở canvas

- Lúc mở: `color_label()` (`canvas.lua` ~dòng 123-125) sinh `"Màu: Black"`
  (tên English từ `c.color:gsub…`, KHÔNG qua map dịch) → sau `_toolbar_changed`
  mới thành `"Màu: đen"` (map `names` dòng 182). Mắt thấy đổi chữ giữa chừng.
- **Fix dự kiến:** `color_label()` dùng chung map `names` như
  `_toolbar_changed` (hoặc tách `COLOR_LABELS` local dùng ở 2 nơi).
- **Test:** section J — sau `init`, gọi `_toolbar_changed()` (hoặc đọc
  `text_func()` đầu tiên) → kỳ vọng `"Màu: đen"` (không "Black"); giữ 3 màu
  black/dark/light.

### 3.3 【B-3 · cosmetic】 Nút Hoàn tác bật dù chưa có gì để undo lúc mở canvas

- Mở canvas với nét có sẵn: undo_stack rỗng → `Strokes.can_undo=false` nhưng
  nút **mặc định enabled** (ButtonTable chưa `_toolbar_changed(true)` lần đầu)
  → thấy "Hoàn tác" đen (bấm vô hại — `undo()` trả false, tự tắt sau 1 lần bấm).
- **Fix dự kiến:** gọi `_toolbar_changed(true)` (hoặc ít nhất sync enable)
  sau khi paint đầu tiên / cuối `init` (chú ý: `_toolbar_changed` dùng
  `self.dimen`/`buttontable` — init đã có đủ; nếu gọi trong init thì
  `setDirty` lần đầu chưa cần → tách `sync_buttons()` không setDirty để tránh
  refresh sớm).
- **Test:** section J — dialog mới (hoặc reopen) → `getButtonById("undo").
  enabled == false` khi undo_stack rỗng; sau khi vẽ 1 nét → `true`.

### 3.4 【B-4 · test infra, KHÔNG phải bug app】 Bẫy đo của phiên này

- **Boox screencap TRỄ/stale frame**: ảnh chụp cùng byte-size = cùng 1 frame
  cũ (đã gặp: ảnh "canvas trống + nhãn Black" trong khi JSON proving 2 nét
  đúng màu/width). **Bằng chứng buộc phải là JSON/md5/log + ảnh chụp liên tiếp;
  đừng kết luận state từ 1 screenshot.**
- **Log window chỉ ~2,7–3 phút** khi `debug_verbose=true` (8MB/4 file quay
  ~50KB/s) → `grep` **NGAY** sau thao tác; `grep -h fileA fileB` KHÔNG theo
  thứ tự thời gian → **`sort` trước khi `tail`**.
- Notification **không bắt được bằng screencap** nhưng ĐÚNG theo log
  (`show widget: table` → refresh toàn màn → `close` +2s) + mắt người —
  không kết luận "notification mất" chỉ vì ảnh.

---

## 4. Việc còn lại theo thứ tự (kế hoạch thực thi)

1. **Chốt T6 (Hủy)** — trạng thái bàn giao: canvas có thể còn mở, 2 nét TEST
   của agent trong bộ nhớ (chưa lưu), JSON md5 `4d6d17790480ac7d7946ce1435263ef8`
   (13 nét của chủ dự án). Làm: vẽ/đảm bảo ≥1 nét mới → bấm **Hủy**
   (1047,1825) → **chụp ConfirmBox "Thoát mà chưa lưu?"** (nếu screencap trễ →
   chụp 2-3 lần liên tiếp) → **Thoát** → kiểm md5 JSON **KHÔNG đổi** → mở lại
   canvas → 13 nét cũ còn, nét test mất. Nếu ConfirmBox KHÔNG hiện → đọc log
   `show widget` NGAY, chụp lại, đừng đoán.
2. **T10 + T3-D (force-stop) — PHẢI XIN PHÉP chủ dự án trước.** Sau khi có
   bản lưu: `am force-stop org.koreader.launcher` → `am start` → kiểm
   checkmark cờ (key đĩa=true) → chooser → JSON/marker/nét đủ. Phân biệt với
   "crash mất settings chưa flush".
3. **T9 (orphan)** — trên SÁCH THỬ này: tap highlight → `Chỉnh sửa ghi chú` →
   xoá dòng `[KHO-VE:…]` → Lưu → mở canvas (Viết→Vẽ) → kỳ vọng notification
   *"N bản vẽ chưa gắn với đoạn văn nào — file được giữ nguyên"*; JSON còn
   nguyên (so md5). Chỉ đụng annotation của sách thử.
4. **B-1** — hỏi chủ dự án chốt (A)/(B) (§3.1) TRƯỚC khi sửa; test tap dòng
   link marker trước.
5. **B-2/B-3** — fix cosmetic có test FAIL→PASS riêng (§3.2/3.3), chạy gate.
6. **T11** — chủ dự án chạy checklist: ▶ Đọc TTS · AI tóm tắt (thiếu key →
   **BLOCKED**) · ✎ Ghi chú/Sổ tay · Từ điển bôi đen · VLC live · Âm thanh V2.
7. **T8/T12 device** — chỉ nếu chủ dự án đồng ý tạo fixture; אחרת ghi
   "đã phủ host (H4/I5/I7)".
8. **Tài liệu** — ghi `## [V3.4]` vào `ADB-TEST.md`: udev `ff4201`/`18d1` ·
   `pm enable` sau cài · screencap Boox prefix **+ stale frame** · **log window
   ~3 phút khi debug_verbose (grep ngay + sort)** · 4 bug convention
   (`init(args)` · global `Screen` · `Size.span` ngoài pcall · **plain-table
   region → `openIntersectWith` + flash_ui default ON**) · section J của
   verify-writenote. Cập `STATE.md` header + nhật ký; cập
   `HANDOVER-V35-M3-BUGS.md` (đánh dấu bug #4 đã fix).
9. **Gỡ debug (P5)** — ưu tiên chủ dự án tắt qua menu KOReader
   (`filemanagermenu.lua:560-573`), kiểm cả `debug_verbose`, thoát **bình
   thường** → mở lại → kiểm key + UI. **Không `sed` khi app đang chạy**; không
   thay toàn bộ settings bằng backup. Sau đó chạy gate lần cuối.
10. **M4** — CHỈ sau T1–T12 PASS (T7 đã PASS) + chủ dự án đồng ý: stage
    (VERSION mới `V1.3.15-…` trước khi stage) → build theo AGENTS.md →
    `sign-apk.sh` (`CN=Kho Sach`) → V-PACK → APK+.sha256 → `deploy/apk/` +
    SFTP. Chưa làm trong phiên chỉ yêu cầu lập kế hoạch.

---

## 5. Lệnh cần thiết (copy-paste)

```bash
ADB=~/bin/platform-tools/adb
S=/tmp/opencode/m3
$ADB devices                                  # phải thấy 9E0C3DC4 device

# log NGAY sau thao tác (window ~3 phút khi debug_verbose!) — LUÔN sort
$ADB shell "grep -h -e 'writenote' -e 'show widget' -e 'Failed to run script' \
  /sdcard/keep.log* | grep -v adbd | sort | tail -20" | tr -d '\r'

# ảnh (chụp 2-3 lần liên tiếp vì screencap có thể stale)
$ADB exec-out screencap -p > $S/x.png   # CẮT prefix "capture from screenshot!\n" (python find \x89PNG)

# JSON/marker đối chiếu (bằng chứng CHÍNH, không tin 1 screenshot)
$ADB shell "md5sum /sdcard/koreader/notes/6af86c73-21c7ac-1.json"
$ADB shell "grep -o 'KHO-VE:[a-z0-9-]*' '/sdcard/Books/Tu Duy Nhanh Va Cham - Daniel Kehlmann.sdr/metadata.epub.lua'"

# mở lại canvas từ highlight: tap (550,195) → Menu Highlight (967,1630)
#   → "..." (1163,878) → Viết (400,1263) → Vẽ (797,948)
# toolbar canvas: Màu(155,1707) Nét(447,1707) Bút/Tẩy(702,1707)
#   Hoàn tác(1027,1707) Trở lại(1243,1707) Lưu(356,1825) Hủy(1047,1825)
# vẽ bằng ngón: input motionevent DOWN → sleep 1 → MOVE… → sleep 1 → UP

# gate (y hệt AGENTS.md — set -o pipefail BẮT BUỘC)
# kỳ vọng: SYNTAX_OK + 6 *_VERIFY_OK/RESULT + WRITENOTE 209 + exit=0

# push sau khi fix (đã có backup/đồng ý):
$ADB push deploy/plugins/writenote.koplugin/canvas.lua \
  /sdcard/koreader/plugins/writenote.koplugin/canvas.lua
# restart (nhớ: cờ đã trên đĩa=true; T7/T3 test sau restart cần bật lại nếu chưa)
$ADB shell am force-stop org.koreader.launcher && $ADB shell am start -n org.koreader.launcher/.MainActivity
```

---

## 6. Ranh giới (nhắc lại từ plan)

- Không sửa `.env`/secret/`settings.reader.lua` bằng write/edit · không xóa
  `data/` · không sudo · không commit · không restart service người dùng.
- Không push toàn `push.sh` (đè menu order + `rm flashcard.lua`).
- Không `sed` debug khi app đang chạy · không phá file thật cho T8/T9/T12
  (fixture riêng) · không ghi đè `settings.reader.lua`/`.sdr`/notes thật.
- Sửa từng file, test FAIL→PASS trước, gate xanh, **push sau đồng ý**,
  test lại trên máy cùng phiên.
- Báo cáo theo mẫu plan §7; không dán JSON/settings/đường dẫn riêng tư nguyên văn.
