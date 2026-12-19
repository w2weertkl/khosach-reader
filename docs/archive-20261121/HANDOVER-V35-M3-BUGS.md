# HANDOVER — M3 trên BOOX Tab 8C:3 bug crash đã find/fix · T3 còn mở — 2026-11-14 (đêm)

> **Ai đọc file này**: đây là bàn giao giữa phiên test M3 (bị ngắt) — để xử lý tiếp mà KHÔNG
> điều tra lại. Đọc kèm `HANDOVER-V35-VIET.md` (contract/code map) · `AGENTS.md` (gate/build) ·
> `ADB-TEST.md` (test máy).
>
> ⚠️ **PHẢI LÀM NGAY ĐẦU TIÊN — xem §1** (trạng thái máy đang "nửa vời": debug đang BẬT).

---

## 1. TRẠNG THÁI MÁY + MÔI TRƯỜNG (đang dở — đọc trước khi làm gì)

**BOOX Tab 8C** · Android 11 · màn **1404×1872** · serial USB `9E0C3DC4`.

| Thành phần | Trạng thái | Ghi chú |
|---|---|---|
| **ADB USB** | ✅ hoạt động | **ĐÃ FIX udev** — bạn tự chạy (`sudo tee /etc/udev/rules.d/51-android.rules`): rule chung `ENV{ID_USB_INTERFACES}=="*:ff4201*"` + vendor `04e8`/`2207`/`18d1` (Tab 8C nhận dạng **18d1 = Google MTP+debug**, KHÔNG phải 2207) + Hisense `109b` giữ nguyên. **Wireless debug KHÔNG có** trên máy này → USB là đường duy nhất. |
| APK | ✅ `KhoSach-V3.3.5-noflashcard-20261113` | sha256 khớp · cài `Success` |
| **Package từng bị DISABLE** | đã `pm enable` | Ngay sau install: `enabled=3` (DISABLED_USER) → `am start` "Error type 3", `monkey` "No activities". **Lặp lại nếu cài mới** → `adb shell pm enable org.koreader.launcher`. |
| push | ✅ đủ | 8 file writenote · 14 patch · 7 font · 8 dict · 5 OGG · TTS vi/en/zh+espeak · logo · FTP. md5 khớp host 100% |
| marker | ✅ `V1.3.14-noflashcard-20261113` | |
| **`debug = true`** | 🔴 **ĐANG BẬT** trong `/sdcard/koreader/settings.reader.lua` (dòng 3) | Mình thêm để đo (`reader.lua:73` → `dbg:turnOn()`). **GỠ khi xong**: xóa dòng `["debug"] = true,` (backup tại `settings.reader.lua.bak-20261114` trên máy). ⚠️ debug ON kéo theo `dbg.is_on` → **metatable `size.lua` bắt đầu NÉM LỖI** cho property thiếu → thấy crash lạ "Size: this property does not exist" = do debug, không phải app hỏng. |
| log nền | ✅ `logcat -f /sdcard/keep.log -r 2048 -n 3` | **rotate 2MB×4** → grep PHẢI trên `/sdcard/keep.log*` (dòng cũ trôi nhanh —20:23 crash đã trôi mất). Luôn `grep -v adbd`. |
| App hiện tại | PID ~24107 | code mới nhất đã push |

**Helper**: `/tmp/opencode/m3/shot.sh <tên>` — screencap + **cắt prefix "capture from screenshot!"**
(Boox in thêm25 byte text trước PNG!) + OCR. Ảnh `/tmp/opencode/m3/*.png`.

---

## 2. KẾT QUẢ TEST (báo cáo của chủ dự án)

| Case | Kết quả | Chi tiết |
|---|---|---|
| T1 — M1 chữ (cờ tắt) | ✅ PASS | dialog gõ → Lưu → Sổ tay OK |
| T2 — bật cờ canvas | ✅ PASS | checkmark bật/tắt được, **persist qua restart** |
| T3 — chooser [Gõ chữ\|Vẽ] | 🔴 **2 lần FAIL,1 lần PASS** | PASS1 lần (20:36 — "đã thấy hộp thoại viết hay vẽ"). FAIL lần đầu + lần cuối (20:5x "không hiện") — **xem §4.1** |
| T4 — bấm "Vẽ" | 🔴 CRASH → **đã fix2 lần** (§3) | lần cuối crash `Screen` (20:51) — **fix ĐÃ push nhưng CHƯA ai test lại** |
| T5–T12 | ⛔ chưa test | kẹt do T3/T4 |
| API key AI | chưa nhập | → T11 phần AI sẽ fail nếu test (bình thường, không phải bug) |

---

## 3. BUG ĐÃ TÌM + ĐÃ FIX (host + push máy — gate `exit=0` — **KHÔNG PHẢI ĐIỀU TRA LẠI**)

Cả3 đều **lọt host verify** (192 test PASS) — đúng bài học quen: *verify stub UI → máy thật mới lộ*.

### 3.1 — Crash "vừa vào KOReader" (đã fix + push)
- **Log**: `E/NativeThread: Failed to run script: frontend/ui/size.lua:95: Size: this property does not exist: Size.span.vertical_small`
- **Nguyên nhân kép**: patch `2-00-brand-splash.lua:78` dùng `Size.span.vertical_small`
  (**KHÔNG tồn tại** — size.lua chỉ có `vertical_default`=2px, `vertical_large`=5px). Khi
  `dbg.is_on=false` → metatable trả `nil` im lặng (splash chạy được, chỉ thiếu khoảng cách);
  **bật debug → metatable NÉM LỖI** → `show()` nằm trong **scheduled callback (ngoài pcall)**
  → giết main script → crash. (Bẫy AGENTS: "lỗi ngoài phạm vi pcall vẫn giết main script".)
- **Fix**: `vertical_small` → `vertical_default` (kèm comment giải thích). **Đã push.**

### 3.2 — Crash bấm "Vẽ" (đã fix + push)
- **Log**: `writenote.koplugin/canvas.lua:55: attempt to index local 'args' (a nil value)`
- **Nguyên nhân**: `CanvasDialog:init(args)` theo convention Lua thường — nhưng KOReader
  **`Widget:new(o)` gọi `o:init()` KHÔNG truyền tham số** (`frontend/ui/widget/widget.lua:46`)
  → `args` luôn nil. Field (`drawing_id`, `anchor`, `on_save`…) **đã nằm trên `self`** từ table
  truyền vào `new{…}`.
- **Fix**: `init()` bỏ tham số, dùng `self.*` (line55-59 + `args.drawing` ở line70/71/89).
  **Đã push.**

### 3.3 — Crash TIẾP THEO sau fix 3.2 (đã fix + push — **CHƯA TEST**)
- **Log** (20:50 + 20:51, PID 23381/23661): `canvas.lua:66: attempt to index global 'Screen' (a nil value)`
- **Nguyên nhân**: `Screen` không phải global của KOReader → thiếu `local Screen = require("device").screen`.
- **Fix**: thêm require. **Đã push (21:0x)** — md5 máy = host. **CHƯA có ai bấm "Vẽ" lại.**

### 3.4 — Kiểm chứng file trên máy
```
md5 canvas.lua host == máy: 9a12ede2… (sau fix 3.2) — sau đó thêm fix 3.3, push lại ✓
gate cuối: V1_SYNTAX_OK + MY_AI/VLC/V1DEFAULTS/AMBIENT/RESULT 156/WRITENOTE 192 + GATE_EXIT=0
```
→ **Bug 3.1–3.3 đã xong việc. Việc tiếp: test lại T4 (bấm Vẽ).**

---

## 4. BUG CÒN MỞ

### 4.1 — T3: chooser KHÔNG hiện (quan trọng)
**Dữ kiện:**
- PASS đúng1 lần: sau khi **bật cờ trong session đó** (20:36) → hiện [Gõ chữ|Vẽ].
- FAIL lần cuối (20:5x): "không hiện, y hệt T1".
- **`settings.reader.lua` TRÊN MÁY CHƯA TỪNG CÓ KEY `writenote_canvas_enabled`**
  (grep=0 dù nhiều lần force-stop flush) — trong khi T2 báo "persist qua restart".

**Giả thuyết mạnh nhất (chưa chứng minh)**: cờ chỉ sống trong **memory**; flush vào file xảy ra
theo event `saveSettings` (đóng reader/…) — **mỗi restart app → cờ về OFF** → nếu test T3 sau
restart mà **không bật lại cờ** → fail "y hệt T1". Lần PASS20:36 = bật cờ → test ngay (không restart).
→ **Test phân biệt (làm TRƯỚC khi đụng code)**:
1. Restart app → vào menu → **kiểm checkmark**: nếu **tắt** mà user nhớ trước đó **bật** →
   xác nhận giả thuyết (cờ mất sau restart) → **đó là bug UX** (cần flush khi toggle hoặc
   ghi file ngay trong callback).
2. Nếu checkmark **vẫn bật** sau restart mà T3 vẫn fail → mới là bug thật đọc flag —
   lúc này debug log (`logger.dbg` — **đã bật sẵn**) sẽ ghi:
   - `writenote: canvas flag -> true/false` (callback menu)
   - `writenote: opened note window mode=text` (đường gõ — nghĩa là flag false khi bấm)
   → grep NGAY sau thao tác: `grep -h 'canvas flag\|opened note window' /sdcard/keep.log*`.
   **Chưa từng bắt được2 dòng này** (chưa test đúng lúc hoặc log trôi).

**KHÔNG sửa code T3 khi chưa có1 trong2 kết quả trên** (đừng đoán).

### 4.2 — Bug tiềm ẩn tiếp trong canvas (sau3.3)
Mỗi lần bấm "Vẽ" lộ1 bug (`args` → `Screen` → ?). **Có thể còn tiếp** (global thiếu require,
động cơ widget e-ink…). Quy trình: bấm Vẽ → crash → đọc `grep -h 'Failed to run script' /sdcard/keep.log*`
→ fix → gate → push → **bật lại cờ nếu đã restart** → test tiếp. Kiểm tổng quát đã làm1 vòng:
grep global `Screen/UIManager/Geom/Notification/ConfirmBox/Blitbuffer` trong8 file writenote —
tất cả đã `require` (sau fix 3.3).

---

## 5. BẪY MÔI TRƯỜNG BOOX (đừng mất thời gian lặp)

1. **udev**: rule cũ chỉ có vendor `109b`; Tab8C = `18d1`; pattern `ff420101` SAI (phải `ff4201`
   — `ID_USB_INTERFACES` = class+subclass+protocol =6 hex, xem `udevadm info /dev/bus/usb/…`).
2. **screencap** in `capture from screenshot!\n` trước PNG → `shot.sh` đã cắt.
3. **`am start` fail "Error type 3"** = package bị DISABLE → `pm enable` (§1).
4. **Menu KOReader** khó mò bằng tap trên Tab8C (tap header → nhầm sort dialog/filter; swipe gần
   mép → Android edge-back → ConfirmBox thoát). **CHƯA mò được tọa độ tab "Chức năng"** —
   nếu cần mở menu: nhờ người dùng thao tác tay (nhanh hơn mò).
5. **Log rotate2MB×4** → crash cũ trôi mất. Grep `keep.log*` NGAY khi có sự cố.
6. **Không gõ text bằng `input text`** (KOReader không nhận) — bàn phím ảo (ADB-TEST §5).
7. OCR: `tesseract --psm 6` (eng) ổn hơn vie trên e-ink; tọa độ lấy từ TSV, ảnh **native 1404×1872**.

---

## 6. CHECKLIST TIẾP (thứ tự)

- [ ] **Test lại T4**: bấm "Vẽ" (cờ phải đang bật — nếu đã restart thì bật lại) → vẽ → Lưu →
      notification "Đã lưu bản vẽ."
- [ ] Nếu crash mới → `grep 'Failed to run script' keep.log*` → fix → **gate** → push → lặp (§4.2)
- [ ] T3 phân biệt theo §4.1 (đọc log NGAY, debug đang bật sẵn)
- [ ] Test tiếp T5–T12 theo `HUONG-DAN-TEST-M3.md` (mình/agent lo phần adb: T5 kiểm JSON+marker ·
      T8 file hỏng · T10 force-stop · T12 id_mismatch)
- [ ] **GỠ `["debug"] = true,`** khi xong đo → restart → chạy gate lần cuối
- [ ] Ghi mục `## [V3.4]` vào `ADB-TEST.md` (udev + pm enable + screencap prefix +3 bug convention)
- [ ] Cập nhật `STATE.md`
- [ ] M4 (stage → bump `V1.3.15-viet-…` → build → V-PACK → sign → SFTP) — **chỉ sau T1–T12 PASS
      + chủ dự án đồng ý**. 2 câu plan §6 vẫn chờ chủ dự án (`.md` cho note? · chính sách orphan).

---

## 7. LỆNH CẦN THIẾT (copy-paste)

```bash
ADB=~/bin/platform-tools/adb
# reconnect sau rút cáp
$ADB devices                                  # phải thấy 9E0C3DC4 device
# nếu cài lại APK → package bị disable
$ADB shell pm enable org.koreader.launcher
# log NGAY khi có sự cố
$ADB shell "grep -h 'Failed to run script' /sdcard/keep.log* | grep -v adbd | tail -5"
$ADB shell "grep -h 'canvas flag\|opened note window\|Plugin loaded' /sdcard/keep.log* | grep -v adbd | tail -10"
# push sau khi fix
$ADB push deploy/plugins/writenote.koplugin/canvas.lua /sdcard/koreader/plugins/writenote.koplugin/canvas.lua
$ADB push deploy/patches/2-00-brand-splash.lua /sdcard/koreader/patches/
# restart app (NHỚ bật lại cờ canvas nếu test T3+)
$ADB shell am force-stop org.koreader.launcher && $ADB shell am start -n org.koreader.launcher/.MainActivity
# gate (y hệt AGENTS.md — set -o pipefail BẮT BUỘC)
# → xem AGENTS.md mục Verify, output kỳ vọng: SYNTAX_OK + 6 *_VERIFY_OK/RESULT + exit=0
# gỡ debug khi xong
$ADB shell "sed -i '/\\[\"debug\"\\] = true,/d' /sdcard/koreader/settings.reader.lua"
```

**Gate cuối của phiên này (output thật):**
```
V1_SYNTAX_OK
MY_AI_VERIFY_OK
VLCPLAYER_VERIFY_OK
V1DEFAULTS_VERIFY_OK
AMBIENT_VERIFY_OK
RESULT: 156 passed, 0 failed
WRITENOTE_VERIFY_OK (192 passed, 0 failed)
GATE_EXIT=0
```
